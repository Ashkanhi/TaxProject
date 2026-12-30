$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$workflowRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$workflowConfig=Get-Content (Join-Path $workflowRoot 'TaxWebAppCore8/appsettings.json') -Raw | ConvertFrom-Json
$workflowScope=Get-Content (Join-Path $workflowRoot 'output/modian-database/scope.json') -Raw | ConvertFrom-Json
$workflowCatalog=Get-Content (Join-Path $workflowRoot 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json') -Raw | ConvertFrom-Json
$workflowBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($workflowConfig.ConnectionStrings.TaxConfiguration)
$workflowBuilder['Initial Catalog']=$workflowScope.NewDatabase
$workflowConnection=[Data.SqlClient.SqlConnection]::new($workflowBuilder.ConnectionString)
try{
 $workflowConnection.Open();$workflowTransaction=$workflowConnection.BeginTransaction()
 try{
  $workflowCommand=$workflowConnection.CreateCommand();$workflowCommand.Transaction=$workflowTransaction
  $workflowCommand.CommandText="SET XACT_ABORT ON;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON; IF DB_NAME()<>@target OR EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Item',N'Store')) THROW 51000,'Unexpected independent target.',1; SELECT SettingValue FROM dbo.TaxConfiguration WITH(TABLOCK,HOLDLOCK) WHERE SettingKey=N'SalesDatabaseName';"
  [void]$workflowCommand.Parameters.Add('@target',[Data.SqlDbType]::NVarChar,128);$workflowCommand.Parameters['@target'].Value=$workflowScope.NewDatabase
  $workflowSource=[string]$workflowCommand.ExecuteScalar()
  if($workflowSource -ne $workflowScope.OriginalDatabase){throw 'Saved sales name does not match the reviewed database.'}
  $workflowCommand.Parameters.Clear()
  $workflowCommand.CommandText="SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON t.object_id=p.object_id WHERE t.is_ms_shipped=0 ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH;"
  $workflowBefore=[string]$workflowCommand.ExecuteScalar()
  $workflowCreated=@()
  foreach($workflowName in @('Uv_IndependentRima_Stores','Usp_IndependentRima_LoadInvoices')){
   $workflowItem=$workflowCatalog.Items | Where-Object Name -eq $workflowName
   $workflowCommand.CommandText='SELECT OBJECT_ID(@name);';[void]$workflowCommand.Parameters.Add('@name',[Data.SqlDbType]::NVarChar,256);$workflowCommand.Parameters['@name'].Value='dbo.'+$workflowName
   $workflowExists=$workflowCommand.ExecuteScalar();$workflowCommand.Parameters.Clear()
   if($workflowExists -isnot [DBNull]){continue}
   $workflowSql=$workflowItem.Sql.Replace('{{SalesDatabase}}','['+$workflowSource.Replace(']',']]')+']')
   $workflowSql=[regex]::Replace($workflowSql,'\ACREATE OR ALTER ','CREATE ')
   $workflowCommand.CommandText=$workflowSql;[void]$workflowCommand.ExecuteNonQuery();$workflowCreated+=,$workflowName
  }
  $workflowCommand.CommandText='SELECT TOP(0) StoreID,Name,StatusID FROM dbo.Uv_IndependentRima_Stores;';[void]$workflowCommand.ExecuteNonQuery()
  $workflowCommand.CommandText="SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON t.object_id=p.object_id WHERE t.is_ms_shipped=0 ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH;"
  if($workflowBefore -ne [string]$workflowCommand.ExecuteScalar()){throw 'Table row counts changed during module-only installation.'}
  $workflowTransaction.Commit()
  [pscustomobject]@{TargetDatabase=$workflowScope.NewDatabase;Created=$workflowCreated;ExistingModulesPreserved=$true;TableRowCountsUnchanged=$true;SalesNameFromPersistedSettings=$true}|ConvertTo-Json -Depth 3 | Tee-Object -FilePath (Join-Path $PSScriptRoot 'independent-workflow-install.json')
 }catch{$workflowTransaction.Rollback();throw}finally{$workflowTransaction.Dispose()}
}finally{$workflowConnection.Dispose()}
