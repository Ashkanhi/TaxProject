from pathlib import Path
import json
import zipfile

root=Path(__file__).resolve().parents[2]
folder=root/'Deployment/Omid-New-Objects'
manifest=json.loads((folder/'Omid-New-Objects.json').read_text(encoding='utf-8-sig'))
assert len(manifest['new_tables'])==1
assert manifest['new_tables'][0]['name']=='dbo.OmidApiAttemptLog'
assert {c['name'] for c in manifest['altered_existing_tables'][0]['added_columns']}=={
    'RequestId','LastErrorStage','LastInquiryResponseJson','LastInquiryUtc'}
assert not manifest['new_views'] and not manifest['new_stored_procedures']
assert len(manifest['new_indexes'])==1 and len(manifest['new_constraints'])==2
sql=(folder/'Upgrade-Omid-New-Objects.sql').read_text(encoding='utf-8-sig')
assert 'CREATE VIEW' not in sql.upper() and 'CREATE PROCEDURE' not in sql.upper()
assert 'DELETE FROM' not in sql.upper() and 'TRUNCATE TABLE' not in sql.upper()
assert sql.count('CREATE TABLE dbo.')==2
archive=root/'output/Omid-New-Objects-20261206.zip'
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
    for path in sorted(folder.iterdir()):
        if path.is_file():z.write(path,Path('Omid-New-Objects')/path.name)
with zipfile.ZipFile(archive) as z:assert z.testzip() is None
print(json.dumps(dict(package=str(archive),files=4,bytes=archive.stat().st_size),ensure_ascii=False))
