$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$itemsRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$itemsConfig=Get-Content (Join-Path $itemsRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$itemsScope=Get-Content (Join-Path $itemsRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$itemsCatalogPath=Join-Path $itemsRoot 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json'
$itemsCatalog=Get-Content $itemsCatalogPath -Raw -Encoding UTF8|ConvertFrom-Json
$itemsBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($itemsConfig.ConnectionStrings.IndependentTaxpayers)
if($itemsBuilder.InitialCatalog -ne $itemsScope.NewDatabase -or $itemsBuilder.InitialCatalog -eq $itemsScope.OriginalDatabase){throw 'Unexpected independent target'}
$itemsConnection=[Data.SqlClient.SqlConnection]::new($itemsBuilder.ConnectionString)
$itemsBackup=Join-Path $PSScriptRoot ('incomplete-items-backup-'+(Get-Date -Format 'yyyyMMdd-HHmmss'))
[void][IO.Directory]::CreateDirectory($itemsBackup)
$itemsModules=@('Uv_CalcTaxpayer_Detail','UV_TaxInfo_BulkSale','Uv_CalcTaxpayer_Header','Usp_UpdateTaxCartable','Usp_IndependentRima_ReadPreparedInvoice')
try{
 $itemsConnection.Open();$itemsCommand=$itemsConnection.CreateCommand();$itemsCommand.CommandTimeout=60
 $itemsCommand.CommandText=@'
 IF DB_NAME()<>@target OR DB_NAME()=@source THROW 51000,'Unexpected independent database',1;
 IF EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Store',N'Item')) THROW 51000,'Sales database refused',1;
 IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType' AND SettingValue=N'IndependentRimaCalculate') THROW 51000,'Independent service required',1;
 SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'SalesDatabaseName';
'@
 [void]$itemsCommand.Parameters.AddWithValue('@target',$itemsScope.NewDatabase);[void]$itemsCommand.Parameters.AddWithValue('@source',$itemsScope.OriginalDatabase)
 $itemsSales=[string]$itemsCommand.ExecuteScalar();$itemsCommand.Parameters.Clear()
 if($itemsSales -ne $itemsScope.OriginalDatabase){throw 'Unexpected configured sales database'}
 $itemsSource='['+$itemsSales.Replace(']',']]')+']'
 foreach($itemsName in $itemsModules){
  $itemsCommand.CommandText='SELECT OBJECT_DEFINITION(OBJECT_ID(@name));';[void]$itemsCommand.Parameters.AddWithValue('@name','dbo.'+$itemsName)
  $itemsBefore=[string]$itemsCommand.ExecuteScalar();$itemsCommand.Parameters.Clear()
  if([string]::IsNullOrWhiteSpace($itemsBefore)){throw "Missing existing module: $itemsName"}
  [IO.File]::WriteAllText((Join-Path $itemsBackup ($itemsName+'.before.sql')),$itemsBefore,[Text.UTF8Encoding]::new($true))
 }
 $itemsSourceSnapshotSql="SELECT (SELECT O.name,M.definition FROM $itemsSource.sys.objects O JOIN $itemsSource.sys.sql_modules M ON M.object_id=O.object_id WHERE O.name LIKE N'%Tax%' OR O.name IN(N'UV_TissInfo',N'Uv_TissInvoice') ORDER BY O.name,O.object_id FOR JSON PATH,INCLUDE_NULL_VALUES);"
 $itemsCommand.CommandText=$itemsSourceSnapshotSql;$itemsSourceBefore=[string]$itemsCommand.ExecuteScalar()
 [IO.File]::WriteAllText((Join-Path $itemsBackup 'Baran-tax-modules.before.json'),$itemsSourceBefore,[Text.UTF8Encoding]::new($false))
 $itemsRowsSql="SELECT (SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader) AS Headers,(SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail) AS Details FOR JSON PATH,WITHOUT_ARRAY_WRAPPER;"
 $itemsCommand.CommandText=$itemsRowsSql;$itemsRowsBefore=[string]$itemsCommand.ExecuteScalar()
 # Compare valid invoices before/after the join change; their complete 87-column calculation must remain identical.
 $itemsCommand.CommandText="SELECT TOP(20) InvoiceId FROM dbo.TaxpayerInvoiceHeader WHERE PreparationStatus=N'Ready' AND SourceInvoiceTypeId IS NULL ORDER BY PreparedId DESC;"
 $itemsCandidates=[Data.DataTable]::new();$itemsAdapter=[Data.SqlClient.SqlDataAdapter]::new($itemsCommand);[void]$itemsAdapter.Fill($itemsCandidates)
 $itemsSampleList=[Collections.Generic.List[Guid]]::new()
 foreach($itemsCandidate in $itemsCandidates.Rows){
  $itemsId=[Guid]$itemsCandidate.InvoiceId
  $itemsCommand.CommandText="SELECT * FROM dbo.Uv_CalcTaxpayer_Header WHERE InvoiceID='$itemsId';"
  $itemsComplete=[Data.DataTable]::new();$itemsAdapter=[Data.SqlClient.SqlDataAdapter]::new($itemsCommand);[void]$itemsAdapter.Fill($itemsComplete)
  $itemsCommand.CommandText="SELECT COUNT_BIG(*) FROM $itemsSource.dbo.SaleInvoiceLineItem WHERE InvoiceID='$itemsId';"
  if($itemsComplete.Rows.Count -gt 0 -and $itemsComplete.Rows.Count -eq [long]$itemsCommand.ExecuteScalar() -and @($itemsComplete.Rows|Where-Object {$_.IsNull('vra')}).Count -eq 0){$itemsSampleList.Add($itemsId)}
  if($itemsSampleList.Count -eq 3){break}
 }
 if($itemsSampleList.Count -lt 1){throw 'No complete valid sample found for financial parity verification'}
 $itemsSampleIds=(@($itemsSampleList|ForEach-Object {"'"+$_.ToString()+"'"}) -join ',')
 $itemsParitySql="SELECT (SELECT * FROM dbo.Uv_CalcTaxpayer_Header WHERE InvoiceID IN($itemsSampleIds) ORDER BY InvoiceID,ItemID,BaranTypeId,fee,am,dis,vam FOR JSON PATH,INCLUDE_NULL_VALUES);"
 $itemsCommand.CommandText=$itemsParitySql;$itemsFinancialBefore=[string]$itemsCommand.ExecuteScalar()
 $itemsTransaction=$itemsConnection.BeginTransaction()
 try{
  $itemsCommand.Transaction=$itemsTransaction
  $itemsCommand.CommandText="SET LOCK_TIMEOUT 5000;SET XACT_ABORT ON;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;DECLARE @lock int;EXEC @lock=sys.sp_getapplock @Resource=N'IndependentRima.PreparedCartable',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=0;IF @lock<0 THROW 51000,'A preparation job is running; retry after it completes',1;"
  [void]$itemsCommand.ExecuteNonQuery()
  foreach($itemsName in $itemsModules){
   $itemsItem=$itemsCatalog.Items|Where-Object Name -eq $itemsName
   $itemsCommand.CommandText=$itemsItem.Sql.Replace('{{SalesDatabase}}',$itemsSource)
   [void]$itemsCommand.ExecuteNonQuery()
   $itemsKind=if($itemsItem.Kind -eq 'V'){'VIEW'}else{'PROCEDURE'}
   $itemsCommand.CommandText="IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(@object) AND minor_id=0 AND name=N'Taxpayer.SqlVersion') EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=@version,@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=@kind,@level1name=@name; ELSE EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=@version,@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=@kind,@level1name=@name;"
   [void]$itemsCommand.Parameters.AddWithValue('@object','dbo.'+$itemsName);[void]$itemsCommand.Parameters.AddWithValue('@version',$itemsItem.SqlVersion);[void]$itemsCommand.Parameters.AddWithValue('@kind',$itemsKind);[void]$itemsCommand.Parameters.AddWithValue('@name',$itemsName)
   [void]$itemsCommand.ExecuteNonQuery();$itemsCommand.Parameters.Clear()
  }
  $itemsCommand.CommandText=$itemsParitySql
  if($itemsFinancialBefore -cne [string]$itemsCommand.ExecuteScalar()){throw 'Valid invoice financial outputs changed; upgrade rolled back'}
  $itemsCommand.CommandText=$itemsRowsSql
  if($itemsRowsBefore -ne [string]$itemsCommand.ExecuteScalar()){throw 'Prepared row counts changed; upgrade rolled back'}
  $itemsCommand.CommandText=$itemsSourceSnapshotSql
  if($itemsSourceBefore -cne [string]$itemsCommand.ExecuteScalar()){throw 'Source tax module definitions changed; upgrade rolled back'}
  $itemsTransaction.Commit()
 }catch{if($itemsTransaction.Connection){$itemsTransaction.Rollback()};throw}finally{$itemsCommand.Transaction=$null;$itemsTransaction.Dispose()}
 # LEFT JOIN may change nullability. Record the actual view contract without changing column names/types.
 foreach($itemsName in @('Uv_CalcTaxpayer_Detail','UV_TaxInfo_BulkSale','Uv_CalcTaxpayer_Header')){
  $itemsCommand.CommandText='SELECT name,is_nullable FROM sys.columns WHERE object_id=OBJECT_ID(@name);';[void]$itemsCommand.Parameters.AddWithValue('@name','dbo.'+$itemsName)
  $itemsShape=[Data.DataTable]::new();$itemsAdapter=[Data.SqlClient.SqlDataAdapter]::new($itemsCommand);[void]$itemsAdapter.Fill($itemsShape);$itemsCommand.Parameters.Clear()
  $itemsItem=$itemsCatalog.Items|Where-Object Name -eq $itemsName
  foreach($itemsColumn in $itemsItem.Columns){$itemsActual=@($itemsShape.Rows|Where-Object name -eq $itemsColumn.Name);if($itemsActual.Count -ne 1){throw 'Calculation contract column mismatch'};$itemsColumn.Nullable=[bool]$itemsActual[0].is_nullable}
 }
 [IO.File]::WriteAllText($itemsCatalogPath,($itemsCatalog|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
 $itemsCommand.CommandText="SELECT TOP(20) InvoiceId,InvoiceNumber FROM dbo.TaxpayerInvoiceHeader WHERE PreparationStatus=N'Invalid' AND SourceInvoiceTypeId IS NULL AND FrozenAt IS NULL AND (PreparationError LIKE N'%تعداد اقلام%' OR PreparationError LIKE N'%هیچ قلم%') ORDER BY PreparedId DESC;"
 $itemsCandidates=[Data.DataTable]::new();$itemsAdapter=[Data.SqlClient.SqlDataAdapter]::new($itemsCommand);[void]$itemsAdapter.Fill($itemsCandidates)
 $itemsExampleValues=@()
 foreach($itemsCandidate in $itemsCandidates.Rows){
  $itemsId=[Guid]$itemsCandidate.InvoiceId
  $itemsCommand.CommandText="SELECT COUNT_BIG(*) FROM $itemsSource.dbo.SaleInvoiceLineItem L WHERE L.InvoiceID='$itemsId' AND NOT EXISTS(SELECT 1 FROM $itemsSource.dbo.ItemDepartmentAssignmentView A WHERE A.ItemID=L.ItemID AND A.TypeID=3);"
  if([long]$itemsCommand.ExecuteScalar() -eq 0){continue}
  $itemsCommand.CommandText="SELECT (SELECT COUNT_BIG(*) FROM $itemsSource.dbo.SaleInvoiceLineItem WHERE InvoiceID='$itemsId') AS SourceLines,(SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail WHERE InvoiceId='$itemsId') AS StoredLinesBefore,(SELECT COUNT_BIG(*) FROM dbo.Uv_CalcTaxpayer_Header WHERE InvoiceID='$itemsId') AS NewCalculatedLines;"
  $itemsExample=[Data.DataTable]::new();$itemsAdapter=[Data.SqlClient.SqlDataAdapter]::new($itemsCommand);[void]$itemsAdapter.Fill($itemsExample)
  $itemsExampleValues=@([pscustomobject]@{InvoiceId=$itemsId;InvoiceNumber=$itemsCandidate.InvoiceNumber;SourceLines=$itemsExample.Rows[0].SourceLines;StoredLinesBefore=$itemsExample.Rows[0].StoredLinesBefore;NewCalculatedLines=$itemsExample.Rows[0].NewCalculatedLines});break
 }
 $itemsReport=[ordered]@{Database=$itemsScope.NewDatabase;Modules=$itemsModules;ReadyFinancialSamples=$itemsSampleList.Count;ReadyFinancialOutputsUnchanged=$true;BaranDefinitionsUnchanged=$true;PreparedRowsUnchanged=$true;Example=$itemsExampleValues;Backup=$itemsBackup;ExternalApiCalled=$false}
 $itemsReport|ConvertTo-Json -Depth 5|Set-Content (Join-Path $PSScriptRoot 'incomplete-items-upgrade.json') -Encoding UTF8
 $itemsReport|ConvertTo-Json -Depth 5
}finally{$itemsConnection.Dispose()}
