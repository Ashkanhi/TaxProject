using System.Net;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Extensions.Options;
using Newtonsoft.Json.Linq;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI.Omid;
using TaxWebAppCore8.Models.SharedDTO;

var selected = Enumerable.Range(1, 3).Select(_ => new DTOInvoiceLimitParameter
    { InvoiceID = Guid.NewGuid().ToString(), StoreID = 1 }).ToList();
var customer = new DTOServerInfo { MEMORY_ID = "ABC123", TINS = "fixture" };
var config = new OmidConfig
{
    BaseUrl = "https://fake-omid.invalid", UserName = "fixture", Password = "fixture",
    ApiKey = "fixture-key", ApiSecret = "fixture-secret",
    AesKeyBase64 = Convert.ToBase64String(new byte[32]), AesIvBase64 = Convert.ToBase64String(new byte[16])
};
OmidApiClient Client(FakeOmidHandler handler) => new(new HttpClient(handler), Options.Create(config));
FakeOmidHandler Handler() => new(config);
var context = new FakeContext();
var handler = Handler(); handler.TransformReceipts = receipts => receipts.AsEnumerable().Reverse().ToList();
OmidSubmissionStore.Reset();
var result = await new OmidTaxService(context, customer).SubmitBatchInvoicesAsync(selected, Client(handler));
Check(context.Reads.Count == 3 && context.Reads.Values.All(count => count == 1), "Each batch invoice is read exactly once");
Check(handler.LoginCount == 1 && handler.Sends.Count == 1 && handler.Sends[0].SequenceEqual(new long[] { 1, 2, 3 }),
    "One login and ONE real encrypted SendGroupInvoice payload containing all three invoices");
Check(handler.SendPaths.Single() == "/api/Invoice/SendGroupInvoice", "Batch uses the documented group endpoint");
Check(result.Items.All(item => item.State == "Pending" && item.RequestId == $"req-{item.Inno}"), "Out-of-order receipts are matched by inno");
Check(selected.Select((invoice, index) => OmidSubmissionStore.RequestIds[Guid.Parse(invoice.InvoiceID)] == $"req-{index + 1}").All(value => value),
    "Each receipt is persisted against the correct local invoice ID");
await ExpectFailure(() => new OmidTaxService(context, customer).SubmitBatchInvoicesAsync(selected, Client(handler)));
Check(handler.Sends.Count == 1, "A previously accepted batch is never sent again");

OmidSubmissionStore.Reset(); handler = Handler(); handler.FailSend = true;
result = await new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler));
Check(handler.Sends.Count == 1 && result.Items.All(item => item.State == "Unknown"), "Lost batch response marks all invoices Unknown without retry or single-send fallback");

OmidSubmissionStore.Reset(); handler = Handler(); handler.RejectSend = true;
result = await new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler));
Check(handler.Sends.Count == 1 && result.Items.All(item => item.State == "Failed"), "Definitive batch validation rejection is retained for every invoice");

OmidSubmissionStore.Reset(); handler = Handler(); handler.FailLogin = true;
await ExpectFailure(() => new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler)));
Check(handler.Sends.Count == 0 && OmidSubmissionStore.States.Count == 0, "Failed login neither sends nor reserves invoices");

OmidSubmissionStore.Reset(); handler = Handler(); OmidSubmissionStore.FailPrepare = true;
await ExpectFailure(() => new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler)));
Check(handler.Sends.Count == 0 && OmidSubmissionStore.States.Count == 0, "Preparation failure releases reservations without any invoice send");

OmidSubmissionStore.Reset(); handler = Handler(); OmidSubmissionStore.States[Guid.Parse(selected[1].InvoiceID)] = "Pending";
await ExpectFailure(() => new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler)));
Check(handler.Sends.Count == 0 && OmidSubmissionStore.States.Count == 1, "One duplicate blocks the complete batch without partial reservations");

foreach (var mutation in new[] { "missing", "duplicate-inno", "shared-request-id", "foreign", "rejected-row" })
{
    OmidSubmissionStore.Reset(); handler = Handler();
    handler.TransformReceipts = receipts =>
    {
        switch (mutation)
        {
            case "missing": receipts.RemoveAt(1); break;
            case "duplicate-inno": receipts.Add((JObject)receipts[1].DeepClone()); break;
            case "shared-request-id": receipts[1]["requestId"] = receipts[0]["requestId"]; break;
            case "foreign": receipts[1]["inno"] = 9999; break;
            case "rejected-row": receipts[1]["success"] = false; break;
        }
        return receipts;
    };
    result = await new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler));
    Check(result.Items[1].State == "Unknown" && result.Items[2].State == "Pending" && handler.Sends.Count == 1,
        $"{mutation}: ambiguous receipt is not assigned; valid receipts survive; no resend");
}

OmidSubmissionStore.Reset(); handler = Handler();
OmidSubmissionStore.FailSaveId = Guid.Parse(selected[1].InvoiceID);
result = await new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler));
Check(result.Items.Select(item => item.State).SequenceEqual(new[] { "Pending", "Unknown", "Pending" }), "One receipt persistence failure does not discard other accepted receipts");

OmidSubmissionStore.Reset(); handler = Handler(); handler.OverallSuccess = false;
handler.TransformReceipts = receipts => { receipts.RemoveAt(1); return receipts; };
result = await new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler));
Check(!result.ResponseAccepted && result.Items.Select(item => item.State).SequenceEqual(new[] { "Pending", "Unknown", "Pending" }),
    "A negative group flag does not discard valid per-invoice receipts in a partial response");

OmidSubmissionStore.Reset(); handler = Handler(); handler.OverallSuccess = false; handler.ResponseStatus = HttpStatusCode.BadRequest;
result = await new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler));
Check(result.Items.All(item => item.State == "Unknown"), "HTTP error containing receipt evidence never enables blind resending");

OmidSubmissionStore.Reset(); handler = Handler();
using var cancellation = new CancellationTokenSource();
OmidSubmissionStore.OnSave = cancellation.Cancel;
result = await new OmidTaxService(new FakeContext(), customer).SubmitBatchInvoicesAsync(selected, Client(handler), cancellation.Token);
Check(result.Items.All(item => item.State == "Pending"), "Receipt persistence continues when the browser cancels after response");

OmidSubmissionStore.Reset(); handler = Handler();
await ExpectFailure(() => new OmidTaxService(new FakeContext { InvalidAt = 3 }, customer).SubmitBatchInvoicesAsync(selected, Client(handler)));
Check(handler.Sends.Count == 0 && handler.LoginCount == 0, "Invalid later invoice prevents the entire batch before network access");

OmidSubmissionStore.Reset(); handler = Handler();
var single = await new OmidTaxService(new FakeContext(), customer).SubmitSingleInvoiceAsync(selected[0], Client(handler));
Check(handler.Sends.Count == 1 && handler.Sends[0].Length == 1 && single.Receipt.RequestId == "req-1",
    "Selecting one invoice still uses a one-element invoices array and preserves its receipt");
Check(handler.SendPaths.Single() == "/api/Invoice/SendGroupInvoice", "Single selection also uses SendGroupInvoice with one array member");

foreach (bool useExistingToken in new[] { false, true })
{
    OmidSubmissionStore.Reset(); handler = Handler();
    OmidSubmissionStore.States[Guid.Parse(selected[0].InvoiceID)] = "Sending";
    var payload = new OmidTaxService(new FakeContext(), customer).BuildRequest(selected[0]);
    var client = Client(handler);
    if (useExistingToken) await client.SendInvoiceAsync(payload, "fixture-token");
    else await client.SendInvoiceAsync(payload);
    Check(handler.Sends.Count == 1 && handler.Sends[0].Length == 1 &&
        handler.SendPaths.Single() == "/api/Invoice/SendGroupInvoice",
        $"Legacy SendInvoiceAsync alias (existing token: {useExistingToken}) cannot call the old endpoint");
}
Console.WriteLine("All batch send checks passed using the real service, client, encryption and parser. No real API or database accessed.");

static async Task ExpectFailure(Func<Task<OmidBatchSendResult>> action)
{
    var failed = false;
    try { await action(); } catch (InvalidOperationException) { failed = true; }
    Check(failed, "Expected pre-send failure");
}
static void Check(bool success, string message)
{
    if (!success) throw new Exception(message);
    Console.WriteLine("PASS: " + message);
}
sealed class FakeContext : IContext
{
    public Dictionary<string, int> Reads { get; } = new();
    public int InvalidAt { get; set; }
    public Invoice GetLastInvoiceForSend(short invoicetype, DTOInvoiceLimitParameter invoice, int isForTis)
    {
        Reads[invoice.InvoiceID] = Reads.GetValueOrDefault(invoice.InvoiceID) + 1;
        return new Invoice { Number = Reads.Count == InvalidAt ? 0 : Reads.Count };
    }
}
sealed class FakeOmidHandler(OmidConfig config) : HttpMessageHandler
{
    public List<long[]> Sends { get; } = new();
    public List<string> SendPaths { get; } = new();
    public int LoginCount { get; private set; }
    public bool FailLogin { get; set; }
    public bool FailSend { get; set; }
    public bool RejectSend { get; set; }
    public bool OverallSuccess { get; set; } = true;
    public HttpStatusCode ResponseStatus { get; set; } = HttpStatusCode.OK;
    public Func<List<JObject>, List<JObject>>? TransformReceipts { get; set; }
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        if (request.RequestUri!.Host != "fake-omid.invalid") throw new Exception("Unexpected destination");
        var wire = JObject.Parse(await request.Content!.ReadAsStringAsync(ct));
        using var aes = Aes.Create();
        aes.Key = Convert.FromBase64String(config.AesKeyBase64); aes.IV = Convert.FromBase64String(config.AesIvBase64);
        using var decryptor = aes.CreateDecryptor();
        var bytes = Convert.FromBase64String(wire["data"]!.Value<string>()!);
        var payload = JObject.Parse(Encoding.UTF8.GetString(decryptor.TransformFinalBlock(bytes, 0, bytes.Length)));
        if (request.RequestUri.AbsolutePath == "/api/Auth/login")
        {
            LoginCount++;
            if (FailLogin) throw new HttpRequestException("fixture login failure");
            return Json("{\"success\":true,\"data\":{\"token\":\"fixture-token\"}}");
        }
        if (request.RequestUri.AbsolutePath != "/api/Invoice/SendGroupInvoice") throw new Exception("Every send must use SendGroupInvoice");
        var numbers = payload["invoices"]!.Select(invoice => invoice["header"]!["inno"]!.Value<long>()).ToArray();
        SendPaths.Add(request.RequestUri.AbsolutePath);
        Sends.Add(numbers);
        if (OmidSubmissionStore.States.Values.Count(state => state == "Sending") != numbers.Length)
            throw new Exception("Whole batch must be reserved before SendInvoice");
        if (FailSend) throw new HttpRequestException("fixture response lost");
        if (RejectSend) return Json("{\"success\":false,\"errors\":[{\"code\":\"INVALID_VALUE\",\"field\":\"mu\"}]}", HttpStatusCode.BadRequest);
        var receipts = numbers.Select(number => new JObject { ["inno"] = number, ["requestId"] = $"req-{number}", ["trackingId"] = $"track-{number}" }).ToList();
        if (TransformReceipts != null) receipts = TransformReceipts(receipts);
        return Json(new JObject { ["success"] = OverallSuccess, ["data"] = new JObject
        {
            ["success"] = OverallSuccess, ["data"] = new JArray(receipts),
            ["errors"] = OverallSuccess ? null : new JArray(new JObject { ["code"] = "INVALID_VALUE" })
        } }.ToString(), ResponseStatus);
    }
    private static HttpResponseMessage Json(string json, HttpStatusCode status = HttpStatusCode.OK) => new(status) { Content = new StringContent(json) };
}
