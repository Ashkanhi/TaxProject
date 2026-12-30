using Microsoft.AspNetCore.Mvc;
using System.Data.SqlClient;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.BI.Omid;
using Microsoft.Extensions.Options;

namespace TaxWebAppCore8.Controllers;

[SystemToolsPassword("customer")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class CustomerSettingsController(CustomerSettingsStore store) : Controller
{
    [HttpPost, ValidateAntiForgeryToken]
    public async Task<IActionResult> InstallEntity([FromServices] DatabaseInstallationService installation,
        string name, string version, CancellationToken ct)
    {
        if (!ModelState.IsValid) return BadRequest(new { Message = "نام موجودیت و نسخهٔ چک‌لیست معتبر نیست." });
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(120));
        try { return Json(await installation.InstallAsync(name, version, deadline.Token)); }
        catch (Exception ex) when (ex is InvalidOperationException or ArgumentException)
        { return BadRequest(new { Message = ex.Message }); }
        catch (SqlException ex)
        { return StatusCode(503, new { Message = $"نصب انجام نشد و تراکنش برگشت خورد؛ خطای SQL {ex.Number}. مجوز ساخت و وابستگی‌ها را بررسی کنید." }); }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { return StatusCode(503, new { Message = "مهلت نصب پایان یافت؛ وضعیت را دوباره بررسی کنید. تلاش مجدد، آبجکت موجود را تغییر نمی‌دهد." }); }
    }

    [HttpGet]
    public async Task<IActionResult> CheckInstallation([FromServices] DatabaseInstallationService installation, CancellationToken ct)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(60));
        try { return Json(await installation.CheckAsync(deadline.Token)); }
        catch (InvalidOperationException ex) { return BadRequest(new { Message = ex.Message }); }
        catch (SqlException) { return StatusCode(503, new { Message = "بررسی ساختار انجام نشد؛ اتصال مودیان و مجوز خواندن ساختار را بررسی کنید." }); }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { return StatusCode(503, new { Message = "مهلت بررسی پایان یافت؛ اتصال و قفل‌های دیتابیس را بررسی و دوباره تلاش کنید." }); }
    }

    [HttpGet]
    public IActionResult InstallationScript([FromServices] DatabaseInstallationService installation,
        string version, string? name, bool requiredOnly = false, bool download = false)
    {
        try
        {
            var sql = installation.Script(name, version, requiredOnly);
            if (!download) return Json(new { Sql = sql });
            return File(new System.Text.UTF8Encoding(true).GetPreamble().Concat(System.Text.Encoding.UTF8.GetBytes(sql)).ToArray(),
                "application/sql; charset=utf-8", (name ?? (requiredOnly ? "Install-Required-Taxpayers" : "Install-All-Taxpayers")) + ".sql");
        }
        catch (Exception ex) when (ex is InvalidOperationException or ArgumentException)
        { return BadRequest(new { Message = ex.Message }); }
    }

    [HttpGet]
    public IActionResult Index()
    {
        try
        {
            ViewData["InstallationPending"] = HttpContext?.RequestServices.GetService<DatabaseReadiness>()?.Message;
            return View(store.Read(includeSecrets: true));
        }
        catch (SqlException)
        {
            ViewData["Unavailable"] = true;
            ModelState.AddModelError("", "خواندن تنظیمات ممکن نیست؛ اتصال SQL Server و دسترسی به جدول TaxConfiguration را بررسی کنید.");
            return View(new CustomerSettingsForm());
        }
    }

    [HttpPost, ValidateAntiForgeryToken]
    public IActionResult Index(CustomerSettingsForm form)
    {
        List<string> errors;
        try
        {
            var runtime = HttpContext?.RequestServices.GetService<CustomerServiceRuntime>();
            var switchNow = runtime != null && (ServiceTypes.IsIndependentRimaCalculate(form.Values.GetValueOrDefault("ServiceType")) ||
                ServiceTypes.IsIndependentRimaCalculate(TaxServiceAndApp.BI.BMain.SrvInfo?.ServiceType));
            TaxServiceAndApp.Models.SharedDTO.DTOServerInfo? candidate = null;
            if (switchNow && HttpContext.RequestServices.GetService<OmidInquiryQueue>()?.HasPending == true)
                errors = ["ابتدا منتظر تکمیل استعلام‌های امید بمانید و سپس نوع سرویس را تغییر دهید."];
            else
                errors = ModelState.IsValid ? store.Save(form, switchNow ? settings => candidate = runtime!.Prepare(settings) : null)
                    : ["اطلاعات فرم معتبر نیست."];
            if (errors.Count == 0)
            {
                if (candidate != null)
                {
                    runtime!.Apply(candidate);
                    TempData["CustomerSettingsSaved"] = "تنظیمات ذخیره و اعمال شد؛ پنل ارسال با نوع سرویس انتخاب‌شده آماده است.";
                }
                else TempData["CustomerSettingsSaved"] = "تنظیمات ذخیره شد. برای اعمال تغییرات، برنامه را راه‌اندازی مجدد کنید.";
                return RedirectToAction(nameof(Index));
            }
        }
        catch (SqlException)
        { errors = ["ذخیره تنظیمات ممکن نشد؛ اتصال SQL Server و دسترسی نوشتن در جدول TaxConfiguration را بررسی کنید."]; }
        catch (InvalidOperationException ex)
        { errors = ["تنظیمات اعمال نشد: " + ex.Message]; }
        // Values are only displayed on this password-protected, non-cacheable page.
        ModelState.Clear();
        foreach (var error in errors) ModelState.AddModelError("", error);
        return View(form);
    }

    [HttpPost, ValidateAntiForgeryToken]
    [ActionName("TestOmid")]
    public async Task<IActionResult> TestOmidAsync(CustomerSettingsForm form, [FromServices] IHttpClientFactory clients, CancellationToken cancellationToken)
    {
        if (!ModelState.IsValid || form.Values.GetValueOrDefault("ServiceType") != "Omid")
            return BadRequest(new { Success = false, Message = "برای تست ارتباط امید، سرویس امید را انتخاب کنید و اطلاعات آن را وارد کنید." });
        try
        {
            var saved = store.Read(includeSecrets: true);
            if (saved.Version != form.Version)
                return Conflict(new { Success = false, Message = "تنظیمات تغییر کرده است؛ صفحه را دوباره باز کنید." });
            var config = OmidSettingsConnectionTest.BuildConfig(form.Values, saved.Values);
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            deadline.CancelAfter(TimeSpan.FromSeconds(20));
            using var http = clients.CreateClient(OmidSettingsConnectionTest.ClientName);
            var client = new OmidApiClient(http, Options.Create(config));
            await client.LoginAsync(deadline.Token);
            return Json(new { Success = true, Message = "ارتباط و ورود به امید با مقادیر فعلی فرم موفق بود. برای استفاده در ارسال، تغییرات را ذخیره و برنامه را مجدد اجرا کنید." });
        }
        catch (OmidSettingsValidationException ex)
        { return BadRequest(new { Success = false, Message = ex.Message }); }
        catch (OmidApiException ex)
        {
            var message = ex.StatusCode switch
            {
                System.Net.HttpStatusCode.Unauthorized or System.Net.HttpStatusCode.Forbidden => "امید درخواست ورود را نپذیرفت؛ کلیدها، نام کاربری و رمز عبور را بررسی کنید.",
                System.Net.HttpStatusCode.TooManyRequests => "تعداد درخواست‌ها به امید زیاد است؛ کمی بعد دوباره تست کنید.",
                System.Net.HttpStatusCode.NotFound => "مسیر ورود به امید پیدا نشد؛ آدرس سرویس را بررسی کنید.",
                _ => "امید پاسخ ناموفق داد؛ اطلاعات ورود و کلیدها را بررسی کنید یا کمی بعد دوباره تلاش کنید."
            };
            return Json(new { Success = false, Message = message });
        }
        catch (HttpRequestException)
        { return Json(new { Success = false, Message = "ارتباط با امید برقرار نشد؛ آدرس سرویس، اتصال شبکه و گواهی سرور را بررسی کنید." }); }
        catch (OperationCanceledException)
        { return Json(new { Success = false, Message = "مهلت تست ارتباط با امید پایان یافت؛ دوباره تلاش کنید." }); }
        catch (Exception ex) when (ex is Newtonsoft.Json.JsonException or InvalidOperationException or System.Security.Cryptography.CryptographicException or ArgumentException or FormatException)
        { return Json(new { Success = false, Message = "ورود به امید تأیید نشد؛ پاسخ معتبر یا توکن ورود دریافت نشد. تنظیمات و کلیدهای امید را بررسی کنید." }); }
        catch (SqlException)
        { return Json(new { Success = false, Message = "خواندن تنظیمات ذخیره‌شده ممکن نیست؛ صفحه را دوباره باز کنید." }); }
    }

}
