```powershell
dotnet run --project Tests/IndependentPreparedCartableChecks -- --configuration E:/TaxGovermentService/TaxGovermentService/TaxWebAppCore8/appsettings.json
```

فقط دو دیتابیس با پیشوند `Codex_Prepared_` ساخته و در finally حذف می‌شوند. SQL واقعی آماده‌سازی، جدول‌های رابطه‌ای، ویوهای فهرست/سابقه و SP خواندن آماده آزمایش می‌شوند. هیچ API خارجی فراخوانی نمی‌شود.

پوشش: پیش‌نمایش، آماده‌سازی، حفظ سوابق، نسخهٔ ثابت ارسال، عدم محاسبه در خواندن، نبود JSON، دادهٔ ناقص، تاریخ فروش عمده، rollback، هم‌زمانی، ورودی UI و ممنوعیت اجرای کلاسیک.
