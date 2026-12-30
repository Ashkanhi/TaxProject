using System.Globalization;
using System.Net;
using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;
using ClsTools.Logger;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.FileProviders;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.BI.Omid;
using TaxWebAppCore8.Controllers;
using TaxWebAppCore8.Models;

var checks = 0;
void Check(bool valid, string description)
{
    if (!valid) throw new Exception(description);
    checks++;
    Console.WriteLine("PASS: " + description);
}
var directory = Path.Combine(Path.GetTempPath(), "Codex_SystemLogChecks_" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(directory);
var memory = FixtureLogging.Install();
var fixture = new CustomerSettingsFixture();
var customerSettings = fixture.CreateStore();
var settings = new SystemLogSettingsStore(customerSettings);
var reader = new SystemLogReader(directory);
var builder = WebApplication.CreateBuilder(new WebApplicationOptions { Args = Array.Empty<string>() });
builder.Configuration.Sources.Clear();
builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?> { ["SystemTools:Password"] = "fixture-only-password" });
builder.Logging.ClearProviders();
builder.WebHost.UseUrls("http://127.0.0.1:0");
builder.Services.AddControllersWithViews().AddApplicationPart(typeof(SystemLogsController).Assembly);
builder.Services.AddSingleton(settings);
builder.Services.AddSingleton(reader);
builder.Services.AddSingleton<SystemToolsAccess>();
builder.Services.AddDistributedMemoryCache();
builder.Services.AddSession();
builder.Services.AddDataProtection().UseEphemeralDataProtectionProvider();
await using var app = builder.Build();
DirectoryInfo? sourceRoot = new(AppContext.BaseDirectory);
while (sourceRoot != null && !Directory.Exists(Path.Combine(sourceRoot.FullName, "TaxWebAppCore8", "wwwroot"))) sourceRoot = sourceRoot.Parent;
if (sourceRoot != null) app.UseStaticFiles(new StaticFileOptions { FileProvider = new PhysicalFileProvider(Path.Combine(sourceRoot.FullName, "TaxWebAppCore8", "wwwroot")) });
app.UseRouting();
app.UseSession();
app.MapGet("/fixture/access", (SystemToolsAccess access, HttpContext context, IAntiforgery antiforgery) =>
{
    access.Grant(context.Session, "logs");
    return Results.Json(new { token = antiforgery.GetAndStoreTokens(context).RequestToken });
});
app.MapGet("/fixture/preview", (SystemToolsAccess access, HttpContext context) =>
{
    access.Grant(context.Session, "logs");
    return Results.Redirect("/SystemLogs?fileName=sample.txt");
});
app.MapControllerRoute("default", "{controller=SystemLogs}/{action=Index}/{id?}");
BMain.SrvInfo = new DTOServerInfo { ServiceType = "RimaCalculate", CustomerName = "آزمایش لاگ" };

try
{
    var before = NPSLogger.GetLogger(ModuleName.ArghamCompany_TaxGoverment);
    var initial = settings.Read();
    Check(initial.Mode == "All" && NPSLogger.RegistrationMode == LogRegistrationMode.All, "Default registration mode is All");
    Check(settings.TrySave(initial.Version, "ErrorsOnly"), "ErrorsOnly can be saved");
    before.LogInfoMessage("filtered-information");
    before.LogWarningMessage("filtered-warning");
    before.LogError("preserved-error");
    NPSLogger.GetLogger(ModuleName.SaveResult).LogInfoMessage("new-logger-information");
    NPSLogger.GetLogger(ModuleName.SaveResult).LogError("new-logger-error");
    Check(memory.GetEvents().All(entry => !entry.RenderedMessage.Contains("filtered-") && !entry.RenderedMessage.Contains("new-logger-information")) &&
        memory.GetEvents().Any(entry => entry.RenderedMessage == "preserved-error") &&
        memory.GetEvents().Any(entry => entry.RenderedMessage == "new-logger-error"), "ErrorsOnly suppresses information/warnings on existing and new logger calls and preserves Error");
    Check(new SystemLogSettingsStore(customerSettings).Read().Mode == "ErrorsOnly", "A new settings service reloads the saved mode");
    Check(!settings.TrySave(initial.Version, "All") && NPSLogger.RegistrationMode == LogRegistrationMode.ErrorsOnly,
        "A stale page cannot alter either saved or active log mode");
    var rejected = false;
    try { settings.TrySave(settings.Read().Version, "invalid"); } catch (ArgumentException) { rejected = true; }
    Check(rejected && fixture.Values["SystemLogMode"] == "ErrorsOnly", "Unknown registration modes do not change settings");
    Check(settings.TrySave(settings.Read().Version, "All"), "All can be restored without restarting");
    before.LogInfoMessage("information-restored");
    before.LogWarningMessage("warning-restored");
    Check(memory.GetEvents().Any(entry => entry.RenderedMessage == "information-restored") && memory.GetEvents().Any(entry => entry.RenderedMessage == "warning-restored"),
        "Information and warnings resume immediately after selecting All");

    File.WriteAllText(Path.Combine(directory, "sample.txt"), """
        2026-12-13 12:00:00,000 [1] INFO  - information mentions ERROR without becoming one
        2026-12-13 12:00:01,000 [1] ERROR - خطای آزمایشی <script>unsafe</script>
        System.Exception: multiline-details
          at fixture-line
        2026-12-13 12:00:02,000 [2] WARN  - warning-example
        2026-12-13 12:00:03,000 ERROR | تابع: InquiryAsync
        پاسخ خطادار امید
        2026-12-13 12:00:04,000 INFO | تابع: InquiryAsync
        پاسخ موفق امید
        2026-12-13 12:00:05,000 | تابع: legacy-trace
        old-entry-without-level
        """);
    var errors = reader.Read("sample.txt", "Error");
    Check(errors.Entries.Count == 2 && errors.Entries.All(entry => entry.Level == "Error"), "Error filter recognizes both standard and API trace headers");
    Check(errors.Entries.Any(entry => entry.Text.Contains("multiline-details") && entry.Text.Contains("fixture-line")), "Multiline exception details remain attached to their own Error entry");
    Check(reader.Read("sample.txt", "Information").Entries.Count == 2, "Information is filtered by header, not words inside messages");
    Check(reader.Read("sample.txt", "Unknown").Entries.Count == 1, "Old traces without a severity remain visible as Unknown");
    Check(reader.Read("sample.txt", "").Entries.Count == 6, "All filter preserves every supported and legacy log type");
    var lines = new List<string> { "2026-12-13 11:00:00,000 [1] ERROR - error-before-many-information-entries" };
    lines.AddRange(Enumerable.Range(0, 400).Select(index => $"2026-12-13 12:{index / 60:00}:{index % 60:00},000 [1] INFO - information-{index}"));
    File.WriteAllLines(Path.Combine(directory, "large.txt"), lines);
    Check(reader.Read("large.txt", "Error").Entries.Count == 1 && reader.Read("large.txt", "").Entries.Count == 300,
        "Filtering occurs before the 300-entry display limit");
    rejected = false;
    try { reader.Read("../sample.txt", "Error"); } catch (ArgumentException) { rejected = true; }
    Check(rejected, "File traversal is rejected");
    rejected = false;
    try { reader.Read(null, "invalid"); } catch (ArgumentException) { rejected = true; }
    Check(rejected, "Unknown severity filters are rejected");

    var traceType = typeof(OmidApiClient).Assembly.GetType("TaxWebAppCore8.BI.Omid.OmidApiTraceLogger")!;
    var traceLevel = traceType.GetMethod("GetLevel", BindingFlags.NonPublic | BindingFlags.Static)!;
    string TraceLevel(int? status, string? json, Exception? error = null) => (string)traceLevel.Invoke(null, new object?[] { status, json, error, null })!;
    Check(TraceLevel(200, """{"success":true,"data":[]}""") == "INFO", "Successful API trace is Information");
    Check(TraceLevel(200, """{"success":true,"data":[{"invoiceStatus":"FAILED"}]}""") == "ERROR" &&
          TraceLevel(200, """{"isSuccess":false}""") == "ERROR" &&
          TraceLevel(200, """{"data":{"error":[{"message":"invalid item"}]}}""") == "ERROR", "HTTP 200 business failures are recorded as Error");
    Check(TraceLevel(500, "{}") == "ERROR" && TraceLevel(null, null, new HttpRequestException()) == "ERROR" &&
          TraceLevel(200, "invalid-json") == "ERROR", "HTTP, transport and malformed-response failures are Error");

    var remote = new SystemLogsController(settings, reader) { ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() } };
    remote.HttpContext.Connection.RemoteIpAddress = IPAddress.Parse("198.51.100.10");
    Check(remote.Index(null, null) is StatusCodeResult { StatusCode: 403 } &&
          remote.SaveSettings("ErrorsOnly", settings.Read().Version, null, null) is StatusCodeResult { StatusCode: 403 }, "Both reading logs and saving their settings remain local-only");
    Check(typeof(SystemLogsController).GetMethod(nameof(SystemLogsController.SaveSettings))!.IsDefined(typeof(ValidateAntiForgeryTokenAttribute)), "Log settings require an antiforgery token");

    await app.StartAsync();
    var address = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
    using var handler = new HttpClientHandler { AllowAutoRedirect = false, CookieContainer = new CookieContainer() };
    using var client = new HttpClient(handler) { BaseAddress = new Uri(address) };
    var denied = await client.GetAsync("/SystemLogs?fileName=sample.txt");
    Check(denied.StatusCode == HttpStatusCode.Redirect, "The actual HTTP logs page requires the system-tools session grant");
    using var grant = JsonDocument.Parse(await client.GetStringAsync("/fixture/access"));
    var token = grant.RootElement.GetProperty("token").GetString()!;
    var pageResponse = await client.GetAsync("/SystemLogs?fileName=sample.txt&level=Error");
    var html = await pageResponse.Content.ReadAsStringAsync();
    Check(pageResponse.IsSuccessStatusCode && html.Contains("id=\"registrationMode\"") && html.Contains("name=\"__RequestVerificationToken\"") &&
        html.Contains("js-log-level\">Error") && !html.Contains("js-log-level\">Information"), "The real Razor page renders mode controls, CSRF token and filtered Error badges");
    Check(!html.Contains("<script>unsafe</script>") && html.Contains("&lt;script&gt;unsafe&lt;/script&gt;"), "Log messages are HTML-escaped in the rendered page");
    var form = new Dictionary<string, string> { ["mode"] = "ErrorsOnly", ["version"] = settings.Read().Version,
        ["fileName"] = "sample.txt", ["level"] = "Error" };
    var noToken = await client.PostAsync("/SystemLogs/SaveSettings", new FormUrlEncodedContent(form));
    Check(noToken.StatusCode == HttpStatusCode.BadRequest && settings.Read().Mode == "All", "Actual HTTP POST without a CSRF token cannot save");
    form["__RequestVerificationToken"] = token;
    var saved = await client.PostAsync("/SystemLogs/SaveSettings", new FormUrlEncodedContent(form));
    Check(saved.StatusCode == HttpStatusCode.Redirect && settings.Read().Mode == "ErrorsOnly" &&
          NPSLogger.RegistrationMode == LogRegistrationMode.ErrorsOnly, "The actual form POST updates both saved and active registration mode");
    var savedHtml = await client.GetStringAsync(saved.Headers.Location);
    Check(Regex.IsMatch(savedHtml, "value=\"ErrorsOnly\"[^>]*selected") &&
          WebUtility.HtmlDecode(savedHtml).Contains("همین حالا اعمال شد"), "The saved selection and success message survive the redirect");
    var noLevel = await client.GetAsync("/SystemLogs?level=invalid");
    var traversal = await client.GetAsync("/SystemLogs?fileName=..%2fsample.txt");
    Check(noLevel.StatusCode == HttpStatusCode.BadRequest && traversal.StatusCode == HttpStatusCode.BadRequest, "HTTP rejects invalid filters and arbitrary file paths");
    Console.WriteLine($"All {checks} system log checks passed. Only fixture settings, temporary files and loopback HTTP were used.");
    if (args.Contains("--preview"))
    {
        settings.TrySave(settings.Read().Version, "All");
        File.WriteAllText(Path.Combine(directory, "sample.txt"), """
            2026-12-13 12:20:15,012 [5] INFO - ارتباط با سرویس ریما برقرار شد.
            { "connected": true, "service": "RimaCalculate" }
            2026-12-13 12:21:02,420 [5] INFO - ارسال گروهی ۲۵ صورتحساب با موفقیت انجام شد.
            { "total": 25, "processed": 25, "succeeded": 25, "failed": 0 }
            2026-12-13 12:22:11,340 [8] WARN - دریافت پاسخ سرویس بیشتر از زمان معمول طول کشید.
            { "elapsedSeconds": 12, "action": "Inquiry" }
            2026-12-13 12:23:48,087 [8] INFO - نتیجه استعلام ۲۴ صورتحساب با موفقیت دریافت شد.
            { "status": "SUCCESS", "count": 24 }
            2026-12-13 12:24:10,115 [8] ERROR - صورتحساب ۱۰۲۵ رد شد؛ شناسه کالا نیاز به بررسی دارد.
            {
              "status": "FAILED",
              "data": {
                "error": [{ "code": "TEST-01", "message": "شناسه کالا معتبر نیست." }],
                "warning": []
              }
            }
            2026-12-13 12:24:32,902 [9] INFO - عملیات استعلام پایان یافت؛ ۲۴ موفق و ۱ خطادار.
            { "total": 25, "succeeded": 24, "failed": 1 }
            """);
        Console.WriteLine("PREVIEW_URL=" + address + "/fixture/preview");
        await app.WaitForShutdownAsync();
    }
}
finally
{
    await app.StopAsync();
    NPSLogger.RegistrationMode = LogRegistrationMode.All;
    var resolved = Path.GetFullPath(directory);
    if (!string.Equals(Path.GetDirectoryName(resolved), Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.GetTempPath())), StringComparison.OrdinalIgnoreCase) ||
        !Regex.IsMatch(Path.GetFileName(resolved), "^Codex_SystemLogChecks_[a-f0-9]{32}$")) throw new InvalidOperationException("Unexpected cleanup target");
    Directory.Delete(resolved, recursive: true);
}
