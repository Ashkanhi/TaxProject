"""Keep incomplete sale lines in independent calculations; no source-database DDL or DML."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[2]
catalog_path = root / 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json'
catalog = json.loads(catalog_path.read_text(encoding='utf-8-sig'))
scripts = root / 'TaxWebAppCore8/Models/DBScript'
detail = next(item for item in catalog['Items'] if item['Name'] == 'Uv_CalcTaxpayer_Detail')
header = next(item for item in catalog['Items'] if item['Name'] == 'Uv_CalcTaxpayer_Header')
bulk = next(item for item in catalog['Items'] if item['Name'] == 'UV_TaxInfo_BulkSale')
for table in ('ItemDepartmentAssignment', 'Department'):
    detail['Sql'] = detail['Sql'].replace(f'INNER JOIN {{{{SalesDatabase}}}}.[dbo].[{table}]', f'LEFT JOIN {{{{SalesDatabase}}}}.[dbo].[{table}]')
header['Sql'] = re.sub(r'INNER JOIN(\s+\[dbo\]\.\[TaxUnitMapping\])', r'LEFT JOIN\1', header['Sql'])
header['Sql'] = re.sub(r'INNER JOIN(\s+\{\{SalesDatabase\}\}\.\[dbo\]\.\[ItemCustomField\])', r'LEFT JOIN\1', header['Sql'])
for table in ('ItemDepartmentAssignmentView', 'ItemCustomField'):
    bulk['Sql'] = bulk['Sql'].replace(f'INNER JOIN {{{{SalesDatabase}}}}.[dbo].[{table}]', f'LEFT JOIN {{{{SalesDatabase}}}}.[dbo].[{table}]')
for item, filename in ((detail, 'IndependentCalcTaxpayer.Detail.sql'), (header, 'IndependentCalcTaxpayer.Header.sql'), (bulk, 'IndependentCalcTaxpayer.Bulk.sql')):
    item['SqlVersion'] = '1.1.0'
    (scripts / filename).write_text(item['Sql'], encoding='utf-8')
for name, filename, version in (
    ('Usp_UpdateTaxCartable', 'Usp_UpdateTaxCartable.IndependentRimaCalculate.sql', '2.1.0'),
    ('Usp_IndependentRima_ReadPreparedInvoice', 'IndependentPreparedCartable.Read.sql', '1.1.0'),
):
    item = next(item for item in catalog['Items'] if item['Name'] == name)
    item['Sql'] = (scripts / filename).read_text(encoding='utf-8-sig')
    item['SqlVersion'] = version
catalog_path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
print('Independent calculation views and readers updated; column names and financial formulas retained.')
