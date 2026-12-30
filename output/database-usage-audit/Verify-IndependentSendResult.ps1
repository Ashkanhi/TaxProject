$ErrorActionPreference='Stop'
$verifyRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$verifyConfig=Get-Content (Join-Path $verifyRoot 'TaxWebAppCore8/appsettings.json') -Raw|ConvertFrom-Json
$verifyScope=Get-Content (Join-Path $verifyRoot 'output/modian-database/scope.json') -Raw|ConvertFrom-Json
$verifyBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($verifyConfig.ConnectionStrings.TaxConfiguration)
$verifyBuilder['Initial Catalog']=$verifyScope.NewDatabase
$verifyConnection=[Data.SqlClient.SqlConnection]::new($verifyBuilder.ConnectionString)
$verifySource='['+$verifyScope.OriginalDatabase.Replace(']',']]')+']'
try{
 $verifyConnection.Open();$verifyCommand=$verifyConnection.CreateCommand();$verifyCommand.CommandTimeout=45
 $verifyCommand.CommandText=@"
 SELECT V.InvoiceId,V.InvoiceNumberSt,V.fSendState,V.fListOfErrorCaption,V.fTaxHistoryReferenceNumber,
 (SELECT COUNT(*) FROM dbo.vw_TaxGovermentInvoiceHeaderForShow U WHERE U.InvoiceId=V.InvoiceId AND U.fSendState=1) AS UnsentListCount,
 (SELECT COUNT(*) FROM dbo.vw_TaxGovermentInvoiceHeaderForShow E WHERE E.InvoiceId=V.InvoiceId AND E.fSendState=3) AS ErrorListCount
 FROM dbo.vw_TaxGovermentInvoiceHeaderForShow V WHERE InvoiceId='ccb685bc-5f8d-4ce3-af06-722d4df815f4';
 SELECT O.State AS SourceOmidState,V.fSendState AS IndependentListState,COUNT_BIG(*) AS InvoiceCount
 FROM $verifySource.dbo.OmidInvoiceSubmission O JOIN dbo.TaxpayerInvoiceHeader H ON H.InvoiceId=O.InvoiceId
 JOIN dbo.vw_TaxGovermentInvoiceHeaderForShow V ON V.InvoiceId=H.InvoiceId WHERE H.PreparationStatus=N'Ready'
 GROUP BY O.State,V.fSendState;
 SELECT LineNumber,TaxUnitCode FROM dbo.TaxpayerInvoiceDetail WHERE InvoiceId='ccb685bc-5f8d-4ce3-af06-722d4df815f4';
"@
 $verifyAdapter=[Data.SqlClient.SqlDataAdapter]::new($verifyCommand);$verifyData=[Data.DataSet]::new();[void]$verifyAdapter.Fill($verifyData)
 $verifyReport=[ordered]@{};$verifyNames=@('PersistedOutcome','HistoricalOmidGap','CachedUnits');$verifyIndex=0
 foreach($verifyTable in $verifyData.Tables){$verifyRows=@(foreach($verifyRow in $verifyTable.Rows){$verifyItem=[ordered]@{};foreach($verifyColumn in $verifyTable.Columns){$verifyItem[$verifyColumn.ColumnName]=if($verifyRow[$verifyColumn] -is [DBNull]){$null}else{$verifyRow[$verifyColumn]}};[pscustomobject]$verifyItem});$verifyReport[$verifyNames[$verifyIndex]]=$verifyRows;$verifyIndex++}
 $verifyReport|ConvertTo-Json -Depth 8|Tee-Object -FilePath (Join-Path $PSScriptRoot 'live-rima-send-20261230-network/post-verification.json')
}finally{$verifyConnection.Dispose()}
