using System.Data.Entity;
using Microsoft.AspNetCore.Mvc;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;
using TaxWebAppCore8.Models.SharedDTO;
using TaxWebAppCore8.BI;

namespace TaxWebAppCore8.Controllers;

[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class RimaCalculateController(ILogger<RimaCalculateController> logger) : Controller
{
    public static bool IsActive => ServiceTypes.IsRimaCalculate(BMain.SrvInfo?.ServiceType);

    [HttpPost, ValidateAntiForgeryToken]
    public async Task<IActionResult> LoadInvoices([FromForm] SearchParameters search, CancellationToken ct)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(BMain.SrvInfo?.ServiceType)) return NotFound();
        if (!ModelState.IsValid) return BadRequest(new { Message = "بازهٔ تاریخ یا فروشگاه معتبر نیست." });
        try
        {
            var count = await new IndependentRimaWorkflow(BMain.SrvInfo).LoadInvoicesAsync(search, ct);
            return Json(new { AddedCount = count, Message = $"آماده‌سازی کامل شد؛ {count} صورتحساب جدید اضافه شد. نسخه‌های ارسال‌شده و شماره‌مرجع‌های قبلی حفظ شدند." });
        }
        catch (InvalidOperationException ex) { return BadRequest(new { Message = ex.Message }); }
        catch (System.Data.SqlClient.SqlException ex)
        {
            logger.LogError(ex, "Independent invoice loading failed");
            return StatusCode(503, new { Message = ex.Number == 51000 ? ex.Message : "بارگذاری مستقل ناموفق بود؛ صحت ساختار و دسترسی‌ها را بررسی کنید." });
        }
    }

    [HttpGet]
    public IActionResult Inquiry() => IsActive ? View("~/Views/OmidInquiry/Index.cshtml") : NotFound();

    [HttpGet]
    public IActionResult Dashboard() => IsActive ? View() : NotFound();

    [HttpGet]
    public IActionResult GetStores() => IsActive
        ? Json(new { success = true, data = BMain.GetStore() })
        : NotFound();

    [HttpGet]
    public async Task<IActionResult> StatusInvoices(byte status)
    {
        if (!IsActive) return NotFound();
        if (!ModelState.IsValid || status is < 1 or > 5)
            return BadRequest(new { Message = "وضعیت انتخاب‌شده معتبر نیست." });

        try
        {
            var rows = await BMain.GetAllInvoiceAsync(new SearchParameters { StorID = -1 });
            var matches = LatestInvoiceRows(rows)
                .Where(row => status == 5
                    ? (row.fSendState ?? 1) is < 1 or > 4
                    : (row.fSendState ?? 1) == status)
                .Select(row => new
                {
                    row.RealInvoiceNumber,
                    row.StoreName,
                    row.CustomerName,
                    row.PersianCreateDate,
                    row.NetPrice,
                    row.TotalTax,
                    InvoiceID = row.InvoiceId,
                    StoreID = row.StoreID,
                    BookerWorkstationID = row.BookerWorkstationID,
                    Status = row.fSendState ?? 1,
                    ReferenceNumber = row.fTaxHistoryReferenceNumber
                        ?? row.taxReferenceNumber
                        ?? row.ReferenceNumber
                        ?? "",
                    Caption = row.fListOfErrorCaption ?? ""
                })
                .ToList();

            return Json(new { Success = true, Rows = matches });
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Could not load RimaCalculate dashboard invoices for status {Status}", status);
            return StatusCode(500, new { Message = "فهرست فاکتورهای این وضعیت دریافت نشد." });
        }
    }

    [HttpPost]
    public async Task<IActionResult> SendSelected(
        [FromBody] List<DTOInvoiceLimitParameter>? invoices)
    {
        if (!IsActive) return NotFound();
        if (!ModelState.IsValid || invoices is not { Count: >= 1 and <= 100 }
            || invoices.Any(invoice => invoice == null
                || !Guid.TryParse(invoice.InvoiceID, out _)
                || invoice.Status is not (1 or 3)))
            return BadRequest(new
            {
                Success = false,
                Message = "بین ۱ تا ۱۰۰ فاکتورِ ارسال‌نشده یا دارای خطا را انتخاب کنید."
            });

        var invoiceIds = invoices.Select(invoice => Guid.Parse(invoice.InvoiceID)).ToList();
        if (invoiceIds.Distinct().Count() != invoiceIds.Count)
            return BadRequest(new { Success = false, Message = "فاکتور تکراری در فهرست انتخاب‌شده وجود دارد." });

        try
        {
            var rows = LatestInvoiceRows(await BMain.GetAllInvoiceAsync(
                new SearchParameters { StorID = -1 }));
            var currentById = rows
                .Where(row => Guid.TryParse(row.InvoiceId, out _))
                .ToDictionary(row => Guid.Parse(row.InvoiceId));
            var sendList = new List<DTOInvoiceLimitParameter>(invoices.Count);

            foreach (var requested in invoices)
            {
                var invoiceId = Guid.Parse(requested.InvoiceID);
                if (!currentById.TryGetValue(invoiceId, out var row))
                    return Conflict(new
                    {
                        Success = false,
                        Message = "یکی از فاکتورها دیگر در فهرست موجود نیست. فهرست را دوباره باز کنید."
                    });

                var currentStatus = row.fSendState ?? 1;
                if (currentStatus != requested.Status || currentStatus is not (1 or 3))
                    return Conflict(new
                    {
                        Success = false,
                        Message = "وضعیت یکی از فاکتورها تغییر کرده است. فهرست را دوباره باز کنید."
                    });

                if (row.StoreID is not int storeId
                    || row.BookerWorkstationID is not int workstationId)
                    return Conflict(new
                    {
                        Success = false,
                        Message = "اطلاعات فروشگاه یا صندوق یکی از فاکتورها کامل نیست و ارسال انجام نشد."
                    });

                sendList.Add(new DTOInvoiceLimitParameter
                {
                    InvoiceID = invoiceId.ToString(),
                    StoreID = storeId,
                    BookerWorkstationID = workstationId,
                    Status = currentStatus
                });
            }

            if (!await BMain.CheckConnectionAsync())
                return StatusCode(502, new
                {
                    Success = false,
                    Message = "ارتباط با سامانه مودیان برقرار نشد. ارسال انجام نشد."
                });

            var result = await BMain.SendGroupInvoicesAsync(
                sendList,
                Guid.NewGuid().ToString("N"));

            return Json(new
            {
                Success = result.Success,
                Count = result.Count,
                Message = result.Message
            });
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "Could not resend selected RimaCalculate invoices");
            return StatusCode(502, new
            {
                Success = false,
                Message = "ارسال تکمیل نشد. وضعیت فاکتورها را بررسی کنید و سپس دوباره تلاش کنید."
            });
        }
    }

    [HttpGet]
    public async Task<IActionResult> GetTrackable(string? fromDate, string? toDate, CancellationToken ct)
    {
        if (!IsActive) return NotFound();
        DateTime start;
        DateTime end;
        try
        {
            start = MD.PersianDateTime.PersianDateTime.Parse(fromDate?.Trim() ?? "").ToDateTime().Date;
            end = MD.PersianDateTime.PersianDateTime.Parse(toDate?.Trim() ?? "").ToDateTime().Date.AddDays(1);
        }
        catch (Exception)
        {
            return BadRequest(new { success = false, message = "تاریخ شروع و پایان معتبر وارد کنید." });
        }

        if (start >= end)
            return BadRequest(new { success = false, message = "تاریخ شروع نباید بعد از تاریخ پایان باشد." });

        try
        {
            using var context = new NPSGeneralContext();
            var rows = await context.vw_TaxGovermentInvoiceHeaderForShow.AsNoTracking()
                .Where(row => row.fID > 0 && row.InvoiceDate >= start && row.InvoiceDate < end
                    && (row.fSendState == 2 || row.fSendState == 3 || row.fSendState == 4))
                .OrderByDescending(row => row.fLastSendDate).ThenByDescending(row => row.fID)
                .ToListAsync(ct);
            var invoices = rows.DistinctBy(row => row.InvoiceId)
                .Select(row => ObjectMapper.TargetObject<GeneralInvoiceHeaderViewModel>(row))
                .ToList();
            if (ServiceTypes.IsIndependentRimaCalculate(BMain.SrvInfo?.ServiceType))
                return Json(new { success = true, data = await IndependentRimaInquiryHistory.ProjectAsync(BMain.SrvInfo, invoices, ct) });
            var data = invoices
                .Where(row => row.HasValidInquiryReference)
                .Select(row => ToInquiryRow(row));
            return Json(new { success = true, data });
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogError(ex, "Could not load trackable RimaCalculate invoices");
            return StatusCode(500, new { success = false, message = "خواندن فاکتورهای قابل‌استعلام ریما ناموفق بود." });
        }
    }

    [HttpPost]
    public async Task<IActionResult> InquirySelected([FromBody] List<Guid>? invoiceIds, CancellationToken ct)
    {
        if (!IsActive) return NotFound();
        if (!ModelState.IsValid || invoiceIds is not { Count: >= 1 and <= 100 } ||
            invoiceIds.Contains(Guid.Empty) || invoiceIds.Distinct().Count() != invoiceIds.Count)
            return BadRequest(new { success = false, message = "بین ۱ تا ۱۰۰ فاکتور بدون شناسهٔ تکراری انتخاب کنید." });

        try
        {
            using var context = new NPSGeneralContext();
            var rows = await context.vw_TaxGovermentInvoiceHeaderForShow.AsNoTracking()
                .Where(row => row.fID > 0 && invoiceIds.Contains(row.InvoiceId))
                .OrderByDescending(row => row.fLastSendDate).ThenByDescending(row => row.fID)
                .ToListAsync(ct);
            var invoices = rows.DistinctBy(row => row.InvoiceId)
                .Select(row => ObjectMapper.TargetObject<GeneralInvoiceHeaderViewModel>(row)).ToList();
            if (invoices.Count != invoiceIds.Count ||
                invoices.Any(row => row.fSendState != 2 || !row.HasValidInquiryReference))
                return Conflict(new { success = false, message = "وضعیت فاکتورهای انتخاب‌شده تغییر کرده است. فهرست را دوباره جستجو کنید." });

            var results = await BMain._rimaCalcService
                .GetInvoiceStatusByReferenceListEnhanced(invoices, Guid.NewGuid().ToString("N"));
            if (ServiceTypes.IsIndependentRimaCalculate(BMain.SrvInfo?.ServiceType))
            {
                await IndependentRimaInquiryHistory.SaveAsync(BMain.SrvInfo, results, ct);
                return Json(new { success = true, data = await IndependentRimaInquiryHistory.ProjectAsync(BMain.SrvInfo, results, ct) });
            }
            return Json(new { success = true, data = results.Select(row => ToInquiryRow(row, queried: true)) });
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogError(ex, "Could not inquire selected RimaCalculate invoices");
            return StatusCode(502, new { success = false, message = "استعلام فاکتورهای ریما ناموفق بود." });
        }
    }

    private static object ToInquiryRow(GeneralInvoiceHeaderViewModel row, bool queried = false) => new
    {
        row.InvoiceId,
        InvoiceNumber = row.RealInvoiceNumber,
        InvoiceDate = row.PersianCreateDate,
        StoreId = row.StoreID,
        row.StoreName,
        row.CustomerName,
        row.NetPrice,
        row.TotalTax,
        State = row.fSendState switch { 2 => "Pending", 3 => "Failed", 4 => "Accepted", _ => "Unknown" },
        TrackingId = row.fTaxHistoryReferenceNumber,
        LastError = row.fListOfErrorCaption,
        row.InquirySource,
        InquiryMessage = queried ? row.InqMessage : "آخرین وضعیت ثبت‌شده در فهرست نمایش داده شده است.",
        row.InquiryFailed,
        LastInquiryResponseJson = row.RimaResultModelInquiry is { } response
            ? System.Text.Json.JsonSerializer.Serialize(response) : null
    };

    [HttpGet]
    public async Task<IActionResult> Summary(CancellationToken ct)
    {
        if (!IsActive) return NotFound();
        try
        {
            var rows = LatestInvoiceRows(await BMain.GetAllInvoiceAsync(
                new SearchParameters { StorID = -1 }));
            var states = rows.Select(row => row.fSendState ?? 1).ToList();
            return Json(new
            {
                Total = states.Count,
                Unsent = states.Count(state => state == 1),
                Pending = states.Count(state => state == 2),
                Failed = states.Count(state => state == 3),
                Accepted = states.Count(state => state == 4),
                Other = states.Count(state => state is < 1 or > 4),
                CheckedAt = DateTimeOffset.UtcNow
            });
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogError(ex, "Could not load RimaCalculate dashboard counts");
            return StatusCode(500, new { Message = "دریافت آمار ریما ناموفق بود. اتصال و ساختار دیتابیس را بررسی کنید." });
        }
    }

    private static List<GeneralInvoiceHeaderViewModel> LatestInvoiceRows(
        IEnumerable<GeneralInvoiceHeaderViewModel> rows) =>
        rows.GroupBy(row => Guid.TryParse(row.InvoiceId, out var invoiceId)
                ? invoiceId.ToString("D")
                : row.InvoiceId,
                StringComparer.OrdinalIgnoreCase)
            .Select(group => group
                .OrderByDescending(row => row.fLastSendDate)
                .ThenByDescending(row => row.fID)
                .First())
            .ToList();
}
