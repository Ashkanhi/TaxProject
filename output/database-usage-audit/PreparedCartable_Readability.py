"""Add Persian section notes and wrap long SQL lines without changing SQL tokens."""
from pathlib import Path
import argparse
import re

HEADER = """/*
    نسخهٔ توضیح‌دار: 2.1.0 — فقط برای دیتابیس مستقل IndependentRimaCalculate

    کار این SP به زبان ساده:
      باران ← انتخاب فاکتورها ← خواندن ویوی محاسباتی ← جداکردن سربرگ و اقلام
             ← بررسی خطا ← ذخیرهٔ فاکتور جدید یا تغییرکرده در دیتابیس مستقل

    مقصد نهایی فقط این دو جدول است:
      dbo.TaxpayerInvoiceHeader : یک ردیف سربرگ برای هر فاکتور
      dbo.TaxpayerInvoiceDetail : چند ردیف قلم برای همان فاکتور

    فهرست، سربرگ آماده را می‌خواند؛ ارسال، سربرگ و اقلام آماده را می‌خواند.
    این SP هیچ درخواست ارسال/استعلامی به ریما نمی‌فرستد و در باران چیزی نمی‌نویسد.

    ورودی‌ها:
      @FromDate       : ابتدای بازه، شامل همین لحظه؛ NULL یعنی محدودیت ندارد.
      @ToDateExclusive: انتهای بازه، بدون خودِ آن لحظه؛ برای یک روز، ابتدای روز بعد را بدهید.
      @StoreIds       : فهرست فروشگاه‌ها مثل [1,2]؛ NULL یعنی همهٔ فروشگاه‌ها.
      @InvoiceID      : فقط یک فاکتور مشخص؛ NULL یعنی محدودیت شناسه ندارد.
      @PreviewOnly    : مقدار 1 یعنی محاسبه و گزارش تعدادها، بدون ذخیرهٔ فاکتورها.

    نکتهٔ سرعت: بدون پارامتر، تمام فاکتورهای واجد شرایطِ تاریخچه بررسی می‌شوند.
    PreviewOnly محاسبات را حذف نمی‌کند؛ فقط مرحلهٔ ذخیره را رد می‌کند.

    علامت # یعنی جدول موقت همین اجرا؛ این جدول‌ها، جدول جدید دائمی نیستند:
      #Candidates     : فاکتورهای انتخاب‌شده از فروش
      #Frozen         : فاکتورهایی که این اجرا نباید بازنویسی کند
      #Raw            : خروجی محاسبه؛ یک ردیف برای هر قلم
      #HeaderVariants : سربرگ‌های متمایز برای تشخیص اختلاف میان اقلام
      #Headers        : یک سربرگ پیشنهادی برای هر فاکتور، همراه نتیجهٔ بررسی
      #Details        : اقلام پیشنهادی همان فاکتورها
      #Changed        : فقط شناسه‌های جدید یا واقعاً تغییرکرده که باید ذخیره شوند

    در این ویرایش فقط توضیحات، شکست خطوط و تورفتگی اصلاح شده‌اند.
    فرمول‌ها، ترتیب ستون‌ها، نام‌های خروجی و شرایط انتخاب همان نسخهٔ 2.0.0 هستند.
*/
"""

NOTES = [
    ("SET NOCOUNT ON; SET XACT_ABORT ON;", """مرحلهٔ 1 — بررسی تنظیمات و ورودی‌ها
NOCOUNT پیام تعداد ردیف هر دستور را کم می‌کند؛ XACT_ABORT خطای SQL را از ذخیرهٔ ناقص بازمی‌دارد.
اگر سرویس مستقل، نام باران، بازه یا نگاشت واحد درست نباشد، اجرا همین‌جا متوقف می‌شود."""),
    ("DECLARE @SalesName", """نام باران از TaxConfiguration خوانده می‌شود؛ اسم دیتابیس فروش در کد ثابت نیست.
ارجاع ویوهای محاسباتی هم باید با همین نام ذخیره‌شده هماهنگ باشد."""),
    ("DECLARE @OwnTransaction", """مرحلهٔ 2 — جلوگیری از اجرای هم‌زمان دو جاب
OwnTransaction مشخص می‌کند تراکنش نهایی را این SP می‌سازد یا فراخواننده ساخته است.
قفل زیر فقط جاب آماده‌سازیِ همین دیتابیس را تک‌اجرا می‌کند؛ داده‌ای در باران قفلِ نوشتن نمی‌شود."""),
    ("CREATE TABLE #Candidates", """مرحلهٔ 3 — انتخاب فاکتورهای داخل محدوده
در این مرحله فقط شناسه و مشخصات اولیه جمع می‌شوند، نه تمام محاسبات مالی.
ExpectedLines تعداد اقلام فروش است؛ بعداً با خروجی محاسبه مقایسه می‌شود."""),
    ("DECLARE @Sql nvarchar(max)", """این رشته دو SELECT دارد: یکی SaleInvoice و دیگری StockDocument.
فیلترهای موجودِ نوع/تاریخ حفظ شده‌اند: فروش با InvoiceTypeID تهی و BusinessDate بعد از 2024-03-20؛
اسناد انبار با StatusID=246 و DocumentTypeID در 395 و 397.
QUOTENAME فقط نام دیتابیس را داخل کروشه می‌گذارد؛ تاریخ، شناسه و فروشگاه پارامتر باقی می‌مانند.
OPENJSON اینجا فقط فهرست ورودیِ فروشگاه‌ها را می‌خواند؛ محتوای فاکتور JSON ذخیره نمی‌شود."""),
    ("EXEC sys.sp_executesql", """نام‌های کوتاه داخل رشته به ورودی‌های بالای SP وصل می‌شوند:
@F=@FromDate ، @T=@ToDateExclusive ، @ID=@InvoiceID ، @Stores=@StoreIds."""),
    ("CREATE TABLE #Frozen", """مرحلهٔ 4 — کنارگذاشتن نسخه‌هایی که نباید بازنویسی شوند
نسخهٔ ثابت‌شده، وضعیت 2/4، لاگ ارسال 2/4 یا رسید دارای مرجع از محاسبهٔ مجدد کنار می‌رود.
FrozenAt فقط به معنی ثابت‌شدن محتواست؛ حتی یک تلاش ارسالِ ردشده ممکن است FrozenAt داشته باشد.
DELETE زیر فقط از جدول موقت انتخاب‌هاست؛ فاکتور فروش یا سابقهٔ ارسال حذف نمی‌شود."""),
    ("SELECT CAST(R.[BookerStoreID]", """مرحلهٔ 5 — خواندن محاسبات و قرار دادن در #Raw
محاسبهٔ مبلغ/تخفیف/مالیات در ویوهای Uv_CalcTaxpayer_Header و Detail انجام شده است.
اینجا خروجی ویو یک بار برای فاکتورهای انتخاب‌شده خوانده و نوع ستون‌ها مشخص می‌شود.
این معمولاً یکی از بخش‌های سنگین اجراست؛ طول فهرست زیر عمدتاً به قرارداد 87 ستونی مربوط است.
نام‌های داخلی فقط برای جدول آماده‌اند. Usp_IndependentRima_ReadPreparedInvoice آن‌ها را برمی‌گرداند:
PayableAmount → tbill ، Quantity → am ، TaxUnitCode → mu ، UnitPrice → fee.
پس نام‌هایی که مدل ارسال انتظار دارد عوض نشده‌اند."""),
    ("SELECT DISTINCT", """مرحلهٔ 6 — جداکردن سربرگ و اقلام از خروجی محاسبه
سربرگ در خروجی ویو کنار هر قلم تکرار شده است؛ DISTINCT تکرارِ کاملاً یکسان را کنار می‌گذارد.
اگر یک فاکتور بیش از یک سربرگ متفاوت داشته باشد، در مرحلهٔ بررسی Invalid می‌شود."""),
    ("SELECT InvoiceId,MAX", """برای ذخیره، یک ردیف سربرگ می‌خواهیم. MAX زیر جمع‌زدن مجدد مبلغ نیست؛
ستون‌های سربرگ را به یک ردیف تبدیل می‌کند. اختلاف سربرگ‌ها بعداً خطا می‌گیرد و قابل ارسال نیست."""),
    ("SELECT InvoiceId,ROW_NUMBER()", """اقلام با LineNumber داخل هر فاکتور شماره می‌گیرند تا کلید جدول اقلام مشخص باشد.
در این قسمت مبلغ یا نرخ مالیات دوباره محاسبه نمی‌شود."""),
    ("INSERT #Headers", """مرحلهٔ 7 — ثبت علت نقص فاکتور، بدون ناپدیدشدن آن از کارتابل
اگر فاکتور فروش انتخاب شده ولی هیچ قلمی از ویوی محاسبه برنگشته، سربرگ Invalid می‌گیرد.
مثلاً نبود گروه مالیاتی کالا می‌تواند باعث حذف قلم از خروجی ویو شده باشد."""),
    ("UPDATE H SET PreparationStatus", """بررسی‌های بعدی: سربرگ یکسان، شمارهٔ مالیاتی عددی و مثبت، مشخصات تاریخ/فروشگاه/صندوق،
برابری تعداد اقلام با فروش، و کامل بودن شناسهٔ کالا/تعداد/قیمت/واحد موردنیاز.
CASEها متن خطا را می‌سازند؛ WHERE پایین همان اشکال‌ها را برای انتخاب ردیفِ خطادار بررسی می‌کند.
Invalid یعنی داده آمادهٔ ارسال معتبر نیست؛ به معنی شکست اجرای خودِ SP نیست."""),
    ("IF @PreviewOnly=1", """مرحلهٔ 8 — پایان حالت پیش‌نمایش
تا اینجا فقط جدول موقت ساخته شده است. در حالت Preview تعدادها برمی‌گردند و ذخیره انجام نمی‌شود.
ExistingCount در پیش‌نمایش با UpdatedCount در اجرای واقعی یک مفهوم ندارد."""),
    ("IF @OwnTransaction=1 BEGIN TRANSACTION", """مرحلهٔ 9 — شروع ذخیرهٔ یکپارچه و بررسی دوبارهٔ حفاظت‌ها
محاسبات قبل از تراکنش ذخیره انجام شدند تا قفل‌های نوشتن مدت کمتری نگه داشته شوند.
ممکن است هنگام محاسبه، ارسال دیگری یک نسخه را ثابت کرده باشد؛ اینجا دوباره کنترل می‌شود.
اگر تراکنش از قبل وجود داشته باشد، فقط یک نقطهٔ بازگشت برای همین SP گذاشته می‌شود."""),
    ("CREATE TABLE #Changed", """مرحلهٔ 10 — پیدا کردن فاکتورهای جدید یا واقعاً تغییرکرده
IsNew=1 یعنی هنوز سربرگ آماده نداریم؛ IsNew=0 یعنی نسخهٔ موجود نیاز به به‌روزرسانی دارد.
فاکتور بدون تغییر وارد #Changed نمی‌شود؛ در نتیجه PreparedAt و نسخهٔ آن هم بی‌دلیل عوض نمی‌شوند."""),
    ("WHERE H.InvoiceId IS NULL OR EXISTS", """مقایسهٔ اول: آیا سربرگ تغییر کرده است؟ EXCEPT اختلاف مقادیر را با درنظرگرفتن NULL پیدا می‌کند.
وجود نام‌های زیاد در این قسمت برای مقایسهٔ تمام مشخصات ذخیره‌شده است."""),
    ("OR EXISTS(SELECT D.[LineNumber]", """مقایسهٔ دوم: آیا قلم جدیدی اضافه یا مشخصات قلمی تغییر کرده است؟"""),
    ("OR EXISTS(SELECT P.[LineNumber]", """مقایسهٔ سوم: آیا قلمی از نسخهٔ قبلی حذف شده است؟
مقایسه در جهت عکس لازم است تا حذف قلم هم تشخیص داده شود."""),
    ("UPDATE H SET H.", """مرحلهٔ 11 — ذخیره در دو جدول نهایی
الف) به‌روزرسانی فقط سربرگ‌های تغییرکرده؛ PreparedId ثابت می‌ماند و PreparationVersion یک واحد زیاد می‌شود.
PreparationVersion نسخهٔ محتوای این فاکتور است، نه نسخهٔ خودِ SP."""),
    ("INSERT dbo.TaxpayerInvoiceHeader", """ب) درج سربرگ‌های کاملاً جدید با نسخهٔ اولیهٔ 1."""),
    ("DELETE P FROM dbo.TaxpayerInvoiceDetail", """ج) جایگزینی اقلامِ فقط همان فاکتورهای داخل #Changed.
این DELETE کل جدول را خالی نمی‌کند. اقلام جدید بلافاصله در همین تراکنش جایگزین می‌شوند؛
اگر ذخیره خطا بخورد، حذف اقلام هم برگشت می‌خورد. وضعیت و رسید ارسال حذف نمی‌شوند."""),
    ("DECLARE @Added", """مرحلهٔ 12 — پایان و گزارش نتیجه
AddedCount: تعداد فاکتور جدید؛ UpdatedCount: تعداد فاکتور تغییرکرده.
InvalidCount: فاکتورهای نامعتبرِ بررسی‌شده، شامل خطاهای قدیمی؛ تعداد «خطای جدید» نیست.
FrozenCount: فاکتورهای کنارگذاشته‌شده به علت حفاظت محتوا/سابقه؛ تعداد ارسال موفق نیست."""),
    ("BEGIN CATCH", """اگر خطا رخ دهد: ذخیرهٔ متعلق به این SP برگردانده، قفل جاب آزاد و خود خطا اعلام می‌شود.
در تراکنش متعلق به فراخواننده، نقطهٔ بازگشت استفاده می‌شود؛ تراکنش خراب‌شده را فراخواننده باید برگرداند."""),
]


def quote_state(text, inside=False):
    """Track SQL single-quoted strings, including doubled quotes."""
    index = 0
    while index < len(text):
        if text[index] == "'":
            if inside and index + 1 < len(text) and text[index + 1] == "'":
                index += 2
                continue
            inside = not inside
        index += 1
    return inside


def wrap_line(line, width=118):
    """Only introduce whitespace after commas outside quoted literals/identifiers."""
    pieces, start, quote, bracket = [], 0, False, False
    index = 0
    while index < len(line):
        char = line[index]
        if char == "'" and not bracket:
            if quote and index + 1 < len(line) and line[index + 1] == "'":
                index += 2
                continue
            quote = not quote
        elif char == '[' and not quote:
            bracket = True
        elif char == ']' and bracket:
            if index + 1 < len(line) and line[index + 1] == ']':
                index += 2
                continue
            bracket = False
        if char == ',' and not quote and not bracket and index - start >= width:
            pieces.append(line[start:index + 1].strip())
            start = index + 1
        index += 1
    pieces.append(line[start:].strip())
    return pieces


def readable_sql(sql):
    if 'نسخهٔ توضیح‌دار: 2.1.0' in sql:
        return sql
    eol = '\r\n' if '\r\n' in sql else '\n'
    output = [HEADER.rstrip().replace('\n', eol), '']
    inside = False
    level = 0
    used = set()
    for original in sql.splitlines():
        if inside:
            # Preserve the dynamic SQL string byte-for-byte, including its indentation.
            output.append(original)
            inside = quote_state(original, inside)
            continue
        line = original.strip()
        if not line or line.startswith('--'):
            continue
        for marker, note in NOTES:
            if marker not in used and line.startswith(marker):
                output.append('')
                output.extend(' ' * (level * 4) + '-- ' + part for part in note.splitlines())
                output.append('')
                used.add(marker)
                break
        if line.startswith('END TRY') or line.startswith('END CATCH') or line in ('END;', 'END'):
            level = max(0, level - 1)
        indent = level * 4
        if line.startswith(('CAST(', 'MAX(', 'AND ', 'OR ', 'THROW ')):
            indent += 4
        if level == 0 and line.startswith(('@FromDate ', '@InvoiceID ')):
            output.extend('    ' + part.strip() for part in re.findall(r'[^,]+,?', line))
            continue
        parts = wrap_line(line)
        output.append(' ' * indent + parts[0])
        output.extend(' ' * (indent + 4) + part for part in parts[1:])
        if line in ('BEGIN', 'BEGIN TRY', 'BEGIN CATCH'):
            level += 1
        inside = quote_state(line)
    missing = {marker for marker, _ in NOTES} - used
    if missing:
        raise ValueError(f'Section anchors changed; review notes before regenerating: {sorted(missing)}')
    return eol.join(output).rstrip() + eol


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    with args.source.open(encoding='utf-8-sig', newline='') as stream:
        before = stream.read()
    after = readable_sql(before)
    with args.destination.open('w', encoding='utf-8-sig', newline='') as stream:
        stream.write(after)
    print(f'Prepared readable SQL: {len(after.splitlines())} lines; no database executed.')
