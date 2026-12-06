from pathlib import Path
import re, json, html, hashlib
from datetime import datetime
from docx import Document
from docx.shared import Inches, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.opc.constants import RELATIONSHIP_TYPE

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'Deployment'
APP = ROOT / 'TaxWebAppCore8'
def read(p):
    raw=(ROOT/p).read_bytes()
    return raw.decode('utf-16' if raw[:2] in (b'\xff\xfe',b'\xfe\xff') else 'utf-8-sig')
def write(p, s):
    dest = OUT / p
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(s, encoding='utf-8-sig')

items = []
def obj(name, kind, desc, scope, source, status, columns=None, deps=None, argc=None):
    x = dict(name=name, schema='dbo', kind=kind, description_fa=desc, scope=scope,
             source=source, provisioning_fa=status, columns=columns or [], dependencies=deps or [])
    if argc is not None: x['expected_parameter_count_from_call_site'] = argc
    items.append(x)
    return x

catalog_source = 'TaxWebAppCore8/BI/Omid/OmidSetupCatalog.cs'
catalog = read(catalog_source)
# The authoritative table definitions include explicit SQL types and constraints.
def arguments(source, opening):
    depth=0;quoted=False;escaped=False
    for pos in range(opening,len(source)):
        c=source[pos]
        if quoted:
            if escaped: escaped=False
            elif c=='\\': escaped=True
            elif c=='"': quoted=False
            continue
        if c=='"': quoted=True
        elif c=='(': depth+=1
        elif c==')':
            depth-=1
            if depth==0:return source[opening+1:pos]
    raise ValueError('Unbalanced catalog definition')
catalog_tables = {}
for m in re.finditer(r'Table\("(\w+)",\s*"([^"]+)"', catalog):
    body = arguments(catalog,catalog.index('(',m.start()))
    columns = []
    for cm in re.finditer(r'new\("',body):
        colargs=arguments(body,body.index('(',cm.start()))
        c=re.fullmatch(r'"(\w+)",\s*"([^"]+)",\s*(true|false)(.*)',colargs,re.S)
        if c is None:raise ValueError(colargs)
        tail=c[4]
        positional=[part.strip() for part in tail.lstrip(', ').split(',')]
        columns.append(dict(name=c[1], sql_type=c[2], nullable=c[3]=='true',
            identity=(bool(positional) and positional[0]=='true') or 'Identity: true' in tail,
            primary_key=('PrimaryKey: true' in tail or len(positional)>1 and positional[1]=='true'),
            default=(re.search(r'Default:\s*"([^"]+)"',tail)[1] if 'Default:' in tail else None)))
    catalog_tables[m[1]] = columns
assert {k:len(v) for k,v in catalog_tables.items()} == {'OmidInvoiceSubmission':12,'OmidApiAttemptLog':8,'TaxHistory':11,'tTaxHistoryStateParallel':8,'tTisTaxErrorType':6}

def model_columns(path):
    s = read(path)
    result=[]
    pattern = r'((?:\s*\[[^\]\n]+\]\s*)*)public\s+([\w?]+)\s+(\w+)\s*\{\s*get;\s*set;\s*\}'
    for m in re.finditer(pattern,s):
        attrs,typ,name = m.groups()
        if 'NotMapped' in attrs: continue
        length = re.search(r'StringLength\((\d+)\)',attrs)
        result.append(dict(name=name, clr_type=typ, key_attribute='[Key]' in attrs,
            required_attribute='[Required]' in attrs,
            max_length=int(length[1]) if length else None,
            note_fa='مشخصات مدل؛ جایگزین DDL، ایندکس یا مقدار پیش‌فرض دیتابیس نیست.'))
    return result

core = [
('TaxConfiguration','تنظیمات مشتری و اتصال، یک ردیف برای هر کلید؛ شامل مقادیر محرمانه.','همه','TaxWebAppCore8/BI/TaxConfigurationStore.cs','در شروع برنامه ایجاد و در صورت خالی بودن از XML پر می‌شود.'),
('TaxHistory','فهرست محلی فاکتورهای کارتابل و جمع مبالغ. ایجاد جدول به‌تنهایی فاکتور وارد نمی‌کند.','همه',catalog_source,'تعریف فعلی در کاتالوگ امید؛ منبع تغذیه داده باید از نصب فروش مشخص شود.'),
('tTaxHistoryStateParallel','آخرین وضعیت مشترک ارسال، خطاها، پیگیری و شناسه مالیاتی هر فاکتور.','همه',catalog_source,'کاتالوگ امید تعریف فعلی دارد؛ اسکریپت شماره ۵ قدیمی ناسازگار است.'),
('tSendInvoiceTaxTissLog','تلاش‌های ارسال، ترتیب تلاش، وضعیت، تاریخ و شناسه لاگ.','ارسال و تاریخچه','TaxWebAppCore8/Models/DBScript/tSendInvoiceTaxTissLog-2.sql','DDL قدیمی موجود؛ نوع fInvoiceID و ستون fTaxID باید با مدل تطبیق داده شوند.'),
('tErrorsOfLog','جزئیات خطاهای هر تلاش و ارتباط با fLogUID و fSendLogUID.','تاریخچه خطا','TaxWebAppCore8/Models/DBScript/tErrorsOfLog-3.sql','اسکریپت شماره ۳؛ روی جدول موجود دوباره اجرا نشود.'),
('tTisTaxErrorType','واژه‌نامه کد و شرح خطاهای مالیاتی.','کارتابل و خطا',catalog_source,'کاتالوگ امید یا اسکریپت شماره ۴؛ بدون اطلاعات ثابت اجباری در این راهنما.'),
('tEntityComments','توضیحات کاربر برای یک موجودیت با شناسه، تاریخ و علامت حذف.','ثبت توضیحات','TaxWebAppCore8/Models/DBScript/EntityComments-1.sql','اسکریپت شماره ۱؛ در برنامه از مدل Comment.cs استفاده می‌شود.'),
('TaxGovermentInvoiceInfo','نتیجه پذیرش ارسال: ReferenceNumber، InvoiceUniqueId، UId و Done.','Tax / NewTax و مسیرهای مشترک','TaxWebAppCore8/Models/SharedDTO/TaxGovermentInvoiceInfo.cs','DDL در GenerateModel.sql ریشه موجود است؛ طول InvoiceUniqueId در جدول ۵۰ و پارامتر SP برابر ۱۰۰ است.'),
('TaxGovermentInvoiceFinal','آخرین وضعیت، TaxId، LastRefrenceId و زمان آخرین بررسی.','Tax / NewTax و مسیرهای مشترک','TaxWebAppCore8/Models/SharedDTO/TaxGovermentInvoiceFinal.cs','DDL و SP در GenerateModel.sql؛ نوع InvoiceId عمداً متنی است و در ابطال پسوند #R می‌گیرد.'),
('TaxGovermentSendLog','پاسخ‌های استعلام، Json و پیوند با نتیجه ارسال.','Tax / NewTax و مسیرهای مشترک','TaxWebAppCore8/Models/SharedDTO/TaxGovermentSendLog.cs','DDL در GenerateModel.sql؛ ستون ارتباط TaxGovermentInvoiceInfoId از نوع nchar(10) است، برخلاف کلید bigint جدول اصلی.'),
('TaxGovermentInvoiceHeaderLog','مدل ذخیره سربرگ مالیاتی و مبالغ برای لاگ.','مدل قدیمی؛ استفاده فعال احراز نشده','TaxWebAppCore8/Models/SharedDTO/TaxGovermentInvoiceHeaderLog.cs','وجود DbSet به معنی نیاز قطعی مسیر فعال نیست؛ DDL مستقل موجود نیست.'),
('TaxGovermentSettingInfo','تنظیمات قدیمی و زمان انتظار بررسی پاسخ.','قدیمی؛ وابستگی TaxGovermentLastRefrenceId','TaxWebAppCore8/Models/SharedDTO/TaxGovermentSettingInfo.cs','DDL در GenerateModel.sql فاقد Url و Tins مدل است؛ تنظیمات جدید در TaxConfiguration است، اما LastRefrenceId هنوز این جدول را می‌خواند.'),
('OmidInvoiceSubmission','رزرو فاکتور و وضعیت امید، RequestId، TrackingId، خطا و آخرین استعلام.','Omid',catalog_source,'ساخت از Setup امید؛ ارتقای ستون‌ها با اسکریپت‌های امید و بررسی ساختار.'),
('OmidApiAttemptLog','ثبت Operation، Endpoint، HTTP status، Outcome و خطای تلاش ارتباط.','Omid',catalog_source,'ساخت در Setup امید یا راه‌اندازی؛ ایندکس InvoiceId و CreatedUtc DESC دارد.')]
for name,desc,scope,source,status in core:
    cols=catalog_tables.get(name,[])
    if name=='TaxConfiguration':
        cols=[dict(name='SettingKey',sql_type='nvarchar(128)',nullable=False,primary_key=True,collation='Latin1_General_100_BIN2'),dict(name='SettingValue',sql_type='nvarchar(max)',nullable=False),dict(name='SettingType',sql_type='nvarchar(16)',nullable=False,default="N'Public'")]
    elif not cols:
        model = source if source.endswith('.cs') else {'tEntityComments':'TaxWebAppCore8/Models/SharedDTO/Comment.cs','tErrorsOfLog':'TaxWebAppCore8/Models/SharedDTO/tErrorsOfLog.cs','tSendInvoiceTaxTissLog':'TaxWebAppCore8/Models/SharedDTO/BaranDB/tSendInvoiceTaxTissLog.cs'}.get(name)
        cols = model_columns(model) if model else []
    obj(name,'U',desc,scope,source,status,cols)

external = {
'Store':('فروشگاه، وضعیت فعال و ساختار شعب','StoreID Name StatusID TypeID ParentID'),
'SaleInvoice':('سربرگ فروش و تاریخ دقیق فاکتور','InvoiceID InvoiceDate CustomerID ExpectedAmount InvoiceTypeID BusinessDate InvoiceNumber BookerStoreID BookerWorkstationID'),
'SaleInvoiceCustomField':('سریال مالیاتی و ارجاع فاکتور قبلی','InvoiceID TaxInnoNumber IrtaxID BookerWorkstationID'),
'SaleInvoiceLineItem':('ردیف فروش، مقدار، قیمت و تخفیف','InvoiceID LineItemID ItemID ManualDiscount PriceAmount Quantity BonusQuantity DiscountAmount InvoiceDiscount IsPriceWithTax TypeID'),
'StockDocument':('سربرگ سند انبار برای فروش عمده','DocumentID DocumentDate'),
'StockDocumentLineItem':('ردیف سند انبار؛ وابستگی ویوی عمده',''),
'Item':('شناسه و نام کالا','ItemID Name'),
'ItemCustomField':('شناسه کالا یا خدمت مالیاتی CommodityID','ItemID CommodityID'),
'Department':('نرخ مالیات و عوارض گروه کالا','DepartmentID TaxAmount TollAmount'),
'SaleInvoiceTaxReference':('ارجاع مالیاتی سند عمده در اسکریپت ویو',''),
'InvoiceType':('نوع فاکتور در مسیر قدیمی تیس','')}
for name,(desc,cols) in external.items():
    obj(name,'U',desc,'فروش؛ بسته به مسیر فعال','TaxWebAppCore8/BI/Omid/OmidSetupCatalog.cs' if cols else 'Script/UV_TaxInfo_BulkSale.sql' if name!='InvoiceType' else 'Script/UV_TissInfo_HaveBulk.sql','از دیتابیس و بسته معتبر سامانه فروش تأمین شود؛ جدول خالی مشابه ساخته نشود.',[dict(name=c) for c in cols.split()])
for name,desc,cols in [
('ItemDepartmentAssignmentView','ارتباط کالا با گروه و TypeID=3 برای محاسبه مالیات','ItemID DepartmentID TypeID'),
('CustomerView','مشخصات مشتری و نوع حقیقی یا حقوقی','CustomerID LanguageID CustomerName IsIndividual'),
('ThirdPartyView','طرف حساب اسناد انبار در فروش عمده',''),
('SupplierView','تأمین‌کننده سند عمده',''),
('EmployeeView','کارمند مرتبط با سند عمده',''),
('Uv_TissInvoice','محاسبات میانی مسیر قدیمی تیس','')]:
    obj(name,'V',desc,'فروش؛ وابستگی مستقیم یا انتقالی',catalog_source if cols else 'Script/UV_TaxInfo_BulkSale.sql' if name!='Uv_TissInvoice' else 'Script/UV_TissInfo_HaveBulk.sql','تعریف در بسته فروش لازم است؛ در مخزن DDL مستقل پیدا نشد.',[dict(name=c) for c in cols.split()])

view_defs=[
('vw_TaxGovermentInvoiceHeaderForShow','کارتابل ارسال و فیلتر تاریخ دقیق InvoiceDate','همه',catalog_source,['TaxHistory','tTaxHistoryStateParallel','SaleInvoiceCustomField','SaleInvoice'],'تعریف فعلی در OmidSetupCatalog؛ فایل شماره ۹ فاقد InvoiceDate و fTaxID است.'),
('vwTaxHistory','تاریخچه و شماره پیگیری برای استعلام','مسیرهای مشترک','TaxWebAppCore8/Models/DBScript/vwTaxHistory-8.sql',['TaxHistory','tTaxHistoryStateParallel'],'فایل شماره ۸ فاقد fTaxID مورد انتظار مدل است؛ نوع fInvoiceID خروجی نیز بررسی شود.'),
('vwTaxSendHistory','تاریخچه ارسال همراه با خطا و اطلاعات کارتابل','تاریخچه خطا','TaxWebAppCore8/Models/DBScript/vwTaxSendHistory-7.sql',['tSendInvoiceTaxTissLog','TaxHistory','tErrorsOfLog','tTisTaxErrorType'],'فایل شماره ۷ فاقد fTaxID مدل است؛ نوع fInvoiceID خروجی با مدل string تطبیق داده شود.'),
('UV_TaxInfo_BulkSale','خروجی مالیاتی اسناد عمده؛ حتی شاخه عمده SP به آن وابسته است','جزئیات فاکتور','Script/UV_TaxInfo_BulkSale.sql',['StockDocument','StockDocumentLineItem','ThirdPartyView','CustomerView','SupplierView','EmployeeView','ItemDepartmentAssignmentView','Item','ItemCustomField','SaleInvoiceTaxReference'],'تعریف موجود است؛ ساختار واقعی فروش و خروجی کامل با شاخه UNION ALL تطبیق داده شود.'),
('UV_TissInfo','خروجی مالیاتی مسیر تیس و شاخه عمده','Tis / مسیر قدیمی','Script/UV_TissInfo_HaveBulk.sql',['SaleInvoice','SaleInvoiceLineItem','SaleInvoiceCustomField','Uv_TissInvoice','Item','ItemCustomField','CustomerView','InvoiceType','UV_TaxInfo_BulkSale'],'تعریف در Script موجود؛ وابستگی‌های فروش باید قبل از آن آماده باشند.')]
for name,desc,scope,source,deps,status in view_defs:
    model_path=next((str(p.relative_to(ROOT)).replace('\\','/') for p in (APP/'Models').rglob(name+'.cs')),None)
    cols=model_columns(model_path) if model_path else []
    if name=='UV_TaxInfo_BulkSale':
        detail=read('TaxWebAppCore8/Models/DBScript/Usp_TaxCartable_DetailInfo-10.sql')
        m=re.search(r'UNION\s+ALL\s+SELECT(.*?)FROM\s+\[UV_TaxInfo_BulkSale\]',detail,re.S|re.I)
        cols=[dict(name=c.strip()) for c in m[1].split(',') if re.fullmatch(r'\w+',c.strip())]
        for c in ['DocumentID','BookerStoreID','BookerWorkstationID']:
            if c not in [x['name'] for x in cols]: cols.append(dict(name=c))
    obj(name,'V',desc,scope,source,status,cols,deps)

procedures=[
('Usp_TaxCartable_DetailInfo','خواندن سربرگ و اقلام برای نگاشت و ارسال','همه مسیرهای فعلی',3,'TaxWebAppCore8/Models/DBScript/Usp_TaxCartable_DetailInfo-10.sql','تعریف موجود و EmbeddedResource است؛ نسخه Fixed نیز وجود دارد و خودکار جایگزین مرجع نشده است.',['SaleInvoice','StockDocument','SaleInvoiceLineItem','Item','ItemCustomField','SaleInvoiceCustomField','Department','ItemDepartmentAssignmentView','CustomerView','UV_TaxInfo_BulkSale']),
('TaxGovermentSaveInvoiceInsert','ثبت پاسخ پذیرش ارسال: invoiceId, refId, status, uniqueId, uId','Tax / NewTax و مسیرهای مشترک',5,'GenerateModel.sql','تعریف موجود؛ شرط OR 1=1 باعث درج در هر بار اجرا می‌شود.',['TaxGovermentInvoiceInfo']),
('TaxGovermentInvoiceFinalInsertUpdate','ثبت آخرین نتیجه و ابطال: invoiceId, lastStatus, Done, TaxId, lastRefId, IsCancel','Tax / NewTax و مسیرهای مشترک',6,'GenerateModel.sql','تعریف موجود؛ پارامتر آخر @Cancel است و رکورد ابطال با پسوند #R ذخیره می‌شود.',['TaxGovermentInvoiceFinal']),
('TaxGovermentSaveInvoiceLogInsert','ثبت نتیجه استعلام: ReferenceNumber, Status, UId, Data, PacketType','Tax / NewTax و مسیرهای مشترک',5,'TaxWebAppCore8/Models/DBContextMedels/DatabaseStartupInitializer.cs','فقط در صورت نبودن در شروع برنامه ساخته می‌شود؛ وجود نسخه قدیمی به معنی اصلاح آن نیست.',['TaxGovermentInvoiceInfo','TaxGovermentSendLog']),
('TaxGovermentGetListInvoiceHeaderForShow','سربرگ نمایش جزئیات؛ قرارداد Consts دارای ۹ آرگومان است','نمایش جزئیات قدیمی',9,'TaxWebAppCore8/Models/DBContextMedels/DBBridge.cs','DDL پیدا نشد؛ GetInvoice فعلی فقط یک ورودی به string.Format می‌دهد و نیاز به بررسی کد دارد.',[]),
('TaxGovermentGetInvoiceDetailForShow','اقلام نمایشی یک فاکتور','نمایش جزئیات قدیمی',1,'TaxWebAppCore8/BI/Query/Consts.cs','DDL پیدا نشد؛ یک ورودی InvoiceID در فراخوانی.',[]),
('TaxGovermentGetInvoiceGroupHeaderForSend','سربرگ فاکتورهای گروهی بر اساس نوع و شناسه','ارسال گروهی قدیمی',3,'TaxWebAppCore8/BI/Query/Consts.cs','DDL پیدا نشد؛ فراخوانی فعال در GetGroupOfInvoiceForSend.',[]),
('TaxGovermentGetInvoiceDetailForSend','اقلام ارسال در مسیر گروهی قدیمی','ارسال گروهی قدیمی',3,'GenerateModel.sql','تعریف موجود دو پارامتر دارد، اما فراخوانی گروهی فعلی سه آرگومان می‌دهد.',['SaleInvoice','SaleInvoiceLineItem','ItemForMobileView','ItemCustomField','Calendar','CustomerView','TaxGovermentInoiceDetailLog']),
('TaxGovermentLastRefrenceId','آخرین پیگیری ناتمام؛ خروجی مورد انتظار LastRefrenceId','ادامه عملیات قدیمی',0,'GenerateModel.sql','تعریف موجود؛ زمان انتظار از TaxGovermentSettingInfo خوانده می‌شود و نبود ردیف آن باید بررسی شود.',['TaxGovermentSettingInfo','TaxGovermentInvoiceFinal']),
('TaxGovermentGetInvoiceHeaderForSend','سربرگ ارسال در قرارداد قبلی','فقط ثابت و کد کامنت‌شده',3,'GenerateModel.sql','تعریف دوپارامتری است؛ ثابت قبلی سه آرگومان دارد. نیاز مسیر فعال جدا بررسی شود.',['SaleInvoice','SaleInvoiceLineItem','ItemForMobileView','ItemCustomField','Calendar','CustomerView','TaxGovermentInvoiceInfo','TaxGovermentInvoiceFinal']),
('TaxGovermentGetInvoiceGroupingDetailForSend','قرارداد قدیمی اقلام گروهی','فقط ثابت؛ فراخوانی فعال پیدا نشد',3,'TaxWebAppCore8/BI/Query/Consts.cs','مرجع قدیمی؛ پیش‌نیاز قطعی همه نصب‌ها نیست.',[])]
for name,desc,scope,argc,source,status,deps in procedures:
    obj(name,'P',desc,scope,source,status,deps=deps,argc=argc)
for name in ['SaleInvoiceInfo','SaleInvoiceView','UV_TaxInfo','Uv_TaxInvoice','UV_TaxSaleInvocie']:
    p=next((p for p in (APP/'Models').rglob(name+'.cs')),None)
    obj(name,'V' if name!='SaleInvoiceInfo' else '?','مدل یا DbSet قدیمی؛ نوع واقعی و نیاز عملیاتی از دیتابیس احراز شود.','مدل قدیمی؛ استفاده فعال احراز نشده',str(p.relative_to(ROOT)).replace('\\','/') if p else 'TaxWebAppCore8/Models/DBContextMedels/NPSGeneralContext.cs','صرف وجود مدل مبنای ایجاد جدول یا ویو نیست.',model_columns(str(p.relative_to(ROOT))) if p else [])

legacy=read('GenerateModel.sql')
for name,kind,desc in [
 ('TaxGovermentInoiceDetailLog','U','لاگ اقلام با املای Inoice؛ SP قدیمی جزئیات در آن INSERT می‌کند.'),
 ('TaxGovermentInoiceHeaderLog','U','لاگ سربرگ با املای Inoice؛ با مدل InvoiceHeaderLog یک نام نیست.'),
 ('ItemForMobileView','V','مشخصات کالا در SPهای قدیمی GenerateModel.'),
 ('Calendar','U','تقویم و تاریخ تجاری در SPهای قدیمی GenerateModel.')]:
    obj(name,kind,desc,'مسیر قدیمی GenerateModel','GenerateModel.sql','DDL جدول لاگ در همین فایل موجود است؛ منابع فروش از بسته فروش تأمین شوند.')
for x in items:
    tm=re.search(r'CREATE TABLE\s+\['+re.escape(x['name'])+r'\]\s*\((.*?)\n\) ON',legacy,re.S|re.I)
    if tm:
        legacycols=[]
        for cm in re.finditer(r'^\s*\[(\w+)\]\s+\[(\w+)\](\([^\n]*?\))?([^\n]*)',tm[1],re.M):
            legacycols.append(dict(name=cm[1],sql_type=cm[2]+(cm[3] or ''),nullable='NOT NULL' not in cm[4],identity='IDENTITY' in cm[4]))
        x['legacy_ddl_source']='GenerateModel.sql';x['legacy_ddl_columns']=legacycols
        if not x['columns']:x['columns']=legacycols
    pm=re.search(r'ALTER PROCEDURE\s+\['+re.escape(x['name'])+r'\](.*?)\bAS\b',legacy,re.S|re.I)
    if pm:
        x['legacy_ddl_source']='GenerateModel.sql'
        x['legacy_sql_parameter_declaration']=pm[1].strip()
        x['legacy_sql_parameter_count']=len(re.findall(r'@\w+\s+(?:NVARCHAR|BIT|SMALLINT|UNIQUEIDENTIFIER)',pm[1],re.I))

# Preserve the original sources byte-for-byte; they are references, not an installer.
reference_files=[ROOT/'GenerateModel.sql',*sorted((APP/'Models/DBScript').glob('*.sql')),*sorted((ROOT/'Script').glob('*.sql'))]
reference_manifest=[]
for src in reference_files:
    relative=src.relative_to(ROOT)
    target=OUT/'sql/reference'/relative
    target.parent.mkdir(parents=True,exist_ok=True)
    raw=src.read_bytes();target.write_bytes(raw)
    reference_manifest.append(dict(source=str(relative).replace('\\','/'),sha256=hashlib.sha256(raw).hexdigest()))
write('sql/reference/Source-Manifest.json',json.dumps(reference_manifest,ensure_ascii=False,indent=2))

manifest=dict(title_fa='فهرست موجودیت‌های نصب سامانه مالیاتی',prepared_date='2026-12-06',
    source_commit='25ae108',source_note_fa='بر اساس فایل‌های فعلی محیط کار، شامل تغییرات ثبت‌نشده؛ دیتابیس زنده بررسی نشده است.',
    column_note_fa='sql_type فقط در موارد دارای تعریف صریح ثبت شده؛ clr_type نوع مدل است و DDL را تعیین نمی‌کند. ستون‌های منابع فروش در بعضی موارد حداقل قرارداد Setup هستند.',objects=items)
write('Database-Objects.json',json.dumps(manifest,ensure_ascii=False,indent=2))
inventory=['<!doctype html><html lang="fa" dir="rtl"><meta charset="utf-8"><title>فهرست موجودیت‌های دیتابیس</title><style>body{font-family:Tahoma,Arial;max-width:1100px;margin:32px auto;padding:0 20px;line-height:1.9;color:#15232f}table{border-collapse:collapse;width:100%;margin-bottom:20px}td,th{border:1px solid #d9d9d9;padding:7px;vertical-align:top;text-align:right}th{background:#edf1f4}h2{border-top:1px solid #ddd;padding-top:24px}code{direction:ltr;unicode-bidi:isolate}nav a{display:inline-block;margin:4px 10px}p{overflow-wrap:anywhere}</style><body><h1>فهرست موجودیت‌های دیتابیس</h1><p>۵۶ موجودیت شناسایی‌شده از سورس فعلی. نوع SQL فقط برای تعریف صریح ثبت شده است؛ نوع CLR مدل، نوع فیزیکی دیتابیس را تضمین نمی‌کند. دامنه هر مورد و وضعیت تأمین آن را بررسی کنید.</p><nav>']
for idx,x in enumerate(items):inventory.append(f'<a href="#o{idx}"><code>{html.escape(x["name"])}</code></a>')
inventory.append('</nav>')
for idx,x in enumerate(items):
    inventory.append(f'<h2 id="o{idx}"><code>{html.escape(x["name"])}</code></h2>')
    for label,key in [('نوع','kind'),('کاربرد','description_fa'),('دامنه','scope'),('تأمین و نصب','provisioning_fa'),('منبع','source')]:
        inventory.append('<p><strong>'+label+': </strong>'+html.escape(x[key])+'</p>')
    if x['dependencies']:inventory.append('<p>وابستگی‌ها: <code>'+html.escape(', '.join(x['dependencies']))+'</code></p>')
    if 'expected_parameter_count_from_call_site' in x:inventory.append('<p>تعداد آرگومان در قرارداد فراخوانی: '+str(x['expected_parameter_count_from_call_site'])+'؛ نوع و نام واقعی پارامتر SQL باید از DDL دریافت شود.</p>')
    if 'legacy_sql_parameter_declaration' in x:inventory.append('<p>پارامترهای تعریف GenerateModel: <code>'+html.escape(x['legacy_sql_parameter_declaration'])+'</code></p>')
    if x['columns']:
        inventory.append('<table><tr><th>ستون</th><th>نوع SQL یا CLR</th><th>مشخصات ثبت‌شده</th></tr>')
        for c in x['columns']:
            details=[]
            for key,label in [('nullable','Nullable'),('identity','Identity'),('primary_key','Primary key'),('key_attribute','Model Key'),('required_attribute','Model Required'),('max_length','Model MaxLength'),('default','Default'),('collation','Collation')]:
                if key in c and c[key] is not None:details.append(label+'='+str(c[key]))
            typ=c.get('sql_type',('CLR: '+c['clr_type']) if 'clr_type' in c else 'حداقل قرارداد؛ نوع مشخص نشده')
            inventory.append('<tr><td><code>'+html.escape(c['name'])+'</code></td><td><code>'+html.escape(typ)+'</code></td><td>'+html.escape(', '.join(details))+'</td></tr>')
        inventory.append('</table>')
inventory.append('</body></html>');write('Database-Inventory.fa.html','\n'.join(inventory))

# Checks write only table variables and return metadata; they never run business SPs.
required=['TaxHistory','tTaxHistoryStateParallel','Store','SaleInvoice','SaleInvoiceCustomField','SaleInvoiceLineItem','StockDocument','Item','ItemCustomField','Department','CustomerView','ItemDepartmentAssignmentView','UV_TaxInfo_BulkSale','vw_TaxGovermentInvoiceHeaderForShow','Usp_TaxCartable_DetailInfo']
direct=['tSendInvoiceTaxTissLog','TaxGovermentInvoiceInfo','TaxGovermentInvoiceFinal','TaxGovermentSendLog','vwTaxHistory','TaxGovermentSaveInvoiceInsert','TaxGovermentInvoiceFinalInsertUpdate','TaxGovermentSaveInvoiceLogInsert']
omid=['OmidInvoiceSubmission','OmidApiAttemptLog','tTisTaxErrorType']
history=['tEntityComments','tErrorsOfLog','tTisTaxErrorType','tSendInvoiceTaxTissLog','vwTaxHistory','vwTaxSendHistory']
byname={x['name']:x for x in items}
entries=[]
for n in dict.fromkeys(required+direct+omid+history):
    x=byname[n]
    group='Common' if n in required else 'Omid' if n in omid else 'Direct' if n in direct else 'History'
    entries.append("(N'%s',N'%s',N'%s',%s)"%(n,x['kind'],group,str(x.get('expected_parameter_count_from_call_site','NULL'))))
sql="""-- READ ONLY. Run on the invoice/application database with the application's SQL login.
-- Edit ServiceType and IncludeHistory below. Common/Direct is a baseline;
-- vendor-specific legacy dependencies remain in Database-Objects.json.
SET NOCOUNT ON;
DECLARE @ServiceType nvarchar(20)=N'Omid';
DECLARE @IncludeHistory bit=1;
IF @ServiceType NOT IN (N'Omid',N'NewTax',N'Tax',N'Rima',N'RimaCalculate',N'Tis')
    THROW 51000, 'Invalid ServiceType.', 1;
SELECT DB_NAME() AS DatabaseName, SUSER_SNAME() AS LoginName,
       SERVERPROPERTY('ProductVersion') AS ProductVersion,
       HAS_PERMS_BY_NAME(DB_NAME(),'DATABASE','VIEW DEFINITION') AS CanViewDefinitions;
DECLARE @Objects TABLE (Name sysname, Kind char(1), Scope nvarchar(20), ArgumentCount int NULL);
INSERT @Objects VALUES
"""+',\n'.join(entries)+""";
DECLARE @Selected TABLE(Name sysname, Kind char(1), ArgumentCount int NULL);
INSERT @Selected SELECT Name,Kind,ArgumentCount FROM @Objects
WHERE Scope=N'Common' OR (Scope=N'Omid' AND @ServiceType=N'Omid')
 OR (Scope=N'Direct' AND @ServiceType<>N'Omid')
 OR (@IncludeHistory=1 AND Name IN (N'tEntityComments',N'tErrorsOfLog',N'tTisTaxErrorType',
 N'tSendInvoiceTaxTissLog',N'vwTaxHistory',N'vwTaxSendHistory'));
SELECT r.Name,r.Kind AS ExpectedKind,o.type AS ActualKind,
 CASE WHEN o.object_id IS NULL THEN N'MISSING_OR_NOT_VISIBLE'
      WHEN o.type<>r.Kind THEN N'WRONG_OBJECT_TYPE' ELSE N'FOUND' END AS Result,
 CASE WHEN r.Kind=N'P' THEN HAS_PERMS_BY_NAME(N'dbo.'+r.Name,'OBJECT','EXECUTE')
      ELSE HAS_PERMS_BY_NAME(N'dbo.'+r.Name,'OBJECT','SELECT') END AS CanUse,
 r.ArgumentCount AS ExpectedArguments,
 CASE WHEN r.Kind=N'P' AND o.object_id IS NOT NULL THEN
  (SELECT COUNT(*) FROM sys.parameters p WHERE p.object_id=o.object_id AND p.parameter_id>0) END AS ActualArguments
FROM @Selected r LEFT JOIN sys.objects o ON o.object_id=OBJECT_ID(N'dbo.'+r.Name)
ORDER BY r.Kind,r.Name;
DECLARE @Columns TABLE(ObjectName sysname,ColumnName sysname,ExpectedType sysname NULL);
INSERT @Columns VALUES
"""
checks=[]
for n in dict.fromkeys(required+direct+omid+history):
    for c in byname[n]['columns']:
        typ=c.get('sql_type','').split('(')[0] or {'Guid':'uniqueidentifier','long':'bigint','int':'int','short':'smallint','bool':'bit'}.get(c.get('clr_type','').rstrip('?'))
        checks.append("(N'%s',N'%s',%s)"%(n,c['name'],"N'%s'"%typ if typ else 'NULL'))
for n,col in [('TaxHistory','InvoiceId'),('tTaxHistoryStateParallel','fInvoiceID'),('tSendInvoiceTaxTissLog','fInvoiceID')]:
    checks=[s for s in checks if not s.startswith("(N'%s',N'%s',"%(n,col))]
    checks.append("(N'%s',N'%s',N'uniqueidentifier')"%(n,col))
sql+=',\n'.join(checks)+""";
SELECT e.ObjectName,e.ColumnName,e.ExpectedType,TYPE_NAME(c.system_type_id) AS ActualType,
 c.max_length,c.precision,c.scale,c.is_nullable,c.is_identity,
 CASE WHEN c.column_id IS NULL THEN N'MISSING_OR_NOT_VISIBLE'
 WHEN e.ExpectedType IS NOT NULL AND TYPE_NAME(c.system_type_id)<>e.ExpectedType THEN N'TYPE_MISMATCH'
 ELSE N'FOUND_CHECK_LENGTH_NULLABILITY' END AS Result
FROM @Columns e JOIN @Selected r ON r.Name=e.ObjectName
LEFT JOIN sys.columns c ON c.object_id=OBJECT_ID(N'dbo.'+e.ObjectName) AND c.name=e.ColumnName
ORDER BY e.ObjectName,e.ColumnName;
-- Compile tables/views with TOP(0). No invoice rows are fetched.
DECLARE @Name sysname,@Statement nvarchar(max);
DECLARE ReadChecks CURSOR LOCAL FAST_FORWARD FOR SELECT Name FROM @Selected WHERE Kind IN ('U','V');
OPEN ReadChecks; FETCH NEXT FROM ReadChecks INTO @Name;
WHILE @@FETCH_STATUS=0
BEGIN
 BEGIN TRY
  SET @Statement=N'SELECT TOP (0) * FROM dbo.'+QUOTENAME(@Name)+N';';
  EXEC sys.sp_executesql @Statement;
  SELECT @Name AS ObjectName,N'READ_COMPILES' AS ReadResult;
 END TRY
 BEGIN CATCH
  SELECT @Name AS ObjectName,ERROR_NUMBER() AS ErrorNumber,ERROR_MESSAGE() AS ReadError;
 END CATCH;
 FETCH NEXT FROM ReadChecks INTO @Name;
END;
CLOSE ReadChecks; DEALLOCATE ReadChecks;
-- No final PASS is inferred: review every result plus length, nullability, keys,
-- defaults, indexes and the active provider's Setup page.
"""
write('sql/00-Check-ApplicationDatabase.sql',sql)
write('sql/01-Check-ConfigurationDatabase.sql',"""-- READ ONLY. Run on the database containing dbo.TaxConfiguration.
SET NOCOUNT ON;
SELECT DB_NAME() AS DatabaseName,SUSER_SNAME() AS LoginName;
IF OBJECT_ID(N'dbo.TaxConfiguration',N'U') IS NULL
BEGIN
 SELECT N'MISSING_OR_NOT_VISIBLE' AS Result;
 RETURN;
END;
SELECT c.name,TYPE_NAME(c.system_type_id) AS TypeName,c.max_length,c.is_nullable,c.collation_name
FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.TaxConfiguration');
SELECT HAS_PERMS_BY_NAME(N'dbo.TaxConfiguration','OBJECT','SELECT') AS CanRead,
 HAS_PERMS_BY_NAME(N'dbo.TaxConfiguration','OBJECT','INSERT') AS CanInsert,
 HAS_PERMS_BY_NAME(N'dbo.TaxConfiguration','OBJECT','UPDATE') AS CanUpdate;
-- Dynamic SQL also works when an old table lacks SettingType.
EXEC sys.sp_executesql N'SELECT COUNT_BIG(*) AS SettingCount FROM dbo.TaxConfiguration;';
IF COL_LENGTH(N'dbo.TaxConfiguration',N'SettingType') IS NOT NULL
 EXEC sys.sp_executesql N'SELECT SettingType,COUNT_BIG(*) AS SettingCount
 FROM dbo.TaxConfiguration GROUP BY SettingType;';
-- Only ServiceType is returned. Passwords, keys and connection values are not printed.
EXEC sys.sp_executesql N'SELECT SettingValue AS ActiveService FROM dbo.TaxConfiguration
 WHERE SettingKey=N''ServiceType'';';
""")
write('sql/02-Inspect-Dependencies.sql',"""-- READ ONLY. This script returns database definitions, not invoice data.
-- Save the results in a restricted location: customer modules may contain literals.
SET NOCOUNT ON;
SELECT SCHEMA_NAME(o.schema_id) AS SchemaName,o.name,o.type_desc,m.definition
FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id=o.object_id
WHERE o.is_ms_shipped=0 AND (o.name LIKE N'TaxGoverment%' OR o.name LIKE N'%TaxHistory%'
 OR o.name LIKE N'UV%Tax%' OR o.name LIKE N'UV%Tiss%' OR o.name=N'Usp_TaxCartable_DetailInfo')
ORDER BY o.type_desc,o.name;
SELECT OBJECT_SCHEMA_NAME(d.referencing_id) AS ReferencingSchema,
 OBJECT_NAME(d.referencing_id) AS ReferencingObject,d.referenced_server_name,
 d.referenced_database_name,d.referenced_schema_name,d.referenced_entity_name
FROM sys.sql_expression_dependencies d
WHERE OBJECT_NAME(d.referencing_id) LIKE N'%Tax%'
 OR OBJECT_NAME(d.referencing_id) LIKE N'%Tiss%'
 OR d.referenced_entity_name=N'TaxHistory';
SELECT tr.name,OBJECT_SCHEMA_NAME(tr.parent_id) AS ParentSchema,
 OBJECT_NAME(tr.parent_id) AS ParentName,tr.is_disabled,m.definition
FROM sys.triggers tr LEFT JOIN sys.sql_modules m ON m.object_id=tr.object_id
WHERE tr.is_ms_shipped=0;
-- SQL Agent jobs are separate in msdb. DBA may run the following query there:
-- SELECT j.name,s.step_id,s.step_name,s.database_name,s.command
-- FROM msdb.dbo.sysjobs j JOIN msdb.dbo.sysjobsteps s ON s.job_id=j.job_id
-- WHERE s.command LIKE N'%TaxHistory%';
-- Dynamic SQL, synonyms, cross-server modules and encrypted definitions need manual review.
""")

template = '''<?xml version="1.0" encoding="utf-8"?>
<!-- Fill every REPLACE value before first startup. Example uses Omid.
     Place a private copy under Resources/CustomerID/CustomerInformation.local.xml.
     SQL TaxConfiguration becomes the configuration source after initial import. -->
<DTOServerInfo>
  <CustomerName>REPLACE_CUSTOMER_NAME</CustomerName>
  <ServiceType>Omid</ServiceType>
  <DataBaseType>baran</DataBaseType>
  <DataBaseServer>REPLACE_SQL_SERVER</DataBaseServer>
  <DbName>REPLACE_EXISTING_SALES_DATABASE</DbName>
  <UserId>REPLACE_SQL_USER</UserId>
  <UserPass>REPLACE_SQL_PASSWORD</UserPass>
  <ConnectionTimeOut>30</ConnectionTimeOut>
  <MEMORY_ID>REPLACE_MEMORY_ID</MEMORY_ID>
  <TINS>REPLACE_SELLER_ECONOMIC_CODE</TINS>
  <StoreId>0</StoreId>
  <OMID_API_URL>https://REPLACE_VENDOR_HOST/</OMID_API_URL>
  <OMID_API_KEY>REPLACE_API_KEY</OMID_API_KEY>
  <OMID_API_SECRET>REPLACE_API_SECRET</OMID_API_SECRET>
  <OMID_AES_KEY_BASE64>REPLACE_AES_KEY_BASE64</OMID_AES_KEY_BASE64>
  <OMID_AES_IV_BASE64>REPLACE_AES_IV_BASE64</OMID_AES_IV_BASE64>
  <OMID_USERNAME>REPLACE_OMID_USERNAME</OMID_USERNAME>
  <OMID_PASSWORD>REPLACE_OMID_PASSWORD</OMID_PASSWORD>
</DTOServerInfo>
'''
write('templates/CustomerInformation.local.example.xml',template)
write('templates/appsettings.Production.example.json',json.dumps({
 'ConnectionStrings':{'TaxConfiguration':'Server=REPLACE_SERVER;Database=REPLACE_SETTINGS_DB;User ID=REPLACE_USER;Password=REPLACE_PASSWORD;TrustServerCertificate=True;Connection Timeout=30;'},
 'SystemTools':{'Password':'REPLACE_WITH_STRONG_PASSWORD'},
 'Logging':{'LogLevel':{'Default':'Information','Microsoft.AspNetCore':'Warning'}},
 'AllowedHosts':'REPLACE_HOSTNAME'},ensure_ascii=False,indent=2))

# One authored content structure feeds the Word and browser editions.
pages=[]
def page(title):
    parts=[]; pages.append((title,parts)); return parts
def para(p,s): p.append(('p',s))
def table(p,headers,rows): p.append(('table',(headers,rows)))
def code(p,s): p.append(('code',s))

p=page('راهنمای نصب سامانه ارسال فاکتور به مالیات')
para(p,'برای نصب، ابتدا دیتابیس فروش و مسیر ورود فاکتور به کارتابل را آماده کنید، سپس تنظیمات مشتری و سرویس را وارد کنید و خروجی انتشار وب را روی سرور قرار دهید. آماده بودن صفحه وب به‌تنهایی به معنی آماده بودن ارسال و استعلام نیست.')
para(p,'مبنای این سند، نسخه TaxWebAppCore8 با TargetFramework=net8.0، معماری x64 و AssemblyVersion=4.0.0.1 است. پروژه‌های قدیمی TaxServiceAndApp، TestTemp و سرویس‌های دیگر Solution هدف این نصب نیستند. اطلاعات از سورس فعلی محیط کار در ۲۰۲۶/۱۲/۰۶ استخراج شده‌اند؛ شناسه HEAD برابر 25ae108 است و محیط کار تغییرات ثبت‌نشده دارد.')
table(p,['خروجی بسته','کاربرد'],[
('Installation-Guide.fa.docx','نسخه قابل ویرایش همین راهنما؛ شامل مراحل، جدول‌ها، ویوها، SPها و رفع اشکال.'),
('Installation-Guide.fa.html','نسخه راست‌به‌چپ قابل مشاهده و جست‌وجو در مرورگر.'),
('Database-Objects.json','فهرست موجودیت‌ها، توضیح، مسیر منبع، وابستگی و ستون‌های شناسایی‌شده.'),
('Database-Inventory.fa.html','نسخه قابل مطالعه فهرست موجودیت‌ها و مشخصات ستون‌ها در مرورگر.'),
('sql/00 ، sql/01 ، sql/02','بررسی ساختار دیتابیس برنامه، تنظیمات و استخراج وابستگی‌ها؛ فقط خواندن.'),
('sql/reference','نسخه بدون تغییر اسکریپت‌های اصلی پروژه و فهرست SHA-256 منابع؛ نیازمند تطبیق پیش از اجرا.'),
('templates','نمونه تنظیمات فاقد رمز یا اطلاعات واقعی مشتری.')])
para(p,'این بسته راهنمای آماده‌سازی و ابزار تشخیص است؛ نصب‌کننده کامل دیتابیس خالی نیست. GenerateModel.sql ریشه، تعریف جدول‌های نتیجه و شش SP قدیمی را دارد؛ تعریف چند رویه دیگر و منابع فروش باید از نصب معتبر تأمین شود. ساختار واقعی دیتابیس مشتری در این بررسی در دسترس نبوده است.')
para(p,'دامنه نصب فعلی: دیتابیس فروش و اطلاعات عملیاتی برنامه عمدتاً مشترک‌اند. فقط مقصد TaxConfiguration می‌تواند مستقل باشد. فایل Docs/DatabaseSeparationChecklist.md برنامه آینده است و نباید به‌عنوان قابلیت اجراشده مبنای نصب قرار گیرد.')

p=page('۱. پیش‌نیازها و اطلاعات تحویل نصب')
table(p,['مورد','آماده‌سازی لازم'],[
('سرور وب','Windows x64 با IIS؛ نصب Hosting Bundle متناظر با net8.0 و ASP.NET Core Module. ماشین ساخت به SDK سازگار با net8.0 نیاز دارد.'),
('SQL Server','دیتابیس معتبر فروش باران، دسترسی شبکه و حساب اختصاصی SQL. نسخه و Compatibility Level در محیط واقعی ثبت شوند؛ حداقل نسخه قطعی از سورس قابل تضمین نیست.'),
('فایل‌های ساخت','TaxWebAppCore8، ClsTools و NewTaxSdk؛ فایل محلی DLL/NPSDTOModels.dll نیز باید موجود باشد. مسیرهای پروژه را حفظ کنید.'),
('اطلاعات مشتری','نام مشتری، ServiceType، MEMORY_ID، TINS، سرور و نام دیتابیس، حساب SQL و مهلت اتصال.'),
('شبکه و زمان','دسترسی سرور اجرا به SQL و آدرس HTTPS سرویس منتخب؛ ساعت و منطقه زمانی سیستم بررسی شوند. امید در HttpClient از پروکسی سیستم استفاده نمی‌کند.'),
('فایل‌های مشتری','نسخه پشتیبان تنظیمات، کلید خصوصی یا گواهی لازم و مجوز خواندن حساب اجرای برنامه؛ کلید در wwwroot قرار نگیرد.'),
('پشتیبان','پشتیبان دیتابیس، پوشه انتشار قبلی، TaxConfiguration و فایل تنظیمات مشتری پیش از تغییر ساختار.')])
para(p,'مسئول نصب، مسئول دیتابیس و مسئول حساب سرویس باید پیش از اجرا مشخص باشند. در برگه تحویل، نام دیتابیس فروش، دیتابیس تنظیمات، مسیر انتشار، حساب Application Pool، میزبان سرویس و محل پشتیبان را ثبت کنید؛ رمز و کلید را در برگه عمومی ننویسید.')
para(p,'وجود PackageReference برای Redis، RabbitMQ یا SQLite در csproj به‌تنهایی الزام نصب این سرویس‌ها را ثابت نمی‌کند. در Program.cs مسیر اصلی از حافظه داخلی برای cache و SQL Server برای داده‌های عملیاتی استفاده می‌کند. فایل App_Data/GeneralDb.sqlite در خروجی پروژه کپی می‌شود و هنگام بسته‌بندی باید وضعیت آن بررسی شود.')
para(p,'منبع فنی پروژه: TaxWebAppCore8.csproj و Program.cs. جزئیات IIS بر اساس راهنمای Microsoft در بخش منابع آمده است؛ این سند گواهی پشتیبانی چرخه عمر نسخه چارچوب نیست.')

p=page('۲. ترتیب اجرای نصب و معیار پایان هر مرحله')
table(p,['مرحله','کار و معیار پذیرش'],[
('۱ — ثبت وضع موجود','پشتیبان بگیرید؛ سرویس فعال و نسخه فایل‌ها را ثبت کنید؛ عملیات ارسال هم‌زمان در بازه ارتقا متوقف شود.'),
('۲ — بررسی دیتابیس فروش','sql/00 را با ServiceType صحیح اجرا کنید. نبودن یا نامرئی بودن اشیا، خطای کامپایل ویو و اختلاف ستون‌ها مشخص شوند.'),
('۳ — تأمین اشیای ناقص','GenerateModel و فایل‌های DBScript را با مدل تطبیق دهید؛ تعریف SPهای فاقد فایل و Trigger یا Job تغذیه TaxHistory از نصب مرجع تأمین شود.'),
('۴ — آماده‌سازی ساختار','ابتدا اشیای فروش، بعد جدول‌های داخلی، سپس ویوها و SPها آماده شوند. اسکریپت‌های قدیمی مستقیم روی دیتابیس مشتری اجرا نشوند.'),
('۵ — ورود تنظیمات اولیه','نمونه XML کامل شود یا TaxConfiguration از قبل مقداردهی شود. مقصد جدول تنظیمات و مقصد فاکتورها جداگانه بررسی شوند.'),
('۶ — ساخت و انتشار','پروژه وب را به‌تنهایی publish کنید؛ محتویات خروجی، تنظیمات Production و دسترسی فایل‌ها را بررسی کنید.'),
('۷ — راه‌اندازی و Setup','برنامه را اجرا، ابزارهای سیستم را باز و بررسی سرویس منتخب را انجام دهید. ایجاد خودکار برخی اشیا جایگزین بررسی کامل نیست.'),
('۸ — تحویل عملیاتی','کارتابل و جزئیات کنترل شوند؛ یک صورتحساب آزمایشی در محیط مجاز ارسال و تا پاسخ استعلام دنبال شود. نتیجه و روش بازگشت ثبت شوند.')])
para(p,'اسکریپت‌های این بسته به دیتابیس متصل نشده‌اند و هیچ تغییری روی SQL Server انجام نشده است. اسکریپت‌های تشخیص فقط جدول متغیر محلی و metadata می‌خوانند؛ SP تجاری را اجرا نمی‌کنند و ردیف فاکتور بازیابی نمی‌کنند.')
code(p,"sqlcmd -S SERVER -d SALES_DB -E -b -i Deployment\\sql\\00-Check-ApplicationDatabase.sql\nsqlcmd -S SERVER -d SETTINGS_DB -E -b -i Deployment\\sql\\01-Check-ConfigurationDatabase.sql")
para(p,'دستورهای بالا نمونه با احراز هویت ویندوز هستند. برای سنجش مجوز واقعی، همین فایل‌ها را با حساب اتصال برنامه در SSMS اجرا کنید؛ رمز SQL را در خط فرمان یا فایل عمومی قرار ندهید. خروجی چند مجموعه نتیجه دارد و نتیجه نهایی PASS صادر نمی‌کند.')

p=page('۳. راه‌اندازی تنظیمات و اتصال‌ها')
para(p,'ترتیب شروع در Program.cs: مسیر Resources تعیین می‌شود؛ TaxConfigurationStore.Open جدول تنظیمات را باز می‌کند؛ BMain سرویس را از تنظیمات می‌سازد؛ سپس DatabaseStartupInitializer اجرا می‌شود. خطای تنظیمات می‌تواند قبل از دسترسی به صفحه ابزارها مانع بالا آمدن برنامه شود.')
table(p,['مسیر','روش کار'],[
('نصب با XML اولیه','از templates/CustomerInformation.local.example.xml کپی خصوصی بسازید و همه REPLACEها را کامل کنید. آن را کنار خروجی برنامه در Resources/CustomerID/CustomerInformation.local.xml قرار دهید.'),
('مقصد جدول تنظیمات','ConnectionStrings:TaxConfiguration یا متغیر محیطی ConnectionStrings__TaxConfiguration مقصد SQL تنظیمات را مشخص می‌کند. اگر نبود، اتصال از XML فعال استخراج می‌شود.'),
('اولویت فایل','CustomerInformation.local.xml بر CustomerInformation.xml اولویت دارد؛ مسیر مبنا AppContext.BaseDirectory است، نه الزاماً پوشه جاری خط فرمان.'),
('ورود اولیه','فقط اگر جدول تنظیمات خالی باشد، داده XML وارد می‌شود. تعریف ConnectionString برای جدول خالی، نیاز به XML اولیه را حذف نمی‌کند.'),
('نصب بدون XML','ConnectionString مستقل و جدول از قبل پرشده لازم است؛ ServiceType معتبر و کلیدهای اتصال فاکتورها و سرویس فعال باید کامل باشند.'),
('اتصال فاکتورها','DataBaseServer، DbName، UserId، UserPass و ConnectionTimeOut داخل تنظیمات، اتصال داده عملیاتی را می‌سازند؛ DataBaseType معمول نصب باران برابر baran است.')])
para(p,'ساختار TaxConfiguration: کلید SettingKey از نوع nvarchar(128) با کلید اصلی و collation حساس به بایت Latin1_General_100_BIN2؛ مقدار SettingValue از نوع nvarchar(max)؛ دسته SettingType از نوع nvarchar(16). دسته‌ها Public، Omid، Rima، RimaCalculate و Direct هستند. مقدار ServiceType یکی از Omid، NewTax، Tax، Rima، RimaCalculate یا Tis است.')
para(p,'برنامه فقط Public و دسته سرویس فعال را برای اجرا بارگذاری می‌کند. فرم /CustomerSettings با رمز SystemTools:Password قابل دسترسی است؛ تنظیمات محیطی معادل آن SystemTools__Password است. پس از ذخیره، Application Pool یا برنامه را راه‌اندازی مجدد کنید. تست اتصال فرم فقط SELECT 1 است و آماده بودن جدول‌ها یا اعتبار کلید سرویس را ثابت نمی‌کند.')
para(p,'منبع: BI/TaxConfigurationStore.cs، BI/CustomerSettingsStore.cs و Docs/CustomerSettings.md. فایل نمونه appsettings این بسته را با حفظ تنظیمات Logging و SMTP نصب خود ادغام کنید؛ آن را بدون جایگزینی مقادیر نمونه فعال نکنید.')

p=page('۴. تنظیمات اختصاصی سرویس‌ها')
table(p,['سرویس','کلیدها و کنترل نصب'],[
('Omid','OMID_API_URL، OMID_API_KEY، OMID_API_SECRET، OMID_AES_KEY_BASE64، OMID_AES_IV_BASE64، OMID_USERNAME و OMID_PASSWORD؛ همراه MEMORY_ID و TINS. کلید و IV باید Base64 معتبر مطابق قرارداد امید باشند.'),
('NewTax','NEWTAX_API_URL از نوع HTTPS، NEWTAX_PRIVATE_KEY_PATH، MEMORY_ID و TINS. فایل PEM از نوع PKCS#8 با BEGIN PRIVATE KEY؛ MEMORY_ID شامل ۶ حرف بزرگ لاتین یا رقم است. کلید عمومی متناظر در کارپوشه ثبت شود.'),
('Tax','API_URL، TokenType و فایل‌های کلید، گواهی یا کتابخانه توکن متناسب با روش انتخاب‌شده. FILE_CERTIFICATE، FILE_KEY_PRIVATE، LIBRARY_PATH، CertificateName و PASSWORD طبق قرارداد همین مشتری تکمیل شوند.'),
('RimaCalculate','API_URL عمومی، RIMA_V0_API_KEY و SBC در دسته RimaCalculate. آدرس حالت API Key باید HTTPS باشد؛ هدر احراز هویت X-Api-Key است.'),
('Rima','API_URL و اطلاعات احراز هویت متناسب با مسیر فعال ریما. سازگاری مسیر قدیمی با طبقه‌بندی تنظیمات باید پیش از تحویل بررسی شود.'),
('Tis','API_URL و اطلاعات قرارداد تیس؛ دسته بارگذاری فعلی Public است. وابستگی‌های قدیمی UV_TissInfo و گروه فاکتورها نیز بررسی شوند.')])
para(p,'نکته ریما: CertificateName، PASSWORD و FILE_KEY_PRIVATE در طبقه‌بندی فعلی Direct هستند و هنگام اجرای Rima و RimaCalculate بارگذاری نمی‌شوند. مسیر API Key ریما با محاسبه مستقل است؛ مسیر قدیمی بدون API Key به بررسی کد و تنظیمات مشترک نیاز دارد و آماده بودن آن در این راهنما تأیید نشده است.')
para(p,'تست امید در فرم تنظیمات، با مقادیر موقت و بدون ذخیره، ورود سرویس را بررسی می‌کند و فاکتور ارسال نمی‌کند. تست موفق جای ذخیره و راه‌اندازی مجدد را نمی‌گیرد. نشانی نمونه service.omid.tax در فایل قدیمی نمونه، مبنای قطعی آدرس عملیاتی مشتری نیست؛ آدرس را از قرارداد معتبر بگیرید.')
para(p,'هر جدول TaxConfiguration یک مجموعه تنظیمات فعال دارد. با تغییر مقادیر اتصال فاکتورها، خود جدول تنظیمات جابه‌جا نمی‌شود. اطلاعات هر مشتری و مسیر کلیدهای او را مستقل نگه دارید و نسخه پشتیبان جدول را به‌عنوان اطلاعات محرمانه نگهداری کنید.')

p=page('۵. جدول‌های مشترک کارتابل و خطا')
for name in ['TaxHistory','tTaxHistoryStateParallel','tSendInvoiceTaxTissLog','tErrorsOfLog','tTisTaxErrorType','tEntityComments']:
    x=byname[name]
    para(p,name)
    para(p,x['description_fa']+' '+x['provisioning_fa'])
para(p,'شناسه منطقی فاکتور در مدل‌های TaxHistory، tTaxHistoryStateParallel و tSendInvoiceTaxTissLog از نوع Guid است. برای نصب تازه، قرارداد SQL باید uniqueidentifier باشد؛ فایل‌های قدیمی به‌ترتیب nvarchar(100) یا nvarchar(max) دارند. در ارتقا، مقادیر نامعتبر، NULLها و وابستگی‌ها پیش از تبدیل نوع بررسی شوند؛ تبدیل خودکار روی داده مشتری در این بسته انجام نمی‌شود.')
para(p,'اسکریپت‌های قدیمی tTaxHistoryStateParallel و tSendInvoiceTaxTissLog ستون fTaxID را ندارند، ولی مدل فعلی از آن استفاده می‌کند. همچنین ساخت TaxHistory داده کارتابل را تولید نمی‌کند. مسیر درج و به‌روزرسانی آن باید با Trigger، Job یا SP موجود در نصب واقعی مشخص شود؛ در سورس فعلی مسیر قابل اتکای ایجاد این ردیف‌ها پیدا نشد.')
para(p,'منابع: Models/DBScript فایل‌های ۱ تا ۶، Models/SharedDTO و BI/Omid/OmidSetupCatalog.cs. در Database-Objects.json ستون‌ها و مشخصات صریح مدل یا کاتالوگ ثبت شده‌اند؛ همه ارتباط‌های InvoiceId در این بخش الزاماً Foreign Key فیزیکی ندارند.')

p=page('۶. جدول‌های نتیجه ارسال و امید')
for name in ['TaxGovermentInvoiceInfo','TaxGovermentInvoiceFinal','TaxGovermentSendLog','OmidInvoiceSubmission','OmidApiAttemptLog']:
    x=byname[name]
    para(p,name)
    para(p,x['description_fa']+' '+x['provisioning_fa'])
para(p,'کلید اصلی OmidInvoiceSubmission برابر InvoiceId از نوع uniqueidentifier است. RequestId و TrackingId هر دو nvarchar(100) و دو مفهوم جدا هستند؛ استعلام به RequestId نیاز دارد. State از نوع nvarchar(20) است و CreatedUtc و UpdatedUtc مقدار پیش‌فرض SYSUTCDATETIME دارند. ستون‌های LastErrorStage، LastInquiryResponseJson و LastInquiryUtc برای تشخیص خطا و آخرین پاسخ لازم‌اند.')
para(p,'ایندکس IX_OmidApiAttemptLog_InvoiceId_CreatedUtc بر InvoiceId و CreatedUtc نزولی تعریف شده است. وضعیت‌های Prepared، Sending، Pending، Accepted، Failed و Unknown در منطق فعلی امید دیده می‌شوند. رکوردهای در انتظار یا نامشخص را برای آزاد کردن ارسال مجدد حذف نکنید؛ شناسه پیگیری و پاسخ واقعی باید تعیین تکلیف شوند.')
para(p,'GenerateModel دو جدول TaxGovermentInoiceDetailLog و TaxGovermentInoiceHeaderLog با املای Inoice دارد؛ نام دومی با مدل TaxGovermentInvoiceHeaderLog یکسان نیست. TaxGovermentSettingInfo نیز در GenerateModel تعریف شده و SP قدیمی TaxGovermentLastRefrenceId از آن زمان انتظار می‌خواند؛ جای TaxConfiguration را نمی‌گیرد. ستون‌های Url و Tins مدل در این DDL قدیمی وجود ندارند.')

p=page('۷. ویوهای مورد نیاز و وابستگی‌ها')
table(p,['ویو','هدف و پیش‌نیاز'],[(x[0],x[1]+'؛ وابسته به '+', '.join(x[4])+'. '+x[5]) for x in view_defs])
para(p,'برای کارتابل، تعریف فعلی OmidSetupCatalog از SaleInvoice نیز می‌خواند و ستون‌های InvoiceDate و fTaxID را برمی‌گرداند. فایل vw_TaxGovermentInvoiceHeaderForShow-9.sql قدیمی این دو ستون را ندارد. DBBridge برای فیلتر تاریخ از InvoiceDate استفاده می‌کند؛ نبود این ستون می‌تواند حتی با وجود ویو، فهرست را خراب کند.')
para(p,'در vwTaxHistory مدل، fInvoiceID از نوع string است، درحالی‌که مدل جدول وضعیت Guid است. مدل vwTaxSendHistory نیز fInvoiceID را string می‌داند. پس از اصلاح نوع شناسه جدول، نوع خروجی ویوها باید صریحاً با مدل‌ها تطبیق داده شود. تغییر نوع جدول بدون بررسی خروجی ویو کافی نیست.')
para(p,'وابستگی UV_TaxInfo_BulkSale از داخل UNION ALL رویه جزئیات وجود دارد؛ استفاده نکردن از فروش عمده لزوماً نیاز به تعریف این ویو را حذف نمی‌کند. ستون‌های شاخه عمده از فایل مرجع SP در فهرست JSON استخراج شده‌اند.')

p=page('۸. رویه اصلی و رویه‌های ثبت نتیجه')
table(p,['رویه','قرارداد و تأمین'],[
('Usp_TaxCartable_DetailInfo','سه پارامتر به ترتیب @InvoiceID از نوع uniqueidentifier، @BookerStoreID از نوع int و @BookerWorkstationID از نوع int. خروجی شامل فیلدهای سربرگ، کالا، مبالغ و مالیات است؛ خواندن فاکتور باید با همین سه شناسه کنترل شود.'),
('TaxGovermentSaveInvoiceInsert','پنج پارامتر در GenerateModel.sql: InvoiceId از نوع uniqueidentifier و ReferenceNumber، Status، InvoiceUniqueId و UId متنی. شرط OR 1=1 در تعریف قدیمی، هر بار رکورد جدید درج می‌کند.'),
('TaxGovermentInvoiceFinalInsertUpdate','شش پارامتر در GenerateModel.sql: InvoiceId، LastStatus، Done، TaxId، LastRefrenceId و Cancel. دو پارامتر Done و Cancel از نوع bit هستند؛ ابطال با پسوند #R در InvoiceId ثبت می‌شود.'),
('TaxGovermentSaveInvoiceLogInsert','پنج آرگومان: ReferenceNumber، Status، UId، Data و PacketType. تعریف در DatabaseStartupInitializer موجود است؛ رویه نتیجه استعلام را در TaxGovermentSendLog ثبت می‌کند.')])
para(p,'طول InvoiceUniqueId در جدول GenerateModel برابر ۵۰ و پارامتر SP برابر ۱۰۰ است؛ LastStatus و TaxId نیز در جدول ۵۰ و در SP ثبت نهایی ۱۰۰ هستند. پیش از نصب این اختلاف‌ها با داده واقعی تطبیق داده شوند. برای رویه‌های فاقد DDL، تعداد آرگومان فقط از فراخوانی معلوم است. فایل sql/02 برای مقایسه تعریف مستقر با مرجع است.')
para(p,'اسکریپت مرجع Usp_TaxCartable_DetailInfo-10.sql به‌صورت EmbeddedResource با نام OmidSetup.Detail.sql در پروژه وارد شده است. نسخه Script/Usp_TaxCartable_DetailInfo_Fixed.sql نیز وجود دارد، اما صرف نام Fixed نشان نمی‌دهد همین نسخه در خروجی فعال است. نسخه مستقر، نسخه تعبیه‌شده و DDL مرجع را مقایسه کنید.')
para(p,'در SQL مرجع و ویوی عمده مقدار ثابت tins و تنظیمات زمانی دیده می‌شود. امید و NewTax شماره اقتصادی را از تنظیمات جایگزین می‌کنند؛ رفتار سایر سرویس‌ها باید با خروجی واقعی کنترل شود. شناسه اقتصادی، سریال، تاریخ، واحد پول و جمع مالیات هر مشتری را پیش از ارسال اول تأیید کنید.')

p=page('۹. SPهای قدیمی، مدل‌ها و وابستگی‌های فروش')
table(p,['نام','کاربرد و وضعیت'],[(x[0],x[1]+'. '+x[5]) for x in procedures[4:]])
para(p,'در DBBridge.GetInvoice، ثابت TaxGovermentGetListInvoiceHeaderForShow دارای ۹ جایگاه قالب است ولی string.Format فقط InvoiceID دریافت می‌کند. این مورد یک اشکال کد یا قرارداد است و با ساختن SP برطرف نمی‌شود. نمایش جزئیات در مسیر مربوط باید در پذیرش نصب بررسی و جداگانه اصلاح شود.')
para(p,'منابع فروش شامل Store، SaleInvoice، SaleInvoiceCustomField، SaleInvoiceLineItem، StockDocument، StockDocumentLineItem، Item، ItemCustomField، Department و SaleInvoiceTaxReference و ویوهای CustomerView، ItemDepartmentAssignmentView، ThirdPartyView، SupplierView و EmployeeView است. SPهای قدیمی GenerateModel به ItemForMobileView و Calendar نیز وابسته‌اند؛ مسیر تیس Uv_TissInvoice و InvoiceType را می‌خواهد.')
para(p,'منابع فروش باید از بسته اصلی فروش تأمین شوند. مدل‌های Store و برخی مدل‌های قدیمی ستون‌های بیشتری از حداقل بررسی Setup دارند؛ سبز شدن چند ستون حداقلی، سازگاری کل دیتابیس فروش را اثبات نمی‌کند. SaleInvoiceInfo، SaleInvoiceView، UV_TaxInfo، Uv_TaxInvoice و UV_TaxSaleInvocie به‌عنوان مدل‌های قدیمی در JSON ثبت شده‌اند و الزام عمومی نصب محسوب نشده‌اند.')

p=page('۱۰. ترتیب اجرای اسکریپت‌ها و رفتار Setup')
table(p,['ترتیب','اقدام'],[
('الف — منابع فروش','جدول‌ها و ویوهای استاندارد باران و وابستگی‌های عمده را آماده کنید. با sql/02 وابستگی‌های انتقالی و Triggerها را استخراج کنید.'),
('ب — جدول‌های داخلی','پس از تطبیق مدل، ساخت tEntityComments، tSendInvoiceTaxTissLog، tErrorsOfLog، tTisTaxErrorType، tTaxHistoryStateParallel و TaxHistory؛ نسخه شماره‌دار قدیمی مبنای اجرای بی‌بررسی نیست.'),
('پ — ثبت نتیجه','برای سرویس‌های مربوط، جدول‌های InvoiceInfo، InvoiceFinal و SendLog و SPهای ثبت را از GenerateModel پس از تطبیق آماده کنید؛ نام کامل با پیشوند TaxGoverment است.'),
('ت — ویو و جزئیات','ویو عمده، سه ویوی کارتابل و تاریخچه و SP جزئیات بعد از منابعشان ساخته شوند؛ ستون‌ها و نوع خروجی‌ها با مدل فعلی تطبیق داده شوند.'),
('ث — امید','OmidInvoiceSubmission و OmidApiAttemptLog را از Setup امید بسازید؛ برای نصب موجود اسکریپت‌های AddRequestId و AddInquiryAndAttemptLogs را با پیش‌شرط آن‌ها بررسی کنید.'),
('ج — تنظیمات','TaxConfiguration را در مقصد تنظیمات آماده کنید. اسکریپت TaxConfiguration-RimaCalculateSettingType.sql فقط ارتقای جدول موجود است و نصب اولیه محسوب نمی‌شود.')])
para(p,'فایل‌های شماره‌دار Models/DBScript دارای USE [RWP_Sale_DB] هستند؛ مقصد را پیش از اجرا اصلاح کنید. فایل‌های ویو و SP از ALTER استفاده می‌کنند و برای شیء ناموجود قابل اجرا نیستند. جداول با CREATE ساخته می‌شوند و اجرای دوباره روی شیء موجود خطا می‌دهد. گزینه OPTIMIZE_FOR_SEQUENTIAL_KEY در اسکریپت‌های قدیمی با نسخه SQL مقصد بررسی شود.')
para(p,'GenerateModel نیز نصب‌کننده قابل اجرای مجددِ تضمین‌شده نیست: شرط نام ثابت برای DEFAULT بی‌نام LastResponseCheckTime می‌تواند در اجرای بعدی دوباره ADD کند؛ SPهای سربرگ و اقلام قدیمی دو پارامتر دارند، درحالی‌که ثابت‌های برنامه سه آرگومان می‌دهند. نسخه اصلی همه فایل‌های SQL در sql/reference با مسیر منبع حفظ شده است.')
para(p,'/OmidSetup فقط وقتی سرویس فعال Omid باشد در دسترس است. از تعاریف محدود کاتالوگ، اشیای مفقود را پس از بررسی وابستگی می‌سازد؛ شیء موجود ناسازگار را خودکار ALTER نمی‌کند. /NewTaxSetup فقط بررسی می‌کند و هیچ جدول یا رویه‌ای ایجاد نمی‌کند. هر دو صفحه با رمز ابزارهای سیستم محافظت می‌شوند.')
para(p,'DatabaseStartupInitializer فقط رویه SaveInvoiceLog را در صورت نبودن و جدول OmidApiAttemptLog و بعضی ستون‌های امید را تضمین می‌کند؛ خطاها را لاگ می‌کند و ممکن است برنامه ادامه یابد. EnsureDatabaseSchema در NPSGeneralContext عملاً شامل کدهای کامنت‌شده است؛ از راه‌اندازی برنامه انتظار نصب کامل دیتابیس نداشته باشید.')

p=page('۱۱. ساخت خروجی و استقرار روی IIS')
para(p,'از ریشه مخزن، پروژه وب اصلی را منتشر کنید. مسیر نمونه خروجی باید یک پوشه جدید و خالی باشد؛ تنظیمات و دیتابیس محلی مشتری را با انتشار نسخه جدید بازنویسی نکنید.')
code(p,'dotnet restore .\\TaxWebAppCore8\\TaxWebAppCore8.csproj\ndotnet publish .\\TaxWebAppCore8\\TaxWebAppCore8.csproj -c Release -r win-x64 --self-contained false -o .\\artifacts\\install-publish')
para(p,'فرمان‌ها دستور نصب برای اپراتور هستند و در تهیه این راهنما اجرا نشده‌اند. برای بررسی خروجی، TaxWebAppCore8.dll، فایل‌های deps.json و runtimeconfig.json، web.config، wwwroot، کتابخانه‌های وابسته، Resources/CustomerID و App_Data/GeneralDb.sqlite را کنترل کنید. SDK جدیدتر روی ماشین ساخت به‌تنهایی به معنی وجود Runtime 8 روی سرور نیست.')
table(p,['تنظیم','اقدام استقرار'],[
('IIS و Hosting Bundle','IIS و ASP.NET Core Module را آماده کنید؛ اگر Hosting Bundle قبل از IIS نصب شده، طبق راهنمای Microsoft آن را repair کنید.'),
('Application Pool','یک Pool اختصاصی با No Managed Code و Enable 32-Bit Applications=False برای خروجی x64؛ حساب اجرا و مجوزها مشخص باشند.'),
('مسیر و HTTPS','Physical Path روی پوشه خروجی publish، Binding و گواهی HTTPS معتبر و محیط Production تنظیم شوند. AllowedHosts با میزبان واقعی هماهنگ شود.'),
('مجوز فایل','حساب Pool روی فایل‌های اجرا و تنظیمات دسترسی خواندن و روی پوشه Logs و محل لازم برای لاگ دسترسی نوشتن داشته باشد. کلید PEM خارج از wwwroot فقط قابل خواندن برای حساب مجاز باشد.'),
('تنظیمات مشتری','فایل local و appsettings.Production.json را از نمونه خصوصی کامل کنید؛ تنظیمات واقعی مشتری همراه خروجی عمومی توزیع نشوند.'),
('اجرای آزمایشی','پیش از باز کردن دسترسی عمومی، شروع برنامه، لاگ و صفحه تنظیمات بررسی شوند. restart پس از تغییر سرویس یا اتصال لازم است.')])
para(p,'Quartz همراه برنامه اجرا می‌شود: NightlyJob هر روز ساعت ۶ و MonthlyEmailJob با وجود نامش هر دوشنبه ساعت ۱۲ اجرا می‌شود. در کد TimeZone صریح تعیین نشده و زمان سرور ملاک بررسی نصب است. ایمیل مقصد در MonthlyEmailJob ثابت است؛ پیش از فعال شدن SMTP مقصد و قرارداد SSL را کنترل کنید. برای امید، فراخوانی عمومی استعلام NightlyJob در BMain هنوز خطای «پیاده‌سازی نشده» دارد و جای استعلام اختصاصی امید نیست.')

p=page('۱۲. مجوزها، پذیرش نصب و بازگشت')
para(p,'مجوز نصب و مجوز اجرای روزمره را برای هر دیتابیس جدا بررسی کنید. ساخت اولیه ممکن است به CREATE TABLE، CREATE VIEW، CREATE PROCEDURE و ALTER روی schema یا جدول مربوط نیاز داشته باشد؛ حساب اجرا باید SELECT منابع فروش، خواندن و نوشتن جدول‌های وضعیت، خطا و تنظیمات و EXECUTE روی رویه‌های فعال را داشته باشد. نیاز DDL زمان راه‌اندازی فعلی را پیش از محدود کردن حساب آزمایش کنید.')
table(p,['کنترل پذیرش','نتیجه مورد انتظار'],[
('تنظیمات','sql/01 روی مقصد درست؛ ServiceType معتبر؛ SettingType با طول کافی؛ رمز ابزارها فعال؛ تنظیمات پس از restart حفظ شوند.'),
('ساختار','sql/00 و Setup سرویس بدون موجودیت مفقود، نوع نادرست، ستون جاافتاده یا خطای کامپایل؛ خروجی چندمجموعه‌ای کامل بررسی شود.'),
('داده و کارتابل','فاکتور مشخص با StoreID و BookerWorkstationID واقعی دیده شود؛ فاکتور تازه از مسیر معتبر به TaxHistory وارد شود و فیلتر تاریخ درست باشد.'),
('جزئیات و JSON','شناسه کالا، سریال، مرجع اصلاح یا برگشت، TINS، تاریخ و جمع مبالغ با فاکتور فروش مطابقت داشته باشند.'),
('ارسال و استعلام','در محیط آزمایشی مجاز یک فاکتور ارسال شود؛ شناسه‌ها و نتیجه در SQL ثبت و بعد از restart قابل استعلام باشند. تست اتصال به‌تنهایی کافی نیست.'),
('جلوگیری از تکرار','پاسخ نامشخص و قطع ارتباط با بررسی شناسه قبلی پیگیری شوند؛ فاکتور پذیرفته‌شده یا در انتظار دوباره ارسال نشود.'),
('تحویل','نام سرور و دیتابیس، مسیر خروجی، نسخه، سرویس فعال، زمان نصب، نتایج کنترل و محل پشتیبان ثبت شوند.')])
para(p,'برای بازگشت، عملیات هم‌زمان ارسال و استعلام را متوقف و نسخه قبلی فایل‌ها و تنظیمات را طبق برنامه تغییر بازگردانید. اگر بعد از پشتیبان، ارسال جدیدی به سرویس بیرونی انجام شده است، بازگرداندن کورکورانه دیتابیس می‌تواند شناسه پیگیری را حذف کند؛ ابتدا سوابق جدید و وضعیت بیرونی تطبیق داده شوند. ساختار ارتقایافته را صرفاً با جایگزینی DLL معکوس‌شده فرض نکنید.')
para(p,'پذیرش نهایی این سند وابسته به اجرای کنترل‌ها روی محیط مقصد است. در این بررسی به SQL Server یا سرویس مالیاتی مشتری وصل نشده‌ایم، publish عملیاتی اجرا نشده و ارسال آزمایشی انجام نشده است.')

p=page('۱۳. رفع اشکال و منابع بررسی')
table(p,['نشانه','بررسی پیشنهادی'],[
('خطا پیش از باز شدن سایت','ConnectionString تنظیمات، وجود XML اولیه برای جدول خالی، مجوز SQL و معتبر بودن ServiceType را بررسی کنید.'),
('صفحه باز است ولی فاکتور نیست','لاگ را بررسی کنید؛ DBBridge بعضی خطاها را ثبت و فهرست خالی برمی‌گرداند. پر بودن TaxHistory، StoreID و InvoiceDate در ویو کنترل شوند.'),
('خطای Guid یا ستون ناموجود','نوع شناسه در جدول‌های قدیمی، fTaxID و InvoiceDate در ویوها و قرارداد خروجی EF بررسی شوند.'),
('Setup با ۴۰۴','ServiceType با صفحه هماهنگ نیست؛ OmidSetup فقط امید و NewTaxSetup فقط NewTax است.'),
('ورود ابزارها ممکن نیست','SystemTools:Password در تنظیمات محیط واقعی باید مقدار داشته باشد؛ پس از تغییر آن restart و ورود دوباره انجام شود.'),
('امید وارد می‌شود ولی استعلام ندارد','RequestId با TrackingId اشتباه نشود؛ ستون‌های مهاجرت و LastInquiryResponseJson و لاگ تلاش API بررسی شوند.'),
('ریما بدون کلید خطای ورود دارد','مسیر قدیمی و مشکل دسته‌بندی Direct کلیدهای مشترک را بررسی کنید؛ تغییر رمز به‌تنهایی ممکن است کافی نباشد.'),
('خطای نمایش جزئیات قدیمی','قرارداد ۹ آرگومانی سربرگ در برابر فراخوانی تک‌ورودی DBBridge.GetInvoice نیاز به اصلاح جداگانه دارد.')])
para(p,'منابع اصلی: GenerateModel.sql و Script در ریشه؛ Program.cs؛ BI/TaxConfigurationStore.cs؛ BI/CustomerSettingsStore.cs؛ Models/DBContextMedels/DatabaseStartupInitializer.cs؛ BI/Omid/OmidSetupCatalog.cs و OmidSetupService.cs؛ BI/NewTax/NewTaxSetupCatalog.cs و NewTaxSetupService.cs؛ Models/DBContextMedels/DBBridge.cs؛ BI/Query/Consts.cs؛ Models/DBScript؛ Docs/CustomerSettings.md و Docs/NewTax.md در TaxWebAppCore8.')
para(p,'راهنمای رسمی استقرار IIS: https://learn.microsoft.com/en-us/aspnet/core/host-and-deploy/iis/?view=aspnetcore-10.0')
para(p,'نحو CREATE OR ALTER VIEW و الزام شروع batch مستقل: https://learn.microsoft.com/en-us/sql/t-sql/statements/create-view-transact-sql?view=sql-server-ver17')
para(p,'برای اطلاعات جزئی ستون‌ها و وضعیت تأمین هر موجودیت، Database-Objects.json را کنار این سند نگه دارید. مشخصات CLR در این فایل، جایگزین DDL نهایی دیتابیس و بررسی کلیدها، قیود، ایندکس‌ها و Triggerهای محیط مقصد نیست.')

doc=Document()
sec=doc.sections[0]
sec.page_width=Inches(8.5);sec.page_height=Inches(11)
sec.top_margin=sec.bottom_margin=Inches(.85)
sec.left_margin=sec.right_margin=Inches(1)
for s in ['Normal','Title','Heading 1','Heading 2','Footer']:
    st=doc.styles[s];st.font.name='Times New Roman';st.font.size=Pt(12)
    for k in ['ascii','hAnsi','eastAsia','cs']: st.element.get_or_add_rPr().get_or_add_rFonts().set(qn('w:'+k),'Times New Roman')
    st.font.color.rgb=RGBColor(0,0,0)
    st.paragraph_format.line_spacing=1.1;st.paragraph_format.space_after=Pt(6)
doc.styles['Title'].font.size=Pt(18)
doc.styles['Heading 1'].font.size=Pt(15)
doc.styles['Heading 1'].paragraph_format.keep_with_next=True
for border in doc.styles['Title'].element.xpath('./w:pPr/w:pBdr/w:bottom'): border.set(qn('w:val'),'nil')

def rtl(p,yes=True):
    p.alignment=WD_ALIGN_PARAGRAPH.RIGHT if yes else WD_ALIGN_PARAGRAPH.LEFT
    el=OxmlElement('w:bidi');el.set(qn('w:val'),'1' if yes else '0');p._p.get_or_add_pPr().append(el)
def addtext(p,s,size=None):
    urlmatch=re.search(r'https://\S+',s)
    if urlmatch:
        addtext(p,s[:urlmatch.start()],size)
        url=urlmatch[0]
        link=OxmlElement('w:hyperlink');link.set(qn('r:id'),p.part.relate_to(url,RELATIONSHIP_TYPE.HYPERLINK,is_external=True))
        run=OxmlElement('w:r');pr=OxmlElement('w:rPr')
        rf=OxmlElement('w:rFonts');rf.set(qn('w:ascii'),'Times New Roman');rf.set(qn('w:hAnsi'),'Times New Roman');pr.append(rf)
        direction=OxmlElement('w:rtl');direction.set(qn('w:val'),'0');pr.append(direction)
        run.append(pr);tx=OxmlElement('w:t');tx.text=url;run.append(tx);link.append(run);p._p.append(link)
        if s[urlmatch.end():]:addtext(p,s[urlmatch.end():],size)
        return
    # Separate Latin identifiers from Persian runs for stable bidirectional layout.
    for chunk in re.split(r'([A-Za-z0-9_][A-Za-z0-9_./\\:@=?+#-]*)',s):
        if not chunk:continue
        run=p.add_run(chunk)
        run.font.name='Times New Roman'
        if size:run.font.size=Pt(size)
        pr=run._r.get_or_add_rPr()
        rf=pr.get_or_add_rFonts();rf.set(qn('w:cs'),'Times New Roman')
        rr=OxmlElement('w:rtl');rr.set(qn('w:val'),'1' if re.search('[\u0600-\u06ff]',chunk) else '0');pr.append(rr)
        lang=OxmlElement('w:lang');lang.set(qn('w:bidi'),'fa-IR');lang.set(qn('w:val'),'fa-IR' if re.search('[\u0600-\u06ff]',chunk) else 'en-US');pr.append(lang)

htmlparts=['<!DOCTYPE html><html lang="fa" dir="rtl"><meta charset="utf-8"><title>راهنمای نصب سامانه مالیاتی</title><style>body{font-family:Tahoma,Arial,sans-serif;line-height:1.9;margin:32px auto;max-width:1000px;padding:0 24px;color:#15232f}h1{font-size:25px}h2{font-size:22px;margin-top:40px}p{margin:12px 0}table{width:100%;border-collapse:collapse;font-size:14px}td,th{border:1px solid #d9d9d9;padding:9px 12px;text-align:right;vertical-align:top;overflow-wrap:anywhere}th{background:#edf1f4}td:first-child{width:31%}pre{direction:ltr;text-align:left;background:#f5f6f7;padding:15px;white-space:pre-wrap;overflow-wrap:anywhere}a{color:#235788}nav a{display:block}@media print{section{break-before:page}section:first-of-type{break-before:auto}nav{display:none}body{max-width:none;margin:0}tr{break-inside:avoid}h2{margin-top:0}}</style><body><h1>راهنمای نصب و موجودیت‌های دیتابیس</h1><nav>']
for i,(title,_) in enumerate(pages): htmlparts.append(f'<a href="#s{i}">{html.escape(title)}</a>')
htmlparts.append('</nav>')
for i,(title,parts) in enumerate(pages):
    if i:doc.add_page_break()
    heading=doc.add_paragraph(style='Title' if i==0 else 'Heading 1');rtl(heading);addtext(heading,title)
    htmlparts.append(f'<section id="s{i}"><h2>{html.escape(title)}</h2>')
    for typ,content in parts:
        if typ=='p':
            pp=doc.add_paragraph();rtl(pp);addtext(pp,content)
            rendered=re.sub(r'(https://[^\s]+)',r'<a href="\1">\1</a>',html.escape(content))
            htmlparts.append('<p>'+rendered+'</p>')
        elif typ=='code':
            pp=doc.add_paragraph();rtl(pp,False);addtext(pp,content,10)
            pp.paragraph_format.keep_together=True
            htmlparts.append('<pre>'+html.escape(content)+'</pre>')
        else:
            headers,rows=content
            tbl=doc.add_table(rows=1,cols=2);tbl.autofit=False
            tbl.alignment=WD_TABLE_ALIGNMENT.RIGHT
            tbl.columns[0].width=Inches(2.15);tbl.columns[1].width=Inches(4.35)
            bidi=OxmlElement('w:bidiVisual');tbl._tbl.tblPr.append(bidi)
            borders=OxmlElement('w:tblBorders')
            for side in ['top','left','bottom','right','insideH','insideV']:
                e=OxmlElement('w:'+side);e.set(qn('w:val'),'single');e.set(qn('w:sz'),'4');e.set(qn('w:color'),'D9D9D9');borders.append(e)
            tbl._tbl.tblPr.append(borders)
            hr=tbl.rows[0]
            repeat=OxmlElement('w:tblHeader');hr._tr.get_or_add_trPr().append(repeat)
            for ci,(cell,txt) in enumerate(zip(hr.cells,headers)):
                cell.width=Inches(2.15 if ci==0 else 4.35)
                pp=cell.paragraphs[0];rtl(pp);addtext(pp,txt,11)
                for r in pp.runs:r.bold=True
                shade=OxmlElement('w:shd');shade.set(qn('w:fill'),'EDF1F4');cell._tc.get_or_add_tcPr().append(shade)
            for row in rows:
                rr=tbl.add_row()
                no_split=OxmlElement('w:cantSplit');rr._tr.get_or_add_trPr().append(no_split)
                for ci,(cell,txt) in enumerate(zip(rr.cells,row)):
                    cell.width=Inches(2.15 if ci==0 else 4.35)
                    pp=cell.paragraphs[0];rtl(pp);addtext(pp,txt,11)
                    pp.paragraph_format.space_after=Pt(4);pp.paragraph_format.space_before=Pt(3)
            htmlparts.append('<table><thead><tr>'+''.join('<th>'+html.escape(h)+'</th>' for h in headers)+'</tr></thead><tbody>')
            for row in rows:htmlparts.append('<tr>'+''.join('<td>'+html.escape(c)+'</td>' for c in row)+'</tr>')
            htmlparts.append('</tbody></table>')
    htmlparts.append('</section>')
footer=sec.footer.paragraphs[0];footer.alignment=WD_ALIGN_PARAGRAPH.CENTER
addtext(footer,'راهنمای نصب سامانه مالیاتی — ',10)
field=OxmlElement('w:fldSimple');field.set(qn('w:instr'),'PAGE');footer._p.append(field)
doc.core_properties.title='راهنمای نصب و موجودیت‌های دیتابیس سامانه مالیاتی'
doc.core_properties.author=''
doc.core_properties.subject='TaxWebAppCore8 installation and SQL dependencies'
doc.save(OUT/'Installation-Guide.fa.docx')
htmlparts.append('</body></html>');write('Installation-Guide.fa.html','\n'.join(htmlparts))
write('README.txt','''بسته آماده‌سازی نصب TaxWebAppCore8

از Installation-Guide.fa.html یا نسخه Word شروع کنید.
Database-Objects.json فهرست فنی موجودیت‌ها، توضیحات، ستون‌ها و منابع را دارد.
sql/00 را روی دیتابیس فاکتورها، sql/01 را روی دیتابیس تنظیمات اجرا کنید.
sql/02 برای استخراج تعریف و وابستگی اشیای موجود است.
فایل‌های sql فقط بررسی می‌کنند و تغییری در دیتابیس کاربر نمی‌دهند.
در sql/00 مقدار ServiceType و IncludeHistory را متناسب با نصب تنظیم کنید.
نمونه‌های templates را با مقادیر واقعی در نسخه خصوصی تکمیل کنید.

این بسته نصب‌کننده دیتابیس خالی نیست. DDL برخی SPها در مخزن موجود نیست؛
راهنما منبع و اقدام لازم برای تأمین آن‌ها را مشخص می‌کند.
نسخه قدیمی اسکریپت‌های SQL با مدل فعلی اختلاف دارد؛ قبل از اجرا تطبیق دهید.
هیچ اتصال SQL یا ارسال صورتحساب در تهیه این بسته انجام نشده است.
''')
print(json.dumps({'objects':len(items),'catalog_table_columns':{k:len(v) for k,v in catalog_tables.items()},'sections':len(pages)},ensure_ascii=False))
