ورودی فعلی این پروژه مجموعهٔ IndependentPreparedCartableChecks را اجرا می‌کند. Program.cs قبلی برای مرجع حفظ شده اما در build فعلی کامپایل نمی‌شود؛ قرارداد قبلیِ کپی خلاصه به TaxHistory با آماده‌سازی سربرگ و اقلام جایگزین شده است.

```powershell
dotnet run --project Tests/IndependentWorkflowChecks -- --configuration E:/TaxGovermentService/TaxGovermentService/TaxWebAppCore8/appsettings.json
```

فقط دو دیتابیس موقت با پیشوند `Codex_Workflow_` ساخته و در finally حذف می‌شوند. تست‌ها از کد واقعی `IndependentRimaWorkflow` و SQL واقعی بارگذاری استفاده می‌کنند. تاریخ و فروشگاه، تکرار، حفظ مبالغ/شماره‌مرجع/وضعیت قبلی، ممنوعیت اجرای کلاسیک، نبود نگاشت، rollback و بارگذاری هم‌زمان بررسی می‌شوند. هیچ API خارجی فراخوانی نمی‌شود.
