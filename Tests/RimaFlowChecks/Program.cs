using System.Collections.Concurrent;
using System.Data.SqlClient;
using System.Reflection;
using System.Text.Json;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.DataProtection;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;
using TaxWebAppCore8.Models.SharedDTO;
using TaxWebAppCore8.Controllers;

if (args is ["--payload-only"])
{
    await RimaPayloadChecks.RunAsync();
    return;
}

if (args is ["--live-inquiry", var configurationXml])
{
    await LiveInquiryCheck.RunAsync(configurationXml);
    return;
}
if (args.Length is not (2 or 3) || args[0] != "--sql-server" || (args.Length == 3 && args[2] != "--errors-only"))
    throw new ArgumentException("Usage: --sql-server LOCAL_SERVER [--errors-only] or --live-inquiry CUSTOMER_XML");
var server = args[1];
var errorsOnly = args.Length == 3;
var database = "Codex_RimaFlow_" + Guid.NewGuid().ToString("N");
var created = false;
var checks = 0;
var mode = "success";
var receipts = new ConcurrentDictionary<string, Guid>();
var requests = new ConcurrentBag<(string Path, JsonElement Body, string Key, string Org)>();
var statuses = new Dictionary<Guid, string>();
var fixtureLogs = FixtureLogging.Install();
ClsTools.Logger.NPSLogger.RegistrationMode = errorsOnly
    ? ClsTools.Logger.LogRegistrationMode.ErrorsOnly : ClsTools.Logger.LogRegistrationMode.All;
var builder = WebApplication.CreateSlimBuilder();
builder.Configuration.Sources.Clear();
builder.Configuration.AddInMemoryCollection();
builder.Logging.ClearProviders();
builder.Services.AddControllersWithViews().AddApplicationPart(typeof(TaxWebAppCore8.Controllers.RimaCancellationController).Assembly);
builder.Services.AddDataProtection().UseEphemeralDataProtectionProvider();
builder.WebHost.UseUrls("http://127.0.0.1:0");
await using var app = builder.Build();
app.MapControllerRoute("cancellation-fixture", "{controller}/{action}");
app.MapPost("/v0/Invoice/{action}", async (string action, HttpContext http) =>
{
    using var body = await JsonDocument.ParseAsync(http.Request.Body);
    requests.Add((action, body.RootElement.Clone(), http.Request.Headers["X-Api-Key"].ToString(), http.Request.Headers["X-OrgId"].ToString()));
    if (mode == "http500") return Results.Text("fake upstream unavailable", statusCode: 500);
    if (mode == "badjson") return Results.Text("<html>fake invalid response</html>");
    if (mode == "nulldata") return Results.Json(new { isSuccess = true, data = (object?)null });
    if (mode == "rejectall") return Results.Json(new { isSuccess = false, messages = new[] { "خطای آزمایشی ریما" }, data = (object?)null }, statusCode: 400);
    if (action == "Send")
    {
        var result = body.RootElement.EnumerateArray().Select(invoice =>
        {
            var number = invoice.GetProperty("header").GetProperty("inno").GetString()!;
            var rejected = mode == "mixed" && long.Parse(number) % 3 == 0;
            return new { isSuccess = !rejected, messages = rejected ? new[] { "رد آزمایشی " + number } : Array.Empty<string>(),
                data = new { inno = number, id = rejected ? (Guid?)null : receipts.GetOrAdd(number, _ => Guid.NewGuid()) } };
        }).Reverse().ToArray();
        return Results.Json(new { isSuccess = true, data = result });
    }
    if (action != "Inquiry") return Results.NotFound();
    return Results.Json(new { isSuccess = true, data = body.RootElement.GetProperty("ids").EnumerateArray()
        .Select(id => Guid.Parse(id.GetString()!)).Where(id => mode != "omitted" || statuses.ContainsKey(id))
        .Select(id => new { id, status = statuses.GetValueOrDefault(id, "SUCCESS"), data = new {
            error = (statuses.GetValueOrDefault(id) ?? "").EndsWith("FAILED", StringComparison.OrdinalIgnoreCase) ? new[] { new { code = "TEST1", message = "خطای اختصاصی ' " + id, detail = Array.Empty<string>() } } : Array.Empty<object>(),
            warning = Array.Empty<object>() } }).Reverse().ToArray() });
});

string Connection(string catalog) => new SqlConnectionStringBuilder { DataSource = server, InitialCatalog = catalog,
    IntegratedSecurity = true, TrustServerCertificate = true, Encrypt = false, Pooling = false, ConnectTimeout = 10 }.ConnectionString;
object? Sql(string text, string? catalog = null)
{
    using var connection = new SqlConnection(Connection(catalog ?? database));
    connection.Open();
    using var command = new SqlCommand(text, connection) { CommandTimeout = 60 };
    return command.ExecuteScalar();
}
void Check(bool valid, string description)
{
    if (!valid) throw new Exception(description);
    checks++;
    Console.WriteLine("PASS: " + description);
}
var context = DispatchProxy.Create<IContext, InvoiceFixture>();
var fixture = (InvoiceFixture)context;
var hub = new CapturedHub();
var sequence = 10000;
List<DTOInvoiceLimitParameter> Invoices(int count) => Enumerable.Range(0, count).Select(_ =>
{
    var id = Guid.NewGuid();
    fixture.Numbers[id] = ++sequence;
    return new DTOInvoiceLimitParameter { InvoiceID = id.ToString(), StoreID = 1, BookerWorkstationID = 1, Status = 1 };
}).ToList();
List<GeneralInvoiceHeaderViewModel> InquiryModels(List<DTOInvoiceLimitParameter> source) => source.Select(invoice =>
    new GeneralInvoiceHeaderViewModel { InvoiceId = invoice.InvoiceID, InvoiceNumber = fixture.Numbers[invoice.InvoiceGuidID], fSendState = 2,
        fTaxHistoryReferenceNumber = receipts[fixture.Numbers[invoice.InvoiceGuidID].ToString().PadLeft(10, '0')].ToString(),
        fListOfErrorCaption = "در حال بررسی" }).ToList();
void FinalProgress(string operation, int total, int succeeded, int failed)
{
    var final = hub.Events.Where(e => e.Group == operation && e.Data.TryGetProperty("completed", out var completed) && completed.GetBoolean()).ToList();
    Check(final.Count > 0 && final.All(e => e.Data.GetProperty("total").GetInt32() == total &&
        e.Data.GetProperty("processed").GetInt32() == total && e.Data.GetProperty("succeeded").GetInt32() == succeeded &&
        e.Data.GetProperty("failed").GetInt32() == failed), "Final progress/counts are correct for " + operation);
}
int State(Guid invoiceId) => Convert.ToInt32(Sql($"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoiceId:D}'"));

try
{
    Sql($"IF DB_ID(N'{database}') IS NOT NULL THROW 51000,'Test database already exists.',1; CREATE DATABASE [{database}];", "master");
    created = true;
    DirectoryInfo? root = new(AppContext.BaseDirectory);
    while (root != null && !File.Exists(Path.Combine(root.FullName, "Deployment", "sql", "10-Install-Database.sql"))) root = root.Parent;
    var installer = File.ReadAllText(Path.Combine(root!.FullName, "Deployment", "sql", "10-Install-Database.sql"));
    foreach (var table in new[] { "tTaxHistoryStateParallel", "tSendInvoiceTaxTissLog", "tTisTaxErrorType", "tErrorsOfLog", "TaxGovermentInvoiceInfo", "TaxGovermentSendLog", "TaxGovermentInvoiceFinal" })
    {
        var start = installer.IndexOf($"CREATE TABLE [dbo].[{table}] (", StringComparison.Ordinal);
        var end = installer.IndexOf(");')", start, StringComparison.Ordinal);
        Sql(installer[start..(end + 2)].Replace("''", "'"));
    }
    foreach (var procedure in new[] { "TaxGovermentSaveInvoiceInsert", "TaxGovermentInvoiceFinalInsertUpdate", "TaxGovermentSaveInvoiceLogInsert" })
    {
        var procedureStart = installer.IndexOf($"CREATE PROCEDURE [dbo].[{procedure}]", StringComparison.Ordinal);
        var procedureEnd = installer.IndexOf("',N'GenerateModel.sql')", procedureStart, StringComparison.Ordinal);
        Sql(installer[procedureStart..procedureEnd].Replace("''", "'"));
    }
    await app.StartAsync();
    var address = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
    BMain.SrvInfo = new DTOServerInfo { ServiceType = "RimaCalculate", MEMORY_ID = "A1119R", TINS = "12345678901", SBC = "0042",
        RIMA_V0_API_KEY = "fake-local-api-key", API_URL = address + "/v0/",
        // The production DTO builds SQL-auth connection strings; integrated auth is injected only in this isolated test value.
        DataBaseServer = server + ";Integrated Security=True", DbName = database, UserId = "", UserPass = "", ConnectionTimeOut = 10 };
    BMain._hubContext = hub;
    BMain._Context = context;
    var bridge = DBBridge.getInstance(database);
    // In ErrorsOnly mode verify the real SQL procedures too, instead of only capturing these calls.
    if (errorsOnly) fixture.OperationalStore = bridge;
    fixture.SaveInquiryLog = arguments => bridge.SaveInvoiceInquiryLog((string)arguments[0]!, (string)arguments[1]!,
        (string)arguments[2]!, (string)arguments[3]!, (string)arguments[4]!);
    var service = new RimaServiceCalculateMethod(context);
    BMain._rimaCalcService = service;

    TaxWebAppCore8.Models.DBContextMedels.DatabaseStartupInitializer
        .EnsureRequiredObjects(BMain.SrvInfo.DBConn, BMain.SrvInfo.ServiceType);
    Check(Convert.ToInt32(Sql("SELECT COUNT(*) FROM sys.tables WHERE name LIKE N'Omid%';")) == 0,
        "Rima startup does not create any Omid table");

    var sent = new List<DTOInvoiceLimitParameter>();
    foreach (var count in new[] { 1, 101, 250 })
    {
        var invoices = Invoices(count);
        var before = requests.Count;
        var operation = "send-" + count;
        var result = await service.SendGroupInvoicesForGroupingAsync(invoices, operation);
        Check(result.Success && result.Count == count, $"Grouped send of {count} invoices completes successfully: {result.Message}");
        var calls = requests.Where(r => r.Path == "Send").ToList();
        Check(requests.Count - before == (count + 9) / 10 && calls.All(r => r.Body.GetArrayLength() <= 10),
            $"Grouped send of {count} uses batches of at most 10");
        Check(invoices.All(invoice => State(invoice.InvoiceGuidID) == 2 &&
            (string?)Sql($"SELECT ReferenceNumber FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoice.InvoiceID}'") ==
            receipts[fixture.Numbers[invoice.InvoiceGuidID].ToString().PadLeft(10, '0')].ToString()),
            "Out-of-order receipts are persisted against the correct invoice IDs");
        FinalProgress(operation, count, count, 0);
        if (errorsOnly)
        {
            var ids = string.Join(",", invoices.Select(invoice => $"'{invoice.InvoiceGuidID:D}'"));
            Check(Convert.ToInt32(Sql($"SELECT COUNT(*) FROM dbo.TaxGovermentInvoiceInfo WHERE InvoiceId IN ({ids}) AND Status=N'Sent' AND ReferenceNumber IS NOT NULL")) == count &&
                  Convert.ToInt32(Sql($"SELECT COUNT(*) FROM dbo.TaxGovermentInvoiceFinal WHERE InvoiceId IN ({ids}) AND LastStatus=N'Sent' AND LastRefrenceId IS NOT NULL")) == count &&
                  Convert.ToInt32(Sql($"SELECT COUNT(*) FROM dbo.tSendInvoiceTaxTissLog WHERE fInvoiceID IN ({ids}) AND fStatus=2 AND fReferencedID IS NOT NULL")) == count,
                $"ErrorsOnly preserves successful send records in InvoiceInfo, InvoiceFinal and send history for all {count} invoices");
        }
        sent = invoices;
    }
    Check(requests.All(r => r.Key == "fake-local-api-key" && r.Org == "A1119R"), "Send requests include the configured API key and organization");
    Check(requests.Where(r => r.Path == "Send").SelectMany(r => r.Body.EnumerateArray()).All(invoice =>
        invoice.GetProperty("header").GetProperty("sbc").GetString() == "0042"), "Every generated invoice preserves its branch leading zeros");
    var beforeResend = requests.Count;
    var resend = await service.SendGroupInvoicesForGroupingAsync(sent.Take(3).ToList(), "resend");
    Check(!resend.Success && requests.Count == beforeResend, "Pending invoices are blocked from being sent again");

    mode = "mixed";
    var mixed = Invoices(3);
    var mixedResult = await service.SendGroupInvoicesForGroupingAsync(mixed, "mixed-send");
    Check(!mixedResult.Success && mixedResult.Count == 2 && mixed.All(invoice => State(invoice.InvoiceGuidID) ==
        (fixture.Numbers[invoice.InvoiceGuidID] % 3 == 0 ? 3 : 2)), "Mixed success/rejection updates only the matching invoices");
    FinalProgress("mixed-send", 3, 2, 1);

    foreach (var failure in new[] { "http500", "badjson", "nulldata", "rejectall" })
    {
        mode = failure;
        var result = await service.SendGroupInvoicesForGroupingAsync(Invoices(3), failure);
        Check(!result.Success && result.Count == 0, "Send does not report success for " + failure);
        FinalProgress(failure, 3, 0, 3);
    }
    mode = "success";
    var invalid = Invoices(3);
    fixture.InvalidItems.Add(invalid[1].InvoiceGuidID);
    var invalidResult = await service.SendGroupInvoicesForGroupingAsync(invalid, "invalid-item");
    Check(!invalidResult.Success && invalidResult.Count == 2 && State(invalid[1].InvoiceGuidID) == 3,
        "An invoice with a missing item ID fails without stopping valid invoices");
    FinalProgress("invalid-item", 3, 2, 1);

    var firstUser = Invoices(11);
    var secondUser = Invoices(11);
    var parallel = await Task.WhenAll(service.SendGroupInvoicesForGroupingAsync(firstUser, "user-one"),
        service.SendGroupInvoicesForGroupingAsync(secondUser, "user-two"));
    Check(parallel.All(r => r.Success && r.Count == 11), "Two concurrent grouped sends complete independently");
    FinalProgress("user-one", 11, 11, 0);
    FinalProgress("user-two", 11, 11, 0);

    // Interleaved 100+1-row requests from two tabs share one browser session and IP.
    var session = new FixtureSession();
    var controller = new SendInvoiceController(app.Environment)
        { ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext { Session = session } } };
    var tabOne = Invoices(101);
    var tabTwo = Invoices(101);
    var beforeTabs = requests.Count;
    JsonElement Json(ActionResult result) => JsonSerializer.SerializeToElement(((JsonResult)result).Value);
    Check(Json(await controller.SendGroupingInvoice(tabOne.Take(100).ToList(), 101, 100, "tab-one")).GetProperty("Partial").GetBoolean() &&
          Json(await controller.SendGroupingInvoice(tabTwo.Take(100).ToList(), 101, 100, "tab-two")).GetProperty("Partial").GetBoolean() &&
          requests.Count == beforeTabs, "Controller collects separate tabs without sending incomplete groups");
    Check(Json(await controller.SendGroupingInvoice(tabOne.Skip(100).ToList(), 101, 100, "tab-one")).GetProperty("success").GetBoolean() &&
          Json(await controller.SendGroupingInvoice(tabTwo.Skip(100).ToList(), 101, 100, "tab-two")).GetProperty("success").GetBoolean(),
          "Each tab's final chunk sends its own 101 invoices through the real controller");
    FinalProgress("tab-one", 101, 101, 0);
    FinalProgress("tab-two", 101, 101, 0);
    Check(!session.Keys.Any(), "Completed controller batches are removed from session storage");

    var inquiry = InquiryModels(sent.Take(3).ToList());
    statuses[Guid.Parse(inquiry[0].fTaxHistoryReferenceNumber)] = "SUCCESS";
    statuses[Guid.Parse(inquiry[1].fTaxHistoryReferenceNumber)] = "FAILED";
    statuses[Guid.Parse(inquiry[2].fTaxHistoryReferenceNumber)] = "PENDING";
    var inquired = await service.GetInvoiceStatusByReferenceListEnhanced(inquiry, "mixed-inquiry");
    Check(inquired.Select(i => i.fSendState).SequenceEqual(new int?[] { 4, 3, 2 }) && inquired.All(i => i.WasQueriedFromTaxService),
        "Out-of-order grouped inquiry maps accepted/rejected/pending results to the right invoices");
    Check(inquired.All(i => State(Guid.Parse(i.InvoiceId)) == i.fSendState) &&
        inquired[1].InqMessage.Contains(inquiry[1].fTaxHistoryReferenceNumber), "Inquiry states and per-invoice errors are persisted and matched");
    FinalProgress("mixed-inquiry", 3, 1, 1);
    Check(fixtureLogs.GetEvents().Any(entry => entry.Level == log4net.Core.Level.Error && entry.RenderedMessage.Contains("RimaInquiryResponse::") &&
        entry.RenderedMessage.Contains("FAILED")), "Real-service uppercase FAILED is classified and logged as Error");
    Check(Convert.ToInt32(Sql("SELECT COUNT(*) FROM dbo.tErrorsOfLog WHERE fErrorCode=N'TEST1'")) == 1,
        "A newly encountered rejection is saved in SQL without a datetime overflow");
    Check(Convert.ToInt32(Sql("SELECT COUNT(*) FROM dbo.TaxGovermentSendLog")) == 3 &&
        fixture.Writes.Where(write => write.Method == "SaveInvoiceInquiryLog").All(write =>
            JsonDocument.Parse((string)write.Arguments[3]!).RootElement.TryGetProperty("error", out _)),
        "Each inquiry response is stored as actual JSON through the production SQL bridge");
    var quotedJson = "{\"message\":\"خطای فروشنده O'Reilly\"}";
    bridge.SaveInvoiceInquiryLog("fixture-quoted-response", "FAILED", "fixture-uid", quotedJson, "a");
    Check((string?)Sql("SELECT Json FROM dbo.TaxGovermentSendLog WHERE RefrenceId=N'fixture-quoted-response'") == quotedJson,
        "Persian response JSON containing quotes is persisted unchanged");
    if (errorsOnly)
    {
        var expectedStatuses = new[] { "SUCCESS", "FAILED", "PENDING" };
        Check(inquired.Select((invoice, index) =>
            (string?)Sql($"SELECT LastStatus FROM dbo.TaxGovermentInvoiceFinal WHERE InvoiceId=N'{Guid.Parse(invoice.InvoiceId):D}'") == expectedStatuses[index] &&
            Convert.ToInt32(Sql($"SELECT TOP(1) fStatus FROM dbo.tSendInvoiceTaxTissLog WHERE fInvoiceID='{Guid.Parse(invoice.InvoiceId):D}' ORDER BY fID DESC")) == invoice.fSendState &&
            Convert.ToInt32(Sql($"SELECT COUNT(*) FROM dbo.TaxGovermentSendLog WHERE RefrenceId=N'{Guid.Parse(invoice.fTaxHistoryReferenceNumber):D}' AND Status=N'{expectedStatuses[index]}' AND Json IS NOT NULL AND Date IS NOT NULL")) == 1).All(result => result),
            "ErrorsOnly preserves SUCCESS, FAILED and PENDING inquiry states and JSON history in all main SQL tables");
        Check(ClsTools.Logger.NPSLogger.RegistrationMode == ClsTools.Logger.LogRegistrationMode.ErrorsOnly &&
            fixtureLogs.GetEvents().All(entry => entry.Level == log4net.Core.Level.Error) &&
            fixtureLogs.GetEvents().Any(entry => entry.RenderedMessage.Contains("RimaInquiryResponse::")),
            "ErrorsOnly actually suppresses information/warnings while keeping error messages and SQL records");
    }

    foreach (var failure in new[] { "http500", "badjson", "nulldata", "omitted" })
    {
        mode = failure;
        statuses.Clear();
        var models = InquiryModels(firstUser.Take(3).ToList());
        var result = await service.GetInvoiceStatusByReferenceListEnhanced(models, "inquiry-" + failure);
        Check(result.All(i => i.fSendState == 2 && i.InquiryFailed && !i.WasQueriedFromTaxService),
            "Failed/incomplete inquiry preserves pending states: " + failure);
    }
    mode = "success";
    var mixedReferences = InquiryModels(secondUser.Take(1).ToList());
    mixedReferences.Add(new GeneralInvoiceHeaderViewModel { InvoiceId = Guid.NewGuid().ToString(), fSendState = 2,
        InvoiceNumber = 99998, fTaxHistoryReferenceNumber = "invalid-reference" });
    var mixedReferenceResult = await service.GetInvoiceStatusByReferenceListEnhanced(mixedReferences, "mixed-references");
    Check(mixedReferenceResult[0].fSendState == 4 && mixedReferenceResult[1].InquiryFailed && !mixedReferenceResult[1].WasQueriedFromTaxService,
        "An invalid reference is flagged even when other invoices in the group have valid references");
    FinalProgress("mixed-references", 2, 1, 1);
    var noReference = new List<GeneralInvoiceHeaderViewModel> { new() { InvoiceId = Guid.NewGuid().ToString(), fSendState = 2,
        InvoiceNumber = 99999, fTaxHistoryReferenceNumber = "invalid-reference" } };
    var beforeNoRef = requests.Count;
    await service.GetInvoiceStatusByReferenceListEnhanced(noReference, "no-reference");
    Check(requests.Count == beforeNoRef && noReference[0].InquiryFailed, "Invalid inquiry references fail locally without an API request");
    FinalProgress("no-reference", 1, 0, 1);
    Check(hub.Events.All(e => !e.Data.TryGetProperty("operationId", out var id) || id.GetString() == e.Group),
        "Progress events are confined to their own operation group");
    await RimaIsolationChecks.RunAsync(BMain.SrvInfo.DBConn, bridge, fixture, app.Environment, Check);
    await RimaCancellationChecks.RunAsync(BMain.SrvInfo.DBConn, fixture, service, value => mode = value,
        statuses, () => requests.Count,
        serial => requests.Where(request => request.Path == "Send").SelectMany(request => request.Body.EnumerateArray())
            .Single(invoice => invoice.GetProperty("header").GetProperty("inno").GetString() == serial.ToString()),
        address, Check);
    Check(Convert.ToInt32(Sql("SELECT COUNT(*) FROM sys.tables WHERE name LIKE N'Omid%';")) == 0,
        "Startup, send, inquiry, portal and reports all complete without Omid tables");
    Console.WriteLine($"All {checks} Rima flow checks passed. Only loopback fake API and disposable SQL database were used.");
}
catch
{
    foreach (var error in fixtureLogs.GetEvents().Where(e => e.ExceptionObject != null).TakeLast(3))
        Console.WriteLine("Fixture diagnostic: " + error.ExceptionObject.GetBaseException().Message);
    throw;
}
finally
{
    await app.StopAsync();
    if (created)
    {
        if (!System.Text.RegularExpressions.Regex.IsMatch(database, "^Codex_RimaFlow_[a-f0-9]{32}$")) throw new InvalidOperationException("Unexpected cleanup target");
        Sql($"ALTER DATABASE [{database}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [{database}];", "master");
        Console.WriteLine("Disposable Rima test database removed.");
    }
}
