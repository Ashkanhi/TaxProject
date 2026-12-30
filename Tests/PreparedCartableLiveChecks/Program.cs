using System.Data;
using System.Data.SqlClient;
using System.Diagnostics;
using System.Reflection;
using System.Text.Json;
using System.Transactions;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Models.SharedDTO;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using TaxWebAppCore8.Controllers;

var payloadText=args is [_,_,_,_,_,_,"--payload-invoice",var requestedPayload]?requestedPayload:null;
var pagingOnly=args.Length==7 && args[6]=="--paging-only";
if ((args.Length!=6 && payloadText==null && !pagingOnly) || args.Take(6).ToArray() is not ["--configuration", var configurationPath, "--scope", var scopePath, "--report", var reportPath])
    throw new ArgumentException("Supply --configuration APPSETTINGS --scope SCOPE --report REPORT. No external API is called; send-read freezes are rolled back.");
MemoryLogging();
using var configJson = JsonDocument.Parse(File.ReadAllText(configurationPath));
using var scopeJson = JsonDocument.Parse(File.ReadAllText(scopePath));
var sourceName = scopeJson.RootElement.GetProperty("OriginalDatabase").GetString()!;
var targetName = scopeJson.RootElement.GetProperty("NewDatabase").GetString()!;
var connectionBuilder = new SqlConnectionStringBuilder(configJson.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
if (connectionBuilder.InitialCatalog != sourceName || sourceName == targetName) throw new InvalidOperationException("Unexpected reviewed scope.");
connectionBuilder.InitialCatalog = targetName;
connectionBuilder.ApplicationName = "Prepared cartable live local model verification";
var targetConnection = connectionBuilder.ConnectionString;
DataTable Query(string sql)
{
    using var connection = new SqlConnection(targetConnection); connection.Open();
    using var command = new SqlCommand(sql, connection) { CommandTimeout = 120 };
    using var adapter = new SqlDataAdapter(command); var table = new DataTable(); adapter.Fill(table); return table;
}
long Scalar(string sql) => Convert.ToInt64(Query(sql).Rows[0][0]);
var persistenceType = typeof(CustomerSettingsStore).Assembly.GetType("TaxWebAppCore8.BI.TaxConfigurationStore", throwOnError: true)!;
var persistence = Activator.CreateInstance(persistenceType, BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance, null, [targetConnection], null)!;
Dictionary<string, string> ReadSettings(string method) => (Dictionary<string, string>)persistenceType
    .GetMethod(method, BindingFlags.NonPublic | BindingFlags.Instance, Type.EmptyTypes)!.Invoke(persistence, null)!;
var store = new CustomerSettingsStore(() => ReadSettings("ReadAll"), (_, _) => throw new InvalidOperationException("Settings cannot be saved by this verifier."),
    () => ReadSettings("ReadForActiveService"), targetConnection);
var customer = store.LoadServerInfo();
var config = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> {
    ["ConnectionStrings:TaxConfiguration"] = targetConnection,
    ["ConnectionStrings:Sales"] = new SqlConnectionStringBuilder(targetConnection) { InitialCatalog = sourceName }.ConnectionString
}).Build();
IndependentRimaDatabase.Configure(customer, config);
if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType) || customer.SalesDatabaseName != sourceName) throw new InvalidOperationException("Independent settings guard failed.");
_ = new BMain(customer); // No application startup initializers, scheduler or network initialization.
var bridge = BMain._Context;
var checks = new List<object>(); var samples = new List<object>(); var passed = true;
void Check(string name, bool pass, string detail)
{
    checks.Add(new { Name = name, Passed = pass, Detail = detail }); passed &= pass;
    Console.WriteLine($"{(pass ? "PASS" : "FAIL")}: {name}: {detail}");
}
var beforeFrozen = Scalar("SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader WHERE FrozenAt IS NOT NULL;");
var beforeState = Scalar("SELECT COUNT_BIG(*) FROM dbo.tTaxHistoryStateParallel;");
var beforeLogs = Scalar("SELECT COUNT_BIG(*) FROM dbo.tSendInvoiceTaxTissLog;");
var beforeReceipts = Scalar("SELECT COUNT_BIG(*) FROM dbo.TaxGovermentInvoiceInfo;");
if (pagingOnly)
{
    var primaryConnection = new SqlConnectionStringBuilder(targetConnection) { InitialCatalog = sourceName }.ConnectionString;
    var primaryPersistence = Activator.CreateInstance(persistenceType, BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance, null, [primaryConnection], null)!;
    var readPrimary = (Func<Dictionary<string,string>>)persistenceType.GetMethod("ReadAll",BindingFlags.NonPublic|BindingFlags.Instance,Type.EmptyTypes)!
        .CreateDelegate(typeof(Func<Dictionary<string,string>>),primaryPersistence);
    // Exercise the real primary settings form's independent selection without writing either database.
    var previewStore = new CustomerSettingsStore(readPrimary,(_,_)=>true,readPrimary,primaryConnection);
    var previewForm = previewStore.Read(true); previewForm.Values["ServiceType"]=ServiceTypes.IndependentRimaCalculate;
    var routeConfig = new ConfigurationBuilder().AddInMemoryCollection(configJson.RootElement.GetProperty("ConnectionStrings").EnumerateObject()
        .ToDictionary(x=>"ConnectionStrings:"+x.Name,x=>(string?)x.Value.GetString())).Build();
    TaxServiceAndApp.Models.SharedDTO.DTOServerInfo? preparedSettings=null;
    var previewErrors=previewStore.Save(previewForm,candidate=>preparedSettings=new CustomerServiceRuntime(routeConfig,new DatabaseReadiness()).Prepare(candidate));
    Check("Actual settings selection routing",previewErrors.Count==0 && preparedSettings!=null && new SqlConnectionStringBuilder(preparedSettings.DBConn).InitialCatalog==targetName &&
        new SqlConnectionStringBuilder(preparedSettings.SalesDBConn).InitialCatalog==sourceName,
        "Read-only preview of selecting IndependentRimaCalculate from actual primary settings; no profile and no persisted settings change.");
    var timer=Stopwatch.StartNew();
    var firstPage=await IndependentRimaInvoicePanel.ReadPageAsync(customer,new SearchParameters {StorID=-1},0,25,null);
    var firstMs=timer.Elapsed.TotalMilliseconds;
    timer.Restart();
    var nextPage=await IndependentRimaInvoicePanel.ReadPageAsync(customer,new SearchParameters {StorID=-1},25,25,null);
    var nextMs=timer.Elapsed.TotalMilliseconds;
    Check("Live SQL page size",firstPage.Rows.Count==25 && nextPage.Rows.Count==25,$"{firstPage.Filtered} eligible invoices, only 25 returned per request; first {firstMs:F0} ms, next {nextMs:F0} ms.");
    Check("Live SQL pages distinct",!firstPage.Rows.Select(x=>x.InvoiceId).Intersect(nextPage.Rows.Select(x=>x.InvoiceId)).Any(),"Stable date and unique ID ordering.");
    var sample=firstPage.Rows.First();timer.Restart();
    var searched=await IndependentRimaInvoicePanel.ReadPageAsync(customer,new SearchParameters {StorID=-1},0,25,sample.RealInvoiceNumber);
    var searchMs=timer.Elapsed.TotalMilliseconds;
    Check("Live global search",searched.Rows.Any(x=>x.InvoiceId==sample.InvoiceId),$"{searched.Filtered} matching invoices; {searchMs:F0} ms.");
    Check("Live list reads preserve state",beforeFrozen==Scalar("SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader WHERE FrozenAt IS NOT NULL;") && beforeState==Scalar("SELECT COUNT_BIG(*) FROM dbo.tTaxHistoryStateParallel;") && beforeLogs==Scalar("SELECT COUNT_BIG(*) FROM dbo.tSendInvoiceTaxTissLog;") && beforeReceipts==Scalar("SELECT COUNT_BIG(*) FROM dbo.TaxGovermentInvoiceInfo;"),"No preparation, send, inquiry or data changes.");
    File.WriteAllText(reportPath,JsonSerializer.Serialize(new {Passed=passed,ReadOnly=true,PreparationExecuted=false,ExternalApiCalled=false,Database=targetName,firstPage.Total,firstPage.Filtered,PageSize=25,FirstPageMilliseconds=firstMs,NextPageMilliseconds=nextMs,SearchMilliseconds=searchMs,Checks=checks},new JsonSerializerOptions {WriteIndented=true}));
    if(!passed) throw new InvalidOperationException("Live paging checks failed.");
    return;
}
Check("Independent routing", BMain._rimaCalcService is IndependentRimaCalculateService && new SqlConnectionStringBuilder(customer.DBConn).InitialCatalog == targetName,
    "Actual persisted settings and production independent bridge/service, in an isolated process.");
var mismatches = Scalar("""
    SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader H LEFT JOIN dbo.vw_TaxGovermentInvoiceHeaderForShow V ON V.InvoiceId=H.InvoiceId
    WHERE V.InvoiceId IS NULL OR EXISTS(SELECT H.TotalBeforeDiscount,H.TotalDiscount,H.TotalTax,H.PayableAmount,H.InvoiceDate,H.StoreId,H.WorkstationId
    EXCEPT SELECT V.TotalPrice,V.TotalDiscount,V.TotalTax,V.NetPrice,V.InvoiceDate,V.StoreID,V.BookerWorkstationID);
    """);
Check("Full list financial parity", mismatches == 0, $"{mismatches} mismatches between prepared headers and the production list view, across all prepared invoices.");
var duplicateList = Scalar("SELECT COUNT_BIG(*) FROM (SELECT InvoiceId FROM dbo.vw_TaxGovermentInvoiceHeaderForShow GROUP BY InvoiceId HAVING COUNT_BIG(*)>1) X;");
Check("List uniqueness", duplicateList == 0, $"{duplicateList} duplicate invoice IDs in the list view.");
var sampleTable = Query("""
    WITH Newest AS (SELECT TOP(3) H.InvoiceId FROM dbo.TaxpayerInvoiceHeader H WHERE H.PreparationStatus=N'Ready' ORDER BY H.InvoiceDate DESC,H.InvoiceId),
    MostDetailed AS (SELECT TOP(1) H.InvoiceId FROM dbo.TaxpayerInvoiceHeader H JOIN dbo.TaxpayerInvoiceDetail D ON D.InvoiceId=H.InvoiceId
      WHERE H.PreparationStatus=N'Ready' GROUP BY H.InvoiceId ORDER BY COUNT_BIG(*) DESC),
    Sample AS (SELECT InvoiceId FROM Newest UNION SELECT InvoiceId FROM MostDetailed)
    SELECT H.*, (SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail D WHERE D.InvoiceId=H.InvoiceId) AS DetailCount
    FROM dbo.TaxpayerInvoiceHeader H JOIN Sample S ON S.InvoiceId=H.InvoiceId;
    """);
Check("Ready samples exist", sampleTable.Rows.Count > 0, $"{sampleTable.Rows.Count} actual prepared invoices selected, including an invoice with the most detail rows.");
foreach (DataRow sample in sampleTable.Rows)
{
    var id = (Guid)sample["InvoiceId"]; var storeId = (int)sample["StoreId"]; var workstationId = (int)sample["WorkstationId"];
    var request = new DTOInvoiceLimitParameter { InvoiceID = id.ToString(), StoreID = storeId, BookerWorkstationID = workstationId, Status = 1 };
    var stopwatch = Stopwatch.StartNew();
    var list = await bridge.GetAllInvoice(new SearchParameters { InvoiceID = id, Status = null, StorID = -1 });
    var listMs = stopwatch.Elapsed.TotalMilliseconds;
    var listItem = list.Single();
    Check("Production list sample", listItem.NetPrice == (decimal)sample["PayableAmount"] && listItem.TotalPrice == (decimal)sample["TotalBeforeDiscount"] && listItem.TotalTax == (decimal)sample["TotalTax"], id.ToString());
    var preview = bridge.GetAllTissInfoItemsFromDetailInfo(id, storeId, workstationId);
    Check("Production detail preview", preview.Count == Convert.ToInt64(sample["DetailCount"]), $"{id}: {preview.Count} cached details.");
    double sendReadMs; int detailCount; bool modelCreated;
    // The real production send reader sets FrozenAt. Roll back this local test so no invoice remains frozen without a send.
    using (var rollback = new TransactionScope(TransactionScopeOption.RequiresNew,
        new TransactionOptions { IsolationLevel = System.Transactions.IsolationLevel.ReadCommitted, Timeout = TimeSpan.FromMinutes(2) }, TransactionScopeAsyncFlowOption.Enabled))
    {
        stopwatch.Restart();
        var invoice = bridge.GetLastInvoiceForSend(1, request, 2);
        sendReadMs = stopwatch.Elapsed.TotalMilliseconds; detailCount = invoice.Rows.Count;
        Check("Production send header parity", invoice.Header.Tbill == (decimal)sample["PayableAmount"] && invoice.Header.Tvam == (decimal)sample["TotalTax"] && invoice.Header.Tprdis == (decimal)sample["TotalBeforeDiscount"], id.ToString());
        Check("Production send detail count", detailCount == Convert.ToInt64(sample["DetailCount"]), id.ToString());
        var storedUnits = Query($"SELECT TaxUnitCode FROM dbo.TaxpayerInvoiceDetail WHERE InvoiceId='{id}' ORDER BY LineNumber;");
        Check("Production unit mapping", invoice.Rows.Select(line => line.mu).SequenceEqual(storedUnits.Rows.Cast<DataRow>().Select(row => row.IsNull(0) ? null : Convert.ToString(row[0], System.Globalization.CultureInfo.InvariantCulture))), id.ToString());
        var model = await BMain._rimaCalcService.GetInvoice(request);
        modelCreated = model != null && model.body.Count == detailCount && model.header.tbill == (long)(decimal)sample["PayableAmount"];
        Check("Production Rima model", modelCreated, $"{id}: actual GetInvoice conversion only; no Send/Inquiry API method invoked.");
        // Intentionally no Complete(). All temporary FrozenAt changes are rolled back on Dispose.
    }
    Check("Sample freeze rolled back", Scalar($"SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{id}' AND FrozenAt IS NOT NULL;") == (sample.IsNull("FrozenAt") ? 0 : 1), id.ToString());
    samples.Add(new { InvoiceId = id, DetailCount = detailCount, ListMilliseconds = Math.Round(listMs, 2), SendReadMilliseconds = Math.Round(sendReadMs, 2), ModelCreated = modelCreated });
}
var latestDayTable = Query("SELECT MAX(CONVERT(date,InvoiceDate)) AS LatestDay FROM dbo.TaxpayerInvoiceHeader;");
if (!latestDayTable.Rows[0].IsNull(0))
{
    var day = (DateTime)latestDayTable.Rows[0][0]; var stopwatch = Stopwatch.StartNew();
    var dayList = await bridge.GetAllInvoice(new SearchParameters { DateFrom = day, DateTo = day, StorID = -1, Status = null });
    var expectedCount = Scalar($"SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceDate>='{day:yyyyMMdd}' AND InvoiceDate<'{day.AddDays(1):yyyyMMdd}';");
    Check("Actual dated list", dayList.Count == expectedCount, $"{day:yyyy-MM-dd}: {dayList.Count} invoices; {stopwatch.Elapsed.TotalMilliseconds:n0} ms including comparison query.");
}
var invalid = Query("SELECT TOP(1) InvoiceId,StoreId,WorkstationId FROM dbo.TaxpayerInvoiceHeader WHERE PreparationStatus=N'Invalid' AND StoreId IS NOT NULL AND WorkstationId IS NOT NULL;");
if (invalid.Rows.Count > 0)
{
    var row = invalid.Rows[0]; var rejected = false;
    var invalidPreview = bridge.GetAllTissInfoItemsFromDetailInfo((Guid)row[0], (int)row[1], (int)row[2]);
    Check("Invalid invoice preview",invalidPreview.Count == Scalar($"SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail WHERE InvoiceId='{row[0]}';"),"Cached details remain visible even when the invoice is invalid for sending.");
    try { bridge.GetLastInvoiceForSend(1,new DTOInvoiceLimitParameter {InvoiceID=row[0].ToString(),StoreID=(int)row[1],BookerWorkstationID=(int)row[2]},2); }
    catch (SqlException exception) when (exception.Number == 51000) { rejected = true; }
    Check("Invalid invoice rejected for sending", rejected, "Actual send reader still blocks incomplete invoices while allowing preview.");
}
if(payloadText!=null)
{
    var payloadId=Guid.Parse(payloadText);
    var payloadHeader=Query($"SELECT StoreId,WorkstationId FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{payloadId}';").Rows[0];
    using(var rollback=new TransactionScope(TransactionScopeOption.RequiresNew,new TransactionOptions {IsolationLevel=System.Transactions.IsolationLevel.ReadCommitted,Timeout=TimeSpan.FromMinutes(2)},TransactionScopeAsyncFlowOption.Enabled))
    {
        var model=await BMain._rimaCalcService.GetInvoice(new DTOInvoiceLimitParameter {InvoiceID=payloadId.ToString(),StoreID=(int)payloadHeader[0],BookerWorkstationID=(int)payloadHeader[1],Status=3});
        if(model==null)throw new InvalidOperationException("Could not construct local payload.");
        var options=(JsonSerializerOptions)typeof(RimaServiceCalculateMethod).GetMethod("CreateRimaInvoiceJsonOptions",BindingFlags.NonPublic|BindingFlags.Static)!.Invoke(null,null)!;
        var payload="["+JsonSerializer.Serialize(model,options).Replace("\r\n","").Replace("\n","").Replace("\\","").Replace("  ","").Replace("   ","")+"]";
        var payloadPath=Path.Combine(Path.GetDirectoryName(Path.GetFullPath(reportPath))!,"independent-unit-fixed-payload.json");File.WriteAllText(payloadPath,payload);
        var units=Query($"SELECT TaxUnitCode FROM dbo.TaxpayerInvoiceDetail WHERE InvoiceId='{payloadId}' ORDER BY LineNumber;");
        Check("Local corrected payload units",model.body.Select(line=>line.mu).SequenceEqual(units.Rows.Cast<DataRow>().Select(row=>row.IsNull(0)?null:Convert.ToString(row[0],System.Globalization.CultureInfo.InvariantCulture))),"Corrected JSON saved locally; no external request.");
    }
}
Check("Operational state preserved", beforeFrozen == Scalar("SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader WHERE FrozenAt IS NOT NULL;") &&
    beforeState == Scalar("SELECT COUNT_BIG(*) FROM dbo.tTaxHistoryStateParallel;") && beforeLogs == Scalar("SELECT COUNT_BIG(*) FROM dbo.tSendInvoiceTaxTissLog;") &&
    beforeReceipts == Scalar("SELECT COUNT_BIG(*) FROM dbo.TaxGovermentInvoiceInfo;"), "No persisted freeze, send state, receipt or send log was created by local model verification.");
var historicalRows=Query("SELECT O.InvoiceId,O.State FROM dbo.OmidInvoiceSubmission O JOIN dbo.TaxpayerInvoiceHeader H ON H.InvoiceId=O.InvoiceId WHERE O.State<>N'Failed';");
var historicalVisible=0;var historicalLeaseGranted=0;
foreach(DataRow historical in historicalRows.Rows)
{
    var historicalId=(Guid)historical[0];
    var rows=await bridge.GetAllInvoice(new SearchParameters{InvoiceID=historicalId,StorID=-1});
    historicalVisible+=(await IndependentRimaSendPolicy.ForPanelAsync(rows,customer)).Count;
    using var lease=await IndependentRimaSendPolicy.TryAcquireAsync(customer,historicalId);
    if(lease!=null)historicalLeaseGranted++;
}
Check("Actual imported histories protected",historicalVisible==0 && historicalLeaseGranted==0,$"{historicalRows.Rows.Count} actual historical submissions; {historicalVisible} visible in send panel; {historicalLeaseGranted} send reservations granted.");
var rejectedRows=Query("SELECT DISTINCT H.InvoiceId FROM dbo.TaxpayerInvoiceHeader H JOIN dbo.tTaxHistoryStateParallel S ON S.fInvoiceID=H.InvoiceId WHERE S.fSendState=3 AND NOT EXISTS(SELECT 1 FROM dbo.OmidInvoiceSubmission O WHERE O.InvoiceId=H.InvoiceId AND O.State<>N'Failed');");
foreach(DataRow rejected in rejectedRows.Rows)
{
    var rejectedId=(Guid)rejected[0];var rows=await bridge.GetAllInvoice(new SearchParameters{InvoiceID=rejectedId,StorID=-1});
    using var retryLease=await IndependentRimaSendPolicy.TryAcquireAsync(customer,rejectedId);
    Check("Actual rejected invoice can retry",(await IndependentRimaSendPolicy.ForPanelAsync(rows,customer)).Count==1 && retryLease!=null,rejectedId.ToString()+"; reservation only, no external Send call.");
}
var inquiryController=new RimaCalculateController(NullLogger<RimaCalculateController>.Instance);
var fromInquiryDate=new MD.PersianDateTime.PersianDateTime(new DateTime(2024,3,21)).ToShortDateString();
var toInquiryDate=new MD.PersianDateTime.PersianDateTime(TimeZoneInfo.ConvertTimeBySystemTimeZoneId(DateTimeOffset.UtcNow,"Iran Standard Time").DateTime.Date).ToShortDateString();
var inquiryAction=await inquiryController.GetTrackable(fromInquiryDate,toInquiryDate,default);
if(inquiryAction is not JsonResult inquiryJson)throw new InvalidOperationException("Actual inquiry panel could not load.");
var inquiryData=JsonSerializer.SerializeToElement(inquiryJson.Value);
File.WriteAllText(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(reportPath))!,"inquiry-panel-real.json"),JsonSerializer.Serialize(inquiryJson.Value,new JsonSerializerOptions{WriteIndented=true,Encoder=System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping}));
foreach(DataRow rejected in rejectedRows.Rows)
{
    var match=inquiryData.GetProperty("data").EnumerateArray().Single(row=>row.GetProperty("InvoiceId").GetString()==((Guid)rejected[0]).ToString());
    Check("Actual send errors visible in inquiry panel",match.GetProperty("State").GetString()=="Failed" && !match.GetProperty("CanInquire").GetBoolean() &&
        match.GetProperty("ErrorStage").GetString()=="Send" && !string.IsNullOrWhiteSpace(match.GetProperty("LastError").GetString()),((Guid)rejected[0]).ToString()+"; cause shown, no receipt or inquiry result fabricated.");
}
var report = new { CheckedAtUtc = DateTime.UtcNow, Database = targetName, SourceDatabase = sourceName, Passed = passed,
    ExternalApiCalled = false, Checks = checks, Samples = samples,
    ListRoute = "DBBridge.GetAllInvoice -> dbo.vw_TaxGovermentInvoiceHeaderForShow -> dbo.TaxpayerInvoiceHeader + local state only",
    SendRoute = "DBBridge.GetLastInvoiceForSend -> dbo.Usp_IndependentRima_ReadPreparedInvoice -> dbo.TaxpayerInvoiceHeader + dbo.TaxpayerInvoiceDetail -> RimaServiceCalculateMethod.GetInvoice",
    Caveat = "Generic store/startup checks still have Baran dependencies. Date-filtered prepared lists and prepared send reads use independent tables only." };
File.WriteAllText(reportPath, JsonSerializer.Serialize(report, new JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }));
if (!passed) Environment.ExitCode = 1;

static void MemoryLogging()
{
    var repository = log4net.LogManager.CreateRepository("PreparedCartableLiveLocalCheck");
    log4net.Config.BasicConfigurator.Configure(repository, new log4net.Appender.MemoryAppender());
    var log = log4net.LogManager.GetLogger(repository.Name, "local-check");
    var field = typeof(ClsTools.Logger.Log4NetLogger).GetField("_log", BindingFlags.NonPublic | BindingFlags.Instance)!;
    var loggers = (Dictionary<ClsTools.Logger.ModuleName, ClsTools.Logger.Log4NetLogger>)typeof(ClsTools.Logger.NPSLogger).GetField("_loggers", BindingFlags.NonPublic | BindingFlags.Static)!.GetValue(null)!;
    foreach (var module in Enum.GetValues<ClsTools.Logger.ModuleName>())
    {
        var logger = (ClsTools.Logger.Log4NetLogger)System.Runtime.CompilerServices.RuntimeHelpers.GetUninitializedObject(typeof(ClsTools.Logger.Log4NetLogger));
        field.SetValue(logger, log); loggers[module] = logger;
    }
}
