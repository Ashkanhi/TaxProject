"""Build offline Persian tables from the read-only audit; standard library only."""
from pathlib import Path
from collections import Counter
import json, csv, html, re

HERE=Path(__file__).resolve().parent
data=json.loads((HERE/'audit.json').read_text(encoding='utf-8'))
summary=data['summary']; rows=data['objects']
labels={
 'current':'مستقیم در برنامه فعلی', 'indirect':'وابستگی برنامه فعلی',
 'legacy':'فراخوانی در سورس قدیمی/جانبی','legacy_indirect':'وابستگی سورس قدیمی/جانبی',
 'unreached':'مسیر فراخوانی نیازمند بازبینی','model':'فقط مدل / DbSet',
 'constant':'فقط ثابت SQL','script':'فقط تعریف / اسکریپت',
 'none':'بدون ردپا در این سورس','test':'فقط تست','lifecycle':'Setup / راه‌اندازی'}
order={k:i for i,k in enumerate(labels)}
rows.sort(key=lambda r:(order[r['status_key']], r['object'].casefold(),r['provider']))
tax_db=summary['databases'][1]['name']
counts=Counter(r['group'] for r in rows)

def md_cell(value):
    text='؛ '.join(value) if isinstance(value,list) else str(value or '')
    return text.replace('|',' / ').replace('\n',' ')

intro=[
 '# جدول استفاده از آبجکت‌های دیتابیس در کل سورس موجود', '',
 'این گزارش فقط بررسی است. کد، اتصال برنامه، داده‌ها و ساختار هیچ دیتابیسی تغییر نکرده‌اند.', '',
 f"{summary['source_files']} فایل C# در همهٔ پروژه‌های موجود، اسکریپت‌های SQL، مدل‌ها، DbSetها، فراخوانی‌های SQL و وابستگی‌های متادیتای دو دیتابیس بررسی شدند. نام یکسان در دو دیتابیس یک ردیف منطقی است.", '',
 '| دسته | تعداد |', '|---|---:|']
for group,label in [('used','ارجاع مستقیم / غیرمستقیم در مسیرهای برنامه فعلی'),('legacy','ارجاع در سورس قدیمی / جانبی'),('review','نیازمند بازبینی مسیر فراخوانی'),('unused','استفاده اجرایی پیدا نشد؛ مدل، ثابت، اسکریپت یا بدون ردپا'),('test','فقط تست')]:
    intro.append(f'| {label} | {counts[group]} |')
intro+=['',f"مجموع: {len(rows)} آبجکت؛ {summary['relevant_objects']} مورد دارای ردپا یا مرتبط با مودیان. {summary['infrastructure']} ردیف قید/کلید/ایندکس جداگانه در infrastructure.csv آمده است.",'',
 '«برنامه فعلی» یعنی مسیر قابل دسترسی در سورس پروژهٔ اصلی در تمام حالت‌های سرویس؛ به معنای اجرای واقعی در تنظیمات فعلی نیست. «بدون ردپا» نیز به معنای بلااستفاده بودن در نرم‌افزار فروش باران، Jobها یا برنامه‌های بیرونی نیست.', '',
 '## جدول آبجکت‌های مرتبط و دارای ردپا', '',
 '| آبجکت | نوع / پایگاه | وضعیت | محل موجود | شاهد |', '|---|---|---|---|---|']
for r in rows:
    if not r['relevant']:continue
    intro.append('| '+' | '.join(md_cell(v) for v in [r['object'],r['type']+' / '+r['provider'],r['status'],r['databases'] or 'در دو دیتابیس پیدا نشد',r['evidence'][:2] or r['note']])+' |')
intro+=['','## نکته‌های بررسی دستی','',
 '`UV_TissInfo` حفظ شده است: `DBBridge.GetAllTissInfoItems` آن را می‌خواند، ولی BMain در مسیر فعلی به `GetAllTissInfoItemsFromDetailInfo` می‌رود. علاوه بر این، SP قدیمی `TaxGovermentGetInvoiceDetailForSend` به آن وابسته است؛ پس برچسب «بلااستفاده» نگرفته است.','',
 '`TaxGovermentGetInvoiceDetailForShow` در مسیر `DBBridge.GetInvoice` ارجاع دارد اما در دو دیتابیس بررسی‌شده وجود ندارد. این گزارش فقط اختلاف را ثبت می‌کند.','',
 '`RimaInvoiceCancellation` و `RimaCancellationEvent` در کد جاری استفاده می‌شوند و اسکریپت نصب دارند؛ در زمان برداشت کاتالوگ در دو دیتابیس موجود نبودند.','',
 'سه پروژهٔ ذکرشده در فایل solution در پوشهٔ فعلی موجود نبودند: '+ '، '.join(p['name'] for p in summary['missing_solution_projects'])+'.','',
 '## محدوده و محدودیت‌ها','']
intro += ['- '+x for x in summary['limitations']]
intro+=['','پروژه‌های بررسی‌شده: '+ '، '.join(summary['scope_projects'])+'.','',
 'فایل کامل و قابل فیلتر: report.html — همهٔ ردیف‌ها: object-usage.csv — قیود و ایندکس‌ها: infrastructure.csv.','']
(HERE/'summary.fa.md').write_text('\n'.join(intro),encoding='utf-8')

payload=json.dumps({'rows':rows,'summary':summary,'labels':labels,'taxDb':tax_db},ensure_ascii=False).replace('<','\\u003c').replace('>','\\u003e').replace('&','\\u0026')
template=r'''<!doctype html>
<html lang="fa" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>جدول استفاده از آبجکت‌های دیتابیس — کل سورس</title>
<style>
:root{color-scheme:light;--ink:#172b44;--muted:#52647a;--line:#dce4ee;--bg:#f4f7fb;--blue:#174b8d}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.85 Tahoma,Arial,sans-serif}
main{max-width:1700px;margin:auto;padding:30px}h1{font-size:27px;margin:0 0 10px}h2{font-size:19px;margin:25px 0 10px}
p{margin:7px 0}.muted{color:var(--muted)}code,.name{font-family:Consolas,monospace;direction:ltr;unicode-bidi:isolate;overflow-wrap:anywhere}.name{font-size:14px;font-weight:bold}
.notice{border-right:4px solid #d88e15;background:#fff7e6;padding:14px 18px;border-radius:8px;margin:18px 0}.cards{display:grid;grid-template-columns:repeat(5,1fr);gap:10px;margin:20px 0}.card{background:white;border:1px solid var(--line);border-radius:11px;padding:14px}.card strong{display:block;font:700 29px/1.3 Arial;color:var(--blue)}.card span{font-size:13px}
.tools{display:flex;flex-wrap:wrap;gap:12px;padding:17px;background:white;border:1px solid var(--line);border-radius:10px;margin:18px 0 10px;align-items:end}label{display:flex;flex-direction:column;gap:3px;font-size:12px;color:var(--muted)}input,select,button{font:14px Tahoma;padding:10px;border:1px solid #bccbdf;border-radius:7px;background:white;color:var(--ink)}input{min-width:300px}button{cursor:pointer;background:#eaf1fb}a{color:var(--blue)}.links{display:flex;flex-wrap:wrap;gap:20px;margin-top:12px}.tablewrap{overflow:auto;background:white;border:1px solid var(--line);border-radius:10px;max-height:77vh}table{width:100%;border-collapse:collapse;font-size:13px}th{position:sticky;top:0;background:#e8eff8;z-index:1;text-align:right;white-space:nowrap}th,td{padding:12px;border-bottom:1px solid var(--line);vertical-align:top}tr:hover td{background:#f8faff}td:first-child{min-width:280px}td.evidence{min-width:300px;max-width:490px}td.place{min-width:155px}details{margin-top:7px}summary{cursor:pointer;color:var(--blue)}.pill{display:inline-block;padding:3px 8px;border-radius:6px;min-width:130px}.used{background:#e2f5eb;color:#145e3b}.legacy{background:#e9e9fc;color:#42458b}.review{background:#fff1ce;color:#7a530c}.unused{background:#edf0f4;color:#49586a}.test,.lifecycle{background:#e3f1fa;color:#255570}.ev{padding:3px 0;direction:ltr;text-align:left;overflow-wrap:anywhere}.caption{font-size:12px;margin:8px 0;color:var(--muted)}.scope{background:white;border:1px solid var(--line);padding:16px;border-radius:10px}.small{font-size:12px}#infra{display:none}
@media(max-width:850px){main{padding:15px}.cards{grid-template-columns:repeat(2,1fr)}h1{font-size:22px}input{min-width:210px}.tools{align-items:stretch}}@media print{.tools,.links,button{display:none}.tablewrap{overflow:visible;max-height:none}th{position:static}main{padding:0}body{background:white}details{display:none}}
</style></head><body><main>
<h1>استفاده از آبجکت‌های دیتابیس در کل سورس موجود</h1>
<p class="muted">جدول‌های SQL، ویوها، SPها، توابع، نوع‌های جدولی و SQLite؛ با شاهد فایل/خط و زنجیرهٔ وابستگی.</p>
<p id="meta" class="small muted"></p>
<div class="notice"><strong>این گزارش مجوز حذف نیست.</strong> «استفاده پیدا نشد» فقط دربارهٔ این مخزن است. مصرف‌کننده‌های بیرونی، نرم‌افزار فروش باران و SQL Agent Jobها ممکن است به آبجکت‌ها نیاز داشته باشند. در این بررسی هیچ کد، اتصال، داده یا ساختار دیتابیسی تغییر نکرده است.</div>
<div class="cards" id="cards"></div>
<div class="scope"><p><strong>روش خواندن جدول:</strong> وضعیت «برنامه فعلی» حاصل بررسی ایستای همهٔ حالت‌های سرویس در پروژهٔ اصلی است، شامل Tax، NewTax، Tis، Omid، Rima، RimaCalculate و IndependentRimaCalculate؛ اجرای واقعی در تنظیمات فعلی را اثبات نمی‌کند.</p>
<p>فراخوانی‌های سورس قدیمی، مسیرهای احرازنشده، مدل/DbSet، ثابت SQL و تست‌ها جدا هستند. هر نام یکسان در دو دیتابیس یک ردیف دارد. «محل موجود» به معنی موجود بودن است، نه مسیر اتصال؛ وابستگی‌ها اجتماع نسخه‌های موجود در دو دیتابیس هستند.</p>
<details><summary>پوشش، موارد خاص و محدودیت‌های تحلیل</summary><div id="limitations"></div><p><strong>UV_TissInfo:</strong> متد مستقیم <code>DBBridge.GetAllTissInfoItems</code> هنوز وجود دارد؛ BMain فعلی به <code>GetAllTissInfoItemsFromDetailInfo</code> می‌رود. SP قدیمی <code>TaxGovermentGetInvoiceDetailForSend</code> نیز به این ویو وابسته است. پس برچسب بلااستفاده ندارد.</p>
<p><strong>اختلاف کد و کاتالوگ:</strong> <code>TaxGovermentGetInvoiceDetailForShow</code> در مسیر <code>DBBridge.GetInvoice</code> فراخوانی می‌شود اما در دو دیتابیس بررسی‌شده پیدا نشد. جدول‌های <code>RimaInvoiceCancellation</code> و <code>RimaCancellationEvent</code> هم در کد و اسکریپت نصب هستند ولی در کاتالوگ برداشت‌شده موجود نبودند.</p><div id="coverage"></div><div id="dynamic"></div></details></div>
<div class="links"><a href="object-usage.csv" download>دانلود همهٔ آبجکت‌ها (CSV مناسب Excel)</a><a href="infrastructure.csv" download>دانلود قیود، کلیدها و ایندکس‌ها</a><a href="summary.fa.md">گزارش متنی و جدول مرتبط‌ها</a></div>
<div class="tools"><label>جست‌وجو در نام، پروژه و شاهد<input id="q" placeholder="UV_TissInfo یا نام فایل…"></label><label>محدوده<select id="scope"><option value="relevant">مرتبط‌ها و موارد دارای ردپا</option value="all">تمام آبجکت‌های دو دیتابیس و سورس</option value="tax">فقط موجود در دیتابیس مستقل</option><option value="missing">ارجاع عملیاتی؛ غایب در دو دیتابیس</option></select></label><label>وضعیت<select id="status"><option value="all">همهٔ وضعیت‌ها</option><option value="used">مستقیم / غیرمستقیم برنامه فعلی</option><option value="legacy">سورس قدیمی / جانبی</option><option value="review">نیازمند بازبینی مسیر</option><option value="unused">استفاده اجرایی پیدا نشد</option><option value="test">فقط تست</option></select></label><label>نوع<select id="type"><option value="all">همه</option></select></label><label>پایگاه<select id="provider"><option value="all">همه</option><option>SQL Server</option><option>SQLite</option></select></label><button id="reset">بازنشانی</button></div>
<div id="count" class="caption" aria-live="polite"></div>
<div class="tablewrap"><table><thead><tr><th>آبجکت</th><th>نوع</th><th>وضعیت</th><th>محل موجود</th><th>شاهد استفاده / وابستگی</th><th>توضیح</th></tr></thead><tbody id="body"></tbody></table></div>
<p class="caption">قیود و ایندکس‌ها عمداً در دستهٔ بلااستفاده قرار نگرفته‌اند؛ نبود نام ایندکس در کد معیار استفادهٔ SQL Server نیست. فایل CSV جداگانه شامل همهٔ آن‌هاست.</p>
</main><script id="data" type="application/json">__DATA__</script><script>
const D=JSON.parse(document.getElementById('data').textContent);const $=id=>document.getElementById(id);const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const fa=n=>n.toLocaleString('fa-IR');const groups={used:'برنامه فعلی؛ مستقیم و غیرمستقیم',legacy:'فقط سورس قدیمی / جانبی',review:'مسیر نیازمند بازبینی',unused:'استفاده اجرایی پیدا نشد',test:'فقط تست'};
const C={};for(const r of D.rows)C[r.group]=(C[r.group]||0)+1;
$('cards').innerHTML=Object.entries(groups).map(([k,v])=>`<div class="card"><strong>${fa(C[k]||0)}</strong><span>${esc(v)}</span></div>`).join('');
$('meta').textContent=`${fa(D.summary.source_files)} فایل C# • ${fa(D.rows.length)} آبجکت منطقی • ${fa(D.summary.relevant_objects)} مرتبط یا دارای ردپا • زمان تولید UTC: ${D.summary.generated_at.slice(0,19).replace('T',' ')}`;
$('limitations').innerHTML='<ul>'+D.summary.limitations.map(x=>'<li>'+esc(x)+'</li>').join('')+'</ul>';
$('coverage').innerHTML='<p><strong>پروژه‌ها:</strong> '+D.summary.scope_projects.map(esc).join('، ')+'</p><p><strong>پروژه‌های موجود نبودۀ solution:</strong> '+D.summary.missing_solution_projects.map(x=>esc(x.name)).join('، ')+'</p><p><strong>کاتالوگ‌ها:</strong> '+D.summary.databases.map(x=>'<code>'+esc(x.name)+'</code>').join(' و ')+'</p>';
const dyn=D.summary.dynamic_sql_sites.filter(x=>x.stage!=='test');$('dynamic').innerHTML='<details><summary>محل ساخت SQL پویا برای بازبینی ('+fa(dyn.length)+')</summary>'+dyn.map(x=>'<div class="ev"><code>'+esc(x.file+':'+x.line)+'</code> — '+esc(x.stage)+'</div>').join('')+'</details>';
$('type').innerHTML+=[...new Set(D.rows.map(x=>x.type))].sort().map(x=>'<option>'+esc(x)+'</option>').join('');
const tags={current:'برنامه فعلی',current_lifecycle:'Setup فعلی',legacy:'سورس قدیمی',legacy_lifecycle:'Setup قدیمی',unreached:'مسیر احرازنشده',unreached_lifecycle:'راه‌اندازی احرازنشده',constant_only:'تعریف ثابت',test:'تست',test_lifecycle:'نصب تست'};
function render(){const q=$('q').value.trim().toLowerCase(),scope=$('scope').value,status=$('status').value,type=$('type').value,provider=$('provider').value;
 const rows=D.rows.filter(r=>(scope==='all'||scope==='relevant'&&r.relevant||scope==='tax'&&r.databases.includes(D.taxDb)||scope==='missing'&&!r.databases.length&&r.provider==='SQL Server'&&['current','legacy','unreached'].includes(r.status_key))&&(status==='all'||r.group===status)&&(type==='all'||r.type===type)&&(provider==='all'||r.provider===provider)&&(!q||JSON.stringify(r).toLowerCase().includes(q)));
 $('count').textContent=`نمایش ${fa(rows.length)} از ${fa(D.rows.length)} آبجکت؛ فیلتر پیش‌فرض شامل مرتبط‌ها و موارد دارای ردپاست.`;
 $('body').innerHTML=rows.map(r=>{
  const refs=Object.entries(r.code_evidence).flatMap(([k,arr])=>arr.map(x=>({stage:tags[k]||k,...x})));const ev=r.evidence.map(x=>'<div class="ev">'+esc(x)+'</div>').join('');
  const more=refs.length?'<details><summary>همهٔ ارجاع‌های کد ('+fa(refs.length)+')</summary>'+refs.map(x=>'<div class="ev"><code>'+esc(x.file+':'+x.line)+'</code><br>'+esc(x.method)+' — '+esc(x.stage)+' ['+esc(x.mode)+']</div>').join('')+'</details>':'';
  const deps=r.depends_on.length?'<details><summary>وابستگی‌ها ('+fa(r.depends_on.length)+')</summary>'+r.depends_on.map(x=>'<div class="ev"><code>'+esc(x)+'</code></div>').join('')+'</details>':'';
  return '<tr><td><span class="name">'+esc(r.object)+'</span><div class="small muted">'+esc(r.provider)+'</div></td><td>'+esc(r.type)+'</td><td><span class="pill '+esc(r.group)+'">'+esc(D.labels[r.status_key]||r.status)+'</span></td><td class="place">'+(r.databases.length?r.databases.map(x=>'<div><code>'+esc(x)+'</code></div>').join(''):'<span class="muted">در دو دیتابیس پیدا نشد</span>')+'</td><td class="evidence">'+(ev||'<span class="muted">فراخوانی پیدا نشد</span>')+more+deps+'</td><td>'+esc(r.description)+(r.note?'<p>'+esc(r.note)+'</p>':'')+(r.definition_files.length?'<details><summary>تعریف‌ها / اسکریپت‌ها</summary>'+r.definition_files.map(x=>'<div class="ev">'+esc(x)+'</div>').join('')+'</details>':'')+'</td></tr>';
 }).join('')||'<tr><td colspan="6">موردی پیدا نشد.</td></tr>';
}
for(const id of ['q','scope','status','type','provider'])$(id).addEventListener(id==='q'?'input':'change',render);
$('reset').addEventListener('click',()=>{$('q').value='';$('scope').value='relevant';for(const id of ['status','type','provider'])$(id).value='all';render()});render();
</script></body></html>'''
(HERE/'report.html').write_text(template.replace('__DATA__',payload),encoding='utf-8')

# Export the focused table too, retaining the complete original CSV separately.
with (HERE/'related-objects.csv').open('w',encoding='utf-8-sig',newline='') as f:
    writer=csv.writer(f);writer.writerow(['آبجکت','نوع','پایگاه','وضعیت','محل موجود','شاهد'])
    for r in rows:
        if r['relevant']:writer.writerow([r['object'],r['type'],r['provider'],r['status'],' | '.join(r['databases']),' | '.join(r['evidence'])])
print(json.dumps({'report':'report.html','all_rows':len(rows),'focused_rows':summary['relevant_objects'],'groups':dict(counts)},ensure_ascii=False))
