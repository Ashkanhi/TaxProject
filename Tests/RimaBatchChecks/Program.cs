using System.Text.Json;
using TaxWebAppCore8.BI;

var checks = 0;
void Check(bool condition, string description)
{
    if (!condition) throw new Exception(description);
    Console.WriteLine("PASS " + description);
    checks++;
}
var a = Guid.NewGuid();
var b = Guid.NewGuid();
var c = Guid.NewGuid();
var receiptA = Guid.NewGuid();
var receiptB = Guid.NewGuid();
string Invoice(string number, string taxId) => JsonSerializer.Serialize(new
{
    header = new { inno = number, taxid = taxId },
    // SDK body conversions must not affect response matching.
    body = new[] { new { am = 1.000000m, prdis = 1.5m, mu = (string?)null } }
});
var invoices = new Dictionary<Guid, string>
{
    [a] = Invoice("2612050002", "TAX-A"),
    [b] = Invoice("2612050003", "TAX-B"),
    [c] = Invoice("2612050004", "TAX-C")
};
object Row(bool success, string? number = null, Guid? id = null, string? error = null, string? taxId = null) => new
{
    isSuccess = success,
    messages = error == null ? Array.Empty<string>() : new[] { error },
    data = number == null && id == null && taxId == null ? null : new { inno = number, id, taxid = taxId }
};
string Envelope(params object[] rows) => JsonSerializer.Serialize(new { isSuccess = true, data = rows });
IReadOnlyList<RimaInvoiceSendResult> Parse(string json, int status = 200) => RimaBatchResponseParser.Parse(invoices, json, status);

var rejected = Parse(Envelope(Row(false, error: "شناسه کالا معتبر نیست"), Row(false, error: "Invalid invoice serial"), Row(false, error: "خطای آزمون")));
Check(rejected.Count == 3 && rejected.All(r => r.Rejected && !r.Accepted), "HTTP 200 anonymous rejection rows reject the entire corresponding group");
Check(rejected.All(r => r.Message.Contains("شناسه کالا معتبر نیست") && r.Message.Contains("Invalid invoice serial")), "Original messages survive missing response inno");

var reordered = Parse(Envelope(Row(true, "2612050003", receiptB), Row(false, "2612050004", error: "رد شد"), Row(true, "2612050002", receiptA)));
Check(reordered.Single(r => r.InvoiceId == a).ReferenceNumber == receiptA && reordered.Single(r => r.InvoiceId == b).ReferenceNumber == receiptB,
    "Reordered successful responses map by invoice serial, never array order");
Check(reordered.Single(r => r.InvoiceId == c).Rejected && reordered.Single(r => r.InvoiceId == c).Message.Contains("رد شد"), "Mixed response retains the correct invoice error");

var partial = Parse(Envelope(Row(true, "2612050002", receiptA), Row(true, "2612050003", receiptB), Row(false, error: "Connection validation failed")));
Check(partial.Single(r => r.InvoiceId == c).Rejected && partial.Single(r => r.InvoiceId == c).Message.Contains("Connection validation failed"),
    "Sole anonymous result is assigned only after identified responses");
Check(partial.Count(r => r.Accepted) == 2, "Mixed anonymous rejection does not replace matched receipts");

var global = Parse("""{"isSuccess":false,"messages":["کلید مجوز نامعتبر است"],"data":null}""");
Check(global.All(r => r.Rejected && r.Message.Contains("کلید مجوز نامعتبر است")), "Envelope rejection with null data retains the original error for every invoice");
var validation = Parse("""{"isSuccess":false,"message":"Validation failed","errors":{"header.inno":["شماره تکراری است"],"body":[{"code":"E1","message":"نام کالا نادرست است"}]}}""", 400);
Check(validation.All(r => r.Rejected && r.Message.Contains("Validation failed") && r.Message.Contains("شماره تکراری است") && r.Message.Contains("نام کالا نادرست است")),
    "HTTP 400 preserves top level messages and nested validation errors");
var serverFailure = Parse("""{"isSuccess":false,"messages":["Internal service error"]}""", 500);
Check(serverFailure.All(r => !r.Accepted && !r.Rejected && r.Message.Contains("Internal service error")), "HTTP 500 preserves the service message without asserting definitive rejection");

var noIdentity = Parse(Envelope(Row(true, id: receiptA), Row(true, id: receiptB), Row(false, error: "توضیح اصلی خطا")));
Check(noIdentity.All(r => !r.Accepted && !r.Rejected), "Anonymous successful batch receipts are never assigned by position");
Check(noIdentity.All(r => r.Message.Contains("توضیح اصلی خطا") && r.Message.Contains("پیش از ارسال مجدد")), "Unmatched replies retain service errors and explain uncertain submission status");

var padded = Parse(Envelope(Row(true, "0002612050002", receiptA), Row(false, "2612050003", error: "B"), Row(false, "2612050004", error: "C")));
Check(padded.Single(r => r.InvoiceId == a).ReferenceNumber == receiptA, "Leading zeros in serials do not prevent matching");
var numeric = Parse(JsonSerializer.Serialize(new { isSuccess = true,
    data = new[] { new { isSuccess = true, data = new { inno = 2612050002L, id = receiptA } } } }));
Check(numeric.Single(r => r.InvoiceId == a).Accepted && numeric.Count(r => r.Accepted) == 1, "Numeric response serial is matched without parsing SDK body fields");
var byTaxId = Parse(Envelope(Row(true, id: receiptA, taxId: "tax-a")));
Check(byTaxId.Single(r => r.InvoiceId == a).Accepted, "Tax ID can correlate an identified response without inno");
var conflict = Parse(Envelope(Row(true, "2612050003", receiptA, taxId: "TAX-A")));
Check(conflict.All(r => !r.Accepted), "Conflicting serial and tax ID do not assign a receipt to another invoice");

var duplicate = Parse(Envelope(Row(true, "2612050002", receiptA), Row(false, "2612050002", error: "Conflicting response")));
Check(!duplicate.Single(r => r.InvoiceId == a).Accepted && !duplicate.Single(r => r.InvoiceId == a).Rejected,
    "Conflicting duplicate responses remain uncertain");
var duplicateRequests = new Dictionary<Guid, string> { [a] = invoices[a], [b] = Invoice("2612050002", "TAX-B") };
Check(RimaBatchResponseParser.Parse(duplicateRequests, Envelope(Row(true, "2612050002", receiptA)), 200).All(r => !r.Accepted),
    "Duplicate requested serials cannot take another invoice's receipt");

var malformed = Parse("<html>Service unavailable</html>", 503);
Check(malformed.All(r => !r.Accepted && !r.Rejected && r.Message.Contains("Service unavailable")), "Non JSON HTTP failure remains visible as plain text");
Check(Parse("").All(r => !r.Accepted && r.Message.Contains("پاسخ خالی")), "Empty response is reported without a null data exception");
Check(Parse("""{"isSuccess":true,"data":null}""").All(r => !r.Accepted && !r.Rejected), "Success envelope alone is not proof of invoice acceptance");
var one = new Dictionary<Guid, string> { [a] = invoices[a] };
Check(RimaBatchResponseParser.Parse(one, Envelope(Row(true, id: receiptA)), 200).Single().ReferenceNumber == receiptA,
    "A single anonymous receipt can match the sole submitted invoice");
Check(RimaBatchResponseParser.Parse(one, Envelope(Row(true, "different-invoice", receiptA)), 200).All(r => !r.Accepted),
    "Single result fallback cannot override an explicit foreign serial");
Console.WriteLine($"All {checks} Rima response checks passed. No database or API requests.");
