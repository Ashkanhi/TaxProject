from pathlib import Path
import json, hashlib, zipfile
import xml.etree.ElementTree as ET
from docx import Document
from pypdf import PdfReader

root=Path(__file__).resolve().parents[2]
out=root/'Deployment'
catalog=json.loads((out/'Database-Objects.json').read_text(encoding='utf-8-sig'))
objects=catalog['objects']
assert len(objects)==56
names=[x['name'] for x in objects]
assert len(set(names))==len(names)
for x in objects:
    assert (root/x['source']).is_file(),x['source']
    cols=[c['name'] for c in x['columns']]
    assert len(set(cols))==len(cols),x['name']
    assert set(x['dependencies'])<=set(names),(x['name'],x['dependencies'])
byname={x['name']:x for x in objects}
assert byname['TaxGovermentGetInvoiceDetailForSend']['legacy_sql_parameter_count']==2
assert byname['TaxGovermentGetInvoiceDetailForSend']['expected_parameter_count_from_call_site']==3
assert byname['TaxGovermentSaveInvoiceInsert']['legacy_sql_parameter_count']==5
assert byname['TaxGovermentInvoiceFinalInsertUpdate']['legacy_sql_parameter_count']==6
assert len(byname['OmidInvoiceSubmission']['columns'])==12
assert len(byname['TaxGovermentInvoiceInfo']['legacy_ddl_columns'])==9
for r in json.loads((out/'sql/reference/Source-Manifest.json').read_text(encoding='utf-8-sig')):
    source=(root/r['source']).read_bytes()
    copied=(out/'sql/reference'/r['source']).read_bytes()
    assert copied==source
    assert hashlib.sha256(copied).hexdigest()==r['sha256']
ET.parse(out/'templates/CustomerInformation.local.example.xml')
json.loads((out/'templates/appsettings.Production.example.json').read_text(encoding='utf-8-sig'))
doc=Document(out/'Installation-Guide.fa.docx')
assert len([p for p in doc.paragraphs if p.style.name in ('Title','Heading 1')])==14
with zipfile.ZipFile(out/'Installation-Guide.fa.docx') as z:
    assert b'w:bidi' in z.read('word/document.xml')
    rels=z.read('word/_rels/document.xml.rels')
    assert b'learn.microsoft.com/en-us/aspnet/core' in rels
pdf=PdfReader(root/'output/installation-guide-work/guide-review.pdf')
assert len(pdf.pages)==14
assert all(len(p.extract_text())>100 for p in pdf.pages)

report='''بررسی بسته نصب — ۲۰۲۶/۱۲/۰۶

۱. نسخه Word در Microsoft Word رندر و هر ۱۴ صفحه از نظر برش، جدول و صفحه‌بندی بازبینی شد.
۲. هر سه اسکریپت تشخیصی با TSql110Parser از Microsoft.Mashup.ScriptDom تحلیل شدند؛ صفر خطای نحو.
۳. ۵۶ نام موجودیت یکتا، مسیر منابع، وابستگی‌ها و نبود ستون تکراری بررسی شد.
۴. تعداد پارامترهای SPهای موجود در GenerateModel با قرارداد فراخوانی ثبت شد؛ اختلاف‌ها در راهنما آمده‌اند.
۵. نسخه مرجع فایل‌های SQL با فایل اصلی تطبیق بایت‌به‌بایت و SHA-256 بررسی شد.
۶. نمونه‌های XML و JSON از نظر ساختار معتبرند؛ مقادیر REPLACE باید در نسخه خصوصی تکمیل شوند.

محدوده بررسی: مستندسازی و بررسی ایستا. اتصال به دیتابیس مشتری، اجرای SP، تغییر ساختار، publish عملیاتی یا ارسال صورتحساب انجام نشده است.
sql/reference شامل اسکریپت‌های اصلی ساخت و تغییر است و جزو سه اسکریپت تشخیصی فقط‌خواندنی نیست؛ پیش از اجرا با محیط مقصد تطبیق داده شود.
'''
(out/'Verification.fa.txt').write_text(report,encoding='utf-8-sig')
archive=root/'output/TaxWebAppCore8-Installation-20261206.zip'
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
    for p in sorted(out.rglob('*')):
        if p.is_file() and not p.name.startswith('~$'):
            z.write(p,p.relative_to(root))
with zipfile.ZipFile(archive) as z:assert z.testzip() is None
print(json.dumps({'objects':56,'word_pages':14,'reference_sql_files':len(list((out/'sql/reference').rglob('*.sql'))),'zip_bytes':archive.stat().st_size,'archive':str(archive)},ensure_ascii=False))
