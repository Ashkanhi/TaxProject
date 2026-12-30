$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$settingsRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$settingsConfig = Get-Content -LiteralPath (Join-Path $settingsRoot 'TaxWebAppCore8/appsettings.json') -Raw | ConvertFrom-Json
$settingsScope = Get-Content -LiteralPath (Join-Path $settingsRoot 'output/modian-database/scope.json') -Raw | ConvertFrom-Json
$settingsBuilder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new($settingsConfig.ConnectionStrings.TaxConfiguration)
if ($settingsBuilder.InitialCatalog -ne $settingsScope.OriginalDatabase) { throw 'The configured source differs from the reviewed Baran database.' }
if ($settingsScope.NewDatabase -eq $settingsScope.OriginalDatabase) { throw 'Source and target must differ.' }
$settingsBuilder['Initial Catalog'] = $settingsScope.NewDatabase
$settingsBuilder['Application Name'] = 'Taxpayers independent settings copy'
$settingsBuilder['Connect Timeout'] = 10
$sourceIdentifier = '[' + $settingsScope.OriginalDatabase.Replace(']', ']]') + ']'
$settingsConnection = [System.Data.SqlClient.SqlConnection]::new($settingsBuilder.ConnectionString)
try {
    $settingsConnection.Open()
    $settingsTransaction = $settingsConnection.BeginTransaction()
    try {
        $settingsCommand = $settingsConnection.CreateCommand()
        $settingsCommand.Transaction = $settingsTransaction
        $settingsCommand.CommandTimeout = 30
        $settingsCommand.CommandText = @"
SET XACT_ABORT ON;
IF DB_NAME() <> @Target OR DB_NAME() = @Source OR DB_NAME() IN (N'master',N'model',N'msdb',N'tempdb')
    THROW 51000,'Unexpected target database.',1;
IF EXISTS(SELECT 1 FROM sys.objects WHERE schema_id=1 AND type IN ('U','V','SN') AND name IN (N'SaleInvoice',N'StockDocument',N'Item',N'Store'))
    THROW 51000,'Target contains sales objects.',1;
DECLARE @LockResult int;
EXEC @LockResult=sys.sp_getapplock @Resource=N'TaxWebAppCore8.TaxConfiguration',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=15000;
IF @LockResult < 0 THROW 51000,'Could not acquire settings lock.',1;
IF EXISTS(SELECT 1 FROM dbo.TaxConfiguration WITH(TABLOCKX,HOLDLOCK))
    THROW 51000,'Target settings are no longer empty; existing settings were preserved.',1;
IF NOT EXISTS(SELECT 1 FROM $sourceIdentifier.dbo.TaxConfiguration WITH(TABLOCK,HOLDLOCK) WHERE SettingKey=N'ServiceType')
    THROW 51000,'Source settings are missing.',1;
DECLARE @SourceHashBefore varbinary(32)=HASHBYTES('SHA2_256',(SELECT SettingKey,SettingValue,SettingType FROM $sourceIdentifier.dbo.TaxConfiguration ORDER BY SettingKey FOR JSON PATH));
DECLARE @TargetRowsBefore nvarchar(max)=(SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON t.object_id=p.object_id WHERE t.is_ms_shipped=0 AND t.name<>N'TaxConfiguration' ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH);
DECLARE @SchemaBefore nvarchar(max)=(SELECT o.object_id,o.name,o.type,m.definition FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH);
DECLARE @SourceCount bigint=(SELECT COUNT_BIG(*) FROM $sourceIdentifier.dbo.TaxConfiguration);
INSERT dbo.TaxConfiguration(SettingKey,SettingValue,SettingType)
SELECT SettingKey,
    CASE WHEN SettingKey=N'ServiceType' THEN N'IndependentRimaCalculate'
         WHEN SettingKey=N'SalesDatabaseName' THEN @Source ELSE SettingValue END,
    CASE WHEN SettingKey IN (N'ServiceType',N'SalesDatabaseName') THEN N'Public' ELSE SettingType END
FROM $sourceIdentifier.dbo.TaxConfiguration;
IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N'SalesDatabaseName')
    INSERT dbo.TaxConfiguration(SettingKey,SettingValue,SettingType) VALUES(N'SalesDatabaseName',@Source,N'Public');
IF EXISTS(
    SELECT SettingKey,SettingValue,SettingType FROM $sourceIdentifier.dbo.TaxConfiguration WHERE SettingKey NOT IN(N'ServiceType',N'SalesDatabaseName')
    EXCEPT SELECT SettingKey,SettingValue,SettingType FROM dbo.TaxConfiguration)
    THROW 51000,'Copied settings do not match.',1;
IF @SourceHashBefore<>HASHBYTES('SHA2_256',(SELECT SettingKey,SettingValue,SettingType FROM $sourceIdentifier.dbo.TaxConfiguration ORDER BY SettingKey FOR JSON PATH))
    THROW 51000,'Source settings changed during verification.',1;
IF @TargetRowsBefore<>(SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON t.object_id=p.object_id WHERE t.is_ms_shipped=0 AND t.name<>N'TaxConfiguration' ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH)
    THROW 51000,'Other target table row counts changed.',1;
IF @SchemaBefore<>(SELECT o.object_id,o.name,o.type,m.definition FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH)
    THROW 51000,'Target schema changed.',1;
SELECT @SourceCount AS SourceSettingCount,COUNT_BIG(*) AS TargetSettingCount FROM dbo.TaxConfiguration;
"@
        [void]$settingsCommand.Parameters.Add('@Target',[System.Data.SqlDbType]::NVarChar,128)
        $settingsCommand.Parameters['@Target'].Value = $settingsScope.NewDatabase
        [void]$settingsCommand.Parameters.Add('@Source',[System.Data.SqlDbType]::NVarChar,128)
        $settingsCommand.Parameters['@Source'].Value = $settingsScope.OriginalDatabase
        $settingsReader = $settingsCommand.ExecuteReader()
        if (-not $settingsReader.Read()) { throw 'Copy verification returned no result.' }
        $sourceCount = $settingsReader.GetInt64(0)
        $targetCount = $settingsReader.GetInt64(1)
        $settingsReader.Dispose()
        $settingsTransaction.Commit()
        $settingsReceipt = [ordered]@{
            CopiedAtUtc = [DateTime]::UtcNow.ToString('o')
            SourceDatabase = $settingsScope.OriginalDatabase
            TargetDatabase = $settingsScope.NewDatabase
            SourceSettingCount = $sourceCount
            TargetSettingCount = $targetCount
            ServiceType = 'IndependentRimaCalculate'
            SalesDatabaseName = $settingsScope.OriginalDatabase
            SourceSettingsUnchanged = $true
            OtherTargetTableRowCountsUnchanged = $true
            TargetSchemaUnchanged = $true
            ApplicationConnectionUnchanged = $true
        }
        $settingsReceipt | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'independent-settings-copy.json') -Encoding UTF8
        $settingsReceipt | ConvertTo-Json -Compress
    } catch { $settingsTransaction.Rollback(); throw }
    finally { $settingsTransaction.Dispose() }
} finally { $settingsConnection.Dispose() }
