"""Write the Omid-only schema delta and a Persian human-readable inventory."""
from pathlib import Path
import json
import html
import zipfile

root = Path(__file__).resolve().parents[2]
out = root / 'Deployment/Omid-New-Objects'
all_objects = json.loads((root/'Deployment/Database-Objects.json').read_text(encoding='utf-8-sig'))['objects']
objects = {x['name']: x for x in all_objects}
new_columns = {
    'RequestId': 'شناسه درخواست برگشتی ارسال برای استعلام امید؛ با TrackingId یکسان نیست.',
    'LastErrorStage': 'مرحله وقوع آخرین خطا، برای تفکیک خطای ارسال و استعلام.',
    'LastInquiryResponseJson': 'آخرین پاسخ استعلام ذخیره‌شده برای همین فاکتور، جهت نمایش و پیگیری نتیجه.',
    'LastInquiryUtc': 'زمان آخرین استعلام ثبت‌شده، بر مبنای UTC.',
}
log_descriptions = {
    'Id': 'شناسه عددی خودکار و کلید اصلی ردیف لاگ.',
    'InvoiceId': 'شناسه فاکتور مرتبط؛ برای خطاهای عمومی ارتباط می‌تواند خالی باشد.',
    'Operation': 'نام عملیات ارتباط با امید.',
    'Endpoint': 'مسیر API فراخوانی‌شده.',
    'HttpStatusCode': 'کد HTTP؛ در خطاهای بدون پاسخ می‌تواند خالی باشد.',
    'Outcome': 'نتیجه یا طبقه‌بندی رخداد ارتباط.',
    'ErrorMessage': 'شرح خطای ثبت‌شده.',
    'CreatedUtc': 'زمان ثبت لاگ در UTC با مقدار پیش‌فرض SYSUTCDATETIME().',
}
index = dict(name='IX_OmidApiAttemptLog_InvoiceId_CreatedUtc', table='dbo.OmidApiAttemptLog',
             keys=[dict(column='InvoiceId',descending=False),dict(column='CreatedUtc',descending=True)],
             description_fa='یافتن سریع رخدادهای هر فاکتور به ترتیب جدیدترین زمان.')
delta_columns = []
for c in objects['OmidInvoiceSubmission']['columns']:
    if c['name'] in new_columns:
        delta_columns.append(dict(c, description_fa=new_columns[c['name']]))
log_columns = [dict(c,description_fa=log_descriptions[c['name']]) for c in objects['OmidApiAttemptLog']['columns']]
manifest = dict(
    baseline_fa='نسخه اولیه امید، قبل از مهاجرت‌های commit 4a69d70 با عنوان Version 2.0.0.5؛ تاریخ نصب واقعی مشتری بررسی نشده است.',
    new_tables=[dict(name='dbo.OmidApiAttemptLog',description_fa='لاگ خطاها و تلاش‌های ارتباط با API امید.',columns=log_columns)],
    altered_existing_tables=[dict(name='dbo.OmidInvoiceSubmission',description_fa='این جدول در نسخه اولیه امید وجود داشت؛ فقط چهار ستون زیر به آن اضافه شده‌اند.',added_columns=delta_columns)],
    new_indexes=[index],new_views=[],new_stored_procedures=[],
    new_constraints=[dict(name='PK_OmidApiAttemptLog',kind='PRIMARY KEY',column='Id'),
                     dict(name='DF_OmidApiAttemptLog_CreatedUtc',kind='DEFAULT',column='CreatedUtc',expression='SYSUTCDATETIME()')],
    initial_omid_table=dict(name='dbo.OmidInvoiceSubmission',columns=objects['OmidInvoiceSubmission']['columns'],
                           note_fa='فقط برای نصب فاقد امید، این جدول هم جدید محسوب می‌شود؛ در نصب امید قدیمی، جدول تازه نیست.'),
    shared_objects_excluded=['TaxHistory','tTaxHistoryStateParallel','tSendInvoiceTaxTissLog','tErrorsOfLog','tTisTaxErrorType','tEntityComments',
                             'TaxGovermentInvoiceInfo','TaxGovermentInvoiceFinal','TaxGovermentSendLog','TaxConfiguration',
                             'vw_TaxGovermentInvoiceHeaderForShow','vwTaxHistory','vwTaxSendHistory','Usp_TaxCartable_DetailInfo'],
    source_files=['TaxWebAppCore8/Models/DBScript/OmidInvoiceSubmission-AddRequestId.sql',
                  'TaxWebAppCore8/Models/DBScript/Omid-AddInquiryAndAttemptLogs.sql',
                  'TaxWebAppCore8/BI/Omid/OmidSetupCatalog.cs'],
)
(out/'Omid-New-Objects.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2),encoding='utf-8-sig')
def esc(s): return html.escape(str(s))
def table(head, rows):
    return '<table><thead><tr>'+''.join('<th>'+esc(x)+'</th>' for x in head)+'</tr></thead><tbody>'+''.join('<tr>'+''.join('<td>'+esc(x)+'</td>' for x in row)+'</tr>' for row in rows)+'</tbody></table>'
parts=['''<!doctype html><html lang="fa" dir="rtl"><meta charset="utf-8"><title>افزوده‌های اختصاصی امید</title>
<style>body{font-family:Tahoma,Arial;max-width:1050px;margin:36px auto;padding:0 24px;color:#172734;line-height:1.9}h1{font-size:25px}h2{font-size:20px;margin-top:30px}table{border-collapse:collapse;width:100%;margin:12px 0}td,th{border:1px solid #d5dde3;padding:9px;vertical-align:top;text-align:right}th{background:#edf1f4}code{direction:ltr;unicode-bidi:isolate}pre{direction:ltr;text-align:left;background:#f4f6f7;padding:15px;white-space:pre-wrap}a{color:#235788}@media print{tr{break-inside:avoid}h2{break-after:avoid}}</style><body>
<h1>موجودیت‌های تازه اضافه‌شده برای امید</h1>
<p>نسبت به نسخه اولیه امید، یک جدول تازه، یک ایندکس تازه و چهار ستون تازه وجود دارد. جدول OmidInvoiceSubmission قبلاً وجود داشت؛ OmidApiAttemptLog جدول اضافه‌شده در مهاجرت بعدی است.</p>
<p>مبنای مقایسه از تاریخچه مخزن و اسکریپت‌های معرفی‌شده در commit <code>4a69d70</code> با عنوان <code>Version 2.0.0.5</code> استخراج شده است. این مقایسه، موجود بودن یا نبودن اشیا در دیتابیس واقعی مشتری را ثابت نمی‌کند.</p>''']
parts.append('<h2>۱. جدول جدید dbo.OmidApiAttemptLog</h2><p>برای ثبت خطا و نتیجه تلاش ارتباط با API امید و نمایش در پیگیری عملیات و داشبورد استفاده می‌شود.</p>')
parts.append(table(['ستون','نوع SQL','NULL','توضیح'],[(c['name'],c['sql_type'],'بله' if c['nullable'] else 'خیر',c['description_fa']) for c in log_columns]))
parts.append('<p>کلید اصلی: <code>Id</code> از نوع <code>bigint IDENTITY(1,1)</code>. ستون <code>InvoiceId</code> ارتباط منطقی با فاکتور دارد؛ در تعریف مرجع Foreign Key فیزیکی تعریف نشده است.</p>')
parts.append('<h2>۲. ستون‌های جدید جدول موجود dbo.OmidInvoiceSubmission</h2>')
parts.append(table(['ستون اضافه‌شده','نوع SQL','NULL','کاربرد'],[(c['name'],c['sql_type'],'بله',c['description_fa']) for c in delta_columns]))
parts.append('<p>ستون‌های اولیه این جدول عبارت‌اند از <code>InvoiceId</code>، <code>State</code>، <code>TrackingId</code>، <code>InvoiceNumber</code>، <code>Fingerprint</code>، <code>LastError</code>، <code>CreatedUtc</code> و <code>UpdatedUtc</code>. کلید اصلی InvoiceId است. این هشت ستون جزء افزوده‌های این ارتقا شمرده نشده‌اند.</p>')
parts.append('<h2>۳. ایندکس جدید</h2><p><code>'+index['name']+'</code> روی جدول <code>OmidApiAttemptLog</code> تعریف می‌شود:</p><pre>(InvoiceId ASC, CreatedUtc DESC)</pre><p>'+index['description_fa']+'</p>')
parts.append('<p>قیود همراه جدول جدید: <code>PK_OmidApiAttemptLog</code> برای کلید اصلی Id و <code>DF_OmidApiAttemptLog_CreatedUtc</code> برای مقدار پیش‌فرض SYSUTCDATETIME() ستون CreatedUtc. چهار ستون اضافه‌شده به جدول وضعیت، همگی NULLپذیر و فاقد DEFAULT جدید هستند.</p>')
parts.append('''<h2>۴. وضعیت SP، ویو و تنظیمات</h2>
<p>برای این افزوده‌های اختصاصی امید، SP یا View جدیدی تعریف نشده است. خواندن و نوشتن این دو جدول با SQL مستقیم در OmidSubmissionStore، OmidDashboardService و سرویس‌های امید انجام می‌شود.</p>
<p>TaxHistory، tTaxHistoryStateParallel، جدول‌های خطای مشترک، ویوهای کارتابل و Usp_TaxCartable_DetailInfo، موجودیت اختصاصی تازه امید نیستند و در اسکریپت این پوشه تغییر نمی‌کنند. TaxConfiguration نیز زیرساخت مشترک تنظیمات همه سرویس‌هاست؛ اگر نصب قدیمی آن را ندارد، به ارتقای عمومی تنظیمات نیاز دارد.</p>
<p>کلیدهای اختصاصی امید در TaxConfiguration شامل OMID_API_URL، OMID_API_KEY، OMID_API_SECRET، OMID_AES_KEY_BASE64، OMID_AES_IV_BASE64، OMID_USERNAME و OMID_PASSWORD هستند؛ این‌ها ردیف تنظیمات‌اند. MEMORY_ID و TINS تنظیمات مشترک‌اند. این اسکریپت مقدار یا رمز مشتری را درج و تغییر نمی‌دهد.</p>
<h2>۵. اجرای ارتقای مستقل</h2>
<p>فایل <a href="Upgrade-Omid-New-Objects.sql">Upgrade-Omid-New-Objects.sql</a> را روی دیتابیس عملیاتی امید باز کنید، ExpectedDatabase را با نام دقیق دیتابیس کامل کنید و کل فایل را در یک اتصال SSMS اجرا کنید. فایل به نصب‌کننده عمومی وابسته نیست.</p>
<p>در حالت پیش‌فرض، جدول وضعیت اولیه باید موجود باشد؛ چهار ستون مفقود، جدول لاگ و ایندکس اضافه می‌شوند. اشیای سالم موجود دوباره ساخته نمی‌شوند و سوابق قبلی حفظ می‌شوند. ناسازگاری ساختار باعث خطای مشخص و Rollback همه تغییرات می‌شود.</p>
<p>برای نصب قبلی فاقد امید، گزینه CreateInitialSubmissionTable را ۱ کنید تا جدول وضعیت اولیه نیز با ساختار فعلی ساخته شود. این گزینه، نصب جدول‌ها و ویوهای مشترک برنامه را انجام نمی‌دهد.</p>
<p>RequestId رکوردهای قدیمی با TrackingId پر نمی‌شود؛ این دو شناسه جدا هستند. پرونده‌هایی که RequestId ندارند، ممکن است برای استعلام به تعیین تکلیف با اطلاعات معتبر سرویس نیاز داشته باشند.</p>
<p>لاگ فایل روزانه OmidApiTrace نیز در کد وجود دارد، اما جدول دیتابیس نیست و DDL ندارد.</p>
<h2>منابع مقایسه</h2>''')
parts.append('<ul>'+''.join('<li><code>'+esc(s)+'</code></li>' for s in manifest['source_files'])+'</ul>')
parts.append('<p>ساختار قابل پردازش: <a href="Omid-New-Objects.json">Omid-New-Objects.json</a>.</p></body></html>')
(out/'Omid-New-Objects.fa.html').write_text('\n'.join(parts),encoding='utf-8-sig')
print('Created Omid-only inventory: 1 added table, 4 added columns, 1 index; initial submission table documented separately.')
