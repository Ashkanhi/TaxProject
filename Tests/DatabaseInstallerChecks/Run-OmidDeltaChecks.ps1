param([string]$Server = '.\RWP_2022')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Data
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$text = [IO.File]::ReadAllText((Join-Path $repo 'Deployment\Omid-New-Objects\Upgrade-Omid-New-Objects.sql'))
$database = 'Codex_OmidDeltaChecks_' + [guid]::NewGuid().ToString('N')
$created = $false
$passed = 0
function Sql([string]$sql, [switch]$Scalar, [string]$db=$database) {
    $connection=New-Object System.Data.SqlClient.SqlConnection("Server=$Server;Database=$db;Integrated Security=True;TrustServerCertificate=True;Connect Timeout=10;Pooling=False;Application Name=Codex.OmidDeltaChecks;")
    try {
        $connection.Open(); $command=$connection.CreateCommand(); $command.CommandText=$sql; $command.CommandTimeout=60
        if($Scalar){return $command.ExecuteScalar()};[void]$command.ExecuteNonQuery()
    } finally {$connection.Dispose()}
}
function Check([bool]$value,[string]$message){if(-not $value){throw $message};$script:passed++;Write-Output "PASS: $message"}
function Fails([string]$sql,[string]$message){$failed=$false;try{Sql $sql}catch{$failed=$true};Check $failed $message}
$upgrade=$text.Replace("DECLARE @ExpectedDatabase sysname = N'REPLACE_DATABASE_NAME';","DECLARE @ExpectedDatabase sysname = N'$database';")
try {
    if($database -notmatch '^Codex_OmidDeltaChecks_[a-f0-9]{32}$'){throw 'Invalid test database name'}
    Sql "IF DB_ID(N'$database') IS NOT NULL THROW 51000,'Test database exists.',1; CREATE DATABASE [$database];" -db master
    $created=$true
    Write-Output "Testing Omid delta on $Server in $database"
    Fails $upgrade 'Default upgrade requires the original Omid table'
    Check ((Sql 'SELECT COUNT(*) FROM sys.tables;' -Scalar) -eq 0) 'Missing base table leaves no partial objects'
    Sql "CREATE TABLE dbo.OmidInvoiceSubmission(InvoiceId uniqueidentifier NOT NULL CONSTRAINT PK_OmidInvoiceSubmission PRIMARY KEY,State nvarchar(20) NOT NULL,TrackingId nvarchar(100) NULL,InvoiceNumber nvarchar(100) NULL,Fingerprint nvarchar(100) NULL,LastError nvarchar(1000) NULL,CreatedUtc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),UpdatedUtc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()); INSERT dbo.OmidInvoiceSubmission(InvoiceId,State,TrackingId,CreatedUtc,UpdatedUtc) VALUES('00000000-0000-0000-0000-000000000001',N'Pending',N'keep-tracking','2025-01-01','2025-01-02'); CREATE TABLE dbo.TaxHistory(TestValue nvarchar(40)); INSERT dbo.TaxHistory VALUES(N'keep-common-row'); CREATE TABLE dbo.TaxConfiguration(SettingKey nvarchar(100),SettingValue nvarchar(100)); INSERT dbo.TaxConfiguration VALUES(N'ServiceType',N'Rima');"
    Sql $upgrade
    Check ((Sql "SELECT COUNT(*) FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.OmidInvoiceSubmission') AND name IN(N'RequestId',N'LastErrorStage',N'LastInquiryResponseJson',N'LastInquiryUtc');" -Scalar) -eq 4) 'Four migration columns are added'
    Check ((Sql "SELECT COUNT(*) FROM dbo.OmidInvoiceSubmission WHERE State=N'Pending' AND TrackingId=N'keep-tracking' AND CreatedUtc='2025-01-01' AND UpdatedUtc='2025-01-02' AND RequestId IS NULL;" -Scalar) -eq 1) 'Existing state, tracking and timestamps are preserved without invented RequestId'
    Check ((Sql "SELECT COUNT(*) FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.OmidApiAttemptLog');" -Scalar) -eq 8) 'New API attempt log has eight expected columns'
    Sql "INSERT dbo.OmidApiAttemptLog(InvoiceId,Operation,Endpoint,Outcome,ErrorMessage) VALUES(NULL,N'Login',N'/api/Auth/login',N'Error',N'test-only'); UPDATE dbo.OmidInvoiceSubmission SET RequestId=N'keep-request',LastInquiryResponseJson=N'{}';"
    Sql $upgrade
    Check ((Sql "SELECT COUNT(*) FROM dbo.OmidInvoiceSubmission WHERE RequestId=N'keep-request' AND LastInquiryResponseJson=N'{}';" -Scalar) -eq 1) 'Repeated upgrade preserves request ID and inquiry JSON'
    Check ((Sql "SELECT COUNT(*) FROM dbo.OmidApiAttemptLog WHERE CreatedUtc IS NOT NULL;" -Scalar) -eq 1) 'API log row and UTC timestamp survive repeated upgrade'
    Check ((Sql "SELECT COUNT(*) FROM sys.tables;" -Scalar) -eq 4) 'No additional common application tables are created'
    Check ((Sql "SELECT COUNT(*) FROM dbo.TaxHistory WHERE TestValue=N'keep-common-row';" -Scalar) -eq 1) 'Shared invoice table remains untouched'
    Check ((Sql "SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType';" -Scalar) -eq 'Rima') 'Shared configuration and active service remain untouched'
    Sql 'DROP INDEX IX_OmidApiAttemptLog_InvoiceId_CreatedUtc ON dbo.OmidApiAttemptLog;'
    Sql $upgrade
    Check ((Sql "SELECT COUNT(*) FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.OmidApiAttemptLog') AND name=N'IX_OmidApiAttemptLog_InvoiceId_CreatedUtc';" -Scalar) -eq 1) 'Missing index is repaired even when the log table already exists'
    Sql 'ALTER TABLE dbo.OmidInvoiceSubmission DROP COLUMN RequestId; ALTER TABLE dbo.OmidApiAttemptLog ALTER COLUMN HttpStatusCode smallint NULL;'
    Fails $upgrade 'An incompatible existing table stops the upgrade'
    Check ((Sql "SELECT COUNT(*) FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.OmidInvoiceSubmission') AND name=N'RequestId';" -Scalar) -eq 0) 'Failure rolls back a column added earlier in the upgrade'
    Sql 'ALTER TABLE dbo.OmidApiAttemptLog ALTER COLUMN HttpStatusCode int NULL; DROP TABLE dbo.OmidInvoiceSubmission;'
    Sql ($upgrade.Replace('DECLARE @CreateInitialSubmissionTable bit = 0;','DECLARE @CreateInitialSubmissionTable bit = 1;'))
    Check ((Sql "SELECT COUNT(*) FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.OmidInvoiceSubmission');" -Scalar) -eq 12) 'Explicit initial-install option creates the complete submission table'
    Check ((Sql 'SELECT COUNT(*) FROM dbo.OmidApiAttemptLog;' -Scalar) -eq 1) 'Initial submission creation preserves existing attempt logs'
    Fails ($upgrade.Replace("DECLARE @ExpectedDatabase sysname = N'$database';","DECLARE @ExpectedDatabase sysname = N'wrong_database';")) 'Wrong target database is rejected'
    Write-Output "Completed $passed Omid-only checks."
} finally {
    if($created){
        if($database -notmatch '^Codex_OmidDeltaChecks_[a-f0-9]{32}$'){throw 'Refusing invalid cleanup target'}
        Sql "ALTER DATABASE [$database] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$database];" -db master
        Write-Output "Removed disposable database $database"
    }
}
