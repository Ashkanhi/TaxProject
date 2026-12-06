param([string]$Server = '.\RWP_2022')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Data
$repositoryPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$installerText = [IO.File]::ReadAllText((Join-Path $repositoryPath 'Deployment\sql\10-Install-Database.sql'))
$fixturesText = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Fixtures.sql'))
$testPrefix = 'Codex_TaxInstallerChecks_'
$testDatabase = $testPrefix + [guid]::NewGuid().ToString('N')
$testDatabaseCreated = $false
$checkCount = 0

function Open-TestConnection([string]$database) {
    $connection = New-Object System.Data.SqlClient.SqlConnection
    $connection.ConnectionString = "Server=$Server;Database=$database;Integrated Security=True;TrustServerCertificate=True;Connect Timeout=10;Application Name=Codex.DatabaseInstallerChecks;Pooling=False;"
    $connection.Open()
    return $connection
}
function Invoke-TestSql([string]$sql, [string]$database = $testDatabase, [switch]$Scalar) {
    $connection = Open-TestConnection $database
    try {
        $command = $connection.CreateCommand()
        $command.CommandText = $sql
        $command.CommandTimeout = 90
        if ($Scalar) { return $command.ExecuteScalar() }
        [void]$command.ExecuteNonQuery()
    } finally { $connection.Dispose() }
}
function Get-TestInstaller([string]$mode = 'All') {
    return $installerText.Replace("N'REPLACE_DATABASE_NAME'", "N'$testDatabase'").Replace(
        "N'REPLACE_TINS'", "N'12345678901'").Replace(
        "DECLARE @InstallMode nvarchar(20) = N'All';", "DECLARE @InstallMode nvarchar(20) = N'$mode';").Replace(
        "OR @ExpectedDatabase = N'$testDatabase'", "OR @ExpectedDatabase = N'REPLACE_DATABASE_NAME'").Replace(
        "@SellerEconomicCode=N'12345678901'", "@SellerEconomicCode=N'REPLACE_TINS'")
}
function Assert-Test([bool]$condition, [string]$message) {
    if (-not $condition) { throw $message }
    $script:checkCount++
    Write-Output "PASS: $message"
}
function Expect-InstallerFailure([string]$sql, [string]$message) {
    $failed = $false
    try { Invoke-TestSql $sql } catch { $failed = $true }
    Assert-Test $failed $message
}
try {
    # Never use, reset or drop an existing database; only this random new test database.
    if ($testDatabase -notmatch '^Codex_TaxInstallerChecks_[a-f0-9]{32}$') { throw 'Invalid temporary database name.' }
    Invoke-TestSql "IF DB_ID(N'$testDatabase') IS NOT NULL THROW 51000,'Test database already exists.',1; CREATE DATABASE [$testDatabase];" 'master'
    $testDatabaseCreated = $true
    Write-Output "Testing on $Server using disposable database $testDatabase"

    Expect-InstallerFailure (Get-TestInstaller) 'Missing sales schema blocks installation'
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM sys.tables WHERE name=N'TaxConfiguration';" -Scalar) -eq 0) 'Missing prerequisites leave no partial application tables'

    Invoke-TestSql (Get-TestInstaller 'Configuration')
    Invoke-TestSql "INSERT dbo.TaxConfiguration(SettingKey,SettingValue,SettingType) VALUES(N'ServiceType',N'NewTax',N'Public'),(N'OMID_API_KEY',N'keep-private-value',N'Public');"
    Invoke-TestSql (Get-TestInstaller 'Configuration')
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM dbo.TaxConfiguration WHERE (SettingKey=N'ServiceType' AND SettingValue=N'NewTax') OR (SettingKey=N'OMID_API_KEY' AND SettingValue=N'keep-private-value' AND SettingType=N'Omid');" -Scalar) -eq 2) 'Configuration-only repeat preserves settings and classifies categories'
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM sys.tables;" -Scalar) -eq 1) 'Configuration mode does not create application tables'

    foreach ($batch in [regex]::Split($fixturesText, '(?im)^\s*GO\s*$')) {
        if ($batch.Trim()) { Invoke-TestSql $batch }
    }
    # Reproduce the legacy text-ID tables without invoking any customer database.
    Invoke-TestSql "CREATE TABLE dbo.TaxHistory(InvoiceId nvarchar(100) NULL,StoreName nvarchar(50) NULL,CustomerName nvarchar(152) NULL,InvoiceNumberSt nvarchar(50) NULL,TotalPrice decimal(38,0) NULL,TotalDiscount decimal(38,0) NULL,TotalTax decimal(38,0) NULL,NetPrice decimal(38,0) NULL,BusinessDate date NULL,StoreID int NULL,fID bigint IDENTITY PRIMARY KEY); INSERT dbo.TaxHistory(InvoiceId,InvoiceNumberSt) VALUES(N'00000000-0000-0000-0000-000000000001',N'preserve-invoice');"
    Invoke-TestSql (Get-TestInstaller)
    Assert-Test ((Invoke-TestSql "SELECT TYPE_NAME(system_type_id) FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.TaxHistory') AND name=N'InvoiceId';" -Scalar) -eq 'uniqueidentifier') 'Legacy text InvoiceId upgrades to uniqueidentifier'
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceNumberSt=N'preserve-invoice';" -Scalar) -eq 1) 'Existing invoice data survives upgrade'
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM sys.procedures WHERE name IN(N'Usp_TaxCartable_DetailInfo',N'TaxGovermentSaveInvoiceInsert',N'TaxGovermentInvoiceFinalInsertUpdate',N'TaxGovermentSaveInvoiceLogInsert',N'TaxGovermentLastRefrenceId');" -Scalar) -eq 5) 'All five current procedures are installed'
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.UV_TaxInfo_BulkSale') AND name=N'DocumentCode';" -Scalar) -eq 1) 'Bulk view includes DocumentCode required by detail procedure'
    $beforeCount = Invoke-TestSql 'SELECT COUNT(*) FROM sys.objects WHERE is_ms_shipped=0;' -Scalar
    Invoke-TestSql (Get-TestInstaller)
    $afterCount = Invoke-TestSql 'SELECT COUNT(*) FROM sys.objects WHERE is_ms_shipped=0;' -Scalar
    Assert-Test ($beforeCount -eq $afterCount) 'Repeated installation creates no duplicate objects'
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceNumberSt=N'preserve-invoice';" -Scalar) -eq 1) 'Repeated installation preserves invoice rows'
    Invoke-TestSql "EXEC dbo.Usp_TaxCartable_DetailInfo @InvoiceID='00000000-0000-0000-0000-000000000099',@BookerStoreID=1,@BookerWorkstationID=1;"
    Assert-Test $true 'Detail procedure executes both sale branches against the empty fixture schema'

    Invoke-TestSql "EXEC dbo.TaxGovermentSaveInvoiceInsert '00000000-0000-0000-0000-000000000001',N'installer-test-ref',N'Sent',N'installer-test-taxid',N'installer-test-uid'; EXEC dbo.TaxGovermentInvoiceFinalInsertUpdate N'00000000-0000-0000-0000-000000000001',N'Sent',NULL,N'installer-test-taxid',N'installer-test-ref',0; EXEC dbo.TaxGovermentSaveInvoiceLogInsert N'installer-test-ref',N'Success',N'installer-test-uid',N'{}',N'Invoice';"
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM dbo.TaxGovermentSendLog WHERE RefrenceId=N'installer-test-ref';" -Scalar) -eq 1) 'Send, final-state and inquiry procedures store their results'
    Invoke-TestSql "INSERT dbo.OmidInvoiceSubmission(InvoiceId,State) VALUES('00000000-0000-0000-0000-000000000001',N'Pending');"
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM dbo.OmidInvoiceSubmission WHERE CreatedUtc IS NOT NULL AND UpdatedUtc IS NOT NULL;" -Scalar) -eq 1) 'Omid timestamp defaults work'

    Invoke-TestSql "ALTER PROCEDURE dbo.TaxGovermentLastRefrenceId AS SELECT N'preserve-custom-definition' AS LastRefrenceId;"
    Invoke-TestSql (Get-TestInstaller)
    Assert-Test ((Invoke-TestSql "SELECT CASE WHEN OBJECT_DEFINITION(OBJECT_ID(N'dbo.TaxGovermentLastRefrenceId')) LIKE N'%preserve-custom-definition%' THEN 1 ELSE 0 END;" -Scalar) -eq 1) 'Default mode preserves an existing customized procedure'
    Invoke-TestSql ((Get-TestInstaller).Replace('DECLARE @UpdateExistingProcedures bit = 0;', 'DECLARE @UpdateExistingProcedures bit = 1;'))
    Assert-Test ((Invoke-TestSql "SELECT CASE WHEN OBJECT_DEFINITION(OBJECT_ID(N'dbo.TaxGovermentLastRefrenceId')) LIKE N'%preserve-custom-definition%' THEN 1 ELSE 0 END;" -Scalar) -eq 0) 'Explicit update option refreshes existing procedure definitions'

    $legacyInstaller = (Get-TestInstaller).Replace('DECLARE @InstallLegacyObjects bit = 0;', 'DECLARE @InstallLegacyObjects bit = 1;')
    Expect-InstallerFailure $legacyInstaller 'Optional legacy installation checks its extra sales prerequisites'
    $legacyFixtures = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'LegacyFixtures.sql'))
    foreach ($batch in [regex]::Split($legacyFixtures, '(?im)^\s*GO\s*$')) {
        if ($batch.Trim()) { Invoke-TestSql $batch }
    }
    Invoke-TestSql $legacyInstaller
    Invoke-TestSql $legacyInstaller
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM sys.objects WHERE name IN(N'TaxGovermentInoiceDetailLog',N'TaxGovermentInoiceHeaderLog',N'UV_TissInfo',N'TaxGovermentGetInvoiceDetailForSend',N'TaxGovermentGetInvoiceHeaderForSend');" -Scalar) -eq 5) 'Optional legacy tables, view and procedures install and repeat successfully'

    # Reproduce an old configuration table which predates the SettingType column.
    Invoke-TestSql "ALTER TABLE dbo.TaxConfiguration DROP CONSTRAINT DF_TaxConfiguration_SettingType; ALTER TABLE dbo.TaxConfiguration DROP COLUMN SettingType;"
    Invoke-TestSql (Get-TestInstaller 'Configuration')
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM dbo.TaxConfiguration WHERE SettingKey=N'OMID_API_KEY' AND SettingValue=N'keep-private-value' AND SettingType=N'Omid';" -Scalar) -eq 1) 'Legacy configuration gains SettingType without changing stored values'

    # Force an error after a missing column was added; the whole upgrade must roll back.
    Invoke-TestSql "INSERT dbo.tSendInvoiceTaxTissLog(fReferencedID,fInvoiceID,fLastSendDate,fDeleted,fOrder,fStatus,fLogUID) VALUES(N'rollback-check','00000000-0000-0000-0000-000000000001',GETDATE(),0,1,2,NEWID()); ALTER TABLE dbo.tTaxHistoryStateParallel DROP COLUMN fTaxID; ALTER TABLE dbo.tSendInvoiceTaxTissLog ALTER COLUMN fInvoiceID nvarchar(100) NOT NULL; UPDATE dbo.tSendInvoiceTaxTissLog SET fInvoiceID=N'not-a-guid';"
    Expect-InstallerFailure (Get-TestInstaller) 'Invalid GUID stops the installer'
    Assert-Test ((Invoke-TestSql "SELECT COUNT(*) FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.tTaxHistoryStateParallel') AND name=N'fTaxID';" -Scalar) -eq 0) 'A failed upgrade rolls back earlier added columns'
    Assert-Test ((Invoke-TestSql "SELECT fInvoiceID FROM dbo.tSendInvoiceTaxTissLog WHERE fReferencedID=N'rollback-check';" -Scalar) -eq 'not-a-guid') 'Invalid GUID is never deleted or replaced with NULL'
    Invoke-TestSql "UPDATE dbo.tSendInvoiceTaxTissLog SET fInvoiceID=N'00000000-0000-0000-0000-000000000001XX';"
    Expect-InstallerFailure (Get-TestInstaller) 'A GUID with a trailing suffix is rejected instead of truncated'
    Expect-InstallerFailure ((Get-TestInstaller).Replace("DECLARE @ExpectedDatabase sysname = N'$testDatabase';", "DECLARE @ExpectedDatabase sysname = N'wrong_database';")) 'Wrong target database is rejected'
    Write-Output "Completed $checkCount checks. No customer database was accessed."
} finally {
    if ($testDatabaseCreated) {
        if ($testDatabase -notmatch '^Codex_TaxInstallerChecks_[a-f0-9]{32}$' -or -not $testDatabase.StartsWith($testPrefix)) { throw 'Refusing cleanup of an unverified database name.' }
        Invoke-TestSql "ALTER DATABASE [$testDatabase] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$testDatabase];" 'master'
        Write-Output "Removed disposable database $testDatabase"
    }
}
