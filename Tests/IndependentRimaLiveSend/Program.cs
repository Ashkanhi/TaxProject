using System.Collections.Concurrent;
using System.Data;
using System.Data.SqlClient;
using System.Diagnostics;
using System.Reflection;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.FileProviders;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.BI.MessagingService;
using TaxWebAppCore8.Controllers;
using TaxWebAppCore8.Models.SharedDTO;

string? resumePath=null;
var todayTest=false;var inquireAfter=false;var inquiryOnly=false;
for(var option=8;option<args.Length;option++)
{
    switch(args[option])
    {
        case "--today-test":todayTest=true;break;
        case "--inquire":inquireAfter=true;break;
        case "--inquiry-only":inquiryOnly=true;inquireAfter=true;break;
        case "--resume-after-local-tls-failure" when option+1<args.Length:resumePath=args[++option];break;
        default:throw new ArgumentException("Unknown live-test option.");
    }
}
var commandArgs=args.Take(8).ToArray();
if (commandArgs is not ["--configuration", var configurationPath, "--scope", var scopePath, "--report-directory", var reportDirectory, "--send-one", var invoiceText] || !Guid.TryParse(invoiceText, out var invoiceId))
    throw new ArgumentException("Explicit --send-one INVOICE_GUID is required. This program really sends one invoice to the configured Rima endpoint and preserves its operational result.");
Directory.CreateDirectory(reportDirectory);
AppDomain.CurrentDomain.UnhandledException += (_, failure) => {
    File.WriteAllText(Path.Combine(reportDirectory, "live-send-fatal.txt"), failure.ExceptionObject.ToString());
    Console.Error.WriteLine(failure.ExceptionObject.ToString()); Environment.Exit(1);
};
var memory = LocalLogging();
if(resumePath!=null)
{
    using var previous=JsonDocument.Parse(File.ReadAllText(resumePath));
    var root=previous.RootElement;
    if(root.GetProperty("Invoice")[0].GetProperty("InvoiceId").GetGuid()!=invoiceId || root.GetProperty("SendResult").GetProperty("Count").GetInt32()!=0 ||
       root.GetProperty("Network").EnumerateArray().Any(item=>item.TryGetProperty("HttpStatus",out _)) ||
       !root.GetProperty("Exceptions").EnumerateArray().Any(item=>item.GetProperty("Details").GetString()!.Contains("AcquireCredentialsHandle",StringComparison.Ordinal) && item.GetProperty("Details").GetString()!.Contains("No credentials are available",StringComparison.Ordinal)))
        throw new InvalidOperationException("Resume is only permitted for this invoice after proven local credential acquisition failure before TLS/HTTP transmission.");
}
using var settingsJson = JsonDocument.Parse(File.ReadAllText(configurationPath));
using var scopeJson = JsonDocument.Parse(File.ReadAllText(scopePath));
var sourceName = scopeJson.RootElement.GetProperty("OriginalDatabase").GetString()!;
var targetName = scopeJson.RootElement.GetProperty("NewDatabase").GetString()!;
var template = new SqlConnectionStringBuilder(settingsJson.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
if (sourceName == targetName || template.InitialCatalog != sourceName) throw new InvalidOperationException("Reviewed scope mismatch.");
template.InitialCatalog = targetName; template.ApplicationName = "Authorized independent single Rima send";
var connectionString = template.ConnectionString;
string SourceQ() => "[" + sourceName.Replace("]", "]]") + "]";
DataTable Query(string sql, params (string Name, object Value)[] parameters)
{
    using var connection = new SqlConnection(connectionString); connection.Open();
    using var command = new SqlCommand(sql, connection) { CommandTimeout = 120 };
    foreach (var parameter in parameters) command.Parameters.AddWithValue(parameter.Name, parameter.Value);
    using var adapter = new SqlDataAdapter(command); var result = new DataTable(); adapter.Fill(result); return result;
}
object[] Rows(DataTable table) => table.Rows.Cast<DataRow>().Select(row => table.Columns.Cast<DataColumn>().ToDictionary(column => column.ColumnName, column => row.IsNull(column) ? null : row[column])).Cast<object>().ToArray();
object Snapshot(string prefix) => new {
    State = Rows(Query($"SELECT fSendState,ReferenceNumber,fTaxID,fLastSendDate FROM {prefix}dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id;", ("@id", invoiceId))),
    Logs = Rows(Query($"SELECT fStatus,fReferencedID,fTaxID FROM {prefix}dbo.tSendInvoiceTaxTissLog WHERE fInvoiceID=@id;", ("@id", invoiceId))),
    Receipts = Rows(Query($"SELECT ReferenceNumber,Status,InvoiceUniqueId FROM {prefix}dbo.TaxGovermentInvoiceInfo WHERE InvoiceId=@id;", ("@id", invoiceId)))
};
var persistenceType = typeof(CustomerSettingsStore).Assembly.GetType("TaxWebAppCore8.BI.TaxConfigurationStore", true)!;
var persistence = Activator.CreateInstance(persistenceType, BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance, null, [connectionString], null)!;
Dictionary<string,string> Read(string method) => (Dictionary<string,string>)persistenceType.GetMethod(method, BindingFlags.NonPublic|BindingFlags.Instance, Type.EmptyTypes)!.Invoke(persistence,null)!;
var store = new CustomerSettingsStore(() => Read("ReadAll"), (_,_) => throw new InvalidOperationException("Cannot save settings from live send verifier."), () => Read("ReadForActiveService"), connectionString);
var customer = store.LoadServerInfo();
var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string,string?> {
    ["ConnectionStrings:TaxConfiguration"] = connectionString,
    ["ConnectionStrings:Sales"] = new SqlConnectionStringBuilder(connectionString) { InitialCatalog=sourceName }.ConnectionString
}).Build();
IndependentRimaDatabase.Configure(customer, configuration);
if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType) || customer.SalesDatabaseName!=sourceName || string.IsNullOrWhiteSpace(customer.RIMA_V0_API_KEY) ||
    !Uri.TryCreate(customer.API_URL,UriKind.Absolute,out var endpoint) || endpoint.Scheme!="https" || !string.IsNullOrEmpty(endpoint.UserInfo))
    throw new InvalidOperationException("Independent service, configured source, API key and HTTPS endpoint are required.");
IndependentRimaDatabase.ValidateLayout(customer);
_ = new BMain(customer); BMain._hubContext = new LocalHub();
var prepared = Query("SELECT InvoiceId,InvoiceNumber,TaxInvoiceSerial,StoreId,WorkstationId,InvoiceDate,PayableAmount,PreparationStatus,FrozenAt FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId=@id;", ("@id",invoiceId));
if (prepared.Rows.Count!=1 || (string)prepared.Rows[0]["PreparationStatus"]!="Ready" || (!prepared.Rows[0].IsNull("FrozenAt") && resumePath==null && !inquiryOnly) || (!todayTest && ((string)prepared.Rows[0]["InvoiceNumber"]).StartsWith("TEST",StringComparison.OrdinalIgnoreCase)))
    throw new InvalidOperationException("Choose one ready, unfrozen, non-TEST invoice; no automatic selection or retry is permitted.");
var candidate=prepared.Rows[0];
var blocked=Query($"""
    SELECT SUM(N) AS Blocked FROM (
      SELECT COUNT_BIG(*) N FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id AND (fSendState IN(2,4) OR NULLIF(ReferenceNumber,N'') IS NOT NULL)
      UNION ALL SELECT COUNT_BIG(*) FROM dbo.tSendInvoiceTaxTissLog WHERE fInvoiceID=@id AND fStatus IN(2,4)
      UNION ALL SELECT COUNT_BIG(*) FROM dbo.TaxGovermentInvoiceInfo WHERE InvoiceId=@id AND NULLIF(ReferenceNumber,N'') IS NOT NULL
      UNION ALL SELECT COUNT_BIG(*) FROM {SourceQ()}.dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id AND (fSendState IN(2,4) OR NULLIF(ReferenceNumber,N'') IS NOT NULL)
      UNION ALL SELECT COUNT_BIG(*) FROM {SourceQ()}.dbo.tSendInvoiceTaxTissLog WHERE fInvoiceID=@id AND fStatus IN(2,4)
      UNION ALL SELECT COUNT_BIG(*) FROM {SourceQ()}.dbo.TaxGovermentInvoiceInfo WHERE InvoiceId=@id AND NULLIF(ReferenceNumber,N'') IS NOT NULL
    ) X;
    """, ("@id",invoiceId));
if (!inquiryOnly && Convert.ToInt64(blocked.Rows[0][0])!=0) throw new InvalidOperationException("Existing source or target send/reference found; no invoice will be sent.");
var sourceOmidExists=Query($"SELECT COUNT(*) FROM {SourceQ()}.sys.tables WHERE name=N'OmidInvoiceSubmission' AND schema_id=1;");
if(Convert.ToInt32(sourceOmidExists.Rows[0][0])>0 && Convert.ToInt64(Query($"SELECT COUNT_BIG(*) FROM {SourceQ()}.dbo.OmidInvoiceSubmission WHERE InvoiceId=@id;",("@id",invoiceId)).Rows[0][0])>0)
    throw new InvalidOperationException("An Omid submission already exists in the source; choose another invoice, no invoice sent.");
var beforeSource=Snapshot(SourceQ()+"."); var beforeTarget=Snapshot("");
var report=new Dictionary<string,object?> { ["StartedAtUtc"]=DateTime.UtcNow,["Database"]=targetName,["SourceDatabase"]=sourceName,["Invoice"]=Rows(prepared),["BeforeTarget"]=beforeTarget,["BeforeSource"]=beforeSource,["ApiEndpoint"]=new Uri(endpoint.ToString().TrimEnd('/')+"/Invoice/Send").ToString(),["ExplicitLiveSendRequested"]=true };
report["ResumeAfterLocalTlsFailure"]=resumePath;
void Save() => File.WriteAllText(Path.Combine(reportDirectory,"report.json"),JsonSerializer.Serialize(report,new JsonSerializerOptions{WriteIndented=true,Encoder=System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping}));
Save();
if(todayTest && !inquiryOnly && resumePath==null)
{
    if(!((string)candidate["InvoiceNumber"]).StartsWith("TEST-",StringComparison.OrdinalIgnoreCase))throw new InvalidOperationException("Date adjustment is restricted to an explicitly labelled TEST invoice.");
    var iranNow=TimeZoneInfo.ConvertTimeBySystemTimeZoneId(DateTimeOffset.UtcNow,"Iran Standard Time").DateTime;
    report["DateAdjustment"]=new{Scope="Independent prepared TEST snapshot only; source unchanged",Before=candidate["InvoiceDate"],After=iranNow};Save();
    var adjusted=Query("""
        SET XACT_ABORT ON; BEGIN TRANSACTION;
        UPDATE dbo.TaxpayerInvoiceHeader WITH(UPDLOCK,HOLDLOCK)
        SET InvoiceDate=@today,BusinessDate=CONVERT(date,@today),SourceIssuedAtText=CONCAT(CONVERT(char(10),@today,23),'T',CONVERT(char(8),@today,108),'Z'),
            PreparationVersion=PreparationVersion+1,PreparedAt=SYSUTCDATETIME(),FrozenAt=SYSUTCDATETIME()
        WHERE InvoiceId=@id AND InvoiceNumber LIKE N'TEST-%' AND FrozenAt IS NULL AND PreparationStatus=N'Ready'
          AND NOT EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id AND fSendState IN(2,4))
          AND NOT EXISTS(SELECT 1 FROM dbo.TaxGovermentInvoiceInfo WHERE InvoiceId=@id AND NULLIF(ReferenceNumber,N'') IS NOT NULL);
        IF @@ROWCOUNT<>1 THROW 51000,'TEST snapshot changed or is already submitted; date not adjusted.',1;
        COMMIT TRANSACTION;SELECT InvoiceDate FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId=@id;
        """,("@id",invoiceId),("@today",iranNow));
    candidate["InvoiceDate"]=adjusted.Rows[0][0];Save();
}

// Render the real Razor page and real list action on loopback, without running production startup or jobs.
var sourceDirectory=Path.GetDirectoryName(Path.GetFullPath(configurationPath))!;
var web=WebApplication.CreateBuilder(new WebApplicationOptions { ContentRootPath=sourceDirectory,ApplicationName=typeof(HomeController).Assembly.GetName().Name,EnvironmentName="Development" });
web.Configuration.Sources.Clear(); web.Configuration.AddConfiguration(configuration); web.Logging.ClearProviders(); web.WebHost.UseUrls("http://127.0.0.1:0");
web.Services.AddControllersWithViews().AddApplicationPart(typeof(HomeController).Assembly)
    .AddRazorRuntimeCompilation(options=>options.FileProviders.Add(new PhysicalFileProvider(sourceDirectory)))
    .AddJsonOptions(options=>options.JsonSerializerOptions.PropertyNamingPolicy=null);
web.Services.AddDistributedMemoryCache();web.Services.AddSession();web.Services.AddDataProtection().UseEphemeralDataProtectionProvider();web.Services.AddSingleton(store);
if(!inquiryOnly) await using(var app=web.Build())
{
    app.Use(async(context,next)=> { if(context.Request.Path!="/" && context.Request.Path!="/Home/Index" && context.Request.Path!="/SendInvoice/GetAllInvoice") {context.Response.StatusCode=404;return;} await next(context); });
    app.UseSession();app.MapControllerRoute("default","{controller=Home}/{action=Index}/{id?}");
    await app.StartAsync();
    using var http=new HttpClient{BaseAddress=new Uri(app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single()),Timeout=TimeSpan.FromMinutes(2)};
    var page=await http.GetAsync("/");var pageHtml=await page.Content.ReadAsStringAsync();File.WriteAllText(Path.Combine(reportDirectory,"page.html"),pageHtml);
    var listResponse=await http.PostAsync("/SendInvoice/GetAllInvoice",new FormUrlEncodedContent(new Dictionary<string,string> { ["InvoiceID"]=invoiceId.ToString(),["Status"]="1",["StorID"]="-1" }));
    var listHtml=await listResponse.Content.ReadAsStringAsync();File.WriteAllText(Path.Combine(reportDirectory,"list-before.json"),listHtml);
    using var listJson=JsonDocument.Parse(listHtml);
    report["Display"]=new { PageHttpStatus=(int)page.StatusCode,ListHttpStatus=(int)listResponse.StatusCode,InvoiceNumberVisible=listHtml.Contains((string)candidate["InvoiceNumber"],StringComparison.OrdinalIgnoreCase),PreparedButtonVisible=pageHtml.Contains("btnIndependentLoad") };Save();
    if(!page.IsSuccessStatusCode || !listResponse.IsSuccessStatusCode || !listJson.RootElement.GetProperty("success").GetBoolean() || !listHtml.Contains((string)candidate["InvoiceNumber"],StringComparison.OrdinalIgnoreCase))
        throw new InvalidOperationException("Live Razor/list display failed; no external send was attempted.");
    Console.WriteLine("PASS: live independent Razor page and invoice list rendered HTTP 200.");
    await app.StopAsync();
}

var request=new DTOInvoiceLimitParameter {InvoiceID=invoiceId.ToString(),StoreID=(int)candidate["StoreId"],BookerWorkstationID=(int)candidate["WorkstationId"],Status=1};
// Check the tax identifier against both databases before any network operation; the model read is rolled back.
if(!inquiryOnly) using(var transaction=new System.Transactions.TransactionScope(System.Transactions.TransactionScopeOption.RequiresNew,
    new System.Transactions.TransactionOptions {IsolationLevel=System.Transactions.IsolationLevel.ReadCommitted,Timeout=TimeSpan.FromMinutes(2)},System.Transactions.TransactionScopeAsyncFlowOption.Enabled))
{
    var preview=await BMain._rimaCalcService.GetInvoice(request);
    if(preview==null) throw new InvalidOperationException("Model construction failed; no invoice sent.");
    report["PayloadFields"]=new {SellerTaxNumberPresent=!string.IsNullOrWhiteSpace(preview.header.tins),BodyUnitsPresent=preview.body.All(line=>line.mu!=null)};
    if(resumePath!=null)
    {
        var options=(JsonSerializerOptions)typeof(RimaServiceCalculateMethod).GetMethod("CreateRimaInvoiceJsonOptions",BindingFlags.NonPublic|BindingFlags.Static)!.Invoke(null,null)!;
        var previewJson=JsonSerializer.Serialize(preview,options).Replace("\r\n","").Replace("\n","").Replace("\\","").Replace("  ","").Replace("   ","");
        var previousRequest=File.ReadAllText(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(resumePath))!,"request.json"));
        if(previousRequest!="["+previewJson+"]") throw new InvalidOperationException("Resume payload differs from the original pre-TLS attempt; no invoice sent.");
        report["ResumePayloadUnchanged"]=true;
    }
}
foreach(var prefix in inquiryOnly?Array.Empty<string>():new[]{"",SourceQ()+"."})
{
    var duplicate=Query($"SELECT (SELECT COUNT_BIG(*) FROM {prefix}dbo.TaxGovermentInvoiceInfo WHERE InvoiceUniqueId=@taxid)+(SELECT COUNT_BIG(*) FROM {prefix}dbo.tTaxHistoryStateParallel WHERE fTaxID=@taxid AND (fSendState IN(2,4) OR NULLIF(ReferenceNumber,N'') IS NOT NULL))+(SELECT COUNT_BIG(*) FROM {prefix}dbo.tSendInvoiceTaxTissLog WHERE fTaxID=@taxid AND fStatus IN(2,4));",("@taxid",request.TaxGuid!));
    if(Convert.ToInt64(duplicate.Rows[0][0])!=0) throw new InvalidOperationException("Tax identifier was already recorded; no invoice sent.");
}
using var network=new CaptureNetwork(reportDirectory);
Console.WriteLine(inquiryOnly?"Inquiry only; no Send API call will be made.":"Sending exactly one real invoice through the production independent Rima service; no automatic retry.");
var result=inquiryOnly?new TaxServiceAndApp.Models.SharedDTO.ResultModel{Success=false,Count=0,Message="Inquiry-only run; no send attempted."}:await BMain.SendGroupInvoicesAsync([request],"independent-live-"+Guid.NewGuid().ToString("N"));
report["SendResult"]=new {result.Success,result.Count,result.Message};
report["AfterSendTarget"]=Snapshot("");
if(inquireAfter)
{
    var polls=new List<object>();report["InquiryPolls"]=polls;Save();
    for(var poll=0;poll<4;poll++)
    {
        var current=(await BMain._Context.GetAllInvoice(new SearchParameters{InvoiceID=invoiceId,StorID=-1})).Single();
        var panelRows=await IndependentRimaSendPolicy.ForPanelAsync([current],customer);
        report["PanelAfterSend"]=new{current.fSendState,Visible=panelRows.Count>0};
        if(current.fSendState!=2 || !current.HasValidInquiryReference)break;
        var controller=new RimaCalculateController(Microsoft.Extensions.Logging.Abstractions.NullLogger<RimaCalculateController>.Instance);
        var action=await controller.InquirySelected([invoiceId],default);
        var responseValue=action is Microsoft.AspNetCore.Mvc.JsonResult json?JsonSerializer.SerializeToElement(json.Value):JsonSerializer.SerializeToElement(new{Action=action.GetType().Name});
        polls.Add(new{AtUtc=DateTime.UtcNow,Response=responseValue});
        report["AfterInquiryTarget"]=Snapshot("");Save();
        current=(await BMain._Context.GetAllInvoice(new SearchParameters{InvoiceID=invoiceId,StorID=-1})).Single();
        Console.WriteLine($"Inquiry {poll+1}: persisted state={current.fSendState}.");
        if(current.fSendState!=2)break;
        if(poll<3)await Task.Delay(TimeSpan.FromSeconds(15));
    }
}
report["Network"]=network.Events.ToArray();
var batchResponse=memory.GetEvents().Select(item=>item.RenderedMessage).LastOrDefault(message=>message.Contains("RimaBatchResponse::",StringComparison.Ordinal));
if(batchResponse!=null)
{
    var raw=batchResponse[(batchResponse.IndexOf("RimaBatchResponse::",StringComparison.Ordinal)+"RimaBatchResponse::".Length)..];
    File.WriteAllText(Path.Combine(reportDirectory,"response-envelope.json"),raw);using var envelope=JsonDocument.Parse(raw);
    var body=envelope.RootElement.GetProperty("response").GetString();File.WriteAllText(Path.Combine(reportDirectory,"response-body.txt"),body);
    report["Response"]=envelope.RootElement.Clone();
}
var failures=memory.GetEvents().Where(item=>item.ExceptionObject!=null).Select(item=>new{Type=item.ExceptionObject.GetType().FullName,Message=item.ExceptionObject.Message,Inner=item.ExceptionObject.InnerException?.Message,Details=item.ExceptionObject.ToString()}).ToArray();
report["Exceptions"]=failures;
report["AfterTarget"]=Snapshot("");var afterSource=Snapshot(SourceQ()+".");report["AfterSource"]=afterSource;
report["SourceOperationalRowsUnchanged"]=JsonSerializer.Serialize(beforeSource)==JsonSerializer.Serialize(afterSource);
var remaining=await BMain._Context.GetAllInvoice(new SearchParameters{InvoiceID=invoiceId,Status=1,StorID=-1});
var all=await BMain._Context.GetAllInvoice(new SearchParameters{InvoiceID=invoiceId,StorID=-1});
report["AfterList"]=new {InUnsentList=remaining.Count>0,CurrentState=all.Single().fSendState,ReferenceNumber=all.Single().fTaxHistoryReferenceNumber};
report["FinalSendPanelVisible"]=(await IndependentRimaSendPolicy.ForPanelAsync(all,customer)).Count>0;
report["PreparedAfter"]=Rows(Query("SELECT FrozenAt,PreparationStatus,PreparationVersion FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId=@id;",("@id",invoiceId)));
report["FinishedAtUtc"]=DateTime.UtcNow;Save();
Console.WriteLine($"Result: success={result.Success}; count={result.Count}; current state={all.Single().fSendState}; HTTP events={network.Events.Count}.");
Console.WriteLine(result.Message);

static log4net.Appender.MemoryAppender LocalLogging()
{
    var repository=log4net.LogManager.CreateRepository("IndependentRealSend");var memory=new log4net.Appender.MemoryAppender();log4net.Config.BasicConfigurator.Configure(repository,memory);
    var log=log4net.LogManager.GetLogger(repository.Name,"single-live-send");var field=typeof(ClsTools.Logger.Log4NetLogger).GetField("_log",BindingFlags.NonPublic|BindingFlags.Instance)!;
    var loggers=(Dictionary<ClsTools.Logger.ModuleName,ClsTools.Logger.Log4NetLogger>)typeof(ClsTools.Logger.NPSLogger).GetField("_loggers",BindingFlags.NonPublic|BindingFlags.Static)!.GetValue(null)!;
    foreach(var module in Enum.GetValues<ClsTools.Logger.ModuleName>()){var logger=(ClsTools.Logger.Log4NetLogger)System.Runtime.CompilerServices.RuntimeHelpers.GetUninitializedObject(typeof(ClsTools.Logger.Log4NetLogger));field.SetValue(logger,log);loggers[module]=logger;}
    return memory;
}
sealed class LocalHub : IHubContext<RequestsHub>
{
    public IHubClients Clients {get;}=DispatchProxy.Create<IHubClients,LocalClients>();
    public IGroupManager Groups=>throw new NotSupportedException();
}
public class LocalClients : DispatchProxy
{
    protected override object Invoke(MethodInfo? method,object?[]? args)=>method?.Name=="Group"?new LocalClient():throw new NotSupportedException();
}
sealed class LocalClient:IClientProxy {public Task SendCoreAsync(string method,object?[] args,CancellationToken cancellationToken=default)=>Task.CompletedTask;}
sealed class CaptureNetwork : IObserver<DiagnosticListener>,IObserver<KeyValuePair<string,object?>>,IDisposable
{
    readonly string directory;readonly IDisposable subscription;readonly List<IDisposable> listeners=[];
    int inquiryRequests;
    public ConcurrentQueue<object> Events {get;}=new();
    public CaptureNetwork(string path){directory=path;subscription=DiagnosticListener.AllListeners.Subscribe(this);}
    public void OnNext(DiagnosticListener listener){if(listener.Name=="HttpHandlerDiagnosticListener")listeners.Add(listener.Subscribe(this));}
    public void OnNext(KeyValuePair<string,object?> value)
    {
        var type=value.Value?.GetType();if(type==null)return;
        var request=type.GetProperty("Request")?.GetValue(value.Value) as HttpRequestMessage;
        if(request?.RequestUri?.Scheme!="https")return;
        if(value.Key.EndsWith(".Start",StringComparison.Ordinal))
        {
            var file=request.RequestUri.AbsolutePath.EndsWith("/Inquiry",StringComparison.OrdinalIgnoreCase)?$"inquiry-request-{Interlocked.Increment(ref inquiryRequests)}.json":"request.json";
            if(request.Content!=null)File.WriteAllText(Path.Combine(directory,file),request.Content.ReadAsStringAsync().GetAwaiter().GetResult());
            Events.Enqueue(new {Event=value.Key,Uri=request.RequestUri.ToString(),Method=request.Method.ToString(),AtUtc=DateTime.UtcNow});
        }
        else if(type.GetProperty("Response")?.GetValue(value.Value) is HttpResponseMessage response)
            Events.Enqueue(new {Event=value.Key,HttpStatus=(int)response.StatusCode,AtUtc=DateTime.UtcNow});
        else if(type.GetProperty("Exception")?.GetValue(value.Value) is Exception exception)
            Events.Enqueue(new {Event=value.Key,ExceptionType=exception.GetType().FullName,exception.Message,Inner=exception.InnerException?.Message,AtUtc=DateTime.UtcNow});
    }
    public void OnCompleted(){}public void OnError(Exception error){}
    public void Dispose(){subscription.Dispose();foreach(var listener in listeners)listener.Dispose();}
}
