$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$cacheRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$cacheScope=Get-Content (Join-Path $cacheRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$cacheConfig=Get-Content (Join-Path $cacheRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$cacheBackup=(Get-ChildItem $PSScriptRoot -Directory -Filter 'cache-only-list-backup-*'|Sort-Object Name -Descending|Select-Object -First 1).FullName
$cacheBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($cacheConfig.ConnectionStrings.TaxConfiguration)
$cacheBuilder['Initial Catalog']=$cacheScope.NewDatabase
$cacheBuilder['Application Name']='Independent prepared list metadata upgrade'
$cacheConnection=[Data.SqlClient.SqlConnection]::new($cacheBuilder.ConnectionString)
$cacheLocked=$false
try{
 $cacheConnection.Open();$cacheCommand=$cacheConnection.CreateCommand();$cacheCommand.CommandTimeout=30
 $cacheCommand.CommandText=@'
 IF DB_NAME()<>@target OR DB_NAME()=@source OR (SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType')<>N'IndependentRimaCalculate' THROW 51000,'Unexpected independent target.',1;
 IF EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Item',N'Store')) THROW 51000,'This is a sales database.',1;
 IF EXISTS(SELECT 1 FROM dbo.TaxHistory H WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader P WHERE P.InvoiceId=H.InvoiceId)) THROW 51000,'Unprepared legacy history exists; migrate it before changing the live list. No data removed.',1;
 DECLARE @lock int;EXEC @lock=sys.sp_getapplock @Resource=N'IndependentRima.PreparedCartable',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0;
 IF @lock<0 THROW 51000,'A preparation job is running; metadata upgrade was not performed.',1;
 SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.vw_TaxGovermentInvoiceHeaderForShow'));
'@
 [void]$cacheCommand.Parameters.AddWithValue('@target',$cacheScope.NewDatabase);[void]$cacheCommand.Parameters.AddWithValue('@source',$cacheScope.OriginalDatabase)
 $cacheBefore=[string]$cacheCommand.ExecuteScalar();$cacheLocked=$true;$cacheCommand.Parameters.Clear()
 [IO.File]::WriteAllText((Join-Path $cacheBackup 'vw_TaxGovermentInvoiceHeaderForShow.database.before.sql'),$cacheBefore,[Text.UTF8Encoding]::new($true))
 $cacheSource='['+$cacheScope.OriginalDatabase.Replace(']',']]')+']'
 $cacheCommand.CommandText="SELECT definition FROM $cacheSource.sys.sql_modules WHERE object_id=(SELECT object_id FROM $cacheSource.sys.objects WHERE name=N'vw_TaxGovermentInvoiceHeaderForShow' AND schema_id=1);"
 $cacheOriginal=[string]$cacheCommand.ExecuteScalar()
 $cacheRowsSql="SELECT T.name,P.rows FROM sys.tables T JOIN sys.partitions P ON P.object_id=T.object_id AND P.index_id IN(0,1) WHERE T.name IN(N'TaxpayerInvoiceHeader',N'TaxpayerInvoiceDetail',N'TaxHistory') ORDER BY T.name FOR JSON PATH;"
 $cacheCommand.CommandText=$cacheRowsSql;$cacheRowsBefore=[string]$cacheCommand.ExecuteScalar()
 $cacheTransaction=$cacheConnection.BeginTransaction()
 try{
  $cacheCommand.Transaction=$cacheTransaction
  $cacheCommand.CommandText='SET LOCK_TIMEOUT 5000;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;SET XACT_ABORT ON;';[void]$cacheCommand.ExecuteNonQuery()
  $cacheCommand.CommandText=[IO.File]::ReadAllText((Join-Path $cacheRoot 'TaxWebAppCore8/Models/DBScript/IndependentPreparedCartable.List.sql'));[void]$cacheCommand.ExecuteNonQuery()
  $cacheCommand.CommandText=@'
  EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'2.1.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'vw_TaxGovermentInvoiceHeaderForShow';
  IF EXISTS(SELECT 1 FROM sys.sql_expression_dependencies WHERE referencing_id=OBJECT_ID(N'dbo.vw_TaxGovermentInvoiceHeaderForShow') AND (referenced_database_name IS NOT NULL OR referenced_id NOT IN(OBJECT_ID(N'dbo.TaxpayerInvoiceHeader'),OBJECT_ID(N'dbo.tTaxHistoryStateParallel')))) THROW 51000,'Unexpected dependency in the live list.',1;
  SELECT TOP(0) * FROM dbo.vw_TaxGovermentInvoiceHeaderForShow;
'@
  [void]$cacheCommand.ExecuteNonQuery()
  $cacheCommand.CommandText=$cacheRowsSql
  if([string]$cacheCommand.ExecuteScalar() -cne $cacheRowsBefore){throw 'Table row counts changed during the view-only upgrade.'}
  $cacheTransaction.Commit()
 }catch{$cacheTransaction.Rollback();throw}finally{$cacheCommand.Transaction=$null;$cacheTransaction.Dispose()}
 $cacheCommand.CommandText="SELECT definition FROM $cacheSource.sys.sql_modules WHERE object_id=(SELECT object_id FROM $cacheSource.sys.objects WHERE name=N'vw_TaxGovermentInvoiceHeaderForShow' AND schema_id=1);"
 if([string]$cacheCommand.ExecuteScalar() -cne $cacheOriginal){throw 'The original view changed concurrently; review the source.'}
 $cacheCommand.CommandText='SELECT COUNT_BIG(*) FROM dbo.TaxHistory;';$cacheLegacyRows=[long]$cacheCommand.ExecuteScalar()
 $cacheCommand.CommandText="SELECT COUNT(*) FROM sys.sql_expression_dependencies WHERE referencing_id=OBJECT_ID(N'dbo.vw_TaxGovermentInvoiceHeaderForShow') AND referenced_database_name IS NOT NULL;";$cacheExternalRefs=[int]$cacheCommand.ExecuteScalar()
 [pscustomobject]@{Database=$cacheScope.NewDatabase;View='vw_TaxGovermentInvoiceHeaderForShow';Version='2.1.0';ExternalDependencies=$cacheExternalRefs;Dependencies=@('dbo.TaxpayerInvoiceHeader','dbo.tTaxHistoryStateParallel');ExistingTableCountsUnchanged=$true;LegacyRows=$cacheLegacyRows;LegacyObjectPreserved=$true;OriginalViewUnchanged=$true;PreparationExecuted=$false;ExternalApiCalled=$false;Backup=$cacheBackup}|ConvertTo-Json -Depth 5|Tee-Object -FilePath (Join-Path $PSScriptRoot 'cache-only-list-install.json')
}finally{
 if($cacheLocked -and $cacheConnection.State -eq [Data.ConnectionState]::Open){try{$cacheRelease=$cacheConnection.CreateCommand();$cacheRelease.CommandText="EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';";[void]$cacheRelease.ExecuteNonQuery()}catch{}}
 $cacheConnection.Dispose()
}
