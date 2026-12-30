using System.Data.SqlClient;
using System.Net;
using ClsTools.Logger;
using Microsoft.AspNetCore.Mvc;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Models;

namespace TaxWebAppCore8.Controllers;

[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[SystemToolsPassword("logs")]
public sealed class SystemLogsController(SystemLogSettingsStore settings, SystemLogReader reader) : Controller
{
    private bool IsLocal => HttpContext.Connection.RemoteIpAddress is { } address && IPAddress.IsLoopback(address);

    [HttpGet]
    public IActionResult Index(string? fileName, string? level)
    {
        if (!IsLocal) return StatusCode(403);
        if (!SystemLogReader.ValidLevel(level)) return BadRequest("نوع لاگ معتبر نیست.");
        SystemLogsPageModel model;
        try { model = reader.Read(fileName, level); }
        catch (ArgumentException) { return BadRequest("فایل لاگ معتبر نیست."); }
        try
        {
            var saved = settings.Read();
            model.RegistrationMode = saved.Mode;
            model.SettingsVersion = saved.Version;
        }
        catch (SqlException)
        {
            model.SettingsAvailable = false;
            model.RegistrationMode = NPSLogger.RegistrationMode.ToString();
            ModelState.AddModelError("", "خواندن تنظیم ثبت لاگ ممکن نیست؛ اتصال دیتابیس تنظیمات را بررسی کنید.");
        }
        return View(model);
    }

    [HttpPost, ValidateAntiForgeryToken]
    public IActionResult SaveSettings(string? mode, string? version, string? fileName, string? level)
    {
        if (!IsLocal) return StatusCode(403);
        if (!ModelState.IsValid || mode is not ("All" or "ErrorsOnly") || string.IsNullOrEmpty(version))
            TempData["SystemLogsError"] = "تنظیم ثبت لاگ معتبر نیست؛ صفحه را دوباره باز کنید.";
        else
        {
            try
            {
                if (settings.TrySave(version, mode))
                    TempData["SystemLogsSaved"] = "تنظیم ثبت لاگ ذخیره شد و همین حالا اعمال شد.";
                else TempData["SystemLogsError"] = "تنظیمات تغییر کرده است؛ صفحه را دوباره باز کنید و دوباره ذخیره کنید.";
            }
            catch (SqlException)
            { TempData["SystemLogsError"] = "ذخیره تنظیم ثبت لاگ ممکن نشد؛ اتصال دیتابیس و مجوز نوشتن را بررسی کنید."; }
        }
        return RedirectToAction(nameof(Index), new { fileName, level = SystemLogReader.ValidLevel(level) ? level : "" });
    }
}
