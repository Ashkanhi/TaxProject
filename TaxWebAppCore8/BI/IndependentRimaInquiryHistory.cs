using System.Data;
using System.Data.SqlClient;
using System.Text.Json;
using TaxServiceAndApp.Models.TaxDTO;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI;

public static class IndependentRimaInquiryHistory
{
    private const string PacketType = "IndependentInquiry";
    private static readonly JsonSerializerOptions JsonOptions = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    private sealed record SavedInquiry(DateTime AttemptedAtUtc, int State, string? TrackingId,
        bool InquiryFailed, string? Message, bool Queried, JsonElement? Response);

    public static async Task SaveAsync(DTOServerInfo customer, IEnumerable<GeneralInvoiceHeaderViewModel> rows, CancellationToken ct)
    {
        RequireIndependent(customer);
        using var connection = new SqlConnection(customer.DBConn);
        await connection.OpenAsync(ct);
        foreach (var row in rows)
        {
            var reference = Reference(row);
            var snapshot = new SavedInquiry(DateTime.UtcNow, row.fSendState ?? 1, reference, row.InquiryFailed,
                row.InqMessage, row.WasQueriedFromTaxService,
                row.RimaResultModelInquiry is { } result ? JsonSerializer.SerializeToElement(result, JsonOptions) : null);
            using var command = new SqlCommand("dbo.TaxGovermentSaveInvoiceLogInsert", connection) { CommandType = CommandType.StoredProcedure };
            command.Parameters.Add("@ReferenceNumber", SqlDbType.NVarChar, 100).Value = (object?)reference ?? DBNull.Value;
            command.Parameters.Add("@Status", SqlDbType.NVarChar, 50).Value = row.InquiryFailed ? "InquiryError" : row.RimaResultModelInquiry?.status ?? "Pending";
            command.Parameters.Add("@UId", SqlDbType.NVarChar, 100).Value = row.InvoiceId;
            command.Parameters.Add("@Data", SqlDbType.NVarChar, -1).Value = JsonSerializer.Serialize(snapshot, JsonOptions);
            command.Parameters.Add("@PacketType", SqlDbType.NVarChar, 50).Value = PacketType;
            await command.ExecuteNonQueryAsync(ct);
        }
    }

    public static async Task<List<object>> ProjectAsync(DTOServerInfo customer, List<GeneralInvoiceHeaderViewModel> rows, CancellationToken ct)
    {
        RequireIndependent(customer);
        var saved = new Dictionary<Guid, SavedInquiry>();
        if (rows.Count > 0)
        {
            using var connection = new SqlConnection(customer.DBConn);
            await connection.OpenAsync(ct);
            using var command = new SqlCommand("""
                WITH SelectedIds AS(SELECT TRY_CONVERT(uniqueidentifier,value) AS InvoiceId FROM OPENJSON(@ids)),
                Latest AS(
                  SELECT I.InvoiceId,L.[Json],ROW_NUMBER() OVER(PARTITION BY I.InvoiceId ORDER BY L.LogId DESC) AS RowNo
                  FROM dbo.TaxGovermentSendLog L JOIN SelectedIds I ON TRY_CONVERT(uniqueidentifier,L.UId)=I.InvoiceId
                  WHERE L.PacketType=@packet)
                SELECT InvoiceId,[Json] FROM Latest WHERE RowNo=1;
                """, connection) { CommandTimeout = 60 };
            command.Parameters.Add("@ids", SqlDbType.NVarChar, -1).Value = JsonSerializer.Serialize(rows.Select(row => Guid.Parse(row.InvoiceId)).Distinct());
            command.Parameters.Add("@packet", SqlDbType.NVarChar, 50).Value = PacketType;
            using var reader = await command.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                if (reader.IsDBNull(1)) continue;
                try { if (JsonSerializer.Deserialize<SavedInquiry>(reader.GetString(1)) is { } item) saved[reader.GetGuid(0)] = item; }
                catch (JsonException) { /* A damaged diagnostic record must not hide the authoritative invoice state. */ }
            }
        }
        return rows.Select(row =>
        {
            var state = row.fSendState ?? 1;
            saved.TryGetValue(Guid.Parse(row.InvoiceId), out var prior);
            var reference = Reference(row);
            if (prior?.State != state || !string.Equals(prior?.TrackingId, reference, StringComparison.OrdinalIgnoreCase)) prior = null;
            var hasReference = row.HasValidInquiryReference;
            var inquiryError = prior?.InquiryFailed ?? row.InquiryFailed;
            var error = !hasReference && state!=3 ? "شمارهٔ پیگیری معتبر ثبت نشده است." : inquiryError ? prior?.Message ?? row.InqMessage : row.fListOfErrorCaption;
            string message;
            if (!hasReference) message = state == 3
                ? "صورتحساب در مرحلهٔ ارسال رد شده و شمارهٔ پیگیری ندارد؛ استعلام انجام نشده است."
                : "شمارهٔ پیگیری معتبر ثبت نشده است؛ برای استعلام، رسید ارسال باید بررسی شود.";
            else if (!string.IsNullOrWhiteSpace(prior?.Message)) message = prior.Message;
            else message = state switch {
                4 => "استعلام موفق؛ صورتحساب تأیید شده است.",
                3 => "صورتحساب با خطا روبه‌رو شده است؛ علت را در توضیح وضعیت ببینید.",
                _ => "در انتظار استعلام یا نتیجهٔ نهایی؛ برای بررسی دوباره انتخاب کنید."
            };
            return (object)new {
                row.InvoiceId, InvoiceNumber=row.RealInvoiceNumber, InvoiceDate=row.PersianCreateDate,
                StoreId=row.StoreID,row.StoreName,row.CustomerName,row.NetPrice,row.TotalTax,
                State=state switch {2=>"Pending",3=>"Failed",4=>"Accepted",_=>"Unknown"},
                TrackingId=reference,LastError=error,HasTrackingReference=hasReference,
                CanInquire=state==2 && hasReference,
                ErrorStage=!hasReference?(state==3?"Send":"Reference"):inquiryError?"Inquiry":state==3?"FinalResult":null,
                InquirySource=prior?.Queried==true?"آخرین پاسخ ذخیره‌شدهٔ ریما":row.InquirySource,
                InquiryMessage=message,InquiryFailed=inquiryError,
                LastInquiryUtc=prior?.AttemptedAtUtc,
                LastInquiryResponseJson=prior is null?null:prior.Response is { } response?response.GetRawText():JsonSerializer.Serialize(new{success=false,message=prior.Message},JsonOptions)
            };
        }).ToList();
    }

    private static string? Reference(GeneralInvoiceHeaderViewModel row) =>
        !string.IsNullOrWhiteSpace(row.fTaxHistoryReferenceNumber)?row.fTaxHistoryReferenceNumber:
        !string.IsNullOrWhiteSpace(row.taxReferenceNumber)?row.taxReferenceNumber:row.ReferenceNumber;

    private static void RequireIndependent(DTOServerInfo customer)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType)) throw new InvalidOperationException("Independent inquiry history requires IndependentRimaCalculate.");
    }
}
