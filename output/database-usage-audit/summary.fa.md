# جدول استفاده از آبجکت‌های دیتابیس در کل سورس موجود

این گزارش فقط بررسی است. کد، اتصال برنامه، داده‌ها و ساختار هیچ دیتابیسی تغییر نکرده‌اند.

323 فایل C# در همهٔ پروژه‌های موجود، اسکریپت‌های SQL، مدل‌ها، DbSetها، فراخوانی‌های SQL و وابستگی‌های متادیتای دو دیتابیس بررسی شدند. نام یکسان در دو دیتابیس یک ردیف منطقی است.

| دسته | تعداد |
|---|---:|
| ارجاع مستقیم / غیرمستقیم در مسیرهای برنامه فعلی | 59 |
| ارجاع در سورس قدیمی / جانبی | 6 |
| نیازمند بازبینی مسیر فراخوانی | 3 |
| استفاده اجرایی پیدا نشد؛ مدل، ثابت، اسکریپت یا بدون ردپا | 579 |
| فقط تست | 1 |

مجموع: 648 آبجکت؛ 92 مورد دارای ردپا یا مرتبط با مودیان. 1492 ردیف قید/کلید/ایندکس جداگانه در infrastructure.csv آمده است.

«برنامه فعلی» یعنی مسیر قابل دسترسی در سورس پروژهٔ اصلی در تمام حالت‌های سرویس؛ به معنای اجرای واقعی در تنظیمات فعلی نیست. «بدون ردپا» نیز به معنای بلااستفاده بودن در نرم‌افزار فروش باران، Jobها یا برنامه‌های بیرونی نیست.

## جدول آبجکت‌های مرتبط و دارای ردپا

| آبجکت | نوع / پایگاه | وضعیت | محل موجود | شاهد |
|---|---|---|---|---|
| dbo.OmidApiAttemptLog | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/Omid/OmidSubmissionStore.cs:209 — OmidSubmissionStore.LogAttemptErrorAsync [data]؛ TaxWebAppCore8/BI/Omid/OmidDashboardService.cs:46 — OmidDashboardService.ReadAsync [data] |
| dbo.OmidInvoiceSubmission | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/Omid/OmidSubmissionStore.cs:46 — OmidSubmissionStore.GetAsync [data]؛ TaxWebAppCore8/BI/Omid/OmidSubmissionStore.cs:91 — OmidSubmissionStore.GetSubmittedInvoiceIdsAsync [data] |
| dbo.RimaCancellationEvent | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | در دو دیتابیس پیدا نشد | TaxWebAppCore8/BI/RimaCancellationStore.cs:71 — RimaCancellationStore.ReserveAsync [data]؛ TaxWebAppCore8/BI/RimaCancellationStore.cs:102 — RimaCancellationStore.RecordAsync [data] |
| dbo.RimaInvoiceCancellation | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | در دو دیتابیس پیدا نشد | TaxWebAppCore8/BI/RimaCancellationStore.cs:46 — RimaCancellationStore.ListAsync [data]؛ TaxWebAppCore8/BI/RimaCancellationStore.cs:61 — RimaCancellationStore.ReadOneAsync [data] |
| dbo.Store | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi | TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:678 — DBBridge.GetStore [data] |
| dbo.TaxConfiguration | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/TaxConfigurationStore.cs:113 — TaxConfigurationStore.UpdateSettingTypes [data]؛ TaxWebAppCore8/BI/TaxConfigurationStore.cs:130 — TaxConfigurationStore.ReadKeys [data] |
| dbo.TaxGovermentGetInvoiceDetailForShow | SP / SQL Server | استفاده مستقیم در برنامه فعلی | در دو دیتابیس پیدا نشد | TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:705 — DBBridge.GetInvoice [execute] |
| dbo.TaxGovermentGetListInvoiceHeaderForShow | SP / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:703 — DBBridge.GetInvoice [execute] |
| dbo.TaxGovermentInvoiceFinal | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/TissService.cs:1280 — TissServise.SendGroupInvoicesForGroupingAsync [EF read]؛ TaxWebAppCore8/BI/TaxService.cs:1434 — TaxService.SendGroupInvoicesForGroupingAsync [EF read] |
| dbo.TaxGovermentInvoiceFinalInsertUpdate | SP / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/NewTax/NewTaxStateStore.cs:24 — NewTaxStateStore.SaveSentAsync [execute]؛ TaxWebAppCore8/BI/NewTax/NewTaxStateStore.cs:49 — NewTaxStateStore.SaveInquiryAsync [execute] |
| dbo.TaxGovermentInvoiceInfo | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/TissService.cs:1279 — TissServise.SendGroupInvoicesForGroupingAsync [EF read]؛ TaxWebAppCore8/BI/TaxService.cs:1433 — TaxService.SendGroupInvoicesForGroupingAsync [EF read] |
| dbo.TaxGovermentSaveInvoiceInsert | SP / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/NewTax/NewTaxStateStore.cs:22 — NewTaxStateStore.SaveSentAsync [execute]؛ TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:453 — DBBridge.CreateSaveInvoiceResult [execute] |
| dbo.TaxGovermentSaveInvoiceLogInsert | SP / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:805 — DBBridge.SaveInvoiceInquiryLog [execute]؛ TaxWebAppCore8/BI/NewTax/NewTaxStateStore.cs:43 — NewTaxStateStore.SaveInquiryAsync [execute] |
| dbo.tEntityComments | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/BGeneral.cs:25 — BGeneral.GetEntityCommentByIDAsync [EF read]؛ TaxWebAppCore8/BI/BGeneral.cs:30 — BGeneral.GetEntityCommentByIDAsync [EF read] |
| dbo.tErrorsOfLog | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/TissService.cs:663 — TissServise.HandleFailedAsync [EF write]؛ TaxWebAppCore8/BI/TaxService.cs:1121 — TaxService.HandleFailedAsync [EF write] |
| dbo.tSendInvoiceTaxTissLog | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/TissService.cs:520 — TissServise.HandleSuccessAsync [EF read]؛ TaxWebAppCore8/BI/TissService.cs:527 — TissServise.HandleSuccessAsync [EF write] |
| dbo.tTaxHistoryStateParallel | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/TissService.cs:434 — TissServise.GetInvoiceStatusByReferenceListEnhanced [EF read]؛ TaxWebAppCore8/BI/TissService.cs:448 — TissServise.GetInvoiceStatusByReferenceListEnhanced [EF write] |
| dbo.tTisTaxErrorType | جدول / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/BI/TissService.cs:635 — TissServise.HandleFailedAsync [EF read]؛ TaxWebAppCore8/BI/TissService.cs:647 — TissServise.HandleFailedAsync [EF write] |
| dbo.Usp_TaxCartable_DetailInfo | SP / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:79 — DBBridge.GetLastInvoiceForSend [execute]؛ TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:105 — DBBridge.GetLastInvoiceForSend [execute] |
| dbo.vw_TaxGovermentInvoiceHeaderForShow | ویو / SQL Server | استفاده مستقیم در برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Controllers/RimaCancellationController.cs:36 — RimaCancellationController.Candidates [EF read]؛ TaxWebAppCore8/Controllers/RimaCancellationController.cs:169 — RimaCancellationController.OriginalAsync [EF read] |
| dbo.vwTaxHistory | ویو / SQL Server | استفاده مستقیم در برنامه فعلی | Taxpayers_ِDB | TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:648 — DBBridge.GetTaxHistory [EF read] |
| dbo.Address | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.Company | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.CompanyNameTranslations | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.CompanyView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.ThirdPartyView؛ RWP_Sale_DB_Bakhshi.dbo.ThirdPartyView |
| dbo.ConvertToGregorianDate | تابع / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.TaxGovermentGetListInvoiceHeaderForShow؛ RWP_Sale_DB_Bakhshi.dbo.TaxGovermentGetListInvoiceHeaderForShow |
| dbo.Customer | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.CustomerView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.Department | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.DetailAccount | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.SupplierView؛ RWP_Sale_DB_Bakhshi.dbo.SupplierView |
| dbo.Dictionary | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.DictionaryView؛ RWP_Sale_DB_Bakhshi.dbo.DictionaryView |
| dbo.DictionaryTranslations | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.DictionaryView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.EmployeeView؛ RWP_Sale_DB_Bakhshi.dbo.EmployeeView |
| dbo.Email | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.Employee | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.EmployeeView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.UV_TaxInfo_BulkSale؛ RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale |
| dbo.Item | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.ItemCustomField | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.ItemDepartmentAssignment | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.ItemDepartmentAssignmentView؛ RWP_Sale_DB_Bakhshi.dbo.ItemDepartmentAssignmentView |
| dbo.ItemDepartmentAssignmentView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.OmidTaxUnitMapping | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.Person | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.PersonNameTranslations | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.PersonView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.ThirdPartyView؛ RWP_Sale_DB_Bakhshi.dbo.ThirdPartyView |
| dbo.SaleInvoice | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.SaleInvoiceCustomField | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.SaleInvoiceLineItem | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.SaleInvoiceTaxReference | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.UV_TaxInfo_BulkSale؛ RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale |
| dbo.StockDocument | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.StockDocumentLineItem | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.UV_TaxInfo_BulkSale؛ RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale |
| dbo.Supplier | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.SupplierView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.UV_TaxInfo_BulkSale؛ RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale |
| dbo.TaxGovermentSendLog | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | از dbo.TaxGovermentSaveInvoiceLogInsert؛ RWP_Sale_DB_Bakhshi.dbo.TaxGovermentSaveInvoiceLogInsert |
| dbo.TaxHistory | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | از dbo.TaxGovermentGetListInvoiceHeaderForShow؛ RWP_Sale_DB_Bakhshi.dbo.TaxGovermentGetListInvoiceHeaderForShow |
| dbo.Telephone | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.ThirdParty | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.ThirdPartyView؛ RWP_Sale_DB_Bakhshi.dbo.ThirdPartyView |
| dbo.ThirdPartyView | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.UV_TaxInfo_BulkSale؛ RWP_Sale_DB_Bakhshi.dbo.UV_TaxInfo_BulkSale |
| dbo.UV_TaxInfo_BulkSale | ویو / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | از dbo.Usp_TaxCartable_DetailInfo؛ RWP_Sale_DB_Bakhshi.dbo.Usp_TaxCartable_DetailInfo |
| dbo.Visitor | جدول / SQL Server | وابستگی غیرمستقیم برنامه فعلی | RWP_Sale_DB_Bakhshi | از dbo.CustomerView؛ RWP_Sale_DB_Bakhshi.dbo.CustomerView |
| dbo.TaxGovermentGetInvoiceDetailForSend | SP / SQL Server | استفاده در سورس قدیمی / جانبی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:288 — BaranDB.GetLastInvoiceForSend [execute]؛ TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:309 — BaranDB.GetLastInvoiceForSend [execute] |
| dbo.TaxGovermentGetInvoiceHeaderForSend | SP / SQL Server | استفاده در سورس قدیمی / جانبی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:284 — BaranDB.GetLastInvoiceForSend [execute]؛ TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:304 — BaranDB.GetLastInvoiceForSend [execute] |
| dbo.SaleInvoiceLineItemReference | جدول / SQL Server | وابستگی سورس قدیمی / جانبی | RWP_Sale_DB_Bakhshi | از dbo.TaxGovermentGetInvoiceHeaderForSend؛ RWP_Sale_DB_Bakhshi.dbo.TaxGovermentGetInvoiceHeaderForSend |
| dbo.TaxGovermentInoiceDetailLog | جدول / SQL Server | وابستگی سورس قدیمی / جانبی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | از dbo.TaxGovermentGetInvoiceDetailForSend؛ RWP_Sale_DB_Bakhshi.dbo.TaxGovermentGetInvoiceDetailForSend |
| dbo.UV_TissInfo | ویو / SQL Server | وابستگی سورس قدیمی / جانبی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | از dbo.TaxGovermentGetInvoiceDetailForSend؛ RWP_Sale_DB_Bakhshi.dbo.TaxGovermentGetInvoiceDetailForSend |
| dbo.Uv_TissInvoice | ویو / SQL Server | وابستگی سورس قدیمی / جانبی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | از dbo.UV_TissInfo؛ RWP_Sale_DB_Bakhshi.dbo.UV_TissInfo |
| dbo.TaxGovermentGetInvoiceGroupHeaderForSend | SP / SQL Server | فراخوانی در کد؛ مسیر اجرا نیازمند بازبینی | در دو دیتابیس پیدا نشد | TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:342 — BaranDB.GetGroupOfInvoiceForSend [execute]؛ TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:374 — BaranDB.GetGroupOfInvoiceForSend [execute] |
| dbo.TaxGovermentLastRefrenceId | SP / SQL Server | فراخوانی در کد؛ مسیر اجرا نیازمند بازبینی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:407 — BaranDB.GetNotFinishedLastRefrenceId [execute]؛ TaxServiceAndApp/Models/DBContextMedels/ArghamDB.cs:204 — ArghamDB.GetNotFinishedLastRefrenceId [execute] |
| dbo.TaxGovermentSettingInfo | جدول / SQL Server | فراخوانی در کد؛ مسیر اجرا نیازمند بازبینی | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxServiceAndApp/Models/DBContextMedels/ArghamDB.cs:133 — ArghamDB.GetAllSetting [data]؛ TaxServiceAndApp/Models/DBContextMedels/ArghamDB.cs:152 — ArghamDB.SaveSetting [data] |
| dbo.SaleInvoiceInfo | جدول / SQL Server | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | RWP_Sale_DB_Bakhshi | TaxWebAppCore8/Models/SharedDTO/BaranDB/SaleInvoiceInfo.cs:9 (SaleInvoiceInfo)؛ TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:765 (DbSet<SaleInvoiceInfo>) |
| dbo.SaleInvoiceView | ویو / SQL Server | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | RWP_Sale_DB_Bakhshi | TaxWebAppCore8/Models/SharedDTO/BaranDB/SaleInvoiceView.cs:9 (SaleInvoiceView)؛ TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:769 (DbSet<SaleInvoiceView>) |
| dbo.TaxGovermentInvoiceHeaderLog | جدول / SQL Server | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/SharedDTO/TaxGovermentInvoiceHeaderLog.cs:9 (TaxGovermentInvoiceHeaderLog)؛ TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:782 (DbSet<TaxGovermentInvoiceHeaderLog>) |
| dbo.tEntityComments | جدول / SQLite | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | در دو دیتابیس پیدا نشد | DBSqlLitePlatform/Context/NPSGeneralContext.cs:23 (tEntityComment)؛ DBSqlLitePlatform/Context/NPSGeneralContext.cs:20 (DbSet<tEntityComment>) |
| dbo.UV_TaxInfo | ویو / SQL Server | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:770 (DbSet<UV_TaxInfo>) |
| dbo.Uv_TaxInvoice | ویو / SQL Server | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:772 (DbSet<Uv_TaxInvoice>) |
| dbo.UV_TaxSaleInvocie | ویو / SQL Server | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:773 (DbSet<UV_TaxSaleInvocie>) |
| dbo.vwTaxSendHistory | ویو / SQL Server | فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | TaxWebAppCore8/Models/SharedDTO/BaranDB/vwTaxSendHistory.cs:9 (vwTaxSendHistory)؛ TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs:764 (DbSet<vwTaxSendHistory>) |
| dbo.TaxGovermentGetInvoiceGroupingDetailForSend | SP / SQL Server | فقط ثابت SQL؛ فراخوانی پیدا نشد | در دو دیتابیس پیدا نشد | TaxServiceAndApp/BI/Query/Consts.cs:13 — تعریف ثابت SQL [execute]؛ TaxWebAppCore8/BI/Query/Consts.cs:17 — تعریف ثابت SQL [execute] |
| dbo.TaxGovermentGetInvoiceHeaderForShow | SP / SQL Server | فقط ثابت SQL؛ فراخوانی پیدا نشد | در دو دیتابیس پیدا نشد | TaxServiceAndApp/BI/Query/Consts.cs:31 — تعریف ثابت SQL [execute] |
| dbo.Calendar | جدول / SQL Server | فقط تعریف / اسکریپت؛ فراخوانی پیدا نشد | RWP_Sale_DB_Bakhshi | Tests/DatabaseInstallerChecks/LegacyFixtures.sql:5؛ GenerateModel.sql |
| dbo.InvoiceType | جدول / SQL Server | فقط تعریف / اسکریپت؛ فراخوانی پیدا نشد | در دو دیتابیس پیدا نشد | Script/UV_TissInfo_HaveBulk.sql |
| dbo.ItemForMobileView | ویو / SQL Server | فقط تعریف / اسکریپت؛ فراخوانی پیدا نشد | RWP_Sale_DB_Bakhshi | Tests/DatabaseInstallerChecks/LegacyFixtures.sql:7؛ GenerateModel.sql |
| dbo.TaxGovermentInoiceHeaderLog | جدول / SQL Server | فقط تعریف / اسکریپت؛ فراخوانی پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | GenerateModel.sql:42؛ Deployment/sql/reference/GenerateModel.sql:42 |
| dbo.Rima_TaxConfiguration | جدول / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.TaxGovermentGetInvoiceDetailForSendold | SP / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.TaxGovermentInvoiceDetailLog | جدول / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.TaxIDImport | جدول / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.Usp_TaxInnoGenerator | SP / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.Usp_UniqueTaxidGenerator | SP / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.Usp_UpdateTaxCartable | SP / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi؛ Taxpayers_ِDB | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.UV_TaxInfoOld | ویو / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.Uv_TaxInvoiceOld | ویو / SQL Server | در این سورس استفاده‌ای پیدا نشد | RWP_Sale_DB_Bakhshi | عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد. |
| dbo.CancellationSaleFixture | جدول / SQL Server | فقط در تست‌ها | در دو دیتابیس پیدا نشد | Tests/RimaFlowChecks/RimaCancellationChecks.cs:36 — RimaCancellationChecks.RunAsync [data]؛ Tests/RimaFlowChecks/RimaCancellationChecks.cs:90 — RimaCancellationChecks.RunAsync [data] |

## نکته‌های بررسی دستی

`UV_TissInfo` حفظ شده است: `DBBridge.GetAllTissInfoItems` آن را می‌خواند، ولی BMain در مسیر فعلی به `GetAllTissInfoItemsFromDetailInfo` می‌رود. علاوه بر این، SP قدیمی `TaxGovermentGetInvoiceDetailForSend` به آن وابسته است؛ پس برچسب «بلااستفاده» نگرفته است.

`TaxGovermentGetInvoiceDetailForShow` در مسیر `DBBridge.GetInvoice` ارجاع دارد اما در دو دیتابیس بررسی‌شده وجود ندارد. این گزارش فقط اختلاف را ثبت می‌کند.

`RimaInvoiceCancellation` و `RimaCancellationEvent` در کد جاری استفاده می‌شوند و اسکریپت نصب دارند؛ در زمان برداشت کاتالوگ در دو دیتابیس موجود نبودند.

سه پروژهٔ ذکرشده در فایل solution در پوشهٔ فعلی موجود نبودند: WebApplication1، 7ZipLib، RabbitTestWinApp.

## محدوده و محدودیت‌ها

- تحلیل ایستای سورس است، نه آمار اجرای واقعی SQL Server؛ تمام سرویس‌ها بررسی شده‌اند، نه فقط سرویس انتخاب‌شده فعلی.
- صرف مدل، DbSet، ثابت SQL، کامنت، تعریف نصب یا تست، استفاده عملیاتی محسوب نشده است.
- مسیرهای interface/delegate/reflection به‌صورت محافظه‌کارانه دنبال شده‌اند؛ موارد بدون مسیر قطعی در گروه بازبینی هستند.
- نبود ردپا در این مخزن مجوز حذف از دیتابیس باران نیست؛ مصرف‌کنندگان بیرونی و Jobها در این تحلیل پوشش داده نشده‌اند.
- فایل‌های bin/obj، بسته‌ها، node_modules، بکاپ‌ها و خروجی تحلیل از سورس اجرایی جدا شده‌اند.
- قیود، کلیدها و ایندکس‌ها جدا هستند و به صرف نبود فراخوانی صریح در C# بلااستفاده برچسب نخورده‌اند.
- نام یکسان در دو دیتابیس به‌صورت یک ردیف منطقی گزارش شده است؛ ستون محل موجود نشان‌دهندهٔ موجود بودن است، نه مسیر اتصال برنامه. وابستگی‌ها اجتماع نسخه‌های موجود در دو دیتابیس هستند.
- اسکریپت‌های تست وارد زنجیرهٔ وابستگی عملیاتی نشده‌اند. شناسایی مسیر اجرا تقریبی است و جایگزین Trace یا تأیید پوشش اجرایی تمام شاخه‌ها نیست.
- نام آبجکت‌های SQL پویا که هنگام اجرا ساخته می‌شوند ممکن است نیازمند بررسی دستی باشند؛ موارد قابل شناسایی و محل ساخت آن‌ها در پیوست آمده است.

پروژه‌های بررسی‌شده: ClsTools، DBSqlLitePlatform، NPSServiceWatcher، NPSTools، NewTaxSdk، TaxServiceAndApp، TaxWebAppCore8، TestTemp، Tests/CustomerSettingsFixture.cs، Tests/IndependentRimaChecks، Tests/NewTaxChecks، Tests/NewTaxUiPreview، Tests/OmidDashboardChecks، Tests/OmidFlowChecks، Tests/OmidSendChecks، Tests/OmidSetupChecks، Tests/RimaBatchChecks، Tests/RimaFlowChecks، Tests/SystemLogChecks، Tests/SystemToolsAccessChecks.

فایل کامل و قابل فیلتر: report.html — همهٔ ردیف‌ها: object-usage.csv — قیود و ایندکس‌ها: infrastructure.csv.
