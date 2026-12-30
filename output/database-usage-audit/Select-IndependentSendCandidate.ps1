$ErrorActionPreference='Stop'
$sendRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$sendConfig=Get-Content (Join-Path $sendRoot 'TaxWebAppCore8/appsettings.json') -Raw|ConvertFrom-Json
$sendScope=Get-Content (Join-Path $sendRoot 'output/modian-database/scope.json') -Raw|ConvertFrom-Json
$sendBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($sendConfig.ConnectionStrings.TaxConfiguration)
$sendBuilder['Initial Catalog']=$sendScope.NewDatabase
$sendConnection=[Data.SqlClient.SqlConnection]::new($sendBuilder.ConnectionString)
$sendSource='['+$sendScope.OriginalDatabase.Replace(']',']]')+']'
try{
 $sendConnection.Open();$sendCommand=$sendConnection.CreateCommand();$sendCommand.CommandTimeout=120
 $sendCommand.CommandText=@"
 IF (SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType')<>N'IndependentRimaCalculate' THROW 51000,'Unexpected independent service.',1;
 SELECT TOP(5) H.InvoiceId,H.InvoiceNumber,H.TaxInvoiceSerial,H.StoreId,H.WorkstationId,H.InvoiceDate,H.PayableAmount,
 (SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail D WHERE D.InvoiceId=H.InvoiceId) AS DetailCount
 FROM dbo.TaxpayerInvoiceHeader H
 WHERE H.PreparationStatus=N'Ready' AND H.FrozenAt IS NULL AND H.PayableAmount>0 AND H.InvoiceDate<=GETDATE() AND H.InvoiceNumber NOT LIKE 'TEST%'
 AND NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceDetail D WHERE D.InvoiceId=H.InvoiceId AND (LEN(D.CommodityCode)<>13 OR D.CommodityCode LIKE '%[^0-9]%' OR D.Quantity<=0 OR D.UnitPrice<0))
 AND NOT EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel S WHERE S.fInvoiceID=H.InvoiceId AND (S.fSendState IN(2,4) OR NULLIF(S.ReferenceNumber,N'') IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM dbo.tSendInvoiceTaxTissLog L WHERE L.fInvoiceID=H.InvoiceId AND L.fStatus IN(2,4))
 AND NOT EXISTS(SELECT 1 FROM dbo.TaxGovermentInvoiceInfo I WHERE I.InvoiceId=H.InvoiceId AND NULLIF(I.ReferenceNumber,N'') IS NOT NULL)
 AND NOT EXISTS(SELECT 1 FROM $sendSource.dbo.tTaxHistoryStateParallel S WHERE S.fInvoiceID=H.InvoiceId AND (S.fSendState IN(2,4) OR NULLIF(S.ReferenceNumber,N'') IS NOT NULL))
 AND NOT EXISTS(SELECT 1 FROM $sendSource.dbo.tSendInvoiceTaxTissLog L WHERE L.fInvoiceID=H.InvoiceId AND L.fStatus IN(2,4))
 AND NOT EXISTS(SELECT 1 FROM $sendSource.dbo.TaxGovermentInvoiceInfo I WHERE I.InvoiceId=H.InvoiceId AND NULLIF(I.ReferenceNumber,N'') IS NOT NULL)
 AND NOT EXISTS(SELECT 1 FROM $sendSource.dbo.OmidInvoiceSubmission O WHERE O.InvoiceId=H.InvoiceId)
 ORDER BY H.InvoiceDate DESC,H.InvoiceId;
 SELECT N'target' AS Location,t.name AS TableName,c.name AS ColumnName,ty.name AS TypeName FROM sys.tables t JOIN sys.columns c ON c.object_id=t.object_id JOIN sys.types ty ON ty.user_type_id=c.user_type_id WHERE t.name IN(N'TaxGovermentInvoiceInfo',N'tTaxHistoryStateParallel',N'tSendInvoiceTaxTissLog');
"@
 $sendAdapter=[Data.SqlClient.SqlDataAdapter]::new($sendCommand);$sendData=[Data.DataSet]::new();[void]$sendAdapter.Fill($sendData)
 foreach($sendTable in $sendData.Tables){$sendRows=@(foreach($sendRow in $sendTable.Rows){$sendItem=[ordered]@{};foreach($sendColumn in $sendTable.Columns){$sendValue=$sendRow[$sendColumn.ColumnName];$sendItem[$sendColumn.ColumnName]=if($sendValue -is [DBNull]){$null}elseif($sendValue -is [DateTime]){$sendValue.ToString('o')}else{$sendValue}};[pscustomobject]$sendItem});$sendRows|ConvertTo-Json -Depth 5}
}finally{$sendConnection.Dispose()}
