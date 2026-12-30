using System.Globalization;
using System.Text;
using System.Text.Json;
using TaxCollectData.Library.Algorithms;
using TaxCollectData.Library.Providers;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Models.SharedDTO;

namespace TaxServiceAndApp.Models;

public sealed record RimaCancellationApiResult(string State, string Message, string? ResponseJson,
    int? HttpStatus, Guid? TrackingId = null);

public partial class RimaServiceCalculateMethod
{
    public static bool IsCancellationTaxId(string? value) => value is { Length: 22 }
        && value.All(c => c is >= '0' and <= '9' or >= 'A' and <= 'Z');

    public async Task<string> BuildCancellationPayloadAsync(DTOInvoiceLimitParameter original,
        string originalTaxId, long serial, DateTimeOffset issuedAt)
    {
        if (GetRimaApiKey() == null)
            throw new InvalidOperationException("ابطال ریما به کلید API نیاز دارد.");
        _ = BuildRimaApiUri("Invoice/Send");
        if (!IsCancellationTaxId(originalTaxId)
            || !originalTaxId.StartsWith(BMain.SrvInfo.MEMORY_ID, StringComparison.Ordinal))
            throw new InvalidOperationException("شماره مالیاتی مرجع معتبر و متعلق به حافظه فعال لازم است.");
        if (serial is < 1000000000000 or > 1099511627775)
            throw new InvalidOperationException("سریال ابطال خارج از محدوده مجاز است.");

        // GetInvoice only reads sales data. The ordinary serializer also writes send failures,
        // so it must not be used by this independent cancellation workflow.
        var invoice = await GetInvoice(original)
            ?? throw new InvalidOperationException("اطلاعات صورتحساب مرجع قابل دریافت نیست.");
        if (invoice.header == null || invoice.body is not { Count: > 0 }
            || invoice.body.Any(row => string.IsNullOrWhiteSpace(row.sstid)))
            throw new InvalidOperationException("اطلاعات صورتحساب مرجع یا شناسه کالا کامل نیست.");
        var header = invoice.header;
        if (header.ins is not (1 or 2))
            throw new InvalidOperationException("فقط صورتحساب اصلی یا اصلاحی تأییدشده قابل ابطال است.");
        if (string.IsNullOrWhiteSpace(header.sbc))
            throw new InvalidOperationException("کد شعبه ریما تنظیم نشده است.");
        header.ins = 3;
        header.irtaxid = originalTaxId;
        header.inno = serial.ToString(CultureInfo.InvariantCulture);
        header.indatim = issuedAt.ToUnixTimeMilliseconds();
        header.indati2m = null;
        var iranDate = TimeZoneInfo.ConvertTimeBySystemTimeZoneId(issuedAt, "Iran Standard Time").DateTime;
        header.taxid = new TaxIdProvider(new VerhoeffAlgorithm())
            .GenerateTaxId(BMain.SrvInfo.MEMORY_ID, serial, iranDate);
        if (header.taxid == originalTaxId)
            throw new InvalidOperationException("شناسه ابطال باید با شناسه مرجع متفاوت باشد.");
        // Keep the existing V0 pattern/body mapping; do not zero financial amounts speculatively.
        // Original payment timestamps describe the sale and remain unchanged.
        return JsonSerializer.Serialize(invoice, CreateRimaInvoiceJsonOptions());
    }

    public async Task<RimaCancellationApiResult> SendCancellationAsync(Guid cancellationId, string payload)
    {
        using var client = CreateCancellationClient();
        using var content = new StringContent("[" + payload + "]", Encoding.UTF8, "application/json");
        using var response = await client.PostAsync(BuildRimaApiUri("Invoice/Send"), content);
        var json = await response.Content.ReadAsStringAsync();
        var result = RimaBatchResponseParser.Parse(new Dictionary<Guid, string> { [cancellationId] = payload },
            json, (int)response.StatusCode).Single();
        return new(result.Accepted ? "Pending" : result.Rejected ? "Rejected" : "Unknown",
            result.Accepted ? "درخواست ابطال پذیرفته شد؛ نتیجه نهایی را استعلام کنید." : result.Message,
            json, (int)response.StatusCode, result.ReferenceNumber);
    }

    public async Task<RimaCancellationApiResult> InquireCancellationAsync(Guid trackingId)
    {
        using var client = CreateCancellationClient();
        using var content = new StringContent(JsonSerializer.Serialize(new { ids = new[] { trackingId.ToString() } }),
            Encoding.UTF8, "application/json");
        using var response = await client.PostAsync(BuildRimaApiUri("Invoice/Inquiry"), content);
        var json = await response.Content.ReadAsStringAsync();
        if (!response.IsSuccessStatusCode)
            return new("Unknown", "استعلام ابطال ناموفق بود؛ دوباره استعلام کنید.", json, (int)response.StatusCode);
        try
        {
            var envelope = JsonSerializer.Deserialize<InvoiceInquiryViewModelIListResult>(json);
            var matches = envelope?.data?.Where(row => row.id == trackingId).ToList();
            if (envelope?.isSuccess != true || matches is not { Count: 1 })
                return new("Unknown", "پاسخ منطبق با شماره پیگیری ابطال دریافت نشد؛ دوباره استعلام کنید.", json, (int)response.StatusCode);
            var inquiry = matches[0];
            var state = inquiry.status?.ToUpperInvariant() switch
            {
                "SUCCESS" => "Accepted",
                "FAILED" or "ORG_FAILED" or "RIMA_VALIDATION_FAILED" => "Rejected",
                "PENDING" or "RIMA_IN_QUEUE" or "RIMA_PROCESSING_FROM_QUEUE" => "Pending",
                _ => "Unknown"
            };
            var errors = string.Join(" | ", inquiry.data?.error?.Select(error => error.code + ": " + error.message)
                ?? Enumerable.Empty<string>());
            var message = state switch
            {
                "Accepted" => "ابطال صورتحساب تأیید شد.",
                "Rejected" => "ابطال رد شد. " + errors,
                "Pending" => "ابطال هنوز در حال پردازش است.",
                _ => "نتیجه ابطال هنوز مشخص نیست؛ دوباره استعلام کنید. " + inquiry.status
            };
            return new(state, message, json, (int)response.StatusCode);
        }
        catch (JsonException)
        {
            return new("Unknown", "پاسخ استعلام قابل پردازش نیست؛ دوباره استعلام کنید.", json, (int)response.StatusCode);
        }
    }

    private static HttpClient CreateCancellationClient()
    {
        if (GetRimaApiKey() == null) throw new InvalidOperationException("کلید API ریما تنظیم نشده است.");
        var client = CreateRimaHttpClient();
        client.Timeout = TimeSpan.FromSeconds(60);
        SetRimaAuthentication(client, null);
        client.DefaultRequestHeaders.Add("X-OrgId", BMain.SrvInfo.MEMORY_ID);
        return client;
    }
}
