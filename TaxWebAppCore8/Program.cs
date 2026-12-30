using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.SignalR;
using Microsoft.Extensions.DependencyInjection;
using Quartz;
using System.Threading.RateLimiting;
using TaxServiceAndApp.BI;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.BI.MessagingService;
using TaxWebAppCore8.BI.Omid;
using TaxWebAppCore8.Models.DBContextMedels;
using TaxWebAppCore8.Models.SharedDTO.BaranDB;

var builder = WebApplication.CreateBuilder(args);
builder.Services.AddDistributedMemoryCache();
builder.Services.AddSingleton<SystemToolsAccess>();
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    options.OnRejected = async (context, cancellationToken) =>
        await context.HttpContext.Response.WriteAsync("تلاش‌های ورود بیش از حد مجاز است؛ یک دقیقه بعد دوباره تلاش کنید.", cancellationToken);
    options.AddPolicy("SystemToolsLogin", context =>
        RateLimitPartition.GetFixedWindowLimiter(
            context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
            _ => new FixedWindowRateLimiterOptions
            {
                PermitLimit = 10,
                Window = TimeSpan.FromMinutes(1),
                QueueLimit = 0
            }));
});

// تعیین مسیر فایل‌های موردنیاز سرویس‌های فعلی.
BMain.ServerResourcesPath = Path.Combine(
    AppContext.BaseDirectory,
    "Resources");

// اتصال اصلی تنظیمات و مودیان؛ حالت مستقل یک اتصال خواندن جدا برای فروش دارد.
var customerSettings = TaxConfigurationStore.Open(
    builder.Configuration.GetConnectionString("TaxConfiguration"),
    BMain.ServerResourcesPath);
builder.Services.AddSingleton(customerSettings);
builder.Services.AddSingleton<DatabaseInstallationService>();
var databaseReadiness = new DatabaseReadiness();
builder.Services.AddSingleton(databaseReadiness);
builder.Services.AddSingleton<CustomerServiceRuntime>();
var systemLogSettings = new SystemLogSettingsStore(customerSettings);
_ = systemLogSettings.Read();
builder.Services.AddSingleton(systemLogSettings);
builder.Services.AddSingleton(new SystemLogReader(Path.Combine(
    Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "ArghamFinanceCompany", "Logs")));
var customer = customerSettings.LoadServerInfo();
BMain.SrvInfo = customer;
try
{
    IndependentRimaDatabase.ConfigureSelectedService(customer, builder.Configuration);
    IndependentRimaDatabase.ValidateLayout(customer);
    _ = new BMain(customer);
}
catch (Exception ex) when (ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType) &&
    (ex is InvalidOperationException or System.Data.SqlClient.SqlException))
{
    // Keep settings/install instructions available; financial routes and the
    // nightly invoice job remain blocked until a successful restart.
    databaseReadiness.Message = "آماده‌سازی دیتابیس مستقل کامل نیست. نام باران و چک‌لیست نصب را در تنظیمات بررسی کنید؛ پس از تکمیل نصب، برنامه را راه‌اندازی مجدد کنید.";
}
if (databaseReadiness.Ready)
    DatabaseStartupInitializer.EnsureRequiredObjects(BMain.SrvInfo.DBConn, BMain.SrvInfo.ServiceType);

// ثبت کنترلرها و Viewها و فعال‌سازی کامپایل Razor در زمان اجرا.
// نام خصوصیات در پاسخ JSON بدون تغییر باقی می‌ماند.
builder.Services
    .AddControllersWithViews()
    .AddRazorRuntimeCompilation()
    .AddJsonOptions(options =>
    {
        options.JsonSerializerOptions.PropertyNamingPolicy = null;
    });

// ثبت SignalR برای ارتباط لحظه‌ای با مرورگر.
builder.Services.AddSignalR();

// فراهم‌کردن دسترسی سرویس‌ها به درخواست HTTP جاری.
builder.Services.AddHttpContextAccessor();

// خواندن تنظیمات ایمیل و ثبت سرویس ارسال ایمیل.
builder.Services.Configure<SmtpSettings>(
    builder.Configuration.GetSection("SmtpSettings"));

builder.Services.AddTransient<IEmailSender, EmailSender>();

// ارسال، استعلام و تست ارتباط امید همگی از تنظیمات همین مشتری استفاده می‌کنند.
builder.Services.AddCustomerOmidConfiguration(BMain.SrvInfo, () => BMain.SrvInfo);

// A separate client tests the unsaved form without changing the active invoice client.
builder.Services.AddHttpClient(OmidSettingsConnectionTest.ClientName)
    .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler
    {
        UseProxy = false,
        AllowAutoRedirect = false
    });

// درخواست‌های امید را بدون پروکسیِ سیستم ارسال می‌کنیم.
// این تنظیم فقط روی OmidApiClient اثر دارد.
builder.Services
    .AddHttpClient<OmidApiClient>()
    .ConfigurePrimaryHttpMessageHandler(() => new System.Net.Http.HttpClientHandler
    {
        UseProxy = false
    });

// اجرای استعلام امید مستقل از درخواست مرورگر و بدون ارسال مجدد صورتحساب.
builder.Services.AddOmidInquiryProcessing(BMain.SrvInfo);

// ثبت کارهای زمان‌بندی‌شده برنامه.
builder.Services.AddQuartz(q =>
{
    q.UseMicrosoftDependencyInjectionJobFactory();

    // اجرای کار ارسال ایمیل، هر دوشنبه ساعت ۱۲ ظهر.
    var emailJobKey = new JobKey("MonthlyEmailJob");

    q.AddJob<MonthlyEmailJob>(opts =>
        opts.WithIdentity(emailJobKey));

    q.AddTrigger(opts => opts
        .ForJob(emailJobKey)
        .WithIdentity("WeeklyEmailTrigger")
        .WithCronSchedule("0 0 12 ? * MON *"));

    // اجرای کار روزانه در ساعت ۶ صبح.
    // این ساعت مطابق عبارت Cron موجود در کد قبلی است.
    var nightlyJobKey = new JobKey("NightlyJob");

    if (databaseReadiness.Ready)
    {
    q.AddJob<NightlyJob>(opts =>
        opts.WithIdentity(nightlyJobKey));

    q.AddTrigger(opts => opts
        .ForJob(nightlyJobKey)
        .WithIdentity("NightlyJob-trigger")
        .WithCronSchedule("0 0 6 * * ?"));
    }
});

// اجرای Quartz همراه برنامه.
// هنگام توقف برنامه، منتظر پایان کارهای در حال اجرا می‌ماند.
builder.Services.AddQuartzHostedService(options =>
{
    options.WaitForJobsToComplete = true;
});

// ثبت Session با زمان انقضای ۳۰ دقیقه عدم فعالیت.
// این مقدار، همان مقدار مؤثر ثبت دوم در کد قبلی است.
builder.Services.AddSession(options =>
{
    options.IdleTimeout = TimeSpan.FromMinutes(30);
    options.Cookie.HttpOnly = true;
    options.Cookie.IsEssential = true;
    options.Cookie.SameSite = SameSiteMode.Lax;
});

// ساخت برنامه پس از تکمیل ثبت سرویس‌ها.
var app = builder.Build();

// تنظیم مدیریت خطا و HSTS در محیط عملیاتی.
if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Home/Error");
    app.UseHsts();
}

// هدایت درخواست‌های HTTP به HTTPS و ارائه فایل‌های ثابت.
app.UseHttpsRedirection();
app.UseStaticFiles();

// تعیین مسیر درخواست قبل از اجرای احراز هویت و مجوزها.
app.UseRouting();
app.Use(async (context, next) =>
{
    // SignalR connections remain open and only carry notifications; do not hold a runtime lease for them.
    if (context.Request.Path.StartsWithSegments("/RequestsHub")) { await next(context); return; }
    var savingSettings = HttpMethods.IsPost(context.Request.Method) &&
        string.Equals(context.GetRouteValue("controller")?.ToString(), "CustomerSettings", StringComparison.OrdinalIgnoreCase) &&
        string.Equals(context.GetRouteValue("action")?.ToString(), "Index", StringComparison.OrdinalIgnoreCase);
    using var lease = await ServiceRuntimeGate.Shared.EnterAsync(savingSettings, context.RequestAborted);
    await next(context);
});
app.UseRateLimiter();

// اجرای احراز هویت و بررسی مجوز دسترسی.
app.UseAuthentication();
app.UseAuthorization();

// فعال‌سازی Session پیش از اجرای کنترلرها.
app.UseSession();

app.Use(async (context, next) =>
{
    if (!databaseReadiness.Ready)
    {
        var controller = context.GetRouteValue("controller")?.ToString();
        if (controller is not ("CustomerSettings" or "SystemTools" or "SystemLogs" or "TaxItemImport") &&
            !(controller == "Home" && context.GetRouteValue("action")?.ToString() == "Error"))
        {
            if (HttpMethods.IsGet(context.Request.Method)) context.Response.Redirect("/CustomerSettings");
            else
            {
                context.Response.StatusCode = StatusCodes.Status503ServiceUnavailable;
                await context.Response.WriteAsJsonAsync(new { Message = databaseReadiness.Message });
            }
            return;
        }
    }
    await next(context);
});

// نگاشت کنترلرهایی که مسیر را با Attribute تعریف کرده‌اند.
app.MapControllers();

// مسیر پیش‌فرض صفحات برنامه.
app.MapControllerRoute(
    name: "default",
    pattern: "{controller=Home}/{action=Index}/");

// مسیر ارتباط SignalR.
app.MapHub<RequestsHub>("/RequestsHub");

// قراردادن ابزار ارسال پیام SignalR در اختیار منطق فعلی برنامه.
BMain._hubContext =
    app.Services.GetRequiredService<IHubContext<RequestsHub>>();

// شروع اجرای برنامه.
app.Run();
