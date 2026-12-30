# نقش ویوها در ارسال، استعلام و کارتابل

محدوده: کل سورس موجود، همه حالت‌های سرویس پروژه فعلی، و تفکیک سورس قدیمی. تعاریف و وابستگی‌های دو دیتابیس مجدداً فقط با SELECT خوانده شدند. هیچ سرویس ارسال/استعلام یا SP تغییردهنده داده اجرا نشده است.

| ویو | طبقه‌بندی | نقش در ارسال | نقش در استعلام |
|---|---|---|---|
| dbo.UV_TaxInfo_BulkSale | لازم در فرآیند فعلی | بله؛ وابستگی SP فعلی | خیر؛ برای درخواست استعلام مستقیماً خوانده نمی‌شود |
| dbo.vw_TaxGovermentInvoiceHeaderForShow | لازم در فرآیند فعلی | بله؛ کارتابل و انتخاب فاکتور | بله؛ کارتابل و استعلام فهرستی/انتخابی |
| dbo.vwTaxHistory | لازم در بعضی مسیرهای استعلام | خیر؛ مسیر ارسال مستقیماً به آن وابسته نیست | بله؛ استعلام تکی Tax، NewTax و Rima |
| dbo.CustomerView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.ItemDepartmentAssignmentView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.ThirdPartyView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.SupplierView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.EmployeeView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.CompanyView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.PersonView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.DictionaryView | وابستگی لازم در باران | بله؛ غیرمستقیم | خیر؛ وابستگی خواندن فاکتور برای ارسال |
| dbo.UV_TissInfo | سورس قدیمی / مسیر غیرفعال | در مسیر اصلی فعلی خیر؛ در سورس قدیمی بله | در مسیر اصلی فعلی خیر |
| dbo.Uv_TissInvoice | سورس قدیمی / مسیر غیرفعال | در مسیر اصلی فعلی خیر؛ در سورس قدیمی بله | در مسیر اصلی فعلی خیر |
| dbo.UV_TaxInfo | بدون استفاده در فرآیند اصلی سورس | خیر؛ فراخوانی اجرایی پیدا نشد | خیر؛ فراخوانی اجرایی پیدا نشد |
| dbo.Uv_TaxInvoice | بدون استفاده در فرآیند اصلی سورس | خیر؛ فراخوانی اجرایی پیدا نشد | خیر؛ فراخوانی اجرایی پیدا نشد |
| dbo.UV_TaxSaleInvocie | بدون استفاده در فرآیند اصلی سورس | خیر؛ فراخوانی اجرایی پیدا نشد | خیر؛ فراخوانی اجرایی پیدا نشد |
| dbo.vwTaxSendHistory | بدون استفاده در فرآیند اصلی سورس | خیر؛ فراخوانی اجرایی پیدا نشد | خیر؛ فراخوانی اجرایی پیدا نشد |
| dbo.UV_TaxInfoOld | بدون استفاده در فرآیند اصلی سورس | خیر؛ فراخوانی اجرایی پیدا نشد | خیر؛ فراخوانی اجرایی پیدا نشد |
| dbo.Uv_TaxInvoiceOld | بدون استفاده در فرآیند اصلی سورس | خیر؛ فراخوانی اجرایی پیدا نشد | خیر؛ فراخوانی اجرایی پیدا نشد |

## مسیرهای احرازشده در کد

- ارسال تکی و ارسال دسته‌ای فعلی: سرویس → GetLastInvoiceForSend → Usp_TaxCartable_DetailInfo → CustomerView + ItemDepartmentAssignmentView + UV_TaxInfo_BulkSale و وابستگی‌های باران.
- کارتابل و استعلام فهرستی: GetAllInvoice → vw_TaxGovermentInvoiceHeaderForShow؛ شماره مرجع از نتیجه فهرست به API استعلام داده می‌شود.
- استعلام تکی در Tax، NewTax و Rima: GetTaxHistory → vwTaxHistory → شماره مرجع → API استعلام.
- مسیر فعلی نمایش جزئیات BMain.GetAllTissInfoItems به GetAllTissInfoItemsFromDetailInfo و SP فعلی می‌رود؛ نام DTO_UV_TissInfo به‌تنهایی خواندن ویوی UV_TissInfo را ثابت نمی‌کند.
- متدهای قدیمی GetGroupingInvoice/SendGroupInvoices2 در پروژه فعلی هم حفظ شده‌اند، اما ورودی‌های جاری ارسال دسته‌ای از SendGroupInvoicesForGroupingAsync و خواندن فاکتور در مسیر فعلی استفاده می‌کنند.

## اختلاف موجود در دیتابیس‌ها

vwTaxHistory در Taxpayers_ِDB موجود است و در RWP_Sale_DB_Bakhshi وجود ندارد، با اینکه مسیرهای استعلام تکی بالا به آن ارجاع دارند. این گزارش اختلاف کد/ساختار را ثبت می‌کند؛ تغییری اعمال نشده است.

## شواهد هر ویو

### dbo.UV_TaxInfo_BulkSale

بخش فروش عمده در SP خواندن فاکتور؛ این ویو در UNION ALL نسخه فعلی SP ارجاع دارد.

- TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:79
- TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:105
- dbo.Usp_TaxCartable_DetailInfo → dbo.UV_TaxInfo_BulkSale (تعریف زنده هر دو دیتابیس، خط 390)

### dbo.vw_TaxGovermentInvoiceHeaderForShow

فهرست فاکتورها و وضعیت‌ها؛ استعلام RimaCalculate و Tis نیز از همین فهرست شماره مرجع می‌گیرند.

- TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:483
- TaxWebAppCore8/Controllers/RimaCalculateController.cs:185
- TaxWebAppCore8/Controllers/RimaCalculateController.cs:214
- TaxWebAppCore8/BI/RimaServiceCalculateMethod.cs:1018
- TaxWebAppCore8/BI/TissService.cs:305
- TaxWebAppCore8/Controllers/OmidInquiryController.cs:237

### dbo.vwTaxHistory

DBBridge.GetTaxHistory شماره مرجع را از این ویو می‌گیرد. مسیر فعلی RimaCalculate از کارتابل استفاده می‌کند.

- TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:648
- TaxWebAppCore8/BI/TaxService.cs:480
- TaxWebAppCore8/BI/RimaService.cs:484
- TaxWebAppCore8/BI/NewTax/NewTaxService.cs:84

### dbo.CustomerView

اطلاعات مشتری در SP فعلی و ویوی فروش عمده

- از dbo.Usp_TaxCartable_DetailInfo
- RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo
- Taxpayers_ِDB.dbo.Usp_TaxCartable_DetailInfo

### dbo.ItemDepartmentAssignmentView

گروه کالا و نرخ مالیات در SP فعلی و فروش عمده

- از dbo.Usp_TaxCartable_DetailInfo
- RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo
- Taxpayers_ِDB.dbo.Usp_TaxCartable_DetailInfo

### dbo.ThirdPartyView

طرف حساب فروش عمده

- از dbo.UV_TaxInfo_BulkSale
- RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale
- Taxpayers_ِDB.dbo.UV_TaxInfo_BulkSale

### dbo.SupplierView

تأمین‌کننده در فروش عمده

- از dbo.UV_TaxInfo_BulkSale
- RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale
- Taxpayers_ِDB.dbo.UV_TaxInfo_BulkSale

### dbo.EmployeeView

کارمند/طرف حساب در فروش عمده

- از dbo.UV_TaxInfo_BulkSale
- RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale
- Taxpayers_ِDB.dbo.UV_TaxInfo_BulkSale

### dbo.CompanyView

وابستگی داخلی ThirdPartyView

- از dbo.ThirdPartyView
- RWP_Sale_DB_Bakhshi.dbo.ThirdPartyView

### dbo.PersonView

وابستگی داخلی ThirdPartyView

- از dbo.ThirdPartyView
- RWP_Sale_DB_Bakhshi.dbo.ThirdPartyView

### dbo.DictionaryView

وابستگی داخلی EmployeeView و SupplierView

- از dbo.EmployeeView
- RWP_Sale_DB_Bakhshi.dbo.EmployeeView

### dbo.UV_TissInfo

TaxServiceAndApp → TaxGovermentGetInvoiceDetailForSend → UV_TissInfo → Uv_TissInvoice. متد مستقیم DBBridge.GetAllTissInfoItems نیز حفظ شده، ولی BMain فعلی متد FromDetailInfo را صدا می‌زند.

- TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:288
- TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:309
- TaxWebAppCore8/BI/BMain.cs:202
- TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:621

### dbo.Uv_TissInvoice

TaxServiceAndApp → TaxGovermentGetInvoiceDetailForSend → UV_TissInfo → Uv_TissInvoice. متد مستقیم DBBridge.GetAllTissInfoItems نیز حفظ شده، ولی BMain فعلی متد FromDetailInfo را صدا می‌زند.

- TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:288
- TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:309
- TaxWebAppCore8/BI/BMain.cs:202
- TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:621

### dbo.UV_TaxInfo

فقط مدل/DbSet/نگاشت وجود دارد.

- TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:770 (DbSet<UV_TaxInfo>)

### dbo.Uv_TaxInvoice

فقط مدل/DbSet/نگاشت وجود دارد.

- TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:772 (DbSet<Uv_TaxInvoice>)

### dbo.UV_TaxSaleInvocie

فقط مدل/DbSet/نگاشت وجود دارد.

- TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:773 (DbSet<UV_TaxSaleInvocie>)

### dbo.vwTaxSendHistory

فقط مدل/DbSet/نگاشت وجود دارد.

- TaxWebAppCore8/Models/SharedDTO/BaranDB/vwTaxSendHistory.cs:9 (vwTaxSendHistory)
- TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:764 (DbSet<vwTaxSendHistory>)

### dbo.UV_TaxInfoOld

در سورس اجرایی ارجاعی پیدا نشد.


### dbo.Uv_TaxInvoiceOld

در سورس اجرایی ارجاعی پیدا نشد.


## حدود نتیجه

«لازم» یعنی وابستگی نسخه فعلی کد و SQL برای مسیر توضیح‌داده‌شده، نه ضرورت یکسان برای همه انواع سرویس و عملیات. نتیجه از بررسی ایستا و متادیتا است؛ ارسال واقعی یا استعلام واقعی برای آزمایش اجرا نشد.
«بدون استفاده» درباره فرآیندهای این سورس است. تعدادی از ویوهای بدون فراخوانی در SPها و اسکریپت‌های قدیمی ارجاع دارند؛ پیش از هر حذف باید مصرف‌کنندگان بیرونی و Jobها نیز بررسی شوند.
ویوهای باران لازم است در منبع فروش حفظ شوند؛ در حالت مستقل، وابستگی‌های مبدأ از دیتابیس باران خوانده می‌شوند و الزاماً نیازی به کپی کردن این هشت ویو در دیتابیس مستقل نیست.
