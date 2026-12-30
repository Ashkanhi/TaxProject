$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$preparedRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$preparedConfig=Get-Content (Join-Path $preparedRoot 'TaxWebAppCore8/appsettings.json') -Raw|ConvertFrom-Json
$preparedScope=Get-Content (Join-Path $preparedRoot 'output/modian-database/scope.json') -Raw|ConvertFrom-Json
$preparedBackup=(Get-ChildItem $PSScriptRoot -Directory -Filter 'prepared-cartable-backup-*'|Sort-Object Name -Descending|Select-Object -First 1).FullName
$preparedBefore=@(Get-Content (Join-Path $preparedBackup 'independent-before.json') -Raw|ConvertFrom-Json)
$preparedBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($preparedConfig.ConnectionStrings.TaxConfiguration)
$preparedBuilder['Initial Catalog']=$preparedScope.NewDatabase
$preparedConnection=[Data.SqlClient.SqlConnection]::new($preparedBuilder.ConnectionString)
function Normalize-PreparedDefinition([string]$sql){($sql -replace '\r','').Trim()}
$preparedRollback="-- Restore the previous independent modules. New prepared tables/data are preserved.`nUSE ["+$preparedScope.NewDatabase.Replace(']',']]')+"];`nSET XACT_ABORT ON;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;`nIF DB_NAME()<>N'"+$preparedScope.NewDatabase.Replace("'","''")+"' THROW 51000,'Unexpected rollback target.',1;`nBEGIN TRY`nBEGIN TRANSACTION;`n"
foreach($preparedOld in $preparedBefore){
 $preparedSql=[regex]::Replace($preparedOld.Definition,'(?i)\bCREATE\s+(PROCEDURE|PROC|VIEW)\b','CREATE OR ALTER $1',1)
 $preparedRollback+="EXEC sys.sp_executesql N'"+$preparedSql.Replace("'","''")+"';`n"
}
$preparedRollback+="COMMIT TRANSACTION;`nEND TRY`nBEGIN CATCH`nIF @@TRANCOUNT>0 ROLLBACK TRANSACTION;THROW;`nEND CATCH;`n"
[IO.File]::WriteAllText((Join-Path $preparedRoot 'TaxWebAppCore8/Models/DBScript/Legacy/Rollback-IndependentPreparedCartable.sql'),$preparedRollback)
try{
 $preparedConnection.Open();$preparedTransaction=$preparedConnection.BeginTransaction()
 try{
  $preparedCommand=$preparedConnection.CreateCommand();$preparedCommand.Transaction=$preparedTransaction;$preparedCommand.CommandTimeout=45
  $preparedCommand.CommandText="SET XACT_ABORT ON;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;IF DB_NAME()<>@target OR EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'Store',N'Item',N'SaleInvoice')) THROW 51000,'Unexpected target.',1;IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType' AND SettingValue=N'IndependentRimaCalculate') THROW 51000,'Independent service is required.',1;SELECT SettingValue FROM dbo.TaxConfiguration WITH(TABLOCK,HOLDLOCK) WHERE SettingKey=N'SalesDatabaseName';"
  [void]$preparedCommand.Parameters.Add('@target',[Data.SqlDbType]::NVarChar,128);$preparedCommand.Parameters['@target'].Value=$preparedScope.NewDatabase
  $preparedSource=[string]$preparedCommand.ExecuteScalar();$preparedCommand.Parameters.Clear()
  if($preparedSource -ne $preparedScope.OriginalDatabase){throw 'Source name differs from the reviewed scope.'}
  $preparedSourceQ='['+$preparedSource.Replace(']',']]')+']'
  foreach($preparedOld in $preparedBefore){
   $preparedCommand.CommandText='SELECT OBJECT_DEFINITION(OBJECT_ID(@name));';[void]$preparedCommand.Parameters.Add('@name',[Data.SqlDbType]::NVarChar,256);$preparedCommand.Parameters['@name'].Value='dbo.'+$preparedOld.Name
   $preparedCurrent=[string]$preparedCommand.ExecuteScalar();$preparedCommand.Parameters.Clear()
   if((Normalize-PreparedDefinition $preparedCurrent) -ne (Normalize-PreparedDefinition $preparedOld.Definition)){throw "Module changed after backup: $($preparedOld.Name)"}
  }
  $preparedCommand.CommandText="SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id WHERE t.is_ms_shipped=0 AND p.index_id IN(0,1) ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH;"
  $preparedRowsBefore=[string]$preparedCommand.ExecuteScalar()
  $preparedCommand.CommandText="SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT o.object_id,o.name,o.type,m.definition FROM $preparedSourceQ.sys.objects o LEFT JOIN $preparedSourceQ.sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH)),2);"
  $preparedSourceBefore=[string]$preparedCommand.ExecuteScalar()
  foreach($preparedFile in @('IndependentPreparedCartable.Schema.sql','Usp_UpdateTaxCartable.IndependentRimaCalculate.sql','IndependentPreparedCartable.Read.sql','IndependentPreparedCartable.LegacyList.sql','IndependentPreparedCartable.List.sql','IndependentPreparedCartable.History.sql','IndependentRimaLoadInvoices.sql')){
   $preparedSql=[IO.File]::ReadAllText((Join-Path $preparedRoot ('TaxWebAppCore8/Models/DBScript/'+$preparedFile)))
   $preparedCommand.CommandText=$preparedSql.Replace('{{SalesDatabase}}',$preparedSourceQ)
   [void]$preparedCommand.ExecuteNonQuery()
  }
  $preparedCommand.CommandText='SELECT TOP(0) * FROM dbo.vw_TaxGovermentInvoiceHeaderForShow;';[void]$preparedCommand.ExecuteNonQuery()
  $preparedCommand.CommandText="SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id WHERE t.is_ms_shipped=0 AND p.index_id IN(0,1) AND t.name NOT IN(N'TaxpayerInvoiceHeader',N'TaxpayerInvoiceDetail') ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH;"
  if([string]$preparedCommand.ExecuteScalar() -ne $preparedRowsBefore){throw 'Existing table row counts changed.'}
  $preparedCommand.CommandText="SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',(SELECT o.object_id,o.name,o.type,m.definition FROM $preparedSourceQ.sys.objects o LEFT JOIN $preparedSourceQ.sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH)),2);"
  if([string]$preparedCommand.ExecuteScalar() -ne $preparedSourceBefore){throw 'Source definitions changed during installation.'}
  $preparedTransaction.Commit()
  [pscustomobject]@{InstalledAtUtc=[DateTime]::UtcNow.ToString('o');Database=$preparedScope.NewDatabase;Tables=@('TaxpayerInvoiceHeader','TaxpayerInvoiceDetail');PreviousVersionBackup=$preparedBackup;SourceDefinitionsUnchanged=$true;ExistingTableRowCountsUnchanged=$true;PreparationJobExecuted=$false}|ConvertTo-Json -Depth 4|Tee-Object -FilePath (Join-Path $PSScriptRoot 'prepared-cartable-install.json')
 }catch{$preparedTransaction.Rollback();throw}finally{$preparedTransaction.Dispose()}
}finally{$preparedConnection.Dispose()}
