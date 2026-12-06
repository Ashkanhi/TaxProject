"""Build the standalone installer from reviewed repository SQL and the schema catalog.

No database connection is made. Standard-library Python only.
Run from any directory: python Deployment/tools/Build-DatabaseInstaller.py
"""
from pathlib import Path
import hashlib
import json
import re

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'Deployment/sql/10-Install-Database.sql'

def read(path):
    raw = (ROOT / path).read_bytes()
    return raw.decode('utf-16' if raw[:2] in (b'\xff\xfe', b'\xfe\xff') else 'utf-8-sig')

def literal(value):
    return 'NULL' if value is None else "N'" + str(value).replace("'", "''") + "'"

catalog = {x['name']: x for x in json.loads(read('Deployment/Database-Objects.json'))['objects']}
legacy = read('GenerateModel.sql')
tables = []

def add_table(name, columns, scope='Application', pk=None):
    columns = [dict(c) for c in columns]
    if pk:
        for c in columns:
            c['primary_key'] = c['name'] == pk
    tables.append(dict(name=name, columns=columns, scope=scope))

def old_table(name, source, pk=None, scope='Application'):
    text = read(source)
    match = re.search(r'CREATE TABLE\s+(?:\[dbo\]\.)?\[' + name + r'\]\s*\((.*?)\n\) ON', text, re.S | re.I)
    assert match, name
    columns = []
    for m in re.finditer(r'^\s*\[(\w+)\]\s+\[(\w+)\](\([^\n]*?\))?([^\n]*)', match[1], re.M):
        columns.append(dict(name=m[1], sql_type=m[2] + (m[3] or ''), nullable='NOT NULL' not in m[4], identity='IDENTITY' in m[4]))
    add_table(name, columns, scope, pk)

add_table('TaxConfiguration', catalog['TaxConfiguration']['columns'], 'Configuration')
for name in ['TaxHistory', 'tTaxHistoryStateParallel', 'tTisTaxErrorType']:
    add_table(name, catalog[name]['columns'])
old_table('tEntityComments', 'TaxWebAppCore8/Models/DBScript/EntityComments-1.sql', 'fID')
old_table('tSendInvoiceTaxTissLog', 'TaxWebAppCore8/Models/DBScript/tSendInvoiceTaxTissLog-2.sql', 'fID')
tables[-1]['columns'][2]['sql_type'] = 'uniqueidentifier'
assert tables[-1]['columns'][2]['name'] == 'fInvoiceID'
tables[-1]['columns'].append(dict(name='fTaxID', sql_type='nvarchar(max)', nullable=True))
old_table('tErrorsOfLog', 'TaxWebAppCore8/Models/DBScript/tErrorsOfLog-3.sql', 'fID')
for name, pk in [('TaxGovermentInvoiceInfo', 'TaxGovermentInvoiceInfoId'), ('TaxGovermentInvoiceFinal', 'Id'), ('TaxGovermentSendLog', 'LogId')]:
    old_table(name, 'GenerateModel.sql', pk)
for name in ['OmidInvoiceSubmission', 'OmidApiAttemptLog']:
    add_table(name, catalog[name]['columns'], 'Omid')
old_table('TaxGovermentSettingInfo', 'GenerateModel.sql')
tables[-1]['columns'].extend([dict(name='Url', sql_type='nvarchar(max)', nullable=True), dict(name='Tins', sql_type='nvarchar(50)', nullable=True)])
for name in ['TaxGovermentInoiceDetailLog', 'TaxGovermentInoiceHeaderLog']:
    old_table(name, 'GenerateModel.sql', scope='Legacy')

defaults = {('tEntityComments', 'fIsSelfComment'): '0', ('TaxGovermentInvoiceInfo', 'SendDate'): 'GETDATE()',
            ('TaxGovermentInvoiceFinal', 'LastResponseCheckTime'): 'GETDATE()',
            ('TaxGovermentInoiceDetailLog', 'Date'): 'GETDATE()', ('TaxGovermentInoiceHeaderLog', 'Date'): 'GETDATE()'}
table_rows, column_rows = [], []
for order, table in enumerate(tables, 1):
    definitions = []
    for c in table['columns']:
        c['sql_type'] = re.sub(r'\s+', '', c['sql_type']).lower()
        typ = c['sql_type']
        base = typ.split('(')[0]
        length = re.search(r'\((max|\d+)\)', typ)
        max_bytes = None
        if length and base in ('nvarchar', 'varchar', 'nchar', 'char', 'binary', 'varbinary'):
            max_bytes = -1 if length[1] == 'max' else int(length[1]) * (2 if base.startswith('n') else 1)
        precision = re.search(r'\((\d+),(\d+)\)', typ)
        default = defaults.get((table['name'], c['name']), c.get('default'))
        collate = ' COLLATE ' + c['collation'] if c.get('collation') else ''
        definition = f"[{c['name']}] {typ}{collate}" + (' IDENTITY(1,1)' if c.get('identity') else '') + (' NULL' if c['nullable'] else ' NOT NULL')
        if c.get('primary_key'): definition += f" CONSTRAINT [PK_{table['name']}] PRIMARY KEY"
        if default is not None: definition += f" CONSTRAINT [DF_{table['name']}_{c['name']}] DEFAULT ({default})"
        definitions.append(definition)
        row = [table['name'], c['name'], typ, base, max_bytes, int(precision[1]) if precision else None,
               int(precision[2]) if precision else int(length[1]) if length and base == 'datetime2' else None,
               int(c['nullable']), int(bool(c.get('identity'))), int(bool(c.get('primary_key'))), default, c.get('collation')]
        column_rows.append('(' + ','.join(str(v) if isinstance(v, int) else literal(v) for v in row) + ')')
    ddl = f"CREATE TABLE [dbo].[{table['name']}] (\n  " + ',\n  '.join(definitions) + '\n);'
    table_rows.append(f"({order},{literal(table['name'])},{literal(table['scope'])},{literal(ddl)})")

external = []
for name in ['Store', 'SaleInvoice', 'SaleInvoiceCustomField', 'StockDocument', 'SaleInvoiceLineItem', 'Item', 'ItemCustomField', 'Department', 'ItemDepartmentAssignmentView', 'CustomerView']:
    external.extend((name, c['name']) for c in catalog[name]['columns'])

modules = []
def module(name, kind, sql, scope='Application', argc=None, source=''):
    sql = re.split(r'^\s*GO\s*$', sql.strip(), flags=re.M | re.I)[0].strip()
    sql = re.sub(r'^(CREATE|ALTER)\s+(PROCEDURE|PROC|VIEW)', r'CREATE \2', sql, count=1, flags=re.I)
    assert re.match(r'^CREATE\s+(VIEW|PROC(?:EDURE)?)\b', sql, re.I), name
    # Never carry a customer's economic code from the reference scripts.
    sql = re.sub(r"\btins\s*=\s*'\d+'", 'tins = __SELLER_SQL_LITERAL__', sql, flags=re.I)
    modules.append(dict(name=name, kind=kind, sql=sql, scope=scope, argc=argc, source=source))

bulk_source = 'Script/UV_TaxInfo_BulkSale.sql'
bulk = read(bulk_source)
bulk = bulk[re.search(r'CREATE\s+VIEW', bulk, re.I).start():]
assert 'SD.DocumentCode AS DocumentCode' not in bulk
bulk = re.sub(r'(,\s*SD\.BusinessDate\s*)', r'\1\n , SD.DocumentCode AS DocumentCode\n', bulk, count=1, flags=re.I)
module('UV_TaxInfo_BulkSale', 'V', bulk, source=bulk_source + ' + DocumentCode projection')
source = 'TaxWebAppCore8/BI/Omid/OmidSetupCatalog.cs'
header = re.search(r'const string header = """(.*?)""";', read(source), re.S)[1]
module('vw_TaxGovermentInvoiceHeaderForShow', 'V', header, source=source)
module('vwTaxHistory', 'V', '''CREATE VIEW dbo.vwTaxHistory AS
SELECT TH.InvoiceId,TH.StoreName,TH.CustomerName,TH.InvoiceNumberSt,TH.TotalPrice,
 TH.TotalDiscount,TH.TotalTax,TH.NetPrice,TH.BusinessDate,TH.StoreID,
 ST.fSendState,ST.fListOfErrorCode,ST.fListOfErrorCaption,ST.ReferenceNumber,
 ST.fLastSendDate,CONVERT(nvarchar(100),ST.fInvoiceID) AS fInvoiceID,TH.fID,ST.fTaxID
FROM dbo.TaxHistory TH LEFT JOIN dbo.tTaxHistoryStateParallel ST ON ST.fInvoiceID=TH.InvoiceId;''', source='vwTaxHistory-8.sql + current model columns and string fInvoiceID')
module('vwTaxSendHistory', 'V', '''CREATE VIEW dbo.vwTaxSendHistory AS
SELECT E.fID,E.fLogUID,E.fErrorType,E.fCaption,E.fErrorCode,L.fReferencedID,
 CONVERT(nvarchar(100),L.fInvoiceID) AS fInvoiceID,L.fLastSendDate,L.fDeleted,
 L.fOrder,L.fStatus,H.StoreName,H.CustomerName,H.InvoiceNumberSt,H.TotalPrice,
 H.TotalDiscount,H.TotalTax,H.NetPrice,H.BusinessDate,H.StoreID,H.InvoiceId,
 E.fSendLogUID,L.fTaxID
FROM dbo.tSendInvoiceTaxTissLog L
LEFT JOIN dbo.TaxHistory H ON L.fInvoiceID=H.InvoiceId
RIGHT JOIN dbo.tErrorsOfLog E ON L.fLogUID=E.fLogUID
LEFT JOIN dbo.tTisTaxErrorType T ON E.fErrorType=T.fID;''', source='vwTaxSendHistory-7.sql + current model columns and string fInvoiceID')
detail_source = 'TaxWebAppCore8/Models/DBScript/Usp_TaxCartable_DetailInfo-10.sql'
detail = read(detail_source)
detail = detail[re.search(r'ALTER\s+PROCEDURE', detail, re.I).start():]
module('Usp_TaxCartable_DetailInfo', 'P', detail, argc=3, source=detail_source)
for name, argc in [('TaxGovermentSaveInvoiceInsert', 5), ('TaxGovermentInvoiceFinalInsertUpdate', 6), ('TaxGovermentSaveInvoiceLogInsert', 5), ('TaxGovermentLastRefrenceId', 0), ('TaxGovermentGetInvoiceDetailForSend', 2), ('TaxGovermentGetInvoiceHeaderForSend', 2)]:
    match = re.search(r'ALTER\s+PROCEDURE\s+\[' + name + r'\]', legacy, re.I)
    sql = legacy[match.start():]
    sql = re.split(r'^\s*GO\s*$', sql, flags=re.M | re.I)[0]
    sql = re.sub(r'(CREATE|ALTER)\s+PROCEDURE\s+\[' + name + r'\]', r'\1 PROCEDURE [dbo].[' + name + ']', sql, count=1, flags=re.I)
    if name == 'TaxGovermentLastRefrenceId':
        sql = sql.replace('DECLARE @time INT;', 'DECLARE @time INT = 180;')
    module(name, 'P', sql, 'Legacy' if name in ('TaxGovermentGetInvoiceDetailForSend', 'TaxGovermentGetInvoiceHeaderForSend') else 'Application', argc, 'GenerateModel.sql')
tiss_source = 'Script/UV_TissInfo_HaveBulk.sql'
tiss = read(tiss_source)
module('UV_TissInfo', 'V', tiss[re.search(r'CREATE\s+view', tiss, re.I).start():], 'Legacy', source=tiss_source)

module_rows = []
for order, m in enumerate(modules, 1):
    row=[order,m['name'],m['kind'],m['scope'],m['argc'],m['sql'],m['source']]
    module_rows.append('('+','.join(str(v) if isinstance(v,int) else literal(v) for v in row)+')')
replacements = {
    '-- {{TABLE_ROWS}}': ',\n'.join(table_rows) + ';',
    '-- {{COLUMN_ROWS}}': ',\n'.join(column_rows) + ';',
    '-- {{EXTERNAL_ROWS}}': ',\n'.join('('+literal(t)+','+literal(c)+')' for t,c in external) + ';',
    '-- {{MODULE_ROWS}}': ',\n'.join(module_rows) + ';',
    '-- {{BULK_COLUMNS}}': ',\n'.join('('+literal(c['name'])+')' for c in catalog['UV_TaxInfo_BulkSale']['columns']) + ';',
}
template = read('Deployment/tools/UnifiedInstaller.template.sql')
for key, value in replacements.items():
    assert template.count(key) == 1, key
    template = template.replace(key, value)
assert '{{' not in template
OUT.write_text(template, encoding='utf-8-sig')
manifest = dict(tables=[x['name'] for x in tables], modules=[{k:v for k,v in m.items() if k != 'sql'} for m in modules], sha256=hashlib.sha256(OUT.read_bytes()).hexdigest())
(OUT.parent/'10-Install-Database.manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2),encoding='utf-8-sig')
print(f'Generated {OUT.name}: {len(tables)} table definitions, {len(modules)} modules including optional legacy objects.')
