$ErrorActionPreference='Stop'
$workflowRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$workflowPath=Join-Path $workflowRoot 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json'
$workflowCatalog=Get-Content $workflowPath -Raw | ConvertFrom-Json
$workflowItems=[Collections.Generic.List[object]]::new()
foreach($workflowItem in $workflowCatalog.Items){if($workflowItem.Name -notin @('Uv_IndependentRima_Stores','Usp_IndependentRima_LoadInvoices')){$workflowItems.Add($workflowItem)}}
$workflowStore=$workflowItems | Where-Object Name -eq 'sales:Store'
$workflowColumns=@(foreach($workflowName in @('StoreID','Name','StatusID')){
 $workflowColumn=$workflowStore.Columns | Where-Object Name -eq $workflowName
 if(!$workflowColumn){throw "Store column missing from source metadata: $workflowName"}
 [pscustomobject]@{Name=$workflowColumn.Name;Ordinal=1+@('StoreID','Name','StatusID').IndexOf($workflowName);TypeName=$workflowColumn.TypeName;MaxLength=$workflowColumn.MaxLength;Precision=$workflowColumn.Precision;Scale=$workflowColumn.Scale;Nullable=$workflowColumn.Nullable;IsIdentity=$false}
})
$workflowItems.Add([pscustomobject]@{Name='Uv_IndependentRima_Stores';Kind='V';Description='فروشگاه‌های مورد استفاده در کارتابل مستقل';Required=$true;External=$false;Dependencies=@('sales:Store');Columns=$workflowColumns;Sql='CREATE OR ALTER VIEW dbo.Uv_IndependentRima_Stores AS SELECT StoreID,Name,StatusID FROM {{SalesDatabase}}.dbo.Store;'})
$workflowItems.Add([pscustomobject]@{Name='Usp_IndependentRima_LoadInvoices';Kind='P';Description='ورودی آماده‌سازی کارتابل مستقل؛ محاسبه و ذخیرهٔ سربرگ و اقلام';Required=$true;External=$false;Dependencies=@('Usp_UpdateTaxCartable');Columns=@();Sql=[IO.File]::ReadAllText((Join-Path $workflowRoot 'TaxWebAppCore8/Models/DBScript/IndependentRimaLoadInvoices.sql'))})
foreach($workflowItem in $workflowItems){
 if($workflowItem.Name -in @('Uv_CalcTaxpayer_Detail','Uv_CalcTaxpayer_Header','UV_TaxInfo_BulkSale')){
  $workflowSuffix=if($workflowItem.Name -eq 'Uv_CalcTaxpayer_Detail'){'Detail'}elseif($workflowItem.Name -eq 'Uv_CalcTaxpayer_Header'){'Header'}else{'Bulk'}
  $workflowItem.Sql=[IO.File]::ReadAllText((Join-Path $workflowRoot "TaxWebAppCore8/Models/DBScript/IndependentCalcTaxpayer.$workflowSuffix.sql"))
 }
 if($workflowItem.Name -in @('TaxpayerInvoiceHeader','TaxpayerInvoiceDetail','Usp_UpdateTaxCartable','Usp_IndependentRima_ReadPreparedInvoice','Uv_IndependentRima_LegacyCartable')){$workflowItem.Required=$true}
 if($workflowItem.Name -eq 'TaxpayerInvoiceDetail'){$workflowItem.Dependencies=@('TaxpayerInvoiceHeader')}
 if($workflowItem.Name -eq 'vw_TaxGovermentInvoiceHeaderForShow'){
  $workflowItem.Sql=[IO.File]::ReadAllText((Join-Path $workflowRoot 'TaxWebAppCore8/Models/DBScript/IndependentPreparedCartable.List.sql'))
  $workflowItem.Dependencies=@('TaxpayerInvoiceHeader','tTaxHistoryStateParallel')
 }
 if($workflowItem.Name -eq 'Uv_IndependentRima_LegacyCartable'){$workflowItem.Required=$false}
 if($workflowItem.Name -eq 'TaxpayerInvoiceHeader'){
  $workflowItem.Sql=($workflowItem.Sql -split [regex]::Escape('-- Independent database only: support current-state'),2)[0]
  $workflowItem.Sql+=[IO.File]::ReadAllText((Join-Path $workflowRoot 'TaxWebAppCore8/Models/DBScript/IndependentPreparedCartable.Indexes.sql'))
  $workflowItem.Dependencies=@('tTaxHistoryStateParallel','tSendInvoiceTaxTissLog','TaxGovermentInvoiceInfo')
 }
 if($workflowItem.Name -eq 'Usp_UpdateTaxCartable'){
  $workflowItem.Sql=[IO.File]::ReadAllText((Join-Path $workflowRoot 'TaxWebAppCore8/Models/DBScript/Usp_UpdateTaxCartable.IndependentRimaCalculate.sql'))
  $workflowItem.Description='آماده‌سازی یک‌بارهٔ سربرگ و اقلام برای فهرست و ارسال مستقل'
  $workflowItem.Dependencies=@(@($workflowItem.Dependencies)+@('sales:SaleInvoice','sales:SaleInvoiceLineItem','sales:StockDocument','sales:StockDocumentLineItem')|Sort-Object -Unique)
 }
 if(!$workflowItem.External -and $workflowItem.Kind -in @('V','P')){
  $workflowSqlVersion=if($workflowItem.Name -eq 'Usp_UpdateTaxCartable'){'2.1.0'}elseif($workflowItem.Name -in @('Usp_IndependentRima_ReadPreparedInvoice','Uv_CalcTaxpayer_Detail','Uv_CalcTaxpayer_Header','UV_TaxInfo_BulkSale')){'1.1.0'}elseif($workflowItem.Name -eq 'vw_TaxGovermentInvoiceHeaderForShow'){'2.1.0'}elseif($workflowItem.Name -in @('Usp_IndependentRima_LoadInvoices','vwTaxHistory')){'2.0.0'}else{'1.0.0'}
  $workflowItem|Add-Member -NotePropertyName SqlVersion -NotePropertyValue $workflowSqlVersion -Force
 }
}
$workflowCatalog.Items=$workflowItems.ToArray()
$workflowCatalog | ConvertTo-Json -Depth 14 | Set-Content $workflowPath -Encoding UTF8
Write-Output 'Independent-only load procedure and store view added to the embedded checklist.'
