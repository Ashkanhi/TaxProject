from pathlib import Path
import hashlib
import json
import zipfile

root = Path(__file__).resolve().parents[2]
deployment = root / 'Deployment'
installer = deployment / 'sql/10-Install-Database.sql'
manifest = json.loads((deployment / 'sql/10-Install-Database.manifest.json').read_text(encoding='utf-8-sig'))
assert manifest['sha256'] == hashlib.sha256(installer.read_bytes()).hexdigest()
assert len(manifest['tables']) == 15
assert len(manifest['modules']) == 12
text = installer.read_text(encoding='utf-8-sig')
assert not any(line.strip().upper() == 'GO' for line in text.splitlines())
assert 'USE [RWP_Sale_DB]' not in text
assert 'DocumentCode AS DocumentCode' in text
assert text.count("DECLARE @ExpectedDatabase sysname = N'REPLACE_DATABASE_NAME';") == 1
assert text.count("DECLARE @SellerEconomicCode nvarchar(50) = N'REPLACE_TINS';") == 1
assert '10100812474' not in text and '14005809943' not in text
assert 'COMMIT TRANSACTION' in text and 'ROLLBACK TRANSACTION' in text
assert not any('TRUNCATE TABLE' in line.upper() for line in text.splitlines())
archive = root / 'output/TaxWebAppCore8-Installation-20261206.zip'
files = sorted(p for p in deployment.rglob('*') if p.is_file() and not p.name.startswith('~$'))
files += sorted(p for p in (root/'Tests/DatabaseInstallerChecks').rglob('*') if p.is_file())
with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as z:
    for path in files:
        z.write(path, path.relative_to(root))
with zipfile.ZipFile(archive) as z:
    assert z.testzip() is None
    assert 'Deployment/sql/10-Install-Database.sql' in z.namelist()
print(json.dumps(dict(package=str(archive), files=len(files), bytes=archive.stat().st_size,
                     installer_sha256=manifest['sha256']), ensure_ascii=False))
