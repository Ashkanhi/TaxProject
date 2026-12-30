using System.Data.Entity;
using System.Text.Json;
using Microsoft.AspNetCore.Mvc;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Models.SharedDTO;

namespace TaxWebAppCore8.Controllers;

[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class RimaCancellationController(ILogger<RimaCancellationController> logger) : Controller
{
    private static RimaCancellationStore Store() => new(BMain.SrvInfo.DBConn, BMain.SrvInfo.MEMORY_ID);

    [HttpGet]
    public IActionResult Index() => RimaCalculateController.IsActive ? View() : NotFound();

    [HttpGet]
    public async Task<IActionResult> Candidates(string? fromDate, string? toDate, int? storeId, string? number)
    {
        if (!RimaCalculateController.IsActive) return NotFound();
        DateTime start, end;
        try
        {
            start = MD.PersianDateTime.PersianDateTime.Parse(fromDate?.Trim() ?? "").ToDateTime().Date;
            end = MD.PersianDateTime.PersianDateTime.Parse(toDate?.Trim() ?? "").ToDateTime().Date.AddDays(1);
            if (start >= end) throw new ArgumentException();
        }
        catch { return BadRequest(new { message = "بازه تاریخ معتبر وارد کنید." }); }
        try
        {
            using var context = new NPSGeneralContext();
            var rows = await context.vw_TaxGovermentInvoiceHeaderForShow.AsNoTracking()
                .Where(row => row.fID > 0 && row.InvoiceDate >= start && row.InvoiceDate < end
                    && (!storeId.HasValue || storeId == -1 || row.StoreID == storeId))
                .OrderByDescending(row => row.fLastSendDate).ThenByDescending(row => row.fID).ToListAsync();
            var history = await Store().ListAsync();
            var data = rows.DistinctBy(row => row.InvoiceId)
                .Select(row => ObjectMapper.TargetObject<GeneralInvoiceHeaderViewModel>(row))
                .Where(row => row.fSendState == 4 && RimaServiceCalculateMethod.IsCancellationTaxId(row.fTaxID)
                    && row.fTaxID.StartsWith(BMain.SrvInfo.MEMORY_ID, StringComparison.Ordinal)
                    && (string.IsNullOrWhiteSpace(number) || row.RealInvoiceNumber == number.Trim()))
                .Select(row =>
                {
                    var attempts = history.Where(attempt => attempt.OriginalTaxId == row.fTaxID).ToList();
                    var blocked = attempts.FirstOrDefault(attempt => attempt.State is not ("Rejected" or "PreparationFailed"));
                    var latest = blocked ?? attempts.FirstOrDefault();
                    return new
                    {
                        row.InvoiceId, InvoiceNumber = row.RealInvoiceNumber, row.StoreName, row.CustomerName,
                        InvoiceDate = row.PersianCreateDate, row.NetPrice, row.fTaxID,
                        CanCancel = blocked == null && row.StoreID.HasValue && row.BookerWorkstationID.HasValue,
                        Cancellation = latest
                    };
                }).ToList();
            return Camel(new { data });
        }
        catch (Exception ex) { return Failure(ex, "دریافت فهرست ابطال ناموفق بود."); }
    }

    public sealed record CancelRequest(Guid InvoiceId, string OriginalTaxId);

    [HttpPost, ValidateAntiForgeryToken]
    public async Task<IActionResult> Send([FromBody] CancelRequest? request)
    {
        if (!RimaCalculateController.IsActive) return NotFound();
        if (!ModelState.IsValid || request == null || request.InvoiceId == Guid.Empty
            || !RimaServiceCalculateMethod.IsCancellationTaxId(request.OriginalTaxId))
            return BadRequest(new { message = "شناسه صورتحساب و شماره مالیاتی مرجع معتبر لازم است." });
        RimaCancellation? cancellation = null;
        RimaCancellationApiResult? receipt = null;
        var sendStarted = false;
        try
        {
            var original = await OriginalAsync(request.InvoiceId);
            if (original?.fSendState != 4 || original.fTaxID != request.OriginalTaxId
                || !original.fTaxID.StartsWith(BMain.SrvInfo.MEMORY_ID, StringComparison.Ordinal)
                || !original.StoreID.HasValue || !original.BookerWorkstationID.HasValue)
                return Conflict(new { message = "صورتحساب مرجع تأییدشده نیست یا اطلاعات آن تغییر کرده است. فهرست را تازه‌سازی کنید." });

            var store = Store();
            cancellation = await store.ReserveAsync(request.InvoiceId, request.OriginalTaxId);
            if (cancellation == null)
                return Conflict(new { message = "برای این مرجع، ابطال تأییدشده یا در جریان وجود دارد؛ سابقه را بررسی کنید." });

            var payload = await BMain._rimaCalcService.BuildCancellationPayloadAsync(new DTOInvoiceLimitParameter
            {
                InvoiceID = request.InvoiceId.ToString(), StoreID = original.StoreID.Value,
                BookerWorkstationID = original.BookerWorkstationID.Value, Status = 4
            }, cancellation.OriginalTaxId, cancellation.Serial, DateTimeOffset.UtcNow);
            await store.SavePayloadAsync(cancellation.Id, payload);
            // After this boundary any exception is ambiguous, including a failure to persist the receipt.
            // Keep the reservation blocked; never automatically resend a tax document.
            sendStarted = true;
            receipt = await BMain._rimaCalcService.SendCancellationAsync(cancellation.Id, payload);
            await store.RecordAsync(cancellation.Id, "Send", receipt.State, receipt.Message,
                receipt.ResponseJson, receipt.HttpStatus, receipt.TrackingId);
            return Camel(new { data = await store.GetAsync(cancellation.Id) });
        }
        catch (Exception ex)
        {
            if (cancellation != null)
            {
                var message = sendStarted
                    ? "نتیجه ارسال مشخص نیست؛ برای جلوگیری از ابطال تکراری، ارسال مجدد مسدود است. سابقه و وضعیت ریما را بررسی کنید."
                    : "آماده‌سازی ابطال انجام نشد. " + (ex is InvalidOperationException ? ex.Message : "اطلاعات و تنظیمات را بررسی کنید.");
                try { await Store().RecordAsync(cancellation.Id, "Send", sendStarted ? "Unknown" : "PreparationFailed", message,
                    receipt?.ResponseJson, receipt?.HttpStatus, receipt?.TrackingId); }
                catch (Exception persistenceError) { logger.LogError(persistenceError, "Cannot persist cancellation failure {Id}", cancellation.Id); }
                logger.LogError(ex, "Rima cancellation failed {Id}", cancellation.Id);
                return StatusCode(502, new { message, cancellationId = cancellation.Id });
            }
            return Failure(ex, "ثبت درخواست ابطال انجام نشد.");
        }
    }

    [HttpGet]
    public async Task<IActionResult> History(Guid invoiceId)
    {
        if (!RimaCalculateController.IsActive) return NotFound();
        if (invoiceId == Guid.Empty) return BadRequest();
        try
        {
            var store = Store();
            var records = await store.ListAsync(invoiceId);
            var data = new List<object>();
            foreach (var record in records)
                data.Add(new { cancellation = record, events = await store.EventsAsync(record.Id) });
            return Camel(new { data });
        }
        catch (Exception ex) { return Failure(ex, "خواندن سابقه ابطال ناموفق بود."); }
    }

    [HttpPost, ValidateAntiForgeryToken]
    public async Task<IActionResult> Inquire([FromBody] Guid id)
    {
        if (!RimaCalculateController.IsActive) return NotFound();
        if (!ModelState.IsValid || id == Guid.Empty) return BadRequest();
        try
        {
            var store = Store();
            var cancellation = await store.GetAsync(id);
            if (cancellation == null) return NotFound();
            if (!cancellation.CanInquire)
                return Conflict(new { message = cancellation.State is "Accepted" or "Rejected"
                    ? "نتیجه نهایی این درخواست قبلاً ثبت شده است."
                    : "این درخواست شماره پیگیری قابل استعلام ندارد؛ وضعیت آن باید در ریما بررسی شود." });
            try
            {
                var result = await BMain._rimaCalcService.InquireCancellationAsync(cancellation.TrackingId!.Value);
                await store.RecordAsync(id, "Inquiry", result.State, result.Message, result.ResponseJson, result.HttpStatus);
            }
            catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException)
            {
                await store.RecordAsync(id, "Inquiry", "Unknown", "ارتباط استعلام برقرار نشد؛ دوباره استعلام کنید.");
                logger.LogError(ex, "Rima cancellation inquiry failed {Id}", id);
            }
            return Camel(new { data = await store.GetAsync(id) });
        }
        catch (Exception ex) { return Failure(ex, "استعلام ابطال تکمیل نشد؛ سابقه را بررسی کنید."); }
    }

    private static async Task<GeneralInvoiceHeaderViewModel?> OriginalAsync(Guid id)
    {
        using var context = new NPSGeneralContext();
        var row = await context.vw_TaxGovermentInvoiceHeaderForShow.AsNoTracking()
            .Where(row => row.fID > 0 && row.InvoiceId == id)
            .OrderByDescending(row => row.fLastSendDate).ThenByDescending(row => row.fID).FirstOrDefaultAsync();
        return row == null ? null : ObjectMapper.TargetObject<GeneralInvoiceHeaderViewModel>(row);
    }

    private IActionResult Failure(Exception ex, string message)
    {
        logger.LogError(ex, "{Message}", message);
        return StatusCode(500, new { message });
    }

    private static JsonResult Camel(object value) => new(value,
        new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.CamelCase });
}
