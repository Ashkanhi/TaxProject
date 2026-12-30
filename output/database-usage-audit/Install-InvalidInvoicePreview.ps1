$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$previewRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$previewScope=Get-Content (Join-Path $previewRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$previewConfig=Get-Content (Join-Path $previewRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$previewBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($previewConfig.ConnectionStrings.IndependentTaxpayers)
if($previewBuilder.InitialCatalog -ne $previewScope.NewDatabase -or $previewBuilder.InitialCatalog -eq $previewScope.OriginalDatabase){throw 'Unexpected independent target'}
$previewBuilder['Application Name']='Independent invalid-invoice preview fix'
$previewConnection=[Data.SqlClient.SqlConnection]::new($previewBuilder.ConnectionString)
$previewInvoice=[Guid]'750feb2f-4a44-453b-8269-4e0c285dc7b6'
$previewBackup=Join-Path $PSScriptRoot ('invalid-preview-backup-'+(Get-Date -Format 'yyyyMMdd-HHmmss'))
[void][IO.Directory]::CreateDirectory($previewBackup)
try{
 $previewConnection.Open();$previewCommand=$previewConnection.CreateCommand();$previewCommand.CommandTimeout=30
 $previewCommand.CommandText=@'
 IF DB_NAME()<>@target OR DB_NAME()=@source THROW 51000,'Unexpected independent database',1;
 IF EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Store',N'Item')) THROW 51000,'Sales database refused',1;
 IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType' AND SettingValue=N'IndependentRimaCalculate') THROW 51000,'Independent service required',1;
 SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.Usp_IndependentRima_ReadPreparedInvoice'));
'@
 [void]$previewCommand.Parameters.AddWithValue('@target',$previewScope.NewDatabase)
 [void]$previewCommand.Parameters.AddWithValue('@source',$previewScope.OriginalDatabase)
 $previewBefore=[string]$previewCommand.ExecuteScalar();$previewCommand.Parameters.Clear()
 if([string]::IsNullOrWhiteSpace($previewBefore) -or $previewBefore -notmatch 'IF\s+@Status\s*<>\s*N''Ready'''){throw 'Expected old reader validation was not found; no replacement performed'}
 [IO.File]::WriteAllText((Join-Path $previewBackup 'Usp_IndependentRima_ReadPreparedInvoice.before.sql'),$previewBefore,[Text.UTF8Encoding]::new($true))
 $previewSource='['+$previewScope.OriginalDatabase.Replace(']',']]')+']'
 $previewSourceSql="SELECT M.definition FROM $previewSource.sys.sql_modules M JOIN $previewSource.sys.objects O ON O.object_id=M.object_id WHERE O.schema_id=1 AND O.name=N'Usp_TaxCartable_DetailInfo';"
 $previewCommand.CommandText=$previewSourceSql;$previewSourceBefore=[string]$previewCommand.ExecuteScalar()
 $previewRowsSql="SELECT (SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader) AS Headers,(SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail) AS Details FOR JSON PATH,WITHOUT_ARRAY_WRAPPER;"
 $previewCommand.CommandText=$previewRowsSql;$previewRowsBefore=[string]$previewCommand.ExecuteScalar()
 $previewTransaction=$previewConnection.BeginTransaction()
 try{
  $previewCommand.Transaction=$previewTransaction
  $previewCommand.CommandText="SET LOCK_TIMEOUT 5000;SET XACT_ABORT ON;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;DECLARE @lock int;EXEC @lock=sys.sp_getapplock @Resource=N'IndependentRima.PreparedCartable',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=0;IF @lock<0 THROW 51000,'A preparation job is running; retry after it completes',1;"
  [void]$previewCommand.ExecuteNonQuery()
  $previewCommand.CommandText=[IO.File]::ReadAllText((Join-Path $previewRoot 'TaxWebAppCore8/Models/DBScript/IndependentPreparedCartable.Read.sql'))
  [void]$previewCommand.ExecuteNonQuery()
  $previewCommand.CommandText=@'
 IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(N'dbo.Usp_IndependentRima_ReadPreparedInvoice') AND minor_id=0 AND name=N'Taxpayer.SqlVersion')
  EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.1',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_IndependentRima_ReadPreparedInvoice';
 ELSE EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.1',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_IndependentRima_ReadPreparedInvoice';
'@
  [void]$previewCommand.ExecuteNonQuery();$previewTransaction.Commit()
 }catch{if($previewTransaction.Connection){$previewTransaction.Rollback()};throw}finally{$previewCommand.Transaction=$null;$previewTransaction.Dispose()}
 $previewCommand.CommandText=$previewRowsSql;$previewRowsAfter=[string]$previewCommand.ExecuteScalar()
 if($previewRowsBefore -ne $previewRowsAfter){throw 'Prepared row counts changed during deployment; review concurrent activity'}
 $previewCommand.CommandText=$previewSourceSql
 if($previewSourceBefore -ne [string]$previewCommand.ExecuteScalar()){throw 'Original Baran procedure differs from the pre-check snapshot'}
 $previewCommand.CommandText='SELECT FrozenAt FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId=@id;'
 [void]$previewCommand.Parameters.AddWithValue('@id',$previewInvoice);$previewFrozenBefore=$previewCommand.ExecuteScalar()
 $previewCommand.CommandText='EXEC dbo.Usp_IndependentRima_ReadPreparedInvoice @InvoiceID=@id,@BookerStoreID=12,@BookerWorkstationID=1,@ForSend=0;'
 $previewRows=[Data.DataTable]::new();$previewAdapter=[Data.SqlClient.SqlDataAdapter]::new($previewCommand);[void]$previewAdapter.Fill($previewRows)
 if($previewRows.Rows.Count -ne 1){throw 'Expected the screenshot invoice to have one cached detail'}
 $previewCommand.CommandText='EXEC dbo.Usp_IndependentRima_ReadPreparedInvoice @InvoiceID=@id,@BookerStoreID=12,@BookerWorkstationID=1,@ForSend=1;'
 $previewSendBlocked=$false
 try{[void]$previewCommand.ExecuteNonQuery()}catch [Data.SqlClient.SqlException]{if($_.Exception.Number -eq 51000){$previewSendBlocked=$true}else{throw}}
 if(!$previewSendBlocked){throw 'Invalid invoice must remain blocked for sending'}
 $previewCommand.CommandText='SELECT FrozenAt FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId=@id;'
 if(![object]::Equals($previewFrozenBefore,$previewCommand.ExecuteScalar())){throw 'Preview or rejected send changed FrozenAt'}
 $previewReport=[ordered]@{Database=$previewScope.NewDatabase;Procedure='Usp_IndependentRima_ReadPreparedInvoice';Version='1.0.1';InvoiceNumber='12-1-5000003';PreviewRows=$previewRows.Rows.Count;InvalidSendBlocked=$previewSendBlocked;PreparedRowsUnchanged=$true;BaranProcedureUnchanged=$true;FrozenAtUnchanged=$true;PreparationExecuted=$false;ExternalApiCalled=$false;Backup=$previewBackup}
 $previewReport|ConvertTo-Json|Set-Content (Join-Path $PSScriptRoot 'invalid-preview-deployment.json') -Encoding UTF8
 $previewReport|ConvertTo-Json
}finally{$previewConnection.Dispose()}
