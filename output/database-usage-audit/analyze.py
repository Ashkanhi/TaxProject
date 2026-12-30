"""Read-only source/catalog analysis; output files only, no database writes."""
from __future__ import annotations
from pathlib import Path
from collections import defaultdict, deque, Counter
import json, re, csv, html, datetime

HERE=Path(__file__).resolve().parent
ROOT=HERE.parent.parent
def load(name): return json.loads((HERE/name).read_text(encoding='utf-8-sig'))
source=load('source.json'); sql=load('sql-references.json'); catalogs=load('catalog.json')
methods={m['Id']:m for m in source['Methods']}
fields={f['Id']:f for f in source['Fields']}
MAIN={'TaxWebAppCore8','ClsTools','NewTaxSdk'}
TEST=lambda p:p.startswith('Tests/') or p=='TestTemp'
main_types={'U','V','P','PC','FN','IF','TF','FS','FT','AF','SN','SO'}
types_fa={'U':'جدول','V':'ویو','P':'SP','PC':'SP / CLR','FN':'تابع','IF':'تابع جدولی','TF':'تابع جدولی','FS':'تابع CLR','FT':'تابع جدولی CLR','AF':'Aggregate','SN':'Synonym','SO':'Sequence','TT':'نوع جدولی','?':'نامشخص'}
objects={}; id_map={}; database_names={c['Database'].casefold():c['Database'] for c in catalogs}
def key(name,schema='dbo',provider='SQL Server'):
    return (provider.casefold(),(schema or 'dbo').casefold(),name.casefold())
def ensure(name,schema='dbo',kind='?',provider='SQL Server'):
    if not name or name.startswith(('#','@')) or '__dynamic' in name: return None
    k=key(name,schema,provider)
    if k not in objects: objects[k]={'name':name,'schema':schema or 'dbo','provider':provider,'kind':kind or '?','databases':set(),'evidence':defaultdict(list),'models':[],'definitions':[],'projects':set(),'scope':set(),'catalog':False}
    elif objects[k]['kind']=='?' and kind not in ('?',None): objects[k]['kind']=kind
    return k
for cat in catalogs:
    for row in cat['Objects']:
        if row['Type'] not in main_types: continue
        k=ensure(row['Name'],row['Schema'],row['Type']);objects[k]['databases'].add(cat['Database']);objects[k]['catalog']=True
        id_map[(cat['Database'].casefold(),row['Id'])]=k
    for row in cat.get('TableTypes',[]):
        k=ensure(row['Name'],row['Schema'],'TT');objects[k]['databases'].add(cat['Database']);objects[k]['catalog']=True

# Project-aware model/DbSet maps; declarations are not runtime reads.
model_map={}
for m in source['Models']:
    provider='SQLite' if m['Project']=='DBSqlLitePlatform' else 'SQL Server'
    k=ensure(m['Table'],m['Schema'],'U' if provider=='SQLite' else '?',provider);model_map[(m['Project'],m['Class'])]=k
    objects[k]['models'].append(f"{m['File']}:{m['Line']} ({m['Class']})")
set_map=defaultdict(list)
for s in source['Sets']:
    provider='SQLite' if s['Project']=='DBSqlLitePlatform' else 'SQL Server'
    k=model_map.get((s['Project'],s['Entity'])) or ensure(s['Entity'],'dbo','?',provider)
    model_map[(s['Project'],s['Entity'])]=k
    set_map[s['Property']].append((s['Project'],s['Context'],k))
    objects[k]['models'].append(f"{s['File']}:{s['Line']} (DbSet<{s['Entity']}>)")

# Constructors, entry points, MVC actions and method groups. Unresolved interface
# dispatch is conservatively expanded within the caller's project graph.
by_name=defaultdict(list); by_class_name=defaultdict(list); initializers=defaultdict(list)
for mid,m in methods.items():
    by_name[m['Name']].append(mid);by_class_name[(m['Class'],m['Name'])].append(mid)
    if m['Name']=='#initializer':initializers[(m['Project'],m['Class'])].append(mid)
class_bases=defaultdict(set)
for m in methods.values():class_bases[(m['Project'],m['Class'])].update(m.get('Bases') or [])
declared_fields={(f['Project'],f['Class'],f['Name']) for f in fields.values()}
def allowed(caller,other):
    if TEST(caller):return caller==other or other in MAIN
    if caller in MAIN:return other in MAIN
    return not TEST(other) and (other==caller or other in {'NPSTools','DBSqlLitePlatform','ClsTools','NewTaxSdk'})
def clean_type(x):
    return re.sub(r'[?<>\[\]]','',x or '').split('.')[-1]
def resolve(m,name,receiver=''):
    target=receiver.strip().rstrip('?!')
    typ=m['Class'] if target in ('','this','base') else m.get('Variables',{}).get(target,target)
    typ=clean_type(typ)
    candidates=[]
    if typ:
        candidates=by_class_name.get((typ,name),[])
        impl=[cl for (pr,cl),bases in class_bases.items() if typ in bases and allowed(m['Project'],pr)]
        for cl in impl:candidates+=by_class_name.get((cl,name),[])
    candidates=[x for x in candidates if allowed(m['Project'],methods[x]['Project'])]
    if not candidates:
        fallback=[x for x in by_name.get(name,[]) if allowed(m['Project'],methods[x]['Project'])]
        # Keep common overload dispatch conservative, without linking every Read
        # or Build method across unrelated classes.
        if len(fallback)<=8:candidates=fallback
    own=[x for x in candidates if methods[x]['Project']==m['Project']]
    return set(own or candidates)
edges=defaultdict(set)
for mid,m in methods.items():
    for call in m['Calls']:
        edges[mid].update(resolve(m,call['Name'],call.get('Receiver') or ''))
        for typ in call.get('Types') or []:
            if call['Name'] in {'AddSingleton','AddTransient','AddScoped','AddHostedService','AddJob'}:
                edges[mid].update(resolve(m,'#ctor',typ))
    for member in m['Members']:
        if member.get('Operation')!='identifier':edges[mid].update(resolve(m,member['Name'],member.get('Receiver') or ''))
        receiver=(member.get('Receiver') or m['Class']).split('.')[-1]
        if (m['Project'],receiver,member['Name']) in declared_fields:
            edges[mid].update(initializers.get((m['Project'],receiver),[]))
    edges[mid].update(initializers.get((m['Project'],m['Class']),[]))
def reachable(roots):
    seen=set(roots);q=deque(roots)
    while q:
        for target in edges[q.popleft()]:
            if target not in seen:seen.add(target);q.append(target)
    return seen
main_reachable=reachable([mid for mid,m in methods.items() if m['Root'] and m['Project'] in MAIN])
legacy_reachable=reachable([mid for mid,m in methods.items() if m['Root'] and not TEST(m['Project']) and m['Project'] not in MAIN])

def stage(mid,project):
    if TEST(project):return 'test'
    if mid in main_reachable:return 'current'
    if mid in legacy_reachable:return 'legacy'
    return 'unreached'
def evidence(k,category,file,line,method='',project='',mode=''):
    if not k:return
    o=objects[k];record={'file':file,'line':line,'method':method,'project':project,'mode':mode}
    if record not in o['evidence'][category]:o['evidence'][category].append(record)
    if project:o['projects'].add(project)
    if '/Omid/' in file:o['scope'].add('Omid')
    elif '/NewTax/' in file:o['scope'].add('NewTax')
    elif 'Rima' in file:o['scope'].add('Rima/RimaCalculate/Independent')
    elif 'Tiss' in file:o['scope'].add('Tis')
    elif '/TaxService.cs' in file:o['scope'].add('Tax')
    elif project=='TaxServiceAndApp':o['scope'].add('سورس قدیمی')
    else:o['scope'].add('مشترک/زیرساخت')

for mid,m in methods.items():
    st=stage(mid,m['Project'])
    if m['Class'].endswith('Context') and m['Name'] in {'OnModelCreating','#ctor'}:continue
    for member in m['Members']:
        if not member.get('Receiver'):continue
        matches=[(pr,ctx,k) for pr,ctx,k in set_map.get(member['Name'],[]) if pr==m['Project']]
        if not matches:continue
        if member.get('Receiver') in {'modelBuilder','builder'}:continue
        for pr,ctx,k in matches:evidence(k,st,m['File'],member['Line'],m['Class']+'.'+m['Name'],m['Project'],'EF '+member['Operation'])
    for entity in m.get('EntitySets') or []:
        k=model_map.get((m['Project'],entity)) or ensure(entity)
        evidence(k,st,m['File'],m['Line'],m['Class']+'.'+m['Name'],m['Project'],'EF Set<T>')

# Track actual references to constants separately from their mere declaration.
field_lookup=defaultdict(list)
for fid,f in fields.items():field_lookup[(f['Project'],f['Class'],f['Name'])].append(fid)
field_users=defaultdict(list)
for mid,m in methods.items():
    for member in m['Members']:
        receiver=(member.get('Receiver') or m['Class']).split('.')[-1]
        candidate=field_lookup.get((m['Project'],receiver,member['Name']),[])
        if not candidate and not member.get('Receiver'):candidate=field_lookup.get((m['Project'],m['Class'],member['Name']),[])
        for fid in candidate:field_users[fid].append((mid,member['Line']))

dependencies=defaultdict(set); dependency_reasons=defaultdict(list)
for cat in catalogs:
    db=cat['Database'].casefold()
    for d in cat['Dependencies']:
        parent=id_map.get((db,d['ReferencingId']))
        if not parent:continue
        target=id_map.get(((d['ReferencedDatabase'] or cat['Database']).casefold(),d['ReferencedId'])) if d['ReferencedId'] else None
        if not target:
            name=d.get('ReferencedName');schema=d.get('ReferencedSchema') or 'dbo'
            if not name or d.get('Ambiguous'):continue
            proposed=key(name,schema)
            if proposed not in objects:continue # alias-only dependencies are not objects
            target=proposed
        if parent!=target:
            dependencies[parent].add(target);dependency_reasons[(parent,target)].append(f"{cat['Database']}.{objects[parent]['schema']}.{objects[parent]['name']}")

dynamic=[]; sql_parse_issues=[]
for item in sql:
    owner=item['Owner'];project=item['Project'];file=item['File'];base_line=item['Line']
    from_file=owner=='SQL-FILE'
    if from_file:
        project='Tests/SQL' if file.startswith('Tests/') else 'SQL scripts'
        sites=[]
    elif owner in methods:sites=[(owner,base_line)]
    else:sites=field_users.get(owner,[])
    bare=(item.get('BareValue') or '').strip().replace('[','').replace(']','')
    is_sql=from_file or item.get('IsSql',False)
    bare_proc=not is_sql and ('SqlCommand' in item.get('Context','') or 'ExecuteSql' in item.get('Context',''))
    catalog_factory=not is_sql and ('SetupCatalog' in file) and (item.get('Context','') in {'Table','External','Source','new SetupObject','new implicit'} or item.get('Context','').startswith('Model<'))
    definitions=[]
    if is_sql:
        for definition in item.get('Definitions') or []:
            k=ensure(definition['Name'],definition.get('Schema'),definition.get('Kind'))
            if not k:continue
            definitions.append(k)
            objects[k]['definitions'].append(f"{file}:{base_line+definition['Line']-1}")
            if not from_file:
                for mid,line in sites:
                    st=stage(mid,methods[mid]['Project'])
                    evidence(k,st+'_lifecycle',file,line,methods[mid]['Class']+'.'+methods[mid]['Name'],methods[mid]['Project'],'DDL')
    for ref in (item.get('References') or []) if (is_sql or bare_proc) else []:
        if ref.get('Schema') in {'sys','INFORMATION_SCHEMA'}:continue
        if ref.get('Name') in {'sp_executesql','sp_getapplock','sp_releaseapplock'}:continue
        k=ensure(ref['Name'],ref.get('Schema'),ref.get('Kind'))
        if not k:continue
        if ref.get('Owner'):
            parts=ref['Owner'].split('.',1);parent=ensure(parts[-1],parts[0] if len(parts)>1 else 'dbo','?')
            # Test fixtures and superseded deployment scripts must not replace
            # the dependency graph of modules read from the live catalogs.
            if parent!=k and not TEST(project) and not objects[parent]['catalog']:
                dependencies[parent].add(k);dependency_reasons[(parent,k)].append(file)
            continue
        if from_file:continue
        if not sites:
            evidence(k,'constant_only',file,base_line,'تعریف ثابت SQL',project,ref['Mode'])
        for mid,line in sites:
            m=methods[mid];st=stage(mid,m['Project'])
            category=st+'_lifecycle' if ref['Mode']=='check' else st
            evidence(k,category,m['File'],line,m['Class']+'.'+m['Name'],m['Project'],ref['Mode'])
    if catalog_factory and bare:
        k=ensure(bare)
        for mid,line in sites:evidence(k,stage(mid,methods[mid]['Project'])+'_lifecycle',file,line,methods[mid]['Class']+'.'+methods[mid]['Name'],methods[mid]['Project'],'Setup contract')
    if item.get('Dynamic') and (not item.get('References') or any('__dynamic' in (d.get('Name') or '') for d in item.get('Definitions') or [])):
        dynamic.append({'file':file,'line':base_line,'context':item['Context'],'owner':owner,'stage':stage(owner,project)})
    if item.get('Errors') and is_sql:sql_parse_issues.append({'file':file,'line':base_line,'errors':item['Errors']})

# Parse the reference schema catalog only as a definition/source of descriptions.
schema_catalog=json.loads((ROOT/'Deployment/Database-Objects.json').read_text(encoding='utf-8-sig'))
for row in schema_catalog['objects']:
    k=ensure(row['name'],row.get('schema','dbo'),row.get('kind','?'))
    objects[k]['description']=row.get('description_fa','')
    objects[k]['definitions'].append(row.get('source','Deployment/Database-Objects.json'))

def dependency_closure(seed_categories):
    seen={k for k,o in objects.items() if any(o['evidence'].get(s) for s in seed_categories)}
    indirect={};q=deque(seen)
    while q:
        parent=q.popleft()
        for child in dependencies[parent]:
            if child not in seen:
                seen.add(child);indirect[child]=parent;q.append(child)
    return indirect
current_indirect=dependency_closure(['current'])
legacy_indirect=dependency_closure(['legacy'])
statuses={
 'current':('استفاده مستقیم در برنامه فعلی','used'),
 'indirect':('وابستگی غیرمستقیم برنامه فعلی','used'),
 'lifecycle':('راه‌اندازی / Setup؛ بدون خواندن مستقیم احرازشده','lifecycle'),
 'legacy':('استفاده در سورس قدیمی / جانبی','legacy'),
 'legacy_indirect':('وابستگی سورس قدیمی / جانبی','legacy'),
 'unreached':('فراخوانی در کد؛ مسیر اجرا نیازمند بازبینی','review'),
 'model':('فقط مدل / DbSet؛ استفاده اجرایی پیدا نشد','unused'),
 'constant':('فقط ثابت SQL؛ فراخوانی پیدا نشد','unused'),
 'script':('فقط تعریف / اسکریپت؛ فراخوانی پیدا نشد','unused'),
 'test':('فقط در تست‌ها','test'),
 'none':('در این سورس استفاده‌ای پیدا نشد','unused'),
}
rows=[]
for k,o in sorted(objects.items(),key=lambda x:(x[1]['provider'],x[1]['name'].casefold())):
    ev=o['evidence'];parent=None
    if ev['current']:status='current';support=ev['current']
    elif k in current_indirect:status='indirect';parent=current_indirect[k];support=[]
    elif ev['current_lifecycle']:status='lifecycle';support=ev['current_lifecycle']
    elif ev['legacy']:status='legacy';support=ev['legacy']
    elif k in legacy_indirect:status='legacy_indirect';parent=legacy_indirect[k];support=[]
    elif ev['legacy_lifecycle']:status='legacy';support=ev['legacy_lifecycle']
    elif ev['unreached'] or ev['unreached_lifecycle']:status='unreached';support=ev['unreached']+ev['unreached_lifecycle']
    elif o['models']:status='model';support=[]
    elif ev['constant_only']:status='constant';support=ev['constant_only']
    elif ev['test'] or ev['test_lifecycle']:status='test';support=ev['test']+ev['test_lifecycle']
    elif o['definitions']:status='script';support=[]
    else:status='none';support=[]
    evidence_text=[f"{s['file']}:{s['line']} — {s['method']} [{s['mode']}]" for s in support[:8]]
    if parent:
        evidence_text=[f"از {objects[parent]['schema']}.{objects[parent]['name']}"]
        evidence_text+=dependency_reasons[(parent,k)][:3]
    if not evidence_text:evidence_text=o['models'][:4] or o['definitions'][:4]
    note=''
    if status=='legacy_indirect' and ev['unreached']:
        note='علاوه بر وابستگی سورس قدیمی، متد خواندن مستقیم در پروژه فعلی وجود دارد؛ مسیر فعلی فراخوانی آن احراز نشد.'
    if not o['databases'] and o['provider']=='SQL Server' and status in {'current','legacy','unreached'}:
        note='در کد ارجاع دارد اما در دو دیتابیس بررسی‌شده پیدا نشد؛ ممکن است متعلق به نصب/دیتابیس دیگری یا یک مسیر ناقص باشد.'
    if status=='none':note='عدم استفاده فقط نسبت به این مخزن است؛ برنامه فروش باران، Job، گزارش یا برنامه بیرونی ممکن است به آن نیاز داشته باشد.'
    rows.append({'object':o['schema']+'.'+o['name'],'name':o['name'],'type':types_fa.get(o['kind'],o['kind']),
        'kind':o['kind'],'provider':o['provider'],'databases':sorted(o['databases']),
        'status':statuses[status][0],'status_key':status,'group':statuses[status][1],
        'evidence':evidence_text,'projects':sorted(o['projects']),'scope':sorted(o['scope']),
        'code_evidence':{category:records for category,records in ev.items() if records},
        'model_only_evidence':o['models'],'definition_files':sorted(set(o['definitions'])),
        'description':o.get('description',''),'note':note,
        'relevant':status!='none' or any(n!=catalogs[0]['Database'] for n in o['databases']) or bool(re.match(r'(?i)^(?:Tax|Omid|Rima_|UV_Tax|UV_Tiss|vwTax|vw_Tax|Usp_Tax|Usp_UniqueTax)',o['name'])),'direct_refs':sum(len(v) for v in ev.values()),
        'depends_on':sorted(objects[x]['schema']+'.'+objects[x]['name'] for x in dependencies[k])})

# Constraints and indexes are reported separately and follow their parent table;
# absence of an explicit index name in C# is never treated as proof of disuse.
infrastructure=[]
for cat in catalogs:
    for item in cat['Objects']:
        if item['Type'] in main_types:continue
        parent=objects.get(key(item.get('ParentName') or ''))
        infrastructure.append({'database':cat['Database'],'object':item['Schema']+'.'+item['Name'],'type':item['TypeDescription'],'parent':item.get('ParentName') or '',
            'status':'وابسته به جدول/ساختار؛ از نبود نام در کد نمی‌توان بلااستفاده بودن را نتیجه گرفت'})
    for item in cat['Indexes']:
        infrastructure.append({'database':cat['Database'],'object':item['Schema']+'.'+item['ParentName']+'.'+item['Name'],'type':item['TypeDescription'],'parent':item['ParentName'],
            'status':'ایندکس / کلید؛ استفاده وابسته به Query Plan و قیود است، نیازمند بررسی جداگانه'})

missing_projects=[]
for name,path in re.findall(r'= "([^"]+)", "([^"]+\.csproj)"',(ROOT/'TaxGovermentService.sln').read_text(encoding='utf-8-sig')):
    if not (ROOT/path.replace('\\','/')).exists():missing_projects.append({'name':name,'path':path})
scan_stats=load('scan.log')
summary={'generated_at':datetime.datetime.now(datetime.timezone.utc).isoformat(),'source_files':scan_stats['SourceFiles'],'source_files_with_methods':len({m['File'] for m in methods.values()}),
 'methods':len(methods),'reachable_current':len(main_reachable),'reachable_legacy':len(legacy_reachable),
 'objects':len(rows),'relevant_objects':sum(r['relevant'] for r in rows),'statuses':dict(Counter(r['status_key'] for r in rows)),'infrastructure':len(infrastructure),
 'missing_solution_projects':missing_projects,'csharp_parse_errors':source['ParseDiagnostics'],
 'dynamic_sql_sites':dynamic,'sql_parse_issues':sql_parse_issues,
 'scope_projects':sorted({m['Project'] for m in methods.values()}),
 'databases':[{'name':c['Database'],'server':c['Server'],'objects':len(c['Objects']),'dependencies':len(c['Dependencies'])} for c in catalogs],
 'limitations':[
 'تحلیل ایستای سورس است، نه آمار اجرای واقعی SQL Server؛ تمام سرویس‌ها بررسی شده‌اند، نه فقط سرویس انتخاب‌شده فعلی.',
 'صرف مدل، DbSet، ثابت SQL، کامنت، تعریف نصب یا تست، استفاده عملیاتی محسوب نشده است.',
 'مسیرهای interface/delegate/reflection به‌صورت محافظه‌کارانه دنبال شده‌اند؛ موارد بدون مسیر قطعی در گروه بازبینی هستند.',
 'نبود ردپا در این مخزن مجوز حذف از دیتابیس باران نیست؛ مصرف‌کنندگان بیرونی و Jobها در این تحلیل پوشش داده نشده‌اند.',
 'فایل‌های bin/obj، بسته‌ها، node_modules، بکاپ‌ها و خروجی تحلیل از سورس اجرایی جدا شده‌اند.',
 'قیود، کلیدها و ایندکس‌ها جدا هستند و به صرف نبود فراخوانی صریح در C# بلااستفاده برچسب نخورده‌اند.'
 ,'نام یکسان در دو دیتابیس به‌صورت یک ردیف منطقی گزارش شده است؛ ستون محل موجود نشان‌دهندهٔ موجود بودن است، نه مسیر اتصال برنامه. وابستگی‌ها اجتماع نسخه‌های موجود در دو دیتابیس هستند.'
 ,'اسکریپت‌های تست وارد زنجیرهٔ وابستگی عملیاتی نشده‌اند. شناسایی مسیر اجرا تقریبی است و جایگزین Trace یا تأیید پوشش اجرایی تمام شاخه‌ها نیست.'
 ,'نام آبجکت‌های SQL پویا که هنگام اجرا ساخته می‌شوند ممکن است نیازمند بررسی دستی باشند؛ موارد قابل شناسایی و محل ساخت آن‌ها در پیوست آمده است.'
 ]}
(HERE/'audit.json').write_text(json.dumps({'summary':summary,'objects':rows,'infrastructure':infrastructure},ensure_ascii=False,indent=2),encoding='utf-8')
columns=[('object','آبجکت'),('type','نوع'),('provider','پایگاه'),('databases','محل موجود'),('status','وضعیت استفاده'),('projects','پروژه'),('evidence','شاهد'),('note','توضیح')]
def safe_cell(v):
    text=' | '.join(v) if isinstance(v,list) else str(v or '')
    return "'"+text if text.startswith(('=','+','-','@')) else text
with (HERE/'object-usage.csv').open('w',encoding='utf-8-sig',newline='') as f:
    w=csv.writer(f);w.writerow([c[1] for c in columns]);w.writerows([[safe_cell(r[c[0]]) for c in columns] for r in rows])
with (HERE/'infrastructure.csv').open('w',encoding='utf-8-sig',newline='') as f:
    w=csv.DictWriter(f,fieldnames=['database','object','type','parent','status']);w.writeheader();w.writerows(infrastructure)
print(json.dumps({k:v for k,v in summary.items() if k not in {'dynamic_sql_sites','sql_parse_issues','limitations'}},ensure_ascii=False,indent=2))
