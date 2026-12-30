"""Operation-specific view report. Writes reports only; never executes app SQL."""
from pathlib import Path
from collections import deque,Counter
import json,csv

P=Path(__file__).resolve().parent
audit=json.loads((P/'audit.json').read_text('utf-8'))
objects={o['object']:o for o in audit['objects'] if o['provider']=='SQL Server'}
tax_db=next(d['name'] for d in audit['summary']['databases'] if d['name']!='RWP_Sale_DB_Bakhshi')
rows=[]
def add(name,group,send,inquiry,role,evidence):
    o=objects['dbo.'+name]
    assert o['kind']=='V'
    rows.append({'view':o['object'],'group':group,'send':send,'inquiry':inquiry,
                 'role':role,'evidence':evidence,'databases':o['databases']})

add('UV_TaxInfo_BulkSale','لازم در فرآیند فعلی','بله؛ وابستگی SP فعلی','خیر؛ برای درخواست استعلام مستقیماً خوانده نمی‌شود',
    'بخش فروش عمده در SP خواندن فاکتور؛ این ویو در UNION ALL نسخه فعلی SP ارجاع دارد.',
    ['TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:79',
     'TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:105',
     'dbo.Usp_TaxCartable_DetailInfo → dbo.UV_TaxInfo_BulkSale (تعریف زنده هر دو دیتابیس، خط 390)'])
add('vw_TaxGovermentInvoiceHeaderForShow','لازم در فرآیند فعلی','بله؛ کارتابل و انتخاب فاکتور','بله؛ کارتابل و استعلام فهرستی/انتخابی',
    'فهرست فاکتورها و وضعیت‌ها؛ استعلام RimaCalculate و Tis نیز از همین فهرست شماره مرجع می‌گیرند.',
    ['TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:483',
     'TaxWebAppCore8/Controllers/RimaCalculateController.cs:185',
     'TaxWebAppCore8/Controllers/RimaCalculateController.cs:214',
     'TaxWebAppCore8/BI/RimaServiceCalculateMethod.cs:1018',
     'TaxWebAppCore8/BI/TissService.cs:305',
     'TaxWebAppCore8/Controllers/OmidInquiryController.cs:237'])
add('vwTaxHistory','لازم در بعضی مسیرهای استعلام','خیر؛ مسیر ارسال مستقیماً به آن وابسته نیست','بله؛ استعلام تکی Tax، NewTax و Rima',
    'DBBridge.GetTaxHistory شماره مرجع را از این ویو می‌گیرد. مسیر فعلی RimaCalculate از کارتابل استفاده می‌کند.',
    ['TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:648',
     'TaxWebAppCore8/BI/TaxService.cs:480',
     'TaxWebAppCore8/BI/RimaService.cs:484',
     'TaxWebAppCore8/BI/NewTax/NewTaxService.cs:84'])

support={
 'CustomerView':'اطلاعات مشتری در SP فعلی و ویوی فروش عمده',
 'ItemDepartmentAssignmentView':'گروه کالا و نرخ مالیات در SP فعلی و فروش عمده',
 'ThirdPartyView':'طرف حساب فروش عمده',
 'SupplierView':'تأمین‌کننده در فروش عمده',
 'EmployeeView':'کارمند/طرف حساب در فروش عمده',
 'CompanyView':'وابستگی داخلی ThirdPartyView',
 'PersonView':'وابستگی داخلی ThirdPartyView',
 'DictionaryView':'وابستگی داخلی EmployeeView و SupplierView'}
for name,role in support.items():
    add(name,'وابستگی لازم در باران','بله؛ غیرمستقیم','خیر؛ وابستگی خواندن فاکتور برای ارسال',role,
        objects['dbo.'+name]['evidence'])

for name in ['UV_TissInfo','Uv_TissInvoice']:
    add(name,'سورس قدیمی / مسیر غیرفعال','در مسیر اصلی فعلی خیر؛ در سورس قدیمی بله','در مسیر اصلی فعلی خیر',
        'TaxServiceAndApp → TaxGovermentGetInvoiceDetailForSend → UV_TissInfo → Uv_TissInvoice. متد مستقیم DBBridge.GetAllTissInfoItems نیز حفظ شده، ولی BMain فعلی متد FromDetailInfo را صدا می‌زند.',
        ['TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:288',
         'TaxServiceAndApp/Models/DBContextMedels/BaranDB.cs:309',
         'TaxWebAppCore8/BI/BMain.cs:202',
         'TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs:621'])

for name in ['UV_TaxInfo','Uv_TaxInvoice','UV_TaxSaleInvocie','vwTaxSendHistory','UV_TaxInfoOld','Uv_TaxInvoiceOld']:
    o=objects['dbo.'+name]
    assert o['group']=='unused'
    add(name,'بدون استفاده در فرآیند اصلی سورس','خیر؛ فراخوانی اجرایی پیدا نشد','خیر؛ فراخوانی اجرایی پیدا نشد',
        'فقط مدل/DbSet/نگاشت وجود دارد.' if o['status_key']=='model' else 'در سورس اجرایی ارجاعی پیدا نشد.',o['evidence'])

# Check that the view closure for the current reads matches this report. This
# graph includes the live SQL module dependencies already collected read-only.
seen=set();q=deque(['dbo.Usp_TaxCartable_DetailInfo','dbo.vw_TaxGovermentInvoiceHeaderForShow','dbo.vwTaxHistory'])
while q:
    name=q.popleft()
    if name in seen:continue
    seen.add(name)
    q.extend(objects.get(name,{}).get('depends_on',[]))
required_views={name for name in seen if objects.get(name,{}).get('kind')=='V'}
reported_required={r['view'] for r in rows if r['group'] in {'لازم در فرآیند فعلی','لازم در بعضی مسیرهای استعلام','وابستگی لازم در باران'}}
assert required_views==reported_required,(required_views^reported_required)
assert len(rows)==19

with (P/'view-flow-usage.csv').open('w',encoding='utf-8-sig',newline='') as f:
    w=csv.writer(f);w.writerow(['ویو','طبقه‌بندی','ارسال','استعلام','کاربرد','شاهد','محل موجود'])
    for r in rows:w.writerow([r['view'],r['group'],r['send'],r['inquiry'],r['role'],' | '.join(r['evidence']),' | '.join(r['databases'])])

md=['# نقش ویوها در ارسال، استعلام و کارتابل','',
    'محدوده: کل سورس موجود، همه حالت‌های سرویس پروژه فعلی، و تفکیک سورس قدیمی. تعاریف و وابستگی‌های دو دیتابیس مجدداً فقط با SELECT خوانده شدند. هیچ سرویس ارسال/استعلام یا SP تغییردهنده داده اجرا نشده است.','',
    '| ویو | طبقه‌بندی | نقش در ارسال | نقش در استعلام |','|---|---|---|---|']
for r in rows:md.append('| '+' | '.join([r['view'],r['group'],r['send'],r['inquiry']])+' |')
md+=['','## مسیرهای احرازشده در کد','',
    '- ارسال تکی و ارسال دسته‌ای فعلی: سرویس → GetLastInvoiceForSend → Usp_TaxCartable_DetailInfo → CustomerView + ItemDepartmentAssignmentView + UV_TaxInfo_BulkSale و وابستگی‌های باران.',
    '- کارتابل و استعلام فهرستی: GetAllInvoice → vw_TaxGovermentInvoiceHeaderForShow؛ شماره مرجع از نتیجه فهرست به API استعلام داده می‌شود.',
    '- استعلام تکی در Tax، NewTax و Rima: GetTaxHistory → vwTaxHistory → شماره مرجع → API استعلام.',
    '- مسیر فعلی نمایش جزئیات BMain.GetAllTissInfoItems به GetAllTissInfoItemsFromDetailInfo و SP فعلی می‌رود؛ نام DTO_UV_TissInfo به‌تنهایی خواندن ویوی UV_TissInfo را ثابت نمی‌کند.',
    '- متدهای قدیمی GetGroupingInvoice/SendGroupInvoices2 در پروژه فعلی هم حفظ شده‌اند، اما ورودی‌های جاری ارسال دسته‌ای از SendGroupInvoicesForGroupingAsync و خواندن فاکتور در مسیر فعلی استفاده می‌کنند.','',
    '## اختلاف موجود در دیتابیس‌ها','',
    f'vwTaxHistory در {tax_db} موجود است و در RWP_Sale_DB_Bakhshi وجود ندارد، با اینکه مسیرهای استعلام تکی بالا به آن ارجاع دارند. این گزارش اختلاف کد/ساختار را ثبت می‌کند؛ تغییری اعمال نشده است.','',
    '## شواهد هر ویو','']
for r in rows:
    md+=['### '+r['view'],'',r['role'],'']
    md+=['- '+v for v in r['evidence']]
    md+=['']
md+=['## حدود نتیجه','',
    '«لازم» یعنی وابستگی نسخه فعلی کد و SQL برای مسیر توضیح‌داده‌شده، نه ضرورت یکسان برای همه انواع سرویس و عملیات. نتیجه از بررسی ایستا و متادیتا است؛ ارسال واقعی یا استعلام واقعی برای آزمایش اجرا نشد.',
    '«بدون استفاده» درباره فرآیندهای این سورس است. تعدادی از ویوهای بدون فراخوانی در SPها و اسکریپت‌های قدیمی ارجاع دارند؛ پیش از هر حذف باید مصرف‌کنندگان بیرونی و Jobها نیز بررسی شوند.',
    'ویوهای باران لازم است در منبع فروش حفظ شوند؛ در حالت مستقل، وابستگی‌های مبدأ از دیتابیس باران خوانده می‌شوند و الزاماً نیازی به کپی کردن این هشت ویو در دیتابیس مستقل نیست.','']
(P/'view-flow-usage.md').write_text('\n'.join(md),'utf-8')
(P/'view-flow-usage.json').write_text(json.dumps({'views':rows,'scope':'مودیان و وابستگی‌های ضروری باران','required_views':sorted(required_views)},ensure_ascii=False,indent=2),'utf-8')
print(json.dumps({'views':len(rows),'groups':dict(Counter(r['group'] for r in rows)),'required_view_closure_verified':True},ensure_ascii=False))
