$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskOut=Join-Path $taskRoot 'TaxWebAppCore8/Resources/DatabaseSetup'
[void](New-Item -ItemType Directory -Path $taskOut -Force)
$taskCatalog=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'catalog.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskScope=Get-Content -LiteralPath (Join-Path $taskRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new([string]$taskConfig.ConnectionStrings.TaxConfiguration)
$taskBuilder['Initial Catalog']=[string]$taskScope.NewDatabase
$taskSmoRoot='C:/Program Files (x86)/Microsoft SQL Server Management Studio 19/Common7/IDE'
$taskResolver=[ResolveEventHandler]{param($sender,$eventArgs)
 $simpleName=([Reflection.AssemblyName]::new($eventArgs.Name)).Name
 foreach($loaded in [AppDomain]::CurrentDomain.GetAssemblies()){if($loaded.GetName().Name -eq $simpleName){return $loaded}}
 foreach($dir in @($taskSmoRoot,(Join-Path $taskSmoRoot 'Extensions/Application'))){$candidate=Join-Path $dir ($simpleName+'.dll');if(Test-Path -LiteralPath $candidate){return [Reflection.Assembly]::LoadFrom($candidate)}}
 return $null
}
[AppDomain]::CurrentDomain.add_AssemblyResolve($taskResolver)
[void][Reflection.Assembly]::LoadFrom((Join-Path $taskSmoRoot 'Extensions/Application/Microsoft.Identity.Client.dll'))
foreach($name in @('Microsoft.SqlServer.ConnectionInfo.dll','Microsoft.SqlServer.Smo.dll','Microsoft.SqlServer.SmoExtended.dll','Microsoft.SqlServer.SqlEnum.dll')){[void][Reflection.Assembly]::LoadFrom((Join-Path $taskSmoRoot $name))}
$taskSmoConnection=[Microsoft.SqlServer.Management.Common.ServerConnection]::new();$taskSmoConnection.ConnectionString=$taskBuilder.ConnectionString
$taskServer=[Microsoft.SqlServer.Management.Smo.Server]::new($taskSmoConnection)
$taskDb=$taskServer.Databases[[string]$taskScope.NewDatabase]
$taskOptions=[Microsoft.SqlServer.Management.Smo.ScriptingOptions]::new()
$taskOptions.ScriptSchema=$true;$taskOptions.ScriptData=$false;$taskOptions.DriAll=$true;$taskOptions.Indexes=$true
$taskOptions.Permissions=$false;$taskOptions.ScriptOwner=$false;$taskOptions.IncludeDatabaseContext=$false;$taskOptions.ExtendedProperties=$false
$taskCurrent=@($taskCatalog|Where-Object Database -eq $taskScope.NewDatabase)[0]
$taskNames=@{};foreach($o in $taskCurrent.Objects){if($o.Type -in @('U','V','P')){$taskNames[$o.Id]=$o.Name}}
$taskRequired=@('TaxConfiguration','TaxHistory','tTaxHistoryStateParallel','tTisTaxErrorType','tSendInvoiceTaxTissLog','tErrorsOfLog','tEntityComments','TaxGovermentInvoiceInfo','TaxGovermentInvoiceFinal','TaxGovermentSendLog','TaxUnitMapping','Uv_CalcTaxpayer_Detail','Uv_CalcTaxpayer_Header','UV_TaxInfo_BulkSale','vw_TaxGovermentInvoiceHeaderForShow','vwTaxHistory','Usp_TaxCartable_DetailInfo','TaxGovermentSaveInvoiceInsert','TaxGovermentSaveInvoiceLogInsert','TaxGovermentInvoiceFinalInsertUpdate','TaxGovermentGetListInvoiceHeaderForShow')
$taskDescriptions=@{
 Uv_CalcTaxpayer_Detail='محاسبه جزئیات و مالیات فاکتور';Uv_CalcTaxpayer_Header='اطلاعات مالیاتی فاکتور و جمع مبالغ';UV_TaxInfo_BulkSale='خواندن فروش عمده از باران';
 vw_TaxGovermentInvoiceHeaderForShow='کارتابل ارسال و استعلام';vwTaxHistory='شماره مرجع برای استعلام تکی';TaxConfiguration='تنظیمات برنامه';
 TaxUnitMapping='نگاشت واحد کالا به واحد مالیاتی؛ ورود داده پس از نصب لازم است';TaxHistory='فاکتورهای کارتابل';
 Usp_TaxCartable_DetailInfo='خواندن فاکتور برای ارسال';TaxGovermentGetListInvoiceHeaderForShow='نمایش فاکتور';
 TaxGovermentSaveInvoiceInsert='ذخیره پاسخ ارسال';TaxGovermentSaveInvoiceLogInsert='ذخیره پاسخ استعلام';TaxGovermentInvoiceFinalInsertUpdate='ذخیره وضعیت نهایی فاکتور'
}
$taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
$taskItems=[System.Collections.Generic.List[object]]::new()
try{
 $taskConnection.Open()
 foreach($o in @($taskCurrent.Objects|Where-Object Type -in @('U','V','P')|Sort-Object Name)){
  Write-Output ("Exporting "+$o.Name)
  $taskDependencies=@($taskCurrent.Dependencies|Where-Object ReferencingId -eq $o.Id|ForEach-Object {
   if($_.ReferencedDatabase -and $_.ReferencedDatabase -ne $taskScope.NewDatabase){'sales:'+ $_.ReferencedName}
   elseif($_.ReferencedId -and $taskNames.ContainsKey($_.ReferencedId)){$taskNames[$_.ReferencedId]}
  }|Where-Object {$_ -ne $o.Name}|Sort-Object -Unique)
  if($o.Type -eq 'U'){
   $taskTable=$taskDb.Tables[$o.Name,'dbo']
   $taskBatches=@($taskTable.Script($taskOptions)|ForEach-Object {[string]$_})
   $taskDdl="IF OBJECT_ID(N'dbo.$($o.Name)',N'U') IS NULL`nBEGIN`n"+($taskBatches -join "`n")+"`nEND;"
  }else{
   $taskDdl=[regex]::Replace($o.Definition,'(?is)\b(?:CREATE\s+OR\s+ALTER|CREATE|ALTER)\s+(VIEW|PROCEDURE|PROC)\b','CREATE OR ALTER $1')
   $taskDdl=$taskDdl.Replace('['+[string]$taskScope.OriginalDatabase+']','{{SalesDatabase}}')
  }
  if($taskDdl -match '(?i)RWP_Sale_DB_Bakhshi'){throw 'Hard-coded source database remains.'}
  $taskCommand=$taskConnection.CreateCommand();$taskCommand.CommandText='SELECT c.name AS Name,c.column_id AS Ordinal,TYPE_NAME(c.system_type_id) AS TypeName,c.max_length AS MaxLength,c.precision AS [Precision],c.scale AS Scale,c.is_nullable AS Nullable,c.is_identity AS IsIdentity FROM sys.columns c WHERE object_id=@id ORDER BY c.column_id;'
  [void]$taskCommand.Parameters.Add('@id',[Data.SqlDbType]::Int);$taskCommand.Parameters['@id'].Value=$o.Id
  $taskReader=$taskCommand.ExecuteReader()
  $taskColumns=@(try{while($taskReader.Read()){$v=[ordered]@{};for($i=0;$i -lt $taskReader.FieldCount;$i++){$v[$taskReader.GetName($i)]=$taskReader.GetValue($i)};[pscustomobject]$v}}finally{$taskReader.Dispose();$taskCommand.Dispose()})
  $taskItems.Add([pscustomobject]@{Name=$o.Name;Kind=$o.Type;Description=if($taskDescriptions.ContainsKey($o.Name)){$taskDescriptions[$o.Name]}else{'موجودیت '+$o.Name};Required=($o.Name -in $taskRequired);External=$false;Dependencies=$taskDependencies;Columns=$taskColumns;Sql=$taskDdl})
 }
 Write-Output 'All local entries exported; assembling source dependencies.'
 $taskExternal=@($taskCurrent.Dependencies|Where-Object {$_.ReferencedDatabase -eq $taskScope.OriginalDatabase}|Select-Object -ExpandProperty ReferencedName -Unique|Sort-Object)
 $taskSource=@($taskCatalog|Where-Object Database -eq $taskScope.OriginalDatabase)[0]
 Write-Output ('External names: '+$taskExternal.Count)
 foreach($n in $taskExternal){
  Write-Output ('External '+$n)
  $taskObj=@($taskSource.Objects|Where-Object Name -eq $n)[0]
  $taskItems.Add([pscustomobject]@{Name='sales:'+$n;Kind=$taskObj.Type;Description='وابستگی موجود در دیتابیس باران؛ فقط بررسی و خواندن';Required=$true;External=$true;Dependencies=@();Columns=@();Sql=$null})
 }
 Write-Output 'External entries complete.'
 # Existing cancellation schema also owns its sequence and event table.
 $taskCancelSql=[IO.File]::ReadAllText((Join-Path $taskRoot 'TaxWebAppCore8/Models/DBScript/RimaCancellation.sql'),[Text.Encoding]::UTF8)
 foreach($n in @('RimaCancellationSerial','RimaInvoiceCancellation','RimaCancellationEvent')){
  $taskItems.Add([pscustomobject]@{Name=$n;Kind=if($n -eq 'RimaCancellationSerial'){'SO'}else{'U'};Description='ابطال فاکتور ریما';Required=$false;External=$false;Dependencies=@();Columns=@();Sql=$taskCancelSql})
 }
 Write-Output 'Cancellation entries complete.'
 # A required module may rely on a table otherwise only used by a legacy path.
 $taskRequiredNames=[System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
 $taskQueue=[System.Collections.Generic.Queue[string]]::new()
 foreach($item in $taskItems){if($item.Required -and $taskRequiredNames.Add($item.Name)){$taskQueue.Enqueue($item.Name)}}
 Write-Output ('Required queue: '+$taskQueue.Count)
 $taskPass=0
 while($taskQueue.Count -gt 0){
  $taskPass++;if($taskPass -gt 200){throw 'Required traversal exceeded bound.'}
  $taskName=$taskQueue.Dequeue();$taskEntry=@($taskItems|Where-Object Name -eq $taskName)[0]
  foreach($dep in $taskEntry.Dependencies){
   $child=@($taskItems|Where-Object Name -eq $dep);if($child.Count -ne 1){throw "Unknown dependency $dep"}
   if($taskRequiredNames.Add($dep)){$taskQueue.Enqueue($dep)}
  }
 }
 foreach($item in $taskItems){$item.Required=$taskRequiredNames.Contains($item.Name)}
 Write-Output 'Serializing final catalog.'
 [pscustomobject]@{Version=1;Items=$taskItems.ToArray()}|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $taskOut 'Catalog.json') -Encoding UTF8
 Write-Output "Exported $($taskItems.Count) read-only catalog entries; no schema or data was changed."
}finally{$taskConnection.Dispose();$taskSmoConnection.Disconnect()}
& (Join-Path $PSScriptRoot 'Complete-InstallCatalog.ps1')
& (Join-Path $PSScriptRoot 'Add-IndependentWorkflowCatalog.ps1')
