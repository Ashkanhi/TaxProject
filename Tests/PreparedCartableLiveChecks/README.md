این ابزار روی داده‌های واقعیِ از قبل آماده‌شده، فهرست و ساخت مدل ارسال را با کد اصلی برنامه بررسی می‌کند. جاب آماده‌سازی را اجرا نمی‌کند، تنظیمات را ذخیره نمی‌کند و Send/Inquiry یا راه‌انداز و زمان‌بندی برنامه را فراخوانی نمی‌کند. قفل موقت نمونه‌های خوانده‌شده برای ارسال داخل TransactionScope برگشت می‌خورد. لاگ مدل‌ها فقط در حافظهٔ پردازش تست است.

پس از build در خروجی جدا از برنامهٔ در حال اجرا:

```powershell
dotnet PATH/PreparedCartableLiveChecks.dll --configuration E:/TaxGovermentService/TaxGovermentService/TaxWebAppCore8/appsettings.json --scope E:/TaxGovermentService/TaxGovermentService/output/modian-database/scope.json --report E:/TaxGovermentService/TaxGovermentService/output/database-usage-audit/prepared-cartable-live-csharp.json
```

مقصد از scope موجود خوانده می‌شود و ServiceType و نام دیتابیس فروش با تنظیمات واقعی تطبیق داده می‌شوند. گزارشی که فقط وجود دادهٔ آماده را تأیید می‌کند، تأیید پذیرش مالیاتی یا اتصال API نیست.
