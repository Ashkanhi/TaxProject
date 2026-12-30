$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$mappingRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$mappingConfig=Get-Content (Join-Path $mappingRoot 'TaxWebAppCore8/appsettings.json') -Raw | ConvertFrom-Json
$mappingScope=Get-Content (Join-Path $mappingRoot 'output/modian-database/scope.json') -Raw | ConvertFrom-Json
$mappingBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($mappingConfig.ConnectionStrings.TaxConfiguration)
$mappingBuilder['Initial Catalog']=$mappingScope.NewDatabase
$mappingBuilder['Application Name']='Independent tax unit mapping migration'
$mappingConnection=[Data.SqlClient.SqlConnection]::new($mappingBuilder.ConnectionString)
$mappingRun=Join-Path $PSScriptRoot ('tax-unit-mapping-'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss'))
[void](New-Item -ItemType Directory -Path $mappingRun)
try{
 $mappingConnection.Open();$mappingTransaction=$mappingConnection.BeginTransaction()
 try{
  $mappingCommand=$mappingConnection.CreateCommand();$mappingCommand.Transaction=$mappingTransaction;$mappingCommand.CommandTimeout=45
  $mappingCommand.CommandText=@'
SET XACT_ABORT ON;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;
IF DB_NAME()<>@target OR DB_NAME() IN(N'master',N'model',N'msdb',N'tempdb')
 THROW 51000,'Unexpected independent target.',1;
IF EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'Store',N'Item',N'SaleInvoice'))
 THROW 51000,'Target contains sales tables.',1;
DECLARE @LockResult int;
EXEC @LockResult=sys.sp_getapplock @Resource=N'Taxpayers.Setup',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=15000;
IF @LockResult<0 THROW 51000,'Could not acquire the independent setup lock.',1;
SELECT SettingValue FROM dbo.TaxConfiguration WITH(TABLOCK,HOLDLOCK) WHERE SettingKey=N'SalesDatabaseName';
'@
  [void]$mappingCommand.Parameters.Add('@target',[Data.SqlDbType]::NVarChar,128);$mappingCommand.Parameters['@target'].Value=$mappingScope.NewDatabase
  $mappingSource=[string]$mappingCommand.ExecuteScalar();$mappingCommand.Parameters.Clear()
  if($mappingSource -ne $mappingScope.OriginalDatabase){throw 'Saved source differs from the reviewed Baran database.'}
  $mappingSourceQuoted='['+$mappingSource.Replace(']',']]')+']'
  $mappingCommand.CommandText="SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT o.object_id,o.name,o.type,m.definition FROM $mappingSourceQuoted.sys.objects o LEFT JOIN $mappingSourceQuoted.sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH)),2);"
  $mappingSourceSchema=[string]$mappingCommand.ExecuteScalar()
  $mappingCommand.CommandText="SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT UnitOfMeasureID,UnitName,TaxUnitID,TaxUnitName FROM $mappingSourceQuoted.dbo.OmidTaxUnitMapping WITH(TABLOCK,HOLDLOCK) ORDER BY TaxUnitID FOR JSON PATH)),2);"
  $mappingSourceData=[string]$mappingCommand.ExecuteScalar()
  $mappingCommand.CommandText="SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON t.object_id=p.object_id WHERE t.is_ms_shipped=0 AND t.name NOT IN(N'OmidTaxUnitMapping',N'TaxUnitMapping') ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH;"
  $mappingOtherRows=[string]$mappingCommand.ExecuteScalar()
  $mappingCommand.CommandText="SELECT o.name,m.definition FROM sys.sql_modules m JOIN sys.objects o ON o.object_id=m.object_id WHERE m.definition LIKE N'%OmidTaxUnitMapping%';"
  $mappingAdapter=[Data.SqlClient.SqlDataAdapter]::new($mappingCommand);$mappingModules=[Data.DataTable]::new();[void]$mappingAdapter.Fill($mappingModules)
  $mappingBackup=@($mappingModules | ForEach-Object {[pscustomobject]@{Name=$_.name;Definition=$_.definition}})
  [IO.File]::WriteAllText((Join-Path $mappingRun 'modules-before.json'),($mappingBackup | ConvertTo-Json -Depth 3))
  $mappingCommand.CommandText=@"
IF OBJECT_ID(N'dbo.TaxUnitMapping',N'U') IS NULL
BEGIN
 IF OBJECT_ID(N'dbo.OmidTaxUnitMapping',N'U') IS NULL THROW 51000,'The independent mapping structure is missing.',1;
 IF EXISTS(SELECT 1 FROM sys.triggers WHERE parent_id=OBJECT_ID(N'dbo.OmidTaxUnitMapping') AND is_disabled=0)
  THROW 51000,'Review mapping triggers before migrating.',1;
 EXEC sys.sp_rename N'dbo.OmidTaxUnitMapping',N'TaxUnitMapping',N'OBJECT';
END
ELSE IF OBJECT_ID(N'dbo.OmidTaxUnitMapping',N'U') IS NOT NULL
 THROW 51000,'Both mapping names exist; no table was removed.',1;
IF EXISTS(SELECT 1 FROM sys.triggers WHERE parent_id=OBJECT_ID(N'dbo.TaxUnitMapping') AND is_disabled=0)
 THROW 51000,'Review mapping triggers before copying.',1;
IF EXISTS(
 SELECT c.name,c.system_type_id,c.max_length,c.precision,c.scale,c.is_nullable,c.is_identity FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.TaxUnitMapping')
 EXCEPT
 SELECT c.name,c.system_type_id,c.max_length,c.precision,c.scale,c.is_nullable,c.is_identity FROM $mappingSourceQuoted.sys.columns c JOIN $mappingSourceQuoted.sys.objects o ON o.object_id=c.object_id WHERE o.schema_id=1 AND o.name=N'OmidTaxUnitMapping')
 OR EXISTS(
 SELECT c.name,c.system_type_id,c.max_length,c.precision,c.scale,c.is_nullable,c.is_identity FROM $mappingSourceQuoted.sys.columns c JOIN $mappingSourceQuoted.sys.objects o ON o.object_id=c.object_id WHERE o.schema_id=1 AND o.name=N'OmidTaxUnitMapping'
 EXCEPT
 SELECT c.name,c.system_type_id,c.max_length,c.precision,c.scale,c.is_nullable,c.is_identity FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.TaxUnitMapping'))
 THROW 51000,'Mapping structures differ; no data was overwritten.',1;
IF EXISTS(
 SELECT T.UnitOfMeasureID,T.UnitName COLLATE DATABASE_DEFAULT,T.TaxUnitID,T.TaxUnitName COLLATE DATABASE_DEFAULT FROM dbo.TaxUnitMapping T
 EXCEPT
 SELECT S.UnitOfMeasureID,S.UnitName COLLATE DATABASE_DEFAULT,S.TaxUnitID,S.TaxUnitName COLLATE DATABASE_DEFAULT FROM $mappingSourceQuoted.dbo.OmidTaxUnitMapping S)
 THROW 51000,'Existing independent mappings differ; no data was overwritten.',1;
INSERT dbo.TaxUnitMapping(UnitOfMeasureID,UnitName,TaxUnitID,TaxUnitName)
SELECT S.UnitOfMeasureID,S.UnitName,S.TaxUnitID,S.TaxUnitName FROM $mappingSourceQuoted.dbo.OmidTaxUnitMapping S
WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxUnitMapping T WITH(UPDLOCK,HOLDLOCK) WHERE T.TaxUnitID=S.TaxUnitID);
IF EXISTS(
 SELECT S.UnitOfMeasureID,S.UnitName COLLATE DATABASE_DEFAULT,S.TaxUnitID,S.TaxUnitName COLLATE DATABASE_DEFAULT FROM $mappingSourceQuoted.dbo.OmidTaxUnitMapping S
 EXCEPT
 SELECT T.UnitOfMeasureID,T.UnitName COLLATE DATABASE_DEFAULT,T.TaxUnitID,T.TaxUnitName COLLATE DATABASE_DEFAULT FROM dbo.TaxUnitMapping T)
 THROW 51000,'Copied mapping data does not match.',1;
SELECT COUNT_BIG(*) FROM dbo.TaxUnitMapping;
"@
  $mappingCount=[long]$mappingCommand.ExecuteScalar()
  $mappingUpdated=@()
  foreach($mappingModule in $mappingBackup){
   if($mappingModule.Name -notin @('Uv_CalcTaxpayer_Header','Usp_TaxCartable_DetailInfo','Usp_IndependentRima_LoadInvoices')){throw "Unexpected dependent module: $($mappingModule.Name)"}
   $mappingSql=[regex]::Replace($mappingModule.Definition,'(?i)\bOmidTaxUnitMapping\b','TaxUnitMapping')
   $mappingTrivia=[regex]::Match($mappingSql,'\A(?:\s+|--[^\r\n]*(?:\r?\n|\z)|/\*.*?\*/)*',[Text.RegularExpressions.RegexOptions]::Singleline)
   $mappingBody=$mappingSql.Substring($mappingTrivia.Length)
   $mappingHeader=[regex]::Match($mappingBody,'\A(?:CREATE\s+OR\s+ALTER|CREATE|ALTER)\s+(VIEW|PROC(?:EDURE)?)\b',[Text.RegularExpressions.RegexOptions]::IgnoreCase)
   if(!$mappingHeader.Success){throw "Module header could not be safely updated: $($mappingModule.Name)"}
   $mappingSql=$mappingSql.Substring(0,$mappingTrivia.Length)+'CREATE OR ALTER '+$mappingHeader.Groups[1].Value+$mappingBody.Substring($mappingHeader.Length)
   $mappingCommand.CommandText=$mappingSql;[void]$mappingCommand.ExecuteNonQuery();$mappingUpdated+=,$mappingModule.Name
  }
  $mappingCommand.CommandText="SELECT TOP(0) * FROM dbo.Uv_CalcTaxpayer_Header;IF EXISTS(SELECT 1 FROM sys.sql_modules WHERE definition LIKE N'%OmidTaxUnitMapping%') THROW 51000,'Old mapping references remain.',1;"
  [void]$mappingCommand.ExecuteNonQuery()
  $mappingCommand.CommandText="SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT UnitOfMeasureID,UnitName,TaxUnitID,TaxUnitName FROM $mappingSourceQuoted.dbo.OmidTaxUnitMapping ORDER BY TaxUnitID FOR JSON PATH)),2);"
  if([string]$mappingCommand.ExecuteScalar() -ne $mappingSourceData){throw 'Source mappings changed during migration.'}
  $mappingCommand.CommandText="SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT o.object_id,o.name,o.type,m.definition FROM $mappingSourceQuoted.sys.objects o LEFT JOIN $mappingSourceQuoted.sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH)),2);"
  if([string]$mappingCommand.ExecuteScalar() -ne $mappingSourceSchema){throw 'Source schema changed during migration.'}
  $mappingCommand.CommandText="SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON t.object_id=p.object_id WHERE t.is_ms_shipped=0 AND t.name NOT IN(N'OmidTaxUnitMapping',N'TaxUnitMapping') ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH;"
  if([string]$mappingCommand.ExecuteScalar() -ne $mappingOtherRows){throw 'Other independent table row counts changed.'}
  $mappingCommand.CommandText='SELECT COUNT(*) FROM dbo.TaxUnitMapping WHERE UnitOfMeasureID IS NOT NULL;';$mappingLinked=[int]$mappingCommand.ExecuteScalar()
  $mappingTransaction.Commit()
  $mappingReceipt=[pscustomobject]@{CompletedAtUtc=[DateTime]::UtcNow.ToString('o');TargetDatabase=$mappingScope.NewDatabase;Table='dbo.TaxUnitMapping';Rows=$mappingCount;LinkedMappings=$mappingLinked;UpdatedModules=$mappingUpdated;SourceSchemaUnchanged=$true;SourceMappingDataUnchanged=$true;OtherTargetTableRowCountsUnchanged=$true}
  $mappingReceipt | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $mappingRun 'result.json') -Encoding UTF8
  $mappingReceipt | ConvertTo-Json -Depth 4
 }catch{$mappingTransaction.Rollback();throw}finally{$mappingTransaction.Dispose()}
}finally{$mappingConnection.Dispose()}
