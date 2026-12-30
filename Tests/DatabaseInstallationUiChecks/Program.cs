using System.Net;
using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.Extensions.FileProviders;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Controllers;

var source = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "../../../../../TaxWebAppCore8"));
var values = CustomerSettingsStore.Fields.ToDictionary(x => x.Key, x => x.Secret ? "fixture-secret" : "");
values["ServiceType"] = ServiceTypes.IndependentRimaCalculate; values["CustomerName"] = "نمونهٔ نصب";
values["DataBaseType"] = "baran"; values["StoreId"] = "-1"; values["API_URL"] = "https://fixture.invalid";
values["SalesDatabaseName"] = "Baran_Fixture_A";
var store = new CustomerSettingsStore(() => new(values), (v, changes) => {
    if (v != CustomerSettingsStore.GetVersion(values)) return false;
    foreach (var change in changes) values[change.Key] = change.Value;
    return true;
}, () => new(values), "Server=fixture.invalid;Database=Tax_Fixture;Integrated Security=true;Connection Timeout=1;");
var builder = WebApplication.CreateBuilder();
builder.Configuration.Sources.Clear(); builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?> { ["SystemTools:Password"] = "fixture-only-password" });
builder.Logging.ClearProviders(); builder.WebHost.UseUrls("http://127.0.0.1:0");
builder.Services.AddControllersWithViews().AddApplicationPart(typeof(CustomerSettingsController).Assembly)
    .AddRazorRuntimeCompilation(options => options.FileProviders.Add(new PhysicalFileProvider(source)))
    .AddJsonOptions(options => options.JsonSerializerOptions.PropertyNamingPolicy = null);
builder.Services.AddDistributedMemoryCache(); builder.Services.AddSession(); builder.Services.AddHttpContextAccessor();
builder.Services.AddDataProtection().DisableAutomaticKeyGeneration().UseEphemeralDataProtectionProvider();
builder.Services.AddSingleton(store); builder.Services.AddSingleton<SystemToolsAccess>();
builder.Services.AddSingleton<DatabaseInstallationService>(); builder.Services.AddSingleton(new DatabaseReadiness());
BMain.SrvInfo = new DTOServerInfo { ServiceType = ServiceTypes.IndependentRimaCalculate };
BMain._Context = DispatchProxy.Create<IContext, UiContext>();
await using var app = builder.Build(); app.UseRouting(); app.UseSession();
app.UseStaticFiles(new StaticFileOptions { FileProvider = new PhysicalFileProvider(Path.Combine(source, "wwwroot")) });
app.MapGet("/fixture/unlock", (HttpContext http, SystemToolsAccess access) => { access.Grant(http.Session, "customer"); return Results.Ok(); });
app.MapControllerRoute("default", "{controller=CustomerSettings}/{action=Index}/{id?}");
await app.StartAsync();
var address = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
using var handler = new HttpClientHandler { AllowAutoRedirect = false, CookieContainer = new CookieContainer() };
using var http = new HttpClient(handler) { BaseAddress = new Uri(address) };
int checks = 0;
void Check(bool valid, string message) { if (!valid) throw new InvalidOperationException(message); checks++; Console.WriteLine("PASS: " + message); }
try
{
    var denied = await http.GetAsync("/CustomerSettings/InstallationScript?version=x");
    Check(denied.StatusCode == HttpStatusCode.Unauthorized, "script endpoint requires customer-settings authorization");
    var deniedInstall = await http.PostAsync("/CustomerSettings/InstallEntity", new FormUrlEncodedContent(new Dictionary<string, string> { ["name"] = "TaxHistory", ["version"] = "stale" }));
    Check(deniedInstall.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.BadRequest, "install endpoint rejects unauthenticated mutation");
    var redirected = await http.GetAsync("/CustomerSettings");
    Check(redirected.StatusCode == HttpStatusCode.Redirect, "settings page is password protected");
    await http.GetAsync("/fixture/unlock");
    var page = await http.GetAsync("/CustomerSettings"); var html = await page.Content.ReadAsStringAsync();
    Check(page.IsSuccessStatusCode, "settings Razor view renders successfully");
    Check(html.Contains("setting-SalesDatabaseName") && html.Contains("Baran_Fixture_A"), "saved sales database name is displayed in settings");
    Check(html.Contains("settingsInstallTab") && html.Contains("installationSearch") && html.Contains("installationRequired"), "installation tab, search, and bundle actions are rendered");
    Check(html.Contains("DatabaseInstallation.js"), "installation browser logic is included");
    Check(html.Contains("data-install-url") && html.Contains("InstallEntity"), "checklist exposes the protected install action");
    var invoicePage = await http.GetAsync("/SendInvoice/Index");
    var invoiceHtml = await invoicePage.Content.ReadAsStringAsync();
    Check(invoicePage.IsSuccessStatusCode && invoiceHtml.Contains("btnIndependentLoad") && invoiceHtml.Contains("IndependentRimaWorkflow.js"), "independent invoice page exposes the explicit loading action");
    var independentStatusSelect=Regex.Match(invoiceHtml,"<select id=\"cmdStat\"[\\s\\S]*?</select>").Value;
    Check(independentStatusSelect.Contains("value=\"1\"") && independentStatusSelect.Contains("value=\"3\"") && !independentStatusSelect.Contains("value=\"2\"") && !independentStatusSelect.Contains("value=\"4\""), "independent send dropdown exposes unsent and failed invoices and hides pending and accepted filters");
    var independentInquiryPage=await http.GetStringAsync("/RimaCalculate/Inquiry");
    Check(independentInquiryPage.Contains("value=\"InquiryError\"") && independentInquiryPage.Contains("RimaCalculate/InquirySelected"), "independent inquiry page exposes communication-error filtering and its own inquiry endpoint");
    var loadWithoutToken = await http.PostAsync("/RimaCalculate/LoadInvoices", new FormUrlEncodedContent(new Dictionary<string, string>()));
    Check(loadWithoutToken.StatusCode == HttpStatusCode.BadRequest, "independent invoice loading rejects a missing antiforgery token");
    var loadToken = WebUtility.HtmlDecode(Regex.Match(invoiceHtml, "name=\"__RequestVerificationToken\"[^>]*value=\"([^\"]+)\"").Groups[1].Value);
    var invalidLoad = await http.PostAsync("/RimaCalculate/LoadInvoices", new FormUrlEncodedContent(new Dictionary<string, string> { ["__RequestVerificationToken"] = loadToken }));
    Check(invalidLoad.StatusCode == HttpStatusCode.BadRequest, "loading requires a valid date range before connecting to SQL");
    BMain.SrvInfo.ServiceType = "RimaCalculate";
    try
    {
        var classicPage = await http.GetStringAsync("/SendInvoice/Index");
        var classicStatusSelect=Regex.Match(classicPage,"<select id=\"cmdStat\"[\\s\\S]*?</select>").Value;
        Check(classicStatusSelect.Contains("value=\"2\"") && classicStatusSelect.Contains("value=\"4\""), "classic RimaCalculate retains its existing pending and accepted display filters");
        Check(!(await http.GetStringAsync("/RimaCalculate/Inquiry")).Contains("value=\"InquiryError\""), "classic RimaCalculate inquiry filters remain unchanged");
        Check(!classicPage.Contains("btnIndependentLoad") && !classicPage.Contains("IndependentRimaWorkflow.js"), "classic RimaCalculate does not render the independent loading controls");
        var classicLoad = await http.PostAsync("/RimaCalculate/LoadInvoices", new FormUrlEncodedContent(new Dictionary<string, string> { ["__RequestVerificationToken"] = loadToken }));
        Check(classicLoad.StatusCode == HttpStatusCode.NotFound, "classic RimaCalculate cannot invoke the independent loading endpoint");
    }
    finally { BMain.SrvInfo.ServiceType = ServiceTypes.IndependentRimaCalculate; }
    var version = store.Read().Version;
    var script = await http.GetAsync("/CustomerSettings/InstallationScript?version=" + version + "&name=Uv_CalcTaxpayer_Header");
    using var body = JsonDocument.Parse(await script.Content.ReadAsStringAsync());
    var sql = body.RootElement.GetProperty("Sql").GetString()!;
    Check(script.IsSuccessStatusCode && sql.Contains("[Baran_Fixture_A]") && sql.Contains("Uv_CalcTaxpayer_Detail") && sql.Contains("Uv_CalcTaxpayer_Header"), "header preview includes dynamic source name and detail dependency");
    var file = await http.GetAsync("/CustomerSettings/InstallationScript?version=" + version + "&name=Uv_CalcTaxpayer_Header&download=true");
    Check(file.IsSuccessStatusCode && file.Content.Headers.ContentDisposition?.FileNameStar == "Uv_CalcTaxpayer_Header.sql", "SQL file download is available");
    var missingToken = await http.PostAsync("/CustomerSettings", new FormUrlEncodedContent(new Dictionary<string, string> { ["Version"] = version }));
    Check(missingToken.StatusCode == HttpStatusCode.BadRequest, "settings updates require an antiforgery token");
    var token = WebUtility.HtmlDecode(Regex.Match(html, "name=\"__RequestVerificationToken\"[^>]*value=\"([^\"]+)\"").Groups[1].Value);
    Check(token.Length > 0, "settings form has an antiforgery token");
    var noInstallToken = await http.PostAsync("/CustomerSettings/InstallEntity", new FormUrlEncodedContent(new Dictionary<string, string> { ["name"] = "TaxHistory", ["version"] = version }));
    Check(noInstallToken.StatusCode == HttpStatusCode.BadRequest, "install requires an antiforgery token");
    var oldInstall = await http.PostAsync("/CustomerSettings/InstallEntity", new FormUrlEncodedContent(new Dictionary<string, string> { ["name"] = "TaxHistory", ["version"] = "stale", ["__RequestVerificationToken"] = token }));
    Check(oldInstall.StatusCode == HttpStatusCode.BadRequest && (await oldInstall.Content.ReadAsStringAsync()).Contains("Message"), "stale install is rejected before connecting to SQL");
    var sourceInstall = await http.PostAsync("/CustomerSettings/InstallEntity", new FormUrlEncodedContent(new Dictionary<string, string> { ["name"] = "sales:SaleInvoice", ["version"] = version, ["__RequestVerificationToken"] = token }));
    Check(sourceInstall.StatusCode == HttpStatusCode.BadRequest, "sales-side install is rejected by the protected HTTP endpoint");
    var form = new Dictionary<string, string> { ["Version"] = version, ["__RequestVerificationToken"] = token };
    foreach (var pair in store.Read(true).Values) form["Values[" + pair.Key + "]"] = pair.Key == "SalesDatabaseName" ? "Baran_Fixture_B" : pair.Value;
    var save = await http.PostAsync("/CustomerSettings", new FormUrlEncodedContent(form));
    Check(save.StatusCode == HttpStatusCode.Redirect && values["SalesDatabaseName"] == "Baran_Fixture_B", "sales database name round-trips through the protected settings form");
    var stale = await http.GetAsync("/CustomerSettings/InstallationScript?version=" + version);
    Check(stale.StatusCode == HttpStatusCode.BadRequest, "old checklist cannot generate scripts after settings change");
    var updated = await http.GetAsync("/CustomerSettings/InstallationScript?version=" + store.Read().Version + "&name=Uv_CalcTaxpayer_Detail");
    Check((await updated.Content.ReadAsStringAsync()).Contains("Baran_Fixture_B"), "new settings immediately determine generated SQL");
    Console.WriteLine($"PASS: {checks} HTTP/Razor checks; no database or production configuration used.");
}
finally { await app.StopAsync(); }

public class UiContext : DispatchProxy
{
    protected override object? Invoke(MethodInfo? method, object?[]? args) => method?.Name == "GetStore"
        ? new List<DTOStore>() : throw new InvalidOperationException("Unexpected UI fixture database call.");
}
