using System.Data.SqlClient;
using System.Net;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.Extensions.FileProviders;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Controllers;

if (args.Length < 2 || args[0] != "--configuration") throw new ArgumentException("Supply --configuration APPSETTINGS [--serve]. Only a disposable database is written.");
var source = Path.GetFullPath(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(args[1]))!));
var root = Directory.GetParent(source)!.FullName;
using var config = JsonDocument.Parse(File.ReadAllText(args[1]));
var template = new SqlConnectionStringBuilder(config.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
var database = "Codex_InvoicePanel_" + Guid.NewGuid().ToString("N");
string Connection(string name) => new SqlConnectionStringBuilder(template.ConnectionString) { InitialCatalog = name, Pooling = false }.ConnectionString;
void Sql(string sql, string? name = null)
{
    using var connection = new SqlConnection(Connection(name ?? database)); connection.Open();
    using var command = new SqlCommand(sql, connection) { CommandTimeout = 60 }; command.ExecuteNonQuery();
}
var checks = 0;
void Check(bool valid, string message) { if (!valid) throw new Exception(message); checks++; Console.WriteLine("PASS: " + message); }
Guid Id(int i) => Guid.Parse("00000000-0000-0000-0000-" + i.ToString("000000000000"));
var seedDate = DateTime.UtcNow.Date.AddHours(1);
var storeValues = CustomerSettingsStore.Fields.ToDictionary(x => x.Key, x => x.Secret ? "fixture-only" : "");
storeValues["ServiceType"] = ServiceTypes.IndependentRimaCalculate; storeValues["DataBaseType"] = "baran";
storeValues["CustomerName"] = "آزمایش صفحه‌بندی"; storeValues["StoreId"] = "-1"; storeValues["API_URL"] = "https://fixture.invalid";
var store = new CustomerSettingsStore(() => new(storeValues), (_, _) => false, () => new(storeValues), Connection(database));
var customer = store.LoadServerInfo();
// Deliberately nonexistent source: the new list and detail preview must work without opening Baran.
IndependentRimaDatabase.Configure(customer, new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> { ["ConnectionStrings:Sales"] = Connection("Codex_UnavailableSales") }).Build());
log4net.Config.BasicConfigurator.Configure(new log4net.Appender.MemoryAppender());
await using var app = BuildApp();
try
{
    Sql($"CREATE DATABASE [{database}];", "master");
    var installer = File.ReadAllText(Path.Combine(root, "Deployment/sql/10-Install-Database.sql"));
    foreach (var table in new[] { "tTaxHistoryStateParallel", "tSendInvoiceTaxTissLog", "TaxGovermentInvoiceInfo", "tTisTaxErrorType" })
    {
        var start = installer.IndexOf($"CREATE TABLE [dbo].[{table}] (", StringComparison.Ordinal);
        var end = installer.IndexOf(");')", start, StringComparison.Ordinal);
        Sql(installer[start..(end + 2)].Replace("''", "'"));
    }
    foreach (var file in new[] { "IndependentPreparedCartable.Schema.sql", "IndependentPreparedCartable.List.sql", "IndependentPreparedCartable.Read.sql" })
        Sql(File.ReadAllText(Path.Combine(source, "Models/DBScript", file)));
    Sql("CREATE TABLE dbo.OmidInvoiceSubmission(InvoiceId uniqueidentifier PRIMARY KEY,State nvarchar(32));");
    Sql($"""
        WITH N AS(SELECT TOP(258) ROW_NUMBER() OVER(ORDER BY (SELECT NULL)) AS N FROM sys.all_objects)
        INSERT dbo.TaxpayerInvoiceHeader(InvoiceId,StoreId,WorkstationId,InvoiceDate,BusinessDate,InvoiceNumber,CustomerName,StoreName,
          TotalBeforeDiscount,TotalDiscount,TotalTax,PayableAmount,PreparedAt,PreparationVersion,PreparationStatus)
        SELECT CONVERT(uniqueidentifier,N'00000000-0000-0000-0000-'+RIGHT(N'000000000000'+CONVERT(nvarchar(12),N),12)),
          N%2+1,1,'{seedDate:yyyy-MM-ddTHH:mm:ss}','{seedDate:yyyy-MM-dd}',N'INV-'+RIGHT(N'0000'+CONVERT(nvarchar(12),N),4),
          N'مشتری '+CONVERT(nvarchar(12),N),CASE WHEN N%2=0 THEN N'شعبهٔ مرکزی' ELSE N'شعبهٔ دوم' END,
          1000,0,100,1100,SYSUTCDATETIME(),1,N'Ready' FROM N;
        UPDATE dbo.TaxpayerInvoiceHeader SET CustomerName=N'نمونهٔ 50%_[ ویژه' WHERE InvoiceId='{Id(4)}';
        UPDATE dbo.TaxpayerInvoiceHeader SET PreparationStatus=N'Invalid',PreparationError=N'شمارهٔ مالیاتی معتبر نیست.' WHERE InvoiceId='{Id(250)}';
        UPDATE dbo.TaxpayerInvoiceHeader SET PreparationStatus=N'Invalid',PreparationError=N'گروه مالیاتی یا نرخ آن مشخص نیست.' WHERE InvoiceId='{Id(249)}';
        UPDATE dbo.TaxpayerInvoiceHeader SET PreparationStatus=N'Invalid',PreparationError=N'شناسهٔ مالیاتی کالا مشخص نیست.' WHERE InvoiceId='{Id(248)}';
        INSERT dbo.tTaxHistoryStateParallel(fInvoiceID,fSendState,fListOfErrorCode,fListOfErrorCaption) VALUES
          ('{Id(251)}',2,N'',N'منتظر'),('{Id(252)}',4,N'',N'موفق'),('{Id(252)}',3,N'',N'خطای بعدی'),
          ('{Id(254)}',3,N'',N'رد قطعی'),('{Id(256)}',3,N'',N'رد قطعی');
        INSERT dbo.tSendInvoiceTaxTissLog(fInvoiceID,fStatus,fReferencedID,fLastSendDate,fDeleted,fOrder,fLogUID)
          VALUES('{Id(253)}',4,N'fixture',GETDATE(),0,1,NEWID()),('{Id(254)}',2,N'fixture',GETDATE(),0,1,NEWID());
        INSERT dbo.TaxGovermentInvoiceInfo(InvoiceId,ReferenceNumber) VALUES('{Id(255)}',N'receipt'),('{Id(256)}',N'receipt');
        INSERT dbo.OmidInvoiceSubmission VALUES('{Id(257)}',N'Accepted'),('{Id(258)}',N'Failed');
        INSERT dbo.TaxpayerInvoiceDetail(InvoiceId,LineNumber,ItemName,CommodityCode,TaxUnitCode,Quantity,UnitPrice,LineBeforeDiscount,LineDiscount,LineAfterDiscount,VatRate,VatAmount,LinePayableAmount)
          VALUES('{Id(258)}',1,N'کالای نمونه',N'1234567890123',1627,1,1000,1000,0,1000,10,100,1100),
          ('{Id(258)}',2,N'<script>نام کالا باید متن باشد</script>',N'1234567890124',1627,0.25,2000,500,0,500,10,50,550);
        INSERT dbo.TaxpayerInvoiceDetail(InvoiceId,LineNumber,ItemName,CommodityCode,TaxUnitCode,Quantity,UnitPrice,VatRate,VatAmount,LinePayableAmount)
          VALUES('{Id(249)}',1,N'کالای بدون گروه مالیاتی',N'1234567890125',1627,1,NULL,NULL,NULL,NULL),
          ('{Id(248)}',1,N'کالای بدون شناسه',NULL,1627,1,1000,10,100,1100);
        """);
    var filter = new SearchParameters { DateFrom = seedDate.Date, DateTo = seedDate.Date, StorID = -1 };
    var first = await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, 0, 25, null);
    var second = await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, 25, 25, null);
    Check(first.Total == 253 && first.Filtered == 253 && first.Rows.Count == 25, "SQL applies pending, accepted, receipt and historical protections before counts and paging");
    var invalidHeader = first.Rows.Single(x => x.InvoiceId == Id(250).ToString());
    Check(invalidHeader.PreparationStatus == "Invalid" && invalidHeader.CanSelectForSend == false && invalidHeader.SelectionBlockedReason!.Contains("شماره"),
        "invalid prepared invoice remains visible with explicit selection blocking and its validation reason");
    Check(first.Rows.Single(x=>x.InvoiceId==Id(249).ToString()).SelectionIssueCode=="MissingTaxGroup" &&
        first.Rows.Single(x=>x.InvoiceId==Id(248).ToString()).SelectionIssueCode=="MissingCommodityId",
        "tax group and commodity identifier problems have distinct invoice categories");
    Check(!first.Rows.Select(x => x.InvoiceId).Intersect(second.Rows.Select(x => x.InvoiceId)).Any(), "adjacent pages do not repeat invoices with equal dates");
    var ids = new HashSet<string>();
    for (var start = 0; start < first.Filtered; start += 25)
    {
        var page = await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, start, 25, null);
        foreach (var row in page.Rows) Check(ids.Add(row.InvoiceId), "unique paged invoice " + row.RealInvoiceNumber);
    }
    Check(ids.Count == 253 && ids.Contains(Id(254).ToString()) && ids.Contains(Id(256).ToString()) && ids.Contains(Id(258).ToString()), "failed invoices can be resent while accepted and pending invoices stay excluded");
    var again = await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, 0, 25, null);
    Check(first.Rows.Select(x => x.InvoiceId).SequenceEqual(again.Rows.Select(x => x.InvoiceId)), "same-date ordering is deterministic");
    var search = await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, 0, 10, "50%_[");
    Check(search.Total == 253 && search.Filtered == 1 && search.Rows.Single().InvoiceId == Id(4).ToString(), "search covers the entire filtered range and treats SQL wildcard characters literally");
    var byStore = await IndependentRimaInvoicePanel.ReadPageAsync(customer, new SearchParameters { StorIDs = [1], Status = 3 }, 0, 100, null);
    Check(byStore.Rows.Count == 2 && byStore.Rows.All(x => x.StoreID == 1 && x.fSendState == 3), "store and state filters are applied inside SQL");
    Check(byStore.Rows.All(x => x.CanSelectForSend == true), "ready invoices rejected by the API remain selectable for retry");
    using (var invalidLease = await IndependentRimaSendPolicy.TryAcquireAsync(customer, Id(250)))
        Check(invalidLease == null, "invalid preparation is blocked on the server even if a client tries to select it");
    var legacyJson = JsonSerializer.Serialize(new TaxServiceAndApp.Models.TaxDTO.GeneralInvoiceHeaderViewModel());
    Check(!legacyJson.Contains("CanSelectForSend") && !legacyJson.Contains("PreparationStatus") && !legacyJson.Contains("SelectionBlockedReason"),
        "other service JSON contracts omit independent selection metadata");
    var outside = await IndependentRimaInvoicePanel.ReadPageAsync(customer, new SearchParameters { DateFrom = seedDate.Date.AddDays(1) }, 0, 25, null);
    Check(outside.Total == 0, "date range filters execute in SQL");
    var lastPage = await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, 250, 25, null);
    Check(lastPage.Rows.Count == 3 && (await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, 10000, 25, null)).Rows.Count == 0, "last and out-of-range pages are bounded");
    Sql("DROP TABLE dbo.TaxpayerInvoiceDetail;");
    Check((await IndependentRimaInvoicePanel.ReadPageAsync(customer, filter, 0, 10, null)).Rows.Count == 10, "list paging never reads invoice details or the unavailable sales database");
    Sql(File.ReadAllText(Path.Combine(source, "Models/DBScript/IndependentPreparedCartable.Schema.sql")));
    Sql($"INSERT dbo.TaxpayerInvoiceDetail(InvoiceId,LineNumber,ItemName,CommodityCode,TaxUnitCode,Quantity,UnitPrice,VatRate,VatAmount,LinePayableAmount) VALUES('{Id(258)}',1,N'کالای نمونه',N'1234567890123',1627,1,1000,10,100,1100),('{Id(258)}',2,N'<script>نام کالا باید متن باشد</script>',N'1234567890124',1627,0.25,2000,10,50,550);");
    Sql($"INSERT dbo.TaxpayerInvoiceDetail(InvoiceId,LineNumber,ItemName,CommodityCode,TaxUnitCode,Quantity,UnitPrice,VatRate,VatAmount,LinePayableAmount) VALUES('{Id(249)}',1,N'کالای بدون گروه مالیاتی',N'1234567890125',1627,1,NULL,NULL,NULL,NULL),('{Id(248)}',1,N'کالای بدون شناسه',NULL,1627,1,1000,10,100,1100);");
    _ = new BMain(customer);
    await app.StartAsync();
    var address = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
    using var http = new HttpClient { BaseAddress = new Uri(address) };
    var html = await http.GetStringAsync("/SendInvoice/Index");
    Check(html.Contains("IndependentInvoicePanel.js") && html.Contains("independentInvoiceDetails") && html.Contains("دابل‌کلیک"), "independent Razor page renders the paged list and new detail form");
    var response = await http.PostAsync("/SendInvoice/GetIndependentInvoicePage", new FormUrlEncodedContent(new Dictionary<string, string> { ["draw"] = "7", ["start"] = "25", ["length"] = "25" }));
    using var body = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
    if (!response.IsSuccessStatusCode) Console.WriteLine("Fixture HTTP diagnostic: " + body.RootElement.ToString());
    Check(response.IsSuccessStatusCode && body.RootElement.GetProperty("draw").GetInt32() == 7 && body.RootElement.GetProperty("data").GetArrayLength() == 25, "HTTP page endpoint returns DataTables counts, draw and only the requested rows");
    var invalidResponse = await http.PostAsync("/SendInvoice/GetIndependentInvoicePage", new FormUrlEncodedContent(new Dictionary<string, string> { ["searchFilter.InvoiceID"] = Id(250).ToString(), ["length"] = "25" }));
    using var invalidBody = JsonDocument.Parse(await invalidResponse.Content.ReadAsStringAsync());
    Check(invalidResponse.IsSuccessStatusCode && !invalidBody.RootElement.GetProperty("data")[0].GetProperty("CanSelectForSend").GetBoolean(),
        "real panel HTTP response marks invalid invoices as not selectable");
    var allStates = await http.PostAsync("/SendInvoice/GetIndependentInvoicePage", new FormUrlEncodedContent(new Dictionary<string, string> { ["searchFilter.Status"] = "-1", ["length"] = "25" }));
    using var allStatesBody = JsonDocument.Parse(await allStates.Content.ReadAsStringAsync());
    Check(allStates.IsSuccessStatusCode && allStatesBody.RootElement.GetProperty("recordsFiltered").GetInt64() == 253, "all-sendable dropdown accepts -1 and includes failed invoices without exposing pending or accepted invoices");
    var malformedDate = await http.PostAsync("/SendInvoice/GetIndependentInvoicePage", new FormUrlEncodedContent(new Dictionary<string, string> { ["searchFilter.DateFromStr"] = "bad-date" }));
    Check(malformedDate.StatusCode == HttpStatusCode.BadRequest, "invalid dates are rejected rather than silently removing the date filter");
    var invalid = await http.PostAsync("/SendInvoice/GetIndependentInvoicePage", new FormUrlEncodedContent(new Dictionary<string, string> { ["length"] = "-1" }));
    Check(invalid.StatusCode == HttpStatusCode.BadRequest, "unbounded page sizes are rejected");
    var details = await http.PostAsync("/SendInvoice/GetAllTissInfoItems", new FormUrlEncodedContent(new Dictionary<string, string> { ["InvoiceID"] = Id(258).ToString(), ["StoreID"] = "1", ["BookerWorkstationID"] = "1" }));
    using var detailBody = JsonDocument.Parse(await details.Content.ReadAsStringAsync());
    Check(detailBody.RootElement.GetProperty("success").GetBoolean() && detailBody.RootElement.GetProperty("Items").GetArrayLength() == 2, "detail form reads only the selected prepared invoice without opening sales");
    foreach(var sample in new[]{(Id(249),"MissingTaxGroup"),(Id(248),"MissingCommodityId")})
    {
        var lineResponse=await http.PostAsync("/SendInvoice/GetAllTissInfoItems",new FormUrlEncodedContent(new Dictionary<string,string>{["InvoiceID"]=sample.Item1.ToString(),["StoreID"]=(sample.Item1==Id(249)?2:1).ToString(),["BookerWorkstationID"]="1"}));
        using var lineBody=JsonDocument.Parse(await lineResponse.Content.ReadAsStringAsync());
        Check(lineBody.RootElement.GetProperty("success").GetBoolean() && lineBody.RootElement.GetProperty("Items")[0].GetProperty("ValidationCode").GetString()==sample.Item2,
            "incomplete item preview returns its own distinct validation category: "+sample.Item2);
    }
    BMain.SrvInfo.ServiceType = "RimaCalculate";
    var classic = await http.GetStringAsync("/SendInvoice/Index");
    Check(!classic.Contains("IndependentInvoicePanel.js") && !classic.Contains("independentInvoiceDetails") && classic.Contains("SendInvoice.js"), "classic RimaCalculate retains its original list and detail UI");
    Check((await http.PostAsync("/SendInvoice/GetIndependentInvoicePage", new FormUrlEncodedContent([]))).StatusCode == HttpStatusCode.NotFound, "classic service cannot invoke independent paging");
    BMain.SrvInfo.ServiceType = ServiceTypes.IndependentRimaCalculate;
    Console.WriteLine($"PASS: {checks} invoice panel checks; only disposable database changed; no real API called.");
    if (args.Contains("--serve"))
    {
        Console.WriteLine("FIXTURE_URL=" + address + "/SendInvoice/Index");
        await app.WaitForShutdownAsync();
    }
}
finally
{
    await app.StopAsync();
    if (!System.Text.RegularExpressions.Regex.IsMatch(database, "^Codex_InvoicePanel_[a-f0-9]{32}$")) throw new Exception("Unexpected cleanup target");
    Sql($"IF DB_ID(N'{database}') IS NOT NULL BEGIN ALTER DATABASE [{database}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [{database}]; END;", "master");
    Console.WriteLine("Disposable invoice panel database removed.");
}

WebApplication BuildApp()
{
    var builder = WebApplication.CreateBuilder(new WebApplicationOptions { ContentRootPath = source });
    builder.Configuration.Sources.Clear(); builder.Configuration.AddInMemoryCollection();
    builder.Logging.ClearProviders(); builder.WebHost.UseUrls("http://127.0.0.1:0");
    builder.Services.AddControllersWithViews().AddApplicationPart(typeof(SendInvoiceController).Assembly)
        .AddRazorRuntimeCompilation(options => options.FileProviders.Add(new PhysicalFileProvider(source)))
        .AddJsonOptions(options => options.JsonSerializerOptions.PropertyNamingPolicy = null);
    builder.Services.AddDistributedMemoryCache(); builder.Services.AddSession();
    builder.Services.AddDataProtection().UseEphemeralDataProtectionProvider();
    builder.Services.AddSignalR(); builder.Services.AddSingleton(store);
    var web = builder.Build(); web.UseRouting(); web.UseSession(); web.UseStaticFiles();
    web.MapHub<TaxWebAppCore8.BI.MessagingService.RequestsHub>("/requestshub");
    web.MapGet("/SendInvoice/GetStore", () => Results.Json(new { success = true, Data = new[] { new { StoreID = 1, Name = "شعبهٔ مرکزی" }, new { StoreID = 2, Name = "شعبهٔ دوم" } } }));
    web.MapGet("/SendInvoice/GetErrorType", () => Results.Json(new { success = true, Data = Array.Empty<object>() }));
    web.MapPost("/fixture/stop", () => { web.Lifetime.StopApplication(); return Results.Ok(); });
    web.MapControllerRoute("default", "{controller=SendInvoice}/{action=Index}/{id?}");
    return web;
}
