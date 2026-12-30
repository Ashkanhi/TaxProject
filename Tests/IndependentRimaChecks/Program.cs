using System.Data.SqlClient;
using System.Reflection;
using System.Text.Json;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Controllers;
using TaxWebAppCore8.Models.SharedDTO;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.Extensions.FileProviders;
using Microsoft.Extensions.Options;
using TaxWebAppCore8.BI.Omid;
using System.Net;
using System.Text.RegularExpressions;

if (args is not ["--configuration", var configurationPath])
    throw new ArgumentException("Usage: --configuration APPSETTINGS_PATH (credentials are read locally; only disposable databases and a loopback fake API are used)");
using var configurationJson = JsonDocument.Parse(File.ReadAllText(configurationPath));
var connectionTemplate = new SqlConnectionStringBuilder(configurationJson.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
var suffix = Guid.NewGuid().ToString("N");
var salesDatabase = "Codex_IndependentSales_" + suffix;
var taxDatabase = "Codex_IndependentTax_" + suffix;
var created = new List<string>();
var invoiceId = Guid.NewGuid();
var reference = Guid.NewGuid();
var checks = 0;
var apiCalls = 0;
var inquiryMode = "SUCCESS";
var logs = FixtureLogging.Install();
string Connection(string database)
{
    var value = new SqlConnectionStringBuilder(connectionTemplate.ConnectionString)
        { InitialCatalog = database, Pooling = false, ConnectTimeout = 10 };
    return value.ConnectionString;
}
object? Sql(string database, string sql)
{
    using var connection = new SqlConnection(Connection(database));
    connection.Open();
    using var command = new SqlCommand(sql, connection) { CommandTimeout = 30 };
    return command.ExecuteScalar();
}
void Check(bool valid, string message)
{
    if (!valid) throw new InvalidOperationException(message);
    checks++;
    Console.WriteLine("PASS: " + message);
}
bool Rejected(Action action)
{
    try { action(); return false; }
    catch (InvalidOperationException) { return true; }
}
DTOServerInfo Settings(string service, string database, string api)
{
    var values = new Dictionary<string, string> { ["ServiceType"] = service, ["DataBaseType"] = "baran",
        ["CustomerName"] = "Independent fixture", ["MEMORY_ID"] = "A1119R", ["TINS"] = "12345678901",
        ["SBC"] = "0042", ["RIMA_V0_API_KEY"] = "fake-local-api-key", ["API_URL"] = api, ["StoreId"] = "-1" };
    return new CustomerSettingsStore(() => values, (_, _) => false, () => values, Connection(database)).LoadServerInfo();
}
JsonElement Json(IActionResult action) => action is JsonResult json
    ? JsonSerializer.SerializeToElement(json.Value) : throw new InvalidOperationException("Unexpected controller result: " + action.GetType().Name);

var web = WebApplication.CreateSlimBuilder();
web.Configuration.Sources.Clear();
web.Configuration.AddInMemoryCollection();
web.Logging.ClearProviders();
web.WebHost.UseUrls("http://127.0.0.1:0");
await using var app = web.Build();
app.MapPost("/v0/Invoice/{action}", async (string action, HttpContext http) =>
{
    apiCalls++;
    using var body = await JsonDocument.ParseAsync(http.Request.Body);
    Check(http.Request.Headers["X-Api-Key"] == "fake-local-api-key", "Independent service preserves Rima V0 authentication");
    if (action == "Send")
        return Results.Json(new { isSuccess = true, data = body.RootElement.EnumerateArray().Select(invoice => new {
            isSuccess = true, messages = Array.Empty<string>(),
            data = new { inno = invoice.GetProperty("header").GetProperty("inno").GetString(), id = reference } }).ToArray() });
    if (action == "Inquiry")
    {
        if (inquiryMode == "HTTP500") return Results.StatusCode(500);
        return Results.Json(new { isSuccess = true, data = body.RootElement.GetProperty("ids").EnumerateArray().Select(id => new {
            id = Guid.Parse(id.GetString()!), status = inquiryMode, data = new { error = inquiryMode == "FAILED" ? new object[] {new {code="fixture-error",message="Rejected fixture",detail=new[]{"Fix and retry"}}} : Array.Empty<object>(), warning = Array.Empty<object>() } }).ToArray() });
    }
    return Results.NotFound();
});

try
{
    foreach (var database in new[] { salesDatabase, taxDatabase })
    {
        Sql("master", $"IF DB_ID(N'{database}') IS NOT NULL THROW 51000,'Fixture name already exists.',1;CREATE DATABASE [{database}];");
        created.Add(database);
    }
    DirectoryInfo? root = new(AppContext.BaseDirectory);
    while (root != null && !File.Exists(Path.Combine(root.FullName, "Deployment", "sql", "10-Install-Database.sql"))) root = root.Parent;
    var installer = File.ReadAllText(Path.Combine(root!.FullName, "Deployment", "sql", "10-Install-Database.sql"));
    var tables = new[] { "TaxConfiguration", "TaxHistory", "tTaxHistoryStateParallel", "tSendInvoiceTaxTissLog", "tTisTaxErrorType", "tErrorsOfLog", "TaxGovermentInvoiceInfo", "TaxGovermentSendLog", "TaxGovermentInvoiceFinal" };
    foreach (var database in created)
    {
        foreach (var table in tables)
        {
            var start = installer.IndexOf($"CREATE TABLE [dbo].[{table}] (", StringComparison.Ordinal);
            var end = installer.IndexOf(");')", start, StringComparison.Ordinal);
            Sql(database, installer[start..(end + 2)].Replace("''", "'"));
        }
        foreach (var procedure in new[] { "TaxGovermentSaveInvoiceInsert", "TaxGovermentInvoiceFinalInsertUpdate", "TaxGovermentSaveInvoiceLogInsert" })
        {
            var start = installer.IndexOf($"CREATE PROCEDURE [dbo].[{procedure}]", StringComparison.Ordinal);
            var end = installer.IndexOf("',N'GenerateModel.sql')", start, StringComparison.Ordinal);
            Sql(database, installer[start..end].Replace("''", "'"));
        }
    }
    Sql(salesDatabase, $"""
        CREATE TABLE dbo.Store(StoreID int NOT NULL,Name nvarchar(50) NULL,StatusID int NOT NULL);
        INSERT dbo.Store VALUES(1,N'Sales-only store',243);
        CREATE TABLE dbo.SaleInvoice(InvoiceID uniqueidentifier NOT NULL PRIMARY KEY,InvoiceDate datetime NOT NULL,BookerStoreID int NOT NULL,BookerWorkstationID int NOT NULL);
        INSERT dbo.SaleInvoice VALUES('{invoiceId}',GETDATE(),1,1);
        INSERT dbo.TaxHistory(InvoiceId,StoreName,CustomerName,InvoiceNumberSt,BusinessDate,StoreID)
        VALUES('{invoiceId}',N'Original store',N'Original tax data',N'1-1-12345',GETDATE(),1);
        INSERT dbo.tTaxHistoryStateParallel(fInvoiceID,fSendState,fListOfErrorCode,fListOfErrorCaption) VALUES('{invoiceId}',3,N'original',N'original');
        """);
    Sql(taxDatabase, $"""
        INSERT dbo.TaxHistory(InvoiceId,StoreName,CustomerName,InvoiceNumberSt,TotalPrice,TotalDiscount,TotalTax,NetPrice,BusinessDate,StoreID)
        VALUES('{invoiceId}',N'Sales-only store',N'Independent fixture',N'1-1-12345',1000,0,100,1100,GETDATE(),1);
        """);
    Sql(taxDatabase, $"SELECT * INTO dbo.PreparedInvoiceFixture FROM [{salesDatabase}].dbo.SaleInvoice;");
    Sql(taxDatabase, File.ReadAllText(Path.Combine(root!.FullName,"TaxWebAppCore8","Models","DBScript","IndependentPreparedCartable.Schema.sql")));
    Sql(taxDatabase, $"INSERT dbo.TaxpayerInvoiceHeader(InvoiceId,PreparedAt,PreparationVersion,PreparationStatus) VALUES('{invoiceId}',SYSUTCDATETIME(),1,N'Ready'); CREATE TABLE dbo.OmidInvoiceSubmission(InvoiceId uniqueidentifier NOT NULL PRIMARY KEY,State nvarchar(32) NOT NULL);");
    foreach (var database in created)
    {
        var source = database == taxDatabase ? "dbo.PreparedInvoiceFixture" : "dbo.SaleInvoice";
        Sql(database, $"""
            CREATE VIEW dbo.vw_TaxGovermentInvoiceHeaderForShow AS
            SELECT H.StoreName,H.CustomerName,H.InvoiceNumberSt,H.TotalPrice,H.TotalDiscount,H.TotalTax,H.NetPrice,
              H.BusinessDate AS CreateDate,CAST(N'Fixture invoice' AS nvarchar(100)) AS InvoiceDescription,
              H.StoreID,S.fSendState,S.fListOfErrorCode,S.fListOfErrorCaption,
              S.ReferenceNumber AS fTaxHistoryReferenceNumber,S.fLastSendDate,H.fID,
              I.BookerWorkstationID,S.fTaxID,I.InvoiceDate,H.InvoiceId
            FROM dbo.TaxHistory H JOIN {source} I ON I.InvoiceID=H.InvoiceId
            LEFT JOIN dbo.tTaxHistoryStateParallel S ON S.fInvoiceID=H.InvoiceId;
            """);
        Sql(database, """
            CREATE VIEW dbo.vwTaxHistory AS
            SELECT H.InvoiceId,H.StoreName,H.CustomerName,H.InvoiceNumberSt,H.TotalPrice,H.TotalDiscount,H.TotalTax,H.NetPrice,H.BusinessDate,H.StoreID,
              S.fSendState,S.fListOfErrorCode,S.fListOfErrorCaption,S.ReferenceNumber,S.fLastSendDate,CONVERT(nvarchar(36),S.fInvoiceID) AS fInvoiceID,H.fID,S.fTaxID
            FROM dbo.TaxHistory H LEFT JOIN dbo.tTaxHistoryStateParallel S ON S.fInvoiceID=H.InvoiceId;
            """);
        var detailProcedure = database == taxDatabase ? "Usp_IndependentRima_ReadPreparedInvoice" : "Usp_TaxCartable_DetailInfo";
        var sendParameter = database == taxDatabase ? ",@ForSend bit=0" : "";
        Sql(database, $"""
            CREATE PROCEDURE dbo.{detailProcedure} @InvoiceID uniqueidentifier,@BookerStoreID int,@BookerWorkstationID int{sendParameter} AS
            SELECT I.InvoiceID,CONVERT(nvarchar(50),N'12345') AS inno,I.InvoiceDate,
             2 AS inty,1 AS inp,1 AS ins,1 AS setm,1000 AS tprdis,0 AS tdis,1000 AS tadis,100 AS tvam,1100 AS tbill,1100 AS cap,
             CAST(N'1234567890123' AS nvarchar(50)) AS sstid,CAST(N'Fixture item' AS nvarchar(100)) AS sstt,1627 AS mu,
             CONVERT(decimal(19,3),1) AS am,CONVERT(decimal(18,0),1000) AS fee,
             CONVERT(decimal(18,0),1000) AS prdis,CONVERT(decimal(18,0),0) AS dis,CONVERT(decimal(18,0),1000) AS adis,
             CONVERT(decimal(5,2),10) AS vra,CONVERT(decimal(18,0),100) AS vam,CONVERT(decimal(18,0),1100) AS tsstam
            FROM {source} I WHERE I.InvoiceID=@InvoiceID AND I.BookerStoreID=@BookerStoreID AND I.BookerWorkstationID=@BookerWorkstationID;
            """);
    }
    await app.StartAsync();
    var api = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single() + "/v0/";
    var original = Settings("RimaCalculate", salesDatabase, api);
    _ = new BMain(original);
    var originalBridge = BMain._Context;
    var originalService = BMain._rimaCalcService;
    Check(original.SalesDBConn == original.DBConn, "Classic RimaCalculate keeps its original shared connection without Sales configuration");
    IndependentRimaDatabase.Configure(original, new ConfigurationBuilder().Build());
    Check(originalBridge.GetStore().Single().Name == "Sales-only store", "Classic store routing remains unchanged");
    var sourceFingerprint = Convert.ToInt32(Sql(salesDatabase, "SELECT CHECKSUM_AGG(BINARY_CHECKSUM(name,type,modify_date)) FROM sys.objects WHERE is_ms_shipped=0;"));

    await VerifySettingsSwitchAsync(root.FullName);
    _ = new BMain(original);

    var independent = Settings("  IndependentRimaCalculate  ", taxDatabase, api);
    Check(Rejected(() => _ = independent.SalesDBConn), "Independent mode cannot silently fall back to the primary database for sales");
    Check(Rejected(() => IndependentRimaDatabase.Configure(independent, new ConfigurationBuilder().Build())), "Missing Sales connection is rejected");
    Check(Rejected(() => IndependentRimaDatabase.ValidateConnections(Connection(taxDatabase), Connection(taxDatabase))), "The same database cannot be used for both roles");
    var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> { ["ConnectionStrings:Sales"] = Connection(salesDatabase) }).Build();
    IndependentRimaDatabase.Configure(independent, configuration);
    IndependentRimaDatabase.ValidateLayout(independent);
    _ = new BMain(independent);
    var bridge = BMain._Context;
    Check(BMain._rimaCalcService is IndependentRimaCalculateService && !ReferenceEquals(BMain._rimaCalcService, originalService), "The new service is a separate instance from classic RimaCalculate");
    Check(!ReferenceEquals(bridge, originalBridge), "Independent mode never reuses the classic SQL bridge singleton");
    Check(new SqlConnectionStringBuilder(independent.DBConn).InitialCatalog == taxDatabase &&
          new SqlConnectionStringBuilder(independent.DBConnForModel).InitialCatalog == taxDatabase &&
          new SqlConnectionStringBuilder(independent.SalesDBConn).InitialCatalog == salesDatabase,
        "ADO, EF and sales reads resolve to their intended databases");
    Check(bridge.GetStore().Single().Name == "Sales-only store" && Convert.ToInt32(Sql(taxDatabase, "SELECT COUNT(*) FROM sys.tables WHERE name=N'Store'")) == 0,
        "Store reads use the sales connection without copying the Store table");
    var invoice = new DTOInvoiceLimitParameter { InvoiceID = invoiceId.ToString(), StoreID = 1, BookerWorkstationID = 1, Status = 1 };
    var independentRead = bridge.GetLastInvoiceForSend(1, invoice, 2);
    Check(independentRead.Rows.Count == 1, "Independent invoice details read the prepared taxpayers procedure without reading sales again");
    Check(independentRead.Rows.Single().mu == "1627", "Independent mapping preserves numeric SQL unit codes in the string API DTO");
    using (var lease = await IndependentRimaSendPolicy.TryAcquireAsync(independent, invoiceId))
    {
        Check(lease != null && await IndependentRimaSendPolicy.TryAcquireAsync(independent, invoiceId) == null, "SQL session reservation blocks concurrent independent sends of the same invoice");
    }
    using (var released = await IndependentRimaSendPolicy.TryAcquireAsync(independent, invoiceId)) Check(released != null, "Send reservation is released after completion");
    Check(originalBridge.GetLastInvoiceForSend(1, invoice, 2).Rows.Single().mu == null, "Classic Rima numeric-to-string mapping remains unchanged");
    Check(RimaCalculateController.IsActive && ServiceTypes.IsRimaCalculate(independent.ServiceType), "Dashboard and inquiry routes recognize the independent type with whitespace/case normalization");
    Check(CustomerSettingsStore.GetSettingTypeForService(independent.ServiceType) == "RimaCalculate" &&
          CustomerSettingsStore.Fields.Single(f => f.Key == "SBC").AppliesTo(ServiceTypes.IndependentRimaCalculate) &&
          CustomerSettingsStore.Fields.Single(f => f.Key == "RIMA_V0_API_KEY").AppliesTo(ServiceTypes.IndependentRimaCalculate),
        "Independent mode uses the existing Rima settings and authentication family");

    var proxy = DispatchProxy.Create<IContext, InvoiceFixture>();
    var fixture = (InvoiceFixture)proxy;
    fixture.Numbers[invoiceId] = 12345;
    fixture.ReadStore = bridge;
    fixture.OperationalStore = bridge;
    fixture.SaveInquiryLog = arguments => bridge.SaveInvoiceInquiryLog((string)arguments[0]!, (string)arguments[1]!, (string)arguments[2]!, (string)arguments[3]!, (string)arguments[4]!);
    BMain._Context = proxy;
    BMain._hubContext = new CapturedHub();
    BMain._rimaCalcService = new IndependentRimaCalculateService(proxy, independent);
    var sent = await BMain.SendGroupInvoicesAsync([invoice], "independent-send");
    Check(sent.Success && sent.Count == 1 && apiCalls == 1, "BMain routes independent grouped sends through the unchanged Rima calculation/API logic");
    Check(Convert.ToInt32(Sql(taxDatabase, $"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoiceId}'")) == 2,
        "Send state is persisted in the taxpayers database through EF");
    Check(Convert.ToInt32(Sql(taxDatabase, "SELECT COUNT(*) FROM dbo.TaxGovermentInvoiceInfo")) == 1 &&
          Convert.ToInt32(Sql(taxDatabase, "SELECT COUNT(*) FROM dbo.tSendInvoiceTaxTissLog")) == 1,
        "Send receipts and logs are persisted only in the taxpayers database");
    var controller = new RimaCalculateController(NullLogger<RimaCalculateController>.Instance);
    var panel = new SendInvoiceController(app.Environment) {ControllerContext = new ControllerContext {HttpContext = new DefaultHttpContext()}};
    Check(Json(await panel.GetAllInvoice(new SearchParameters {StorID=-1})).GetProperty("Data").GetArrayLength()==0, "Pending invoice is hidden from the send panel even with the all-status filter");
    var beforeBlocked = apiCalls;
    Check(!(await BMain.SendGroupInvoicesAsync([invoice], "blocked-pending")).Success && apiCalls==beforeBlocked, "Persisted pending state blocks a stale or forged resend request before HTTP");
    Check(Json(await controller.Summary(default)).GetProperty("Pending").GetInt32() == 1, "Independent dashboard reads the new status table");
    var date = new MD.PersianDateTime.PersianDateTime(DateTime.Today).ToShortDateString();
    Check(Json(await controller.GetTrackable(date, date, default)).GetProperty("data").GetArrayLength() == 1,
        "Independent portal inquiry list uses the taxpayers EF connection and sales invoice date");
    var pendingPanel=Json(await controller.GetTrackable(date,date,default)).GetProperty("data")[0];
    Check(pendingPanel.GetProperty("State").GetString()=="Pending" && pendingPanel.GetProperty("CanInquire").GetBoolean(), "Pending receipt is visible and selectable in the inquiry panel");
    var inquiry = Json(await controller.InquirySelected([invoiceId], default));
    Check(inquiry.GetProperty("success").GetBoolean() && inquiry.GetProperty("data")[0].GetProperty("State").GetString() == "Accepted",
        "Independent inquiry saves the accepted result through its own SQL and EF paths");
    Check(Convert.ToInt32(Sql(taxDatabase, $"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoiceId}'")) == 4 &&
          Convert.ToInt32(Sql(taxDatabase, "SELECT COUNT(*) FROM dbo.TaxGovermentSendLog WHERE PacketType=N'a'")) == 1 &&
          Convert.ToInt32(Sql(taxDatabase, "SELECT COUNT(*) FROM dbo.TaxGovermentSendLog WHERE PacketType=N'IndependentInquiry'")) == 1,
        "Inquiry states and raw responses remain in the taxpayers database");
    var acceptedReload=Json(await controller.GetTrackable(date,date,default)).GetProperty("data")[0];
    Check(acceptedReload.GetProperty("State").GetString()=="Accepted" && !acceptedReload.GetProperty("CanInquire").GetBoolean() &&
        acceptedReload.GetProperty("LastInquiryResponseJson").GetString()!.Contains("SUCCESS") && acceptedReload.GetProperty("LastInquiryUtc").ValueKind!=JsonValueKind.Null,
        "Successful inquiry result and response details survive a new search");
    Check(Json(await panel.GetAllInvoice(new SearchParameters {StorID=-1})).GetProperty("Data").GetArrayLength()==0, "Successfully inquired invoice remains absent from the send panel");
    beforeBlocked = apiCalls;
    invoice.Status = 3;
    Check(!(await BMain.SendGroupInvoicesAsync([invoice], "blocked-accepted")).Success && apiCalls==beforeBlocked, "Accepted invoice cannot be resent by submitting a forged failed status");

    // Reset only the disposable fixture to exercise pending, terminal rejection and a genuine retry path.
    Sql(taxDatabase,$"UPDATE dbo.tTaxHistoryStateParallel SET fSendState=2 WHERE fInvoiceID='{invoiceId}'; UPDATE dbo.tSendInvoiceTaxTissLog SET fStatus=2 WHERE fInvoiceID='{invoiceId}';");
    inquiryMode = "HTTP500";
    var transport = Json(await controller.InquirySelected([invoiceId],default));
    Check(Convert.ToInt32(Sql(taxDatabase,$"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoiceId}'"))==2 && transport.GetProperty("data")[0].GetProperty("InquiryFailed").GetBoolean(), "Inquiry transport error preserves pending state and does not permit duplicate sending");
    var transportReload=Json(await controller.GetTrackable(date,date,default)).GetProperty("data")[0];
    Check(transportReload.GetProperty("InquiryFailed").GetBoolean() && transportReload.GetProperty("CanInquire").GetBoolean() &&
        transportReload.GetProperty("LastError").GetString()!.Contains("500") && transportReload.GetProperty("LastInquiryResponseJson").GetString()!.Contains("500"),
        "Inquiry communication failure persists its cause and remains retryable after reloading the panel");
    inquiryMode="PENDING";var beforeInquiryRetry=apiCalls;
    var retriedInquiry=Json(await controller.InquirySelected([invoiceId],default)).GetProperty("data")[0];
    Check(apiCalls==beforeInquiryRetry+1 && !retriedInquiry.GetProperty("InquiryFailed").GetBoolean() && retriedInquiry.GetProperty("CanInquire").GetBoolean(),
        "A failed inquiry request can be repeated without resending the invoice");
    inquiryMode = "UNRECOGNIZED_FIXTURE_STATUS";
    await controller.InquirySelected([invoiceId],default);
    Check(Convert.ToInt32(Sql(taxDatabase,$"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoiceId}'"))==2, "Unknown independent inquiry status remains pending instead of enabling a resend");
    inquiryMode = "PENDING";
    await controller.InquirySelected([invoiceId],default);
    Check(Json(await panel.GetAllInvoice(new SearchParameters {StorID=-1})).GetProperty("Data").GetArrayLength()==0, "Non-final inquiry result remains excluded from the send panel");
    inquiryMode = "ORG_NOT_FOUND";
    await controller.InquirySelected([invoiceId],default);
    using(var notFoundRetry=await IndependentRimaSendPolicy.TryAcquireAsync(independent,invoiceId))
        Check(notFoundRetry!=null && Json(await panel.GetAllInvoice(new SearchParameters {StorID=-1})).GetProperty("Data").GetArrayLength()==1, "A final not-found inquiry can be retried despite its historical pending send log");
    Sql(taxDatabase,$"UPDATE dbo.tTaxHistoryStateParallel SET fSendState=2 WHERE fInvoiceID='{invoiceId}';");
    inquiryMode = "FAILED";
    await controller.InquirySelected([invoiceId],default);
    Check(Convert.ToInt32(Sql(taxDatabase,$"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoiceId}'"))==3 && Json(await panel.GetAllInvoice(new SearchParameters {StorID=-1})).GetProperty("Data").GetArrayLength()==1, "Final inquiry rejection returns the invoice to the send panel for correction and retry");
    var failedReload=Json(await controller.GetTrackable(date,date,default)).GetProperty("data")[0];
    Check(failedReload.GetProperty("State").GetString()=="Failed" && failedReload.GetProperty("LastError").GetString()!.Contains("Rejected fixture") &&
        failedReload.GetProperty("LastInquiryResponseJson").GetString()!.Contains("fixture-error"), "Final inquiry rejection shows its per-invoice reason and saved details in the error list");
    var beforeRetry = apiCalls;
    reference = Guid.NewGuid();
    Check((await BMain.SendGroupInvoicesAsync([invoice],"retry-final-failure")).Success && apiCalls==beforeRetry+1, "A terminally failed invoice can be sent again through the independent production pipeline");
    Sql(taxDatabase,$"UPDATE dbo.tTaxHistoryStateParallel SET fSendState=3 WHERE fInvoiceID='{invoiceId}'; UPDATE dbo.tSendInvoiceTaxTissLog SET fStatus=3 WHERE fInvoiceID='{invoiceId}'; INSERT dbo.OmidInvoiceSubmission VALUES('{invoiceId}',N'Accepted');");
    Check(Json(await panel.GetAllInvoice(new SearchParameters {StorID=-1})).GetProperty("Data").GetArrayLength()==0 && await IndependentRimaSendPolicy.TryAcquireAsync(independent,invoiceId)==null, "Imported Omid acceptance is excluded locally and blocks independent sending");
    Sql(taxDatabase,$"DELETE dbo.OmidInvoiceSubmission WHERE InvoiceId='{invoiceId}';");
    Sql(taxDatabase,$"UPDATE dbo.tTaxHistoryStateParallel SET ReferenceNumber=NULL,fSendState=3,fListOfErrorCaption=N'Send rejected before receipt' WHERE fInvoiceID='{invoiceId}';");
    var noReceipt=Json(await controller.GetTrackable(date,date,default)).GetProperty("data")[0];
    Check(noReceipt.GetProperty("ErrorStage").GetString()=="Send" && noReceipt.GetProperty("LastError").GetString()=="Send rejected before receipt" && !noReceipt.GetProperty("CanInquire").GetBoolean(),
        "A send rejection without a reference remains visible with its cause and no fabricated inquiry result");
    var beforeNoReceipt=apiCalls;
    Check(await controller.InquirySelected([invoiceId],default) is ConflictObjectResult && apiCalls==beforeNoReceipt,
        "Invoice without a valid receipt cannot call the external inquiry API");
    Sql(taxDatabase,$"UPDATE dbo.tTaxHistoryStateParallel SET fSendState=2 WHERE fInvoiceID='{invoiceId}';");
    var missingReference=Json(await controller.GetTrackable(date,date,default)).GetProperty("data")[0];
    Check(missingReference.GetProperty("State").GetString()=="Pending" && !missingReference.GetProperty("CanInquire").GetBoolean(), "Pending invoice with a missing receipt is displayed for review instead of disappearing");
    Check(Convert.ToInt32(Sql(salesDatabase, $"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{invoiceId}'")) == 3 &&
          Convert.ToInt32(Sql(salesDatabase, "SELECT COUNT(*) FROM dbo.TaxGovermentInvoiceInfo")) == 0 &&
          Convert.ToInt32(Sql(salesDatabase, "SELECT COUNT(*) FROM dbo.tSendInvoiceTaxTissLog")) == 0 &&
          Convert.ToInt32(Sql(salesDatabase, "SELECT COUNT(*) FROM dbo.TaxGovermentSendLog")) == 0,
        "The existing sales database's status, receipts and logs are untouched");
    Check(sourceFingerprint == Convert.ToInt32(Sql(salesDatabase, "SELECT CHECKSUM_AGG(BINARY_CHECKSUM(name,type,modify_date)) FROM sys.objects WHERE is_ms_shipped=0;")),
        "Independent operations do not alter the sales schema");
    Check(Convert.ToInt32(Sql(taxDatabase, "SELECT COUNT(*) FROM sys.tables WHERE name IN(N'Store',N'SaleInvoice',N'Item',N'StockDocument')")) == 0,
        "Independent SQL and EF operations never create or copy sales tables into the taxpayers database");
    Sql(taxDatabase, "DROP PROCEDURE dbo.TaxGovermentSaveInvoiceLogInsert;");
    var failedWrite = false;
    try { bridge.SaveInvoiceInquiryLog(reference.ToString(), "test", "test", "{}", "test"); }
    catch (SqlException) { failedWrite = true; }
    Check(failedWrite && Convert.ToInt32(Sql(salesDatabase, "SELECT COUNT(*) FROM dbo.TaxGovermentSendLog")) == 0,
        "A missing taxpayers write path fails without falling back to sales");
    _ = new BMain(original);
    Check(ReferenceEquals(BMain._Context, originalBridge) && ReferenceEquals(BMain._rimaCalcService, originalService) &&
          (await BMain._Context.GetAllInvoice(new SearchParameters { StorID = -1 })).Single().fSendState == 3,
        "Returning to classic RimaCalculate keeps its original bridge, service and status data");
    Console.WriteLine($"All {checks} independent Rima checks passed. Only disposable SQL databases and the loopback fake API were used.");
}


catch
{
    foreach (var error in logs.GetEvents().Where(e => e.ExceptionObject != null).TakeLast(2))
        Console.WriteLine("Fixture diagnostic: " + error.ExceptionObject.GetBaseException().Message);
    throw;
}
finally
{
    await app.StopAsync();
    foreach (var database in created.AsEnumerable().Reverse())
    {
        if (!System.Text.RegularExpressions.Regex.IsMatch(database, "^Codex_Independent(Sales|Tax)_[a-f0-9]{32}$")) throw new InvalidOperationException("Unexpected fixture cleanup target");
        Sql("master", $"ALTER DATABASE [{database}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;DROP DATABASE [{database}];");
    }
    Console.WriteLine("Disposable independent Rima databases removed.");
}

async Task VerifySettingsSwitchAsync(string workspace)
{
    var values = CustomerSettingsStore.Fields.ToDictionary(x => x.Key, x => x.Secret ? "fixture-only-secret" : "");
    values["ServiceType"] = "Omid"; values["CustomerName"] = "Settings switch fixture";
    values["DataBaseType"] = "baran"; values["StoreId"] = "-1"; values["SBC"] = "0042";
    values["SalesDatabaseName"] = salesDatabase; values["API_URL"] = "https://rima.fixture.invalid/";
    values["OMID_API_URL"] = "https://omid.fixture.invalid/";
    using (var sql = new SqlConnection(Connection(salesDatabase)))
    {
        sql.Open();
        foreach (var entry in values)
        {
            using var command = new SqlCommand("INSERT dbo.TaxConfiguration(SettingKey,SettingValue,SettingType) VALUES(@key,@value,@type);", sql);
            command.Parameters.AddWithValue("@key", entry.Key); command.Parameters.AddWithValue("@value", entry.Value);
            command.Parameters.AddWithValue("@type", CustomerSettingsStore.GetSettingType(entry.Key)); command.ExecuteNonQuery();
        }
    }
    var persistenceType = typeof(CustomerSettingsStore).Assembly.GetType("TaxWebAppCore8.BI.TaxConfigurationStore", true)!;
    var persistence = Activator.CreateInstance(persistenceType, BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance, null, [Connection(salesDatabase)], null)!;
    T Bound<T>(string name) where T : Delegate => (T)persistenceType.GetMethod(name, BindingFlags.NonPublic | BindingFlags.Instance)!.CreateDelegate(typeof(T), persistence);
    var rootStore = new CustomerSettingsStore(Bound<Func<Dictionary<string, string>>>("ReadAll"),
        Bound<Func<string, IReadOnlyDictionary<string, string>, bool>>("TrySave"),
        Bound<Func<Dictionary<string, string>>>("ReadForActiveService"), Connection(salesDatabase));
    _ = new BMain(rootStore.LoadServerInfo());
    var primaryBridge = BMain._Context;
    var builder = WebApplication.CreateBuilder(new WebApplicationOptions { ContentRootPath = Path.Combine(workspace, "TaxWebAppCore8") });
    builder.Configuration.Sources.Clear(); builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?>
    {
        ["ConnectionStrings:TaxConfiguration"] = Connection(salesDatabase), ["ConnectionStrings:Sales"] = Connection(salesDatabase),
        ["ConnectionStrings:IndependentTaxpayers"] = Connection(taxDatabase), ["SystemTools:Password"] = "fixture-switch-password"
    });
    builder.Logging.ClearProviders(); builder.WebHost.UseUrls("http://127.0.0.1:0");
    builder.Services.AddControllersWithViews().AddApplicationPart(typeof(CustomerSettingsController).Assembly)
        .AddRazorRuntimeCompilation(options => options.FileProviders.Add(new PhysicalFileProvider(Path.Combine(workspace, "TaxWebAppCore8"))))
        .AddJsonOptions(options => options.JsonSerializerOptions.PropertyNamingPolicy = null);
    builder.Services.AddDistributedMemoryCache(); builder.Services.AddSession(); builder.Services.AddDataProtection().UseEphemeralDataProtectionProvider();
    builder.Services.AddSingleton(rootStore); builder.Services.AddSingleton<SystemToolsAccess>();
    builder.Services.AddSingleton<DatabaseReadiness>(); builder.Services.AddSingleton<CustomerServiceRuntime>(); builder.Services.AddSingleton<OmidInquiryQueue>();
    builder.Services.AddCustomerOmidConfiguration(BMain.SrvInfo, () => BMain.SrvInfo);
    await using var settingsApp = builder.Build(); settingsApp.UseRouting(); settingsApp.UseSession();
    settingsApp.Use(async (http, next) =>
    {
        var writer = HttpMethods.IsPost(http.Request.Method) && http.GetRouteValue("controller")?.ToString() == "CustomerSettings";
        using var lease = await ServiceRuntimeGate.Shared.EnterAsync(writer, http.RequestAborted); await next(http);
    });
    settingsApp.MapGet("/fixture/unlock", (HttpContext http, SystemToolsAccess access) => { access.Grant(http.Session, "customer"); return Results.Ok(); });
    settingsApp.MapControllerRoute("default", "{controller=Home}/{action=Index}/{id?}");
    await settingsApp.StartAsync();
    using var handler = new HttpClientHandler { AllowAutoRedirect = false, CookieContainer = new CookieContainer() };
    using var client = new HttpClient(handler) { BaseAddress = new Uri(settingsApp.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single()) };
    try
    {
        await client.GetAsync("/fixture/unlock");
        async Task<HttpResponseMessage> Save(string service)
        {
            var html = await client.GetStringAsync("/CustomerSettings");
            var token = WebUtility.HtmlDecode(Regex.Match(html, "name=\"__RequestVerificationToken\"[^>]*value=\"([^\"]+)\"").Groups[1].Value);
            var form = rootStore.Read(true); form.Values["ServiceType"] = service;
            var fields = form.Values.ToDictionary(x => "Values[" + x.Key + "]", x => x.Value);
            fields["Version"] = form.Version; fields["__RequestVerificationToken"] = token;
            return await client.PostAsync("/CustomerSettings", new FormUrlEncodedContent(fields));
        }
        var queue = settingsApp.Services.GetRequiredService<OmidInquiryQueue>();
        var queuedId = Guid.NewGuid(); queue.Enqueue(new Dictionary<Guid, string> { [queuedId] = "fixture-only" });
        Check((await Save(ServiceTypes.IndependentRimaCalculate)).StatusCode == HttpStatusCode.OK && rootStore.Read().Values["ServiceType"] == "Omid",
            "queued Omid inquiries prevent a database switch before any settings are changed");
        queue.Complete([queuedId]);
        builder.Configuration["ConnectionStrings:IndependentTaxpayers"] = Connection("Codex_UnavailableTarget");
        Check((await Save(ServiceTypes.IndependentRimaCalculate)).StatusCode == HttpStatusCode.OK && rootStore.Read().Values["ServiceType"] == "Omid" && BMain.SrvInfo.ServiceType == "Omid",
            "an unavailable independent database preserves saved selection and the live original runtime");
        builder.Configuration["ConnectionStrings:IndependentTaxpayers"] = Connection(taxDatabase);
        var switched = await Save(ServiceTypes.IndependentRimaCalculate);
        Check(switched.StatusCode == HttpStatusCode.Redirect && rootStore.Read().Values["ServiceType"] == ServiceTypes.IndependentRimaCalculate,
            "settings POST persists independent selection through the existing page and primary settings table");
        Check(BMain._rimaCalcService is IndependentRimaCalculateService && new SqlConnectionStringBuilder(BMain.SrvInfo.DBConn).InitialCatalog == taxDatabase &&
            new SqlConnectionStringBuilder(BMain.SrvInfo.SalesDBConn).InitialCatalog == salesDatabase,
            "saving independent service immediately switches invoice and sales connections without a profile or restart");
        var panel = await client.GetStringAsync("/SendInvoice/Index");
        Check(panel.Contains("IndependentInvoicePanel.js") && panel.Contains("independentInvoiceDetails") && panel.Contains("independentInvoiceSelectedCount"),
            "the next page request renders pagination, double-click details and modern selection after settings save");
        var restarted = rootStore.LoadServerInfo(); IndependentRimaDatabase.ConfigureSelectedService(restarted, builder.Configuration);
        Check(new SqlConnectionStringBuilder(restarted.DBConn).InitialCatalog == taxDatabase,
            "reloading persisted settings after a restart selects the same independent database");
        var installedContext = await new DatabaseInstallationService(rootStore, builder.Configuration).CheckAsync(default);
        Check(installedContext.TargetDatabaseName == taxDatabase && installedContext.SalesDatabaseName == salesDatabase,
            "installation checklist follows the independently selected invoice database rather than the primary settings database");
        Check((await Save("Omid")).StatusCode == HttpStatusCode.Redirect && BMain.SrvInfo.ServiceType == "Omid" &&
            new SqlConnectionStringBuilder(BMain.SrvInfo.DBConn).InitialCatalog == salesDatabase && ReferenceEquals(BMain._Context, primaryBridge),
            "switching back restores the original Omid connection and classic bridge");
        Check((await client.GetStringAsync("/SendInvoice/Index")).Contains("OmidSendInvoice.js") &&
            settingsApp.Services.GetRequiredService<IOptions<OmidConfig>>().Value.BaseUrl == values["OMID_API_URL"],
            "Omid UI and API settings follow the restored service without inheriting independent credentials");
    }
    finally { await settingsApp.StopAsync(); }
    using var first = await ServiceRuntimeGate.Shared.EnterAsync(false, default);
    var writerLease = ServiceRuntimeGate.Shared.EnterAsync(true, default).AsTask();
    Check(!writerLease.IsCompleted, "service changes wait for active invoice requests");
    var followingReader = ServiceRuntimeGate.Shared.EnterAsync(false, default).AsTask();
    first.Dispose(); using var writerLock = await writerLease;
    Check(!followingReader.IsCompleted, "new invoice requests wait while a queued settings change is applied");
    writerLock.Dispose(); using var finalReader = await followingReader;
}