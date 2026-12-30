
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
