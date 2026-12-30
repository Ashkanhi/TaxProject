# ویوهای فعلی دیتابیس مستقل

دیتابیس: Taxpayers_ِDB

| ویو | وضعیت | توضیح |
|---|---|---|
| Uv_CalcTaxpayer_Detail | نام جدید Uv_TissInvoice | محاسبات جزئیات؛ وابستگی Header |
| Uv_CalcTaxpayer_Header | نام جدید UV_TissInfo | مسیر قدیمی و SPهای وابسته؛ ساعت ۲۴ساعته اصلاح شد |
| UV_TaxInfo_BulkSale | لازم برای ارسال | بخش عمده SP فعلی |
| UV_TaxSaleInvocie | بدون استفاده اجرایی فعلی | فقط مدل و DbSet |
| vw_TaxGovermentInvoiceHeaderForShow | لازم برای کارتابل و استعلام فهرستی | فهرست فاکتورها و شماره مرجع |
| vwTaxHistory | لازم برای بعضی استعلام‌های تکی | Tax، NewTax و Rima |
| vwTaxSendHistory | بدون استفاده اجرایی فعلی | فقط مدل و DbSet |

کد برنامه و دیتابیس قبلی باران تغییر نکردند. نام متغیر مبدأ فروش هنوز پیاده‌سازی نشده است.
