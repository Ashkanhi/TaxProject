param([switch]$Deploy)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskModuleDirectory=$PSScriptRoot
$taskWorkspace=Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$taskScopePath=Join-Path $taskWorkspace 'output/modian-database/scope.json'
$taskScope=Get-Content -LiteralPath $taskScopePath -Raw -Encoding UTF8|ConvertFrom-Json
. (Join-Path $taskWorkspace 'output/database-clone/Copy-RimaDatabaseStructure.ps1') -Mode FunctionsOnly
$taskDestination=$taskScope.NewDatabase
if($sourceDatabase -ne $taskScope.OriginalDatabase -or $builder.DataSource -ne $taskScope.Server -or $taskDestination -eq $sourceDatabase){throw 'Source/target mismatch.'}
$taskDomPath='C:/Program Files (x86)/Microsoft SQL Server Management Studio 19/Common7/IDE/Extensions/Application/Microsoft.SqlServer.TransactSql.ScriptDom.dll'
[void][Reflection.Assembly]::LoadFrom($taskDomPath)
Add-Type -Path (Join-Path $taskModuleDirectory 'ModianSqlRewrite.cs') -ReferencedAssemblies @($taskDomPath,'System.Core')
$taskViews=@('Uv_TaxInvoice','Uv_TissInvoice','UV_TaxSaleInvocie','UV_TaxInfo_BulkSale','UV_TaxInfo','UV_TissInfo','vw_TaxGovermentInvoiceHeaderForShow','vwTaxSendHistory','vwTaxHistory')
$taskProcedures=@('TaxGovermentSaveInvoiceInsert','TaxGovermentSaveInvoiceLogInsert','TaxGovermentInvoiceFinalInsertUpdate','TaxGovermentLastRefrenceId','Usp_TaxCartable_DetailInfo','TaxGovermentGetInvoiceHeaderForSend','TaxGovermentGetInvoiceDetailForSend','Usp_UpdateTaxCartable','TaxGovermentGetListInvoiceHeaderForShow','Usp_TaxInnoGenerator','Usp_UniqueTaxidGenerator')
$taskLocalNames=[string[]]@($taskScope.Tables+$taskViews)
$taskSourceConnection=Open-Database $sourceDatabase
$taskDestinationConnection=$null
try {
    $taskSourceInventory=Get-Inventory $taskSourceConnection
    $taskSnapshotPath=Join-Path $taskModuleDirectory 'source-before.json'
    if(-not(Test-Path -LiteralPath $taskSnapshotPath)){$taskSourceInventory|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $taskSnapshotPath -Encoding UTF8}
    $taskKnown=[string[]]@($taskSourceInventory.Objects|Where-Object {$_.Type.Trim() -in @('U','V','FN','IF','TF','FS')}|ForEach-Object {$_.Name})
    $taskDefinitions=@{};foreach($taskModule in $taskSourceInventory.Modules){$taskDefinitions[$taskModule.Name]=$taskModule.Definition}
    $taskOutputDirectory=Join-Path $taskModuleDirectory 'sql'
    [void](New-Item -ItemType Directory -Path $taskOutputDirectory -Force)
    $taskSourceDirectory=Join-Path $taskModuleDirectory 'original'
    [void](New-Item -ItemType Directory -Path $taskSourceDirectory -Force)
    $taskManifest=[System.Collections.Generic.List[object]]::new()
    $taskScripts=[System.Collections.Generic.List[string]]::new()
    foreach($taskName in @($taskViews+$taskProcedures)) {
        $taskKind=if($taskName -in $taskViews){'VIEW'}else{'PROCEDURE'}
        $taskStatus='Equivalent rewrite; sales objects are read through three-part names and application writes remain local.'
        if($taskDefinitions.ContainsKey($taskName)){
            $taskOriginal=$taskDefinitions[$taskName]
            $taskOriginal|Set-Content -LiteralPath (Join-Path $taskSourceDirectory ($taskName+'.sql')) -Encoding UTF8
        }else{$taskOriginal=$null}
        if($taskName -eq 'vwTaxHistory') {
            $taskSql=@'
CREATE OR ALTER VIEW dbo.vwTaxHistory AS
SELECT TH.InvoiceId,TH.StoreName,TH.CustomerName,TH.InvoiceNumberSt,TH.TotalPrice,
 TH.TotalDiscount,TH.TotalTax,TH.NetPrice,TH.BusinessDate,TH.StoreID,
 ST.fSendState,ST.fListOfErrorCode,ST.fListOfErrorCaption,ST.ReferenceNumber,
 ST.fLastSendDate,CONVERT(nvarchar(36),ST.fInvoiceID) AS fInvoiceID,TH.fID,ST.fTaxID
FROM dbo.TaxHistory TH LEFT JOIN dbo.tTaxHistoryStateParallel ST ON ST.fInvoiceID=TH.InvoiceId;
'@
            $taskStatus='Missing in the source; supplied from the current application model and local history/status tables.'
        }elseif($taskName -eq 'TaxGovermentGetListInvoiceHeaderForShow') {
            $taskSql=@'
CREATE OR ALTER PROCEDURE dbo.TaxGovermentGetListInvoiceHeaderForShow
 @InvoiceType smallint=0,@InvoiceNumberFrom nvarchar(50)='',@InvoiceNumberTo nvarchar(50)='',
 @DateFrom nvarchar(50)='',@DateTo nvarchar(50)='',@Status smallint=0,@JustLast bit=0,
 @CompanyID nvarchar(50)='',@StorID int=0
AS
BEGIN
 SET NOCOUNT ON;
 DECLARE @fromDate date=CASE WHEN @DateFrom='' THEN DATEADD(DAY,-2,GETDATE()) ELSE __SOURCE__.dbo.ConvertToGregorianDate(@DateFrom) END;
 DECLARE @toDate date=CASE WHEN @DateTo='' THEN GETDATE() ELSE __SOURCE__.dbo.ConvertToGregorianDate(@DateTo) END;
 SELECT V.InvoiceId,V.StoreName AS StorName,V.CustomerName,V.InvoiceNumberSt,
  V.TotalPrice,V.TotalDiscount,V.TotalTax,V.NetPrice,V.CreateDate,
  V.fSendState AS SendStat,V.InvoiceDescription
 FROM dbo.vw_TaxGovermentInvoiceHeaderForShow V
 WHERE V.CreateDate BETWEEN @fromDate AND @toDate AND V.fSendState=@Status;
END;
'@
            $taskSql=$taskSql.Replace('__SOURCE__','['+$sourceDatabase.Replace(']',']]')+']')
            $taskStatus='Compatibility repair: the source procedure references removed columns ReferenceNumber/SendStat/StorName; reads the current cartable view without updating state. Retains the old implemented date/status filters; previously unused parameters remain unused.'
        }elseif($taskName -in @('Usp_TaxInnoGenerator','Usp_UniqueTaxidGenerator')) {
            $taskSql=Get-Content -LiteralPath (Join-Path $taskModuleDirectory ($taskName+'.sql')) -Raw
            $taskSql=$taskSql.Replace('__SOURCE__','['+$sourceDatabase.Replace(']',']]')+']')
            $taskStatus='Preview only: reports proposed sales custom-field changes and never writes the original sales database.'
            if($taskName -eq 'Usp_TaxInnoGenerator'){$taskStatus+=' Uses decimal(38,0) because the original int increment overflows with the current source numbers.'}
        }else {
            if(-not $taskOriginal){throw "Source definition missing: $taskName"}
            $taskSql=[ModianSqlRewrite]::Rewrite($taskOriginal,$sourceDatabase,$taskLocalNames,$taskKnown,[string[]]@(),[string[]]@())
            $taskHeader=[regex]::new('(?im)^(\s*)CREATE\s+(?:PROCEDURE|PROC|VIEW)\s+(?:(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)\s*\.\s*)?(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)')
            $taskSql=$taskHeader.Replace($taskSql,('$1CREATE OR ALTER '+$taskKind+' [dbo].['+$taskName+']'),1)
            if($taskName -eq 'Usp_UpdateTaxCartable'){
                $taskRefreshBody=[regex]::Match($taskSql,'(?is)\A.*?\bAS\s+BEGIN\b(?<body>.*)\bEND\s*;?\s*\z')
                if(-not$taskRefreshBody.Success){throw 'Cannot identify the cartable refresh body.'}
                $taskSql=@'
CREATE OR ALTER PROCEDURE dbo.Usp_UpdateTaxCartable AS
BEGIN
 SET XACT_ABORT ON;
 DECLARE @ModianOwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END;
 IF @ModianOwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION ModianCartableRefresh;
 BEGIN TRY
__BODY__
  IF @ModianOwnTransaction=1 COMMIT TRANSACTION;
 END TRY
 BEGIN CATCH
  IF @ModianOwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
  ELSE IF @ModianOwnTransaction=0 AND XACT_STATE()=1 ROLLBACK TRANSACTION ModianCartableRefresh;
  THROW;
 END CATCH
END;
'@
                $taskSql=$taskSql.Replace('__BODY__',$taskRefreshBody.Groups['body'].Value)
                $taskStatus='Target-only atomic refresh. Original successful calculation/status behavior is retained; truncate/insert/update are protected by a transaction or caller savepoint.'
            }
        }
        $taskAudit=[ModianSqlRewrite]::Audit($taskSql)
        if($taskAudit.Executes.Count){throw "Unreviewed EXEC in $taskName"}
        foreach($taskWrite in $taskAudit.Writes){
            $taskWriteTarget=($taskWrite -split ':',2)[1]
            if(-not($taskWriteTarget.StartsWith('#') -or $taskWriteTarget.StartsWith('@') -or $taskWriteTarget -in $taskScope.Tables)){throw "Unapproved write in ${taskName}: $taskWrite"}
        }
        $taskSqlPath=Join-Path $taskOutputDirectory ($taskName+'.sql')
        $taskSql|Set-Content -LiteralPath $taskSqlPath -Encoding UTF8
        $taskScripts.Add($taskSql)
        $taskManifest.Add([pscustomobject]@{Name=$taskName;Kind=$taskKind;Status=$taskStatus;Writes=@($taskAudit.Writes);ExternalReads=@($taskAudit.ExternalReads);File=$taskSqlPath})
    }
    $taskManifest|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $taskModuleDirectory 'module-manifest.json') -Encoding UTF8
    # One guarded batch. Every DDL statement is explicitly executed in the target
    # database, so a failed USE/GO sequence can never fall through into the source.
    $taskQualifiedExecutor='['+$taskDestination.Replace(']',']]')+'].[sys].[sp_executesql]'
    $taskInstall=[System.Collections.Generic.List[string]]::new()
    $taskInstall.Add("SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;")
    $taskInstall.Add("IF @@TRANCOUNT<>0 THROW 51000,'Run outside any existing transaction.',1;")
    $taskInstall.Add("IF DB_ID(N'$($taskDestination.Replace("'","''"))') IS NULL THROW 51000,'The Modian target database does not exist.',1;")
    $taskInstall.Add("IF DB_ID(N'$($taskDestination.Replace("'","''"))')=DB_ID(N'$($sourceDatabase.Replace("'","''"))') THROW 51000,'Source and target must differ.',1;")
    $taskInstall.Add('BEGIN TRY')
    $taskInstall.Add(' BEGIN TRANSACTION;')
    foreach($taskSql in $taskScripts){$taskInstall.Add(" EXEC $taskQualifiedExecutor N'$($taskSql.Replace("'","''"))';")}
    $taskInstall.Add(' COMMIT TRANSACTION;')
    $taskInstall.Add('END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;')
    ($taskInstall -join "`r`n")|Set-Content -LiteralPath (Join-Path $taskModuleDirectory 'Install-Modian-Modules.sql') -Encoding UTF8
    if($Deploy) {
        $taskDestinationConnection=Open-Database $taskDestination
        $taskDatabaseName=@(Read-Rows $taskDestinationConnection 'SELECT DB_NAME() AS Name')[0].Name
        if($taskDatabaseName -cne $taskScope.NewDatabase){throw 'Wrong deployment target.'}
        $taskExistingTables=@(Read-Rows $taskDestinationConnection 'SELECT name AS Name FROM sys.tables WHERE is_ms_shipped=0 ORDER BY name'|ForEach-Object {$_.Name})
        if((($taskExistingTables|Sort-Object)-join '|') -cne (($taskScope.Tables|Sort-Object)-join '|')){throw 'The target table scope changed.'}
        $taskTransaction=$taskDestinationConnection.BeginTransaction()
        try {
            Invoke-TargetBatch $taskDestinationConnection 'SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;' $taskTransaction
            for($i=0;$i -lt $taskScripts.Count;$i++){
                try{Invoke-TargetBatch $taskDestinationConnection $taskScripts[$i] $taskTransaction}
                catch{throw "Deployment failed for $($taskManifest[$i].Name): $($_.Exception.Message)"}
            }
            $taskTransaction.Commit()
        }catch{$taskTransaction.Rollback();throw}finally{$taskTransaction.Dispose()}
        $taskScope.Procedures=$taskProcedures
        $taskScope.Views=$taskViews
        $taskScope.SalesReadingModules='New Modian views/procedures read the original sales objects through explicit three-part names. Sales-writing generators are preview-only.'
        $taskScope|ConvertTo-Json -Depth 10|Set-Content -LiteralPath $taskScopePath -Encoding UTF8
        Write-Output "Deployed $($taskViews.Count) views and $($taskProcedures.Count) procedures in [$taskDestination]."
    }else{Write-Output "Prepared $($taskScripts.Count) audited modules; no database changes applied."}
}finally{
    $taskSourceConnection.Dispose()
    if($taskDestinationConnection){$taskDestinationConnection.Dispose()}
}
