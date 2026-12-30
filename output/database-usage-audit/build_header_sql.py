"""Preserve the live independent projection and joins; change only named items."""
import json,re
from pathlib import Path
P=Path(__file__).resolve().parent
catalog=json.loads((P/'catalog.json').read_text('utf-8-sig'))
db=next(c for c in catalog if c['Database']=='Taxpayers_ِDB')
old=next(o['Definition'] for o in db['Objects'] if o['Name']=='UV_TissInfo')
text='\n'.join(line for line in old.splitlines() if line.strip() and not line.lstrip().startswith('/*---'))+'\n'
def change(pattern,replacement,count=1,flags=re.I|re.M):
    global text
    text,n=re.subn(pattern,replacement,text,flags=flags)
    assert n==count,(pattern,n)
change(r'\b(?:CREATE\s+OR\s+ALTER|CREATE|ALTER)\s+VIEW\s+\[dbo\]\.\[UV_TissInfo\]',
       'CREATE OR ALTER VIEW [dbo].[Uv_CalcTaxpayer_Header]')
change(r'^(\s*,\s*)indatim\s*=\s*CONCAT[^\n]*',
       r"\1indatim = ISNULL(CONVERT(nvarchar(4000), CONCAT(CAST(SI.InvoiceDate AS date), 'T', CONVERT(char(8), SI.InvoiceDate, 108), 'Z')), N'')")
change(r'^\s*,\s*indatim\s*$',
       r"        , indatim = ISNULL(CONVERT(nvarchar(4000), CONCAT(CAST(B.DocumentDate AS date), 'T', CONVERT(char(8), B.DocumentDate, 108), 'Z')), N'')")
change(r'FROM\s+\[dbo\]\.\[UV_TaxInfo_BulkSale\]', 'FROM [dbo].[UV_TaxInfo_BulkSale] AS B')
change(r'(\[prdis\]\s*=\s*)ROUND\s*\(\s*fee\s*\*\s*Quantity\s*,\s*0\s*,\s*1\s*\)',r'\1Calc.prdis')
change(r'SUM\s*\(\s*ROUND\s*\(\s*fee\s*\*\s*Quantity\s*,\s*0\s*,\s*1\s*\)\s*\)', 'SUM(Calc.prdis)')
change(r'^\s*UNION\s+ALL\s*$',
       'CROSS APPLY (VALUES (ROUND(TI.fee * TI.Quantity, 0, 1))) AS Calc(prdis)\n\nUNION ALL\n')
for name in ['fee','dis','adis','vra']:
    change(r'(\[?'+name+r'\]?\s*=\s*)'+name+r'\b',r'\1TI.'+name)
change(r'(\[tsstam\]\s*=\s*)NewPayAmount\b',r'\1TI.NewPayAmount')
change(r'SUM\s*\(\s*dis\s*\)', 'SUM(TI.dis)')
change(r'SUM\s*\(\s*vam\s*\)', 'SUM(TI.vam)')
header=(
 '-- Target database: [Taxpayers_ِDB]. Source database [RWP_Sale_DB_Bakhshi] is read-only here.\n'
 '-- Preserve 87 columns and row multiplicity, including existing optional joins.\n'
 '-- Intentional correction: use a 24-hour clock in indatim in both UNION branches.\n'
 '-- Keep existing Z suffix and NULL-date behavior; no timezone conversion is inferred.\n\n'
)
(P/'Uv_CalcTaxpayer_Header.sql').write_text(header+text.rstrip().rstrip(';')+';\n',encoding='utf-8')
print('Created Uv_CalcTaxpayer_Header.sql; existing joins, amounts, totals and UNION ALL retained.')
