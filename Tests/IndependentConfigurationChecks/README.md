این ابزار فقط وضعیت موجود را می‌خواند. `TaxConfigurationStore.Open` و Initialize فراخوانی نمی‌شوند؛ خواندن تنظیمات با متدهای SQL واقعی `ReadAll` و `ReadForActiveService` انجام می‌شود. هیچ دادهٔ نمونه‌ای جای تنظیمات مستقل قرار نمی‌گیرد و API خارجی فراخوانی نمی‌شود.

```powershell
dotnet run --project Tests/IndependentConfigurationChecks -- --configuration TaxWebAppCore8/appsettings.json --scope output/modian-database/scope.json --report output/database-usage-audit/independent-live-configuration.json
```

گزارش شامل وضعیت موجودیت‌ها، وابستگی‌ها و اختلاف ستون‌هاست؛ کلید API و مقادیر حساس نوشته نمی‌شوند. این بررسی گواه ارسال موفق صورتحساب نیست. ورودی اتصال برنامه به دیتابیس مستقل تغییر نمی‌کند؛ اتصال مقصد در همین فرایند از محدودهٔ بررسی‌شده انتخاب می‌شود.
