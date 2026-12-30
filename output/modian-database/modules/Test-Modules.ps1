$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskTestDirectory=$PSScriptRoot
$taskWorkspace=Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$taskScope=Get-Content -LiteralPath (Join-Path $taskWorkspace 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
. (Join-Path $taskWorkspace 'output/database-clone/Copy-RimaDatabaseStructure.ps1') -Mode FunctionsOnly
$taskDomPath='C:/Program Files (x86)/Microsoft SQL Server Management Studio 19/Common7/IDE/Extensions/Application/Microsoft.SqlServer.TransactSql.ScriptDom.dll'
[void][Reflection.Assembly]::LoadFrom($taskDomPath)
Add-Type -Path (Join-Path $taskTestDirectory 'ModianSqlRewrite.cs') -ReferencedAssemblies @($taskDomPath,'System.Core')
$taskSourceConnection=Open-Database $sourceDatabase
$taskTargetConnection=Open-Database $taskScope.NewDatabase
$taskSourceName='['+$sourceDatabase.Replace(']',']]')+']'
$taskTransaction=$null
$taskResults=[System.Collections.Generic.List[object]]::new()
$taskNotes=[System.Collections.Generic.List[string]]::new()
$taskInitialRows=@()

function Add-TaskResult([string]$name,[bool]$passed,$detail){
    $script:taskResults.Add([pscustomobject]@{Name=$name;Passed=$passed;Detail=$detail})
    Write-Output ($(if($passed){'PASS '}else{'FAIL '})+$name)
}
function Get-TaskResults([string]$sql,$parameters=@{},$connection=$taskTargetConnection,$transaction=$taskTransaction,[string[]]$ignoreValues=@()){
    $command=$connection.CreateCommand();$command.CommandTimeout=90;$command.CommandText=$sql
    if($transaction){$command.Transaction=$transaction}
    foreach($name in $parameters.Keys){[void]$command.Parameters.AddWithValue($name,$parameters[$name])}
    $reader=$null
    try{
        $reader=$command.ExecuteReader();$sets=[System.Collections.Generic.List[object]]::new()
        do{
            if($reader.FieldCount -eq 0){continue}
            $schemaTable=$reader.GetSchemaTable();$schema=[System.Collections.Generic.List[object]]::new()
            for($i=0;$i -lt $reader.FieldCount;$i++){
                $s=$schemaTable.Rows[$i]
                $schema.Add([pscustomobject]@{Name=$reader.GetName($i);Type=$reader.GetDataTypeName($i);Size=$s.ColumnSize;Precision=$s.NumericPrecision;Scale=$s.NumericScale})
            }
            $rows=[System.Collections.Generic.List[string]]::new()
            while($reader.Read()){
                $cells=[System.Collections.Generic.List[string]]::new()
                for($i=0;$i -lt $reader.FieldCount;$i++){
                    if($reader.GetName($i) -in $ignoreValues){$cells.Add('IGNORED-VOLATILE');continue}
                    if($reader.IsDBNull($i)){$cells.Add('NULL');continue}
                    $value=$reader.GetValue($i)
                    if($value -is [DateTime]){$text=$value.ToString('o',[Globalization.CultureInfo]::InvariantCulture)}
                    elseif($value -is [decimal]){$text=$value.ToString('G29',[Globalization.CultureInfo]::InvariantCulture)}
                    elseif($value -is [byte[]]){$text=[Convert]::ToBase64String($value)}
                    elseif($value -is [double] -or $value -is [single]){$text=$value.ToString('R',[Globalization.CultureInfo]::InvariantCulture)}
                    else{$text=[Convert]::ToString($value,[Globalization.CultureInfo]::InvariantCulture)}
                    $cells.Add($value.GetType().FullName+':'+$text.Length+':'+$text)
                }
                $rows.Add(($cells -join [char]31))
            }
            $sets.Add([pscustomobject]@{Schema=@($schema.ToArray());Rows=@($rows.ToArray()|Sort-Object -CaseSensitive);Count=$rows.Count})
        }while($reader.NextResult())
        return [pscustomobject]@{Sets=@($sets.ToArray())}
    }finally{if($reader){$reader.Dispose()};$command.Dispose()}
}
function Compare-TaskResult([string]$name,$expected,$actual){
    $equal=($expected.Sets.Count -eq $actual.Sets.Count);$details=[System.Collections.Generic.List[object]]::new()
    for($i=0;$i -lt [Math]::Min($expected.Sets.Count,$actual.Sets.Count);$i++){
        $schemaEqual=(($expected.Sets[$i].Schema|ConvertTo-Json -Compress) -ceq ($actual.Sets[$i].Schema|ConvertTo-Json -Compress))
        $rowsEqual=(($expected.Sets[$i].Rows|ConvertTo-Json -Compress) -ceq ($actual.Sets[$i].Rows|ConvertTo-Json -Compress))
        if(-not($schemaEqual -and $rowsEqual)){$equal=$false}
        $details.Add([pscustomobject]@{ResultSet=$i+1;ExpectedRows=$expected.Sets[$i].Count;ActualRows=$actual.Sets[$i].Count;SchemaEqual=$schemaEqual;ValuesEqual=$rowsEqual})
        if(-not$schemaEqual){
            [pscustomobject]@{Expected=$expected.Sets[$i].Schema;Actual=$actual.Sets[$i].Schema}|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $script:taskTestDirectory (($name -replace '[^A-Za-z0-9_-]','_')+'-schema-diff.json')) -Encoding UTF8
        }
    }
    Add-TaskResult $name $equal @($details.ToArray())
}
function Get-TaskClone([string]$name,[bool]$originalReads,[string[]]$overrideNames=@(),[string[]]$overrideTargets=@()){
    $sourcePath=if($originalReads){Join-Path $taskTestDirectory ('original/'+$name+'.sql')}else{Join-Path $taskTestDirectory ('sql/'+$name+'.sql')}
    $sql=Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8
    $localNames=if($originalReads){[string[]]@($taskScope.Tables)}else{[string[]]@($taskScope.Tables+$taskScope.Views)}
    $sql=[ModianSqlRewrite]::Rewrite($sql,$sourceDatabase,$localNames,$taskKnownNames,$overrideNames,$overrideTargets)
    $prefix=if($originalReads){'Reference_'}else{'Candidate_'}
    $cloneName=$prefix+$name
    $regex=[regex]::new('(?im)^(\s*)CREATE(?:\s+OR\s+ALTER)?\s+(?:PROCEDURE|PROC)\s+(?:(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)\s*\.\s*)?(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)')
    $sql=$regex.Replace($sql,('$1CREATE PROCEDURE [__ModianCompare].['+$cloneName+']'),1)
    Invoke-TargetBatch $taskTargetConnection $sql $taskTransaction
    return '[__ModianCompare].['+$cloneName+']'
}
function Copy-TaskFixture([string]$table,[string]$where){
    $columns=@($taskSourceInventory.Columns|Where-Object {$_.Schema -eq 'dbo' -and $_.Object -eq $table -and -not $_.IsComputed})
    $columnList=($columns|ForEach-Object {'['+$_.Name.Replace(']',']]')+']'})-join ','
    $hasIdentity=@($columns|Where-Object {$_.IsIdentity}).Count -gt 0
    $sql=if($hasIdentity){"SET IDENTITY_INSERT dbo.[$table] ON;"}else{''}
    $sql+="INSERT dbo.[$table] ($columnList) SELECT $columnList FROM $taskSourceName.dbo.[$table] WHERE $where;"
    if($hasIdentity){$sql+="SET IDENTITY_INSERT dbo.[$table] OFF;"}
    Invoke-TargetBatch $taskTargetConnection $sql $taskTransaction
}
try{
    if(@(Read-Rows $taskTargetConnection 'SELECT DB_NAME() AS Name')[0].Name -cne $taskScope.NewDatabase){throw 'Wrong test target.'}
    $taskInitialRows=@(Read-Rows $taskTargetConnection 'SELECT t.name AS Name,SUM(p.rows) AS Rows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id AND p.index_id IN(0,1) WHERE t.is_ms_shipped=0 GROUP BY t.name ORDER BY t.name')
    if(@($taskInitialRows|Where-Object {$_.Rows -ne 0}).Count){throw 'Tests require the new database tables to be empty; existing data will not be overwritten.'}
    $taskSourceInventory=Get-Inventory $taskSourceConnection
    $taskSourceRowsBefore=@(Read-Rows $taskSourceConnection 'SELECT t.name AS Name,SUM(p.rows) AS Rows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id AND p.index_id IN(0,1) WHERE t.is_ms_shipped=0 GROUP BY t.name ORDER BY t.name')
    $taskKnownNames=[string[]]@($taskSourceInventory.Objects|Where-Object {$_.Type.Trim() -in @('U','V','FN','IF','TF','FS')}|ForEach-Object {$_.Name})
    $taskSales=@(Read-Rows $taskSourceConnection @'
SELECT TOP(3) S.InvoiceID,S.BookerStoreID,S.BookerWorkstationID,S.InvoiceTypeID
FROM (SELECT TOP(50) InvoiceId,fID FROM dbo.TaxHistory ORDER BY fID DESC) H
JOIN dbo.SaleInvoice S ON S.InvoiceID=H.InvoiceId ORDER BY H.fID DESC
'@)
    $taskReturns=@(Read-Rows $taskSourceConnection "SELECT TOP(1) S.InvoiceID,S.BookerStoreID,S.BookerWorkstationID,S.InvoiceTypeID FROM dbo.SaleInvoice S WHERE S.InvoiceTypeID IS NOT NULL AND S.InvoiceID<>'00000000-0000-0000-0000-000000000000' AND S.BusinessDate>'2024-03-20' AND EXISTS(SELECT 1 FROM dbo.SaleInvoiceLineItem L WHERE L.InvoiceID=S.InvoiceID)")
    $taskBulk=@(Read-Rows $taskSourceConnection 'SELECT DISTINCT TOP(1) DocumentID AS InvoiceID,BookerStoreID,BookerWorkstationID FROM dbo.UV_TaxInfo_BulkSale')
    $taskSamples=[System.Collections.Generic.List[object]]::new()
    foreach($sample in $taskSales){$taskSamples.Add([pscustomobject]@{Case='Sale';Id=[Guid]$sample.InvoiceID;Store=[int]$sample.BookerStoreID;Workstation=[int]$sample.BookerWorkstationID})}
    foreach($sample in $taskReturns){$taskSamples.Add([pscustomobject]@{Case='Return';Id=[Guid]$sample.InvoiceID;Store=[int]$sample.BookerStoreID;Workstation=[int]$sample.BookerWorkstationID})}
    foreach($sample in $taskBulk){$taskSamples.Add([pscustomobject]@{Case='Bulk';Id=[Guid]$sample.InvoiceID;Store=[int]$sample.BookerStoreID;Workstation=[int]$sample.BookerWorkstationID})}
    $taskSamples.Add([pscustomobject]@{Case='Missing';Id=[Guid]'00000000-0000-4000-8000-000000000001';Store=1;Workstation=1})
    $taskSamples.ToArray()|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $taskTestDirectory 'samples.json') -Encoding UTF8
    $taskIdList=($taskSamples|ForEach-Object {"CONVERT(uniqueidentifier,'$($_.Id)')"})-join ','
    $taskTransaction=$taskTargetConnection.BeginTransaction()
    Invoke-TargetBatch $taskTargetConnection 'SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON; SET XACT_ABORT OFF;' $taskTransaction
    Copy-TaskFixture 'OmidTaxUnitMapping' '1=1'
    Copy-TaskFixture 'TaxHistory' "InvoiceId IN($taskIdList)"
    Copy-TaskFixture 'tTaxHistoryStateParallel' "fInvoiceID IN($taskIdList)"
    Copy-TaskFixture 'TaxGovermentInvoiceInfo' "InvoiceId IN($taskIdList)"
    Copy-TaskFixture 'TaxGovermentInvoiceFinal' "TRY_CONVERT(uniqueidentifier,InvoiceId) IN($taskIdList)"
    Invoke-TargetBatch $taskTargetConnection 'CREATE SCHEMA [__ModianCompare];' $taskTransaction
    $taskReferenceDetail=Get-TaskClone 'TaxGovermentGetInvoiceDetailForSend' $true
    foreach($taskName in @('Usp_TaxCartable_DetailInfo','TaxGovermentGetInvoiceHeaderForSend')){
        $taskOriginal=Get-Content -LiteralPath (Join-Path $taskTestDirectory ('original/'+$taskName+'.sql')) -Raw -Encoding UTF8
        $taskAudit=[ModianSqlRewrite]::Audit($taskOriginal)
        if($taskAudit.Executes.Count -or @($taskAudit.Writes|Where-Object {($_ -split ':',2)[1] -notlike '#*'}).Count){throw "Original procedure is not read-only: $taskName"}
    }
    foreach($sample in $taskSamples){
        $parameters=@{'@Id'=$sample.Id;'@Store'=$sample.Store;'@Workstation'=$sample.Workstation}
        $expected=Get-TaskResults "EXEC $taskSourceName.dbo.Usp_TaxCartable_DetailInfo @InvoiceID=@Id,@BookerStoreID=@Store,@BookerWorkstationID=@Workstation" $parameters
        $actual=Get-TaskResults 'EXEC dbo.Usp_TaxCartable_DetailInfo @InvoiceID=@Id,@BookerStoreID=@Store,@BookerWorkstationID=@Workstation' $parameters
        Compare-TaskResult ('Detail/'+$sample.Case+'/'+$sample.Id) $expected $actual
        foreach($taskTisMode in @(0,1)){
            $parameters=@{'@Id'=$sample.Id.ToString();'@Mode'=$taskTisMode}
            $expected=Get-TaskResults "EXEC $taskSourceName.dbo.TaxGovermentGetInvoiceHeaderForSend @InvoiceType=0,@InvoiceId=@Id,@IsForTis=@Mode" $parameters
            $actual=Get-TaskResults 'EXEC dbo.TaxGovermentGetInvoiceHeaderForSend @InvoiceType=0,@InvoiceId=@Id,@IsForTis=@Mode' $parameters
            Compare-TaskResult ('Header/'+$sample.Case+'/'+$taskTisMode+'/'+$sample.Id) $expected $actual
            $taskTransaction.Save('DetailLogCase')
            $expected=Get-TaskResults "EXEC $taskReferenceDetail @InvoiceID=@Id,@IsReturn=0,@IsForTis=@Mode" $parameters -ignoreValues @('Date')
            $taskTransaction.Rollback('DetailLogCase')
            $taskTransaction.Save('DetailLogCase')
            $actual=Get-TaskResults 'EXEC dbo.TaxGovermentGetInvoiceDetailForSend @InvoiceID=@Id,@IsReturn=0,@IsForTis=@Mode' $parameters -ignoreValues @('Date')
            $taskTransaction.Rollback('DetailLogCase')
            Compare-TaskResult ('DetailWithLog/'+$sample.Case+'/'+$taskTisMode+'/'+$sample.Id) $expected $actual
        }
    }
    foreach($taskView in $taskScope.Views){
        if($taskView -eq 'vwTaxHistory'){
            $expected=Get-TaskResults "SELECT TH.InvoiceId,TH.StoreName,TH.CustomerName,TH.InvoiceNumberSt,TH.TotalPrice,TH.TotalDiscount,TH.TotalTax,TH.NetPrice,TH.BusinessDate,TH.StoreID,ST.fSendState,ST.fListOfErrorCode,ST.fListOfErrorCaption,ST.ReferenceNumber,ST.fLastSendDate,CONVERT(nvarchar(36),ST.fInvoiceID) AS fInvoiceID,TH.fID,ST.fTaxID FROM $taskSourceName.dbo.TaxHistory TH LEFT JOIN $taskSourceName.dbo.tTaxHistoryStateParallel ST ON ST.fInvoiceID=TH.InvoiceId WHERE TH.InvoiceId IN($taskIdList)"
            $actual=Get-TaskResults 'SELECT * FROM dbo.vwTaxHistory'
            Compare-TaskResult 'View/vwTaxHistory/reference projection (source view missing)' $expected $actual
            continue
        }
        if($taskView -eq 'UV_TaxInfo_BulkSale'){$taskFilter="DocumentID IN($taskIdList)"}else{$taskFilter="InvoiceID IN($taskIdList)"}
        $expected=Get-TaskResults "SELECT * FROM $taskSourceName.dbo.[$taskView] WHERE $taskFilter"
        $actual=Get-TaskResults "SELECT * FROM dbo.[$taskView] WHERE $taskFilter"
        Compare-TaskResult ('View/'+$taskView) $expected $actual
    }

    # Compare both refresh definitions against the same bounded input in temporary
    # tables. Neither version runs against or truncates the original database.
    Invoke-TargetBatch $taskTargetConnection @"
SELECT * INTO #CompareLines FROM $taskSourceName.dbo.UV_TissInfo WHERE InvoiceID IN($taskIdList);
SELECT * INTO #CompareStore FROM $taskSourceName.dbo.Store WHERE StoreID IN(SELECT DISTINCT BookerStoreID FROM #CompareLines);
SELECT TOP(0) * INTO #CompareHistory FROM dbo.TaxHistory;
SELECT TOP(0) * INTO #CompareState FROM dbo.tTaxHistoryStateParallel;
SELECT * INTO #CompareFinal FROM dbo.TaxGovermentInvoiceFinal;
"@ $taskTransaction
    $overrides=[string[]]@('UV_TissInfo','Store','TaxHistory','tTaxHistoryStateParallel','TaxGovermentInvoiceFinal')
    $targets=[string[]]@('#CompareLines','#CompareStore','#CompareHistory','#CompareState','#CompareFinal')
    $referenceRefresh=Get-TaskClone 'Usp_UpdateTaxCartable' $true $overrides $targets
    $candidateRefresh=Get-TaskClone 'Usp_UpdateTaxCartable' $false $overrides $targets
    $readRefresh='SELECT * FROM #CompareHistory;SELECT * FROM #CompareState;'
    [void](Get-TaskResults "EXEC $referenceRefresh")
    $expected=Get-TaskResults $readRefresh
    Invoke-TargetBatch $taskTargetConnection 'TRUNCATE TABLE #CompareHistory;TRUNCATE TABLE #CompareState;' $taskTransaction
    [void](Get-TaskResults "EXEC $candidateRefresh")
    $actual=Get-TaskResults $readRefresh
    Compare-TaskResult 'Refresh/reference and candidate with bounded temporary input' $expected $actual

    # Existing logging procedures are compared with isolated copies of their
    # original definitions, using identical new-database fixtures and rollback.
    $taskSyntheticId=[Guid]'00000000-0000-4000-8000-000000000777'
    foreach($taskName in @('TaxGovermentSaveInvoiceInsert','TaxGovermentSaveInvoiceLogInsert','TaxGovermentInvoiceFinalInsertUpdate','TaxGovermentLastRefrenceId')){
        $taskReference=Get-TaskClone $taskName $true
        $params=@{'@Id'=$taskSyntheticId;'@Ref'='MODIAN-COMPARE-ONLY'}
        $call=switch($taskName){
            'TaxGovermentSaveInvoiceInsert'{"@InvoiceId=@Id,@ReferenceNumber=@Ref,@Status=N'Sent',@InvoiceUniqueId=N'test-tax-id',@UId=N'test-uid'"}
            'TaxGovermentSaveInvoiceLogInsert'{"@ReferenceNumber=@Ref,@Status=N'Sent',@UId=N'test-uid',@Data=N'{}',@PacketType=N'test'"}
            'TaxGovermentInvoiceFinalInsertUpdate'{"@InvoiceId=@Id,@LastStatus=N'SUCCESS',@Done=1,@TaxId=N'test-tax-id',@LastRefrenceId=@Ref,@Cancel=0"}
            default {''}
        }
        $capture=switch($taskName){
            'TaxGovermentSaveInvoiceInsert'{"SELECT InvoiceId,ReferenceNumber,Status,InvoiceUniqueId,UId,IsReturn,Done FROM dbo.TaxGovermentInvoiceInfo WHERE InvoiceId=@Id"}
            'TaxGovermentSaveInvoiceLogInsert'{"SELECT RefrenceId,Status,UId,Json,PacketType FROM dbo.TaxGovermentSendLog WHERE RefrenceId=@Ref"}
            'TaxGovermentInvoiceFinalInsertUpdate'{"SELECT InvoiceId,LastStatus,Done,TaxId,LastRefrenceId FROM dbo.TaxGovermentInvoiceFinal WHERE InvoiceId=CONVERT(nvarchar(50),@Id)"}
            default {''}
        }
        $taskTransaction.Save('LogProcedureCase')
        Invoke-TargetBatch $taskTargetConnection "INSERT dbo.TaxGovermentInvoiceInfo(InvoiceId,ReferenceNumber,Status) VALUES('$taskSyntheticId',N'MODIAN-COMPARE-ONLY',N'fixture');" $taskTransaction
        if($taskName -eq 'TaxGovermentLastRefrenceId'){
            Invoke-TargetBatch $taskTargetConnection "DELETE FROM dbo.TaxGovermentInvoiceFinal;INSERT dbo.TaxGovermentSettingInfo(StoreId,PrivateKey,ResponseCheckerTimeInSec) VALUES(0,N'comparison-only',30);INSERT dbo.TaxGovermentInvoiceFinal(InvoiceId,LastStatus,LastRefrenceId,LastResponseCheckTime) VALUES(N'$taskSyntheticId',N'pending',N'MODIAN-PENDING-ONLY',DATEADD(MINUTE,-5,GETDATE()));" $taskTransaction
        }
        $expected=Get-TaskResults "EXEC $taskReference $call;$capture" $params
        $taskTransaction.Rollback('LogProcedureCase')
        $taskTransaction.Save('LogProcedureCase')
        Invoke-TargetBatch $taskTargetConnection "INSERT dbo.TaxGovermentInvoiceInfo(InvoiceId,ReferenceNumber,Status) VALUES('$taskSyntheticId',N'MODIAN-COMPARE-ONLY',N'fixture');" $taskTransaction
        if($taskName -eq 'TaxGovermentLastRefrenceId'){
            Invoke-TargetBatch $taskTargetConnection "DELETE FROM dbo.TaxGovermentInvoiceFinal;INSERT dbo.TaxGovermentSettingInfo(StoreId,PrivateKey,ResponseCheckerTimeInSec) VALUES(0,N'comparison-only',30);INSERT dbo.TaxGovermentInvoiceFinal(InvoiceId,LastStatus,LastRefrenceId,LastResponseCheckTime) VALUES(N'$taskSyntheticId',N'pending',N'MODIAN-PENDING-ONLY',DATEADD(MINUTE,-5,GETDATE()));" $taskTransaction
        }
        $actual=Get-TaskResults "EXEC dbo.[$taskName] $call;$capture" $params
        $taskTransaction.Rollback('LogProcedureCase')
        Compare-TaskResult ('WriteProcedure/'+$taskName) $expected $actual
    }
    # The source legacy cartable procedure is already unbindable. Compare the
    # repaired procedure to an explicit current-view projection, not to an
    # execution that would update the original source tables.
    $dates=@(Read-Rows $taskSourceConnection "SELECT dbo.ConvertToJalaliDate(MIN(BusinessDate)) AS DateFrom,dbo.ConvertToJalaliDate(MAX(BusinessDate)) AS DateTo FROM dbo.TaxHistory WHERE InvoiceId IN($taskIdList)")[0]
    foreach($status in @(1,2,3,4)){
        $params=@{'@From'=[string]$dates.DateFrom;'@To'=[string]$dates.DateTo;'@Status'=$status}
        $expected=Get-TaskResults "SELECT InvoiceId,StoreName AS StorName,CustomerName,InvoiceNumberSt,TotalPrice,TotalDiscount,TotalTax,NetPrice,CreateDate,fSendState AS SendStat,InvoiceDescription FROM dbo.vw_TaxGovermentInvoiceHeaderForShow WHERE CreateDate BETWEEN CONVERT(date,$taskSourceName.dbo.ConvertToGregorianDate(@From)) AND CONVERT(date,$taskSourceName.dbo.ConvertToGregorianDate(@To)) AND fSendState=@Status" $params
        $actual=Get-TaskResults 'EXEC dbo.TaxGovermentGetListInvoiceHeaderForShow @DateFrom=@From,@DateTo=@To,@Status=@Status' $params
        Compare-TaskResult ('LegacyCartable/repaired projection/status '+$status) $expected $actual
    }
    $taskNotes.Add('The original legacy cartable procedure uses missing TaxHistory columns; it was not executed or altered. Its new compatibility version was checked against a current-view projection.')
    $taskNotes.Add('vwTaxHistory is absent in the original database; the added view was compared with the equivalent read-only source-table projection.')
    foreach($taskName in @('Usp_TaxInnoGenerator','Usp_UniqueTaxidGenerator')){
        $taskPreview=Get-TaskResults "EXEC dbo.[$taskName] @MaxRows=10"
        Add-TaskResult ('Preview/'+$taskName+'/returns a plan') ($taskPreview.Sets.Count -eq 1) ([pscustomobject]@{Rows=$taskPreview.Sets[0].Count;Writes=0})
        $blocked=$false
        try{[void](Get-TaskResults "EXEC dbo.[$taskName] @PreviewOnly=0")}catch{if($_.Exception.Message -like '*only previews changes*'){$blocked=$true}else{throw}}
        Add-TaskResult ('Preview/'+$taskName+'/apply blocked') $blocked 'The original sales tables are never updated.'
    }
    $taskPreviewInvoice=@(Read-Rows $taskSourceConnection "SELECT TOP(1) InvoiceID FROM dbo.SaleInvoiceCustomField WHERE IrtaxID IS NULL AND InvoiceID IN($taskIdList)")
    if(-not$taskPreviewInvoice.Count){throw 'No eligible real invoice was available for the latest-tax-id preview test.'}
    $taskPreviewId=[Guid]$taskPreviewInvoice[0].InvoiceID
    $taskTransaction.Save('PositivePreviewCase')
    Invoke-TargetBatch $taskTargetConnection "INSERT dbo.TaxGovermentInvoiceInfo(InvoiceId,InvoiceUniqueId,SendDate) VALUES('$taskPreviewId',N'COMPARE-OLDER',DATEADD(DAY,1,GETDATE())),('$taskPreviewId',N'COMPARE-LATEST',DATEADD(DAY,2,GETDATE()));" $taskTransaction
    $params=@{'@Id'=$taskPreviewId}
    $expected=Get-TaskResults "SELECT @Id AS InvoiceId,S.IrtaxID AS CurrentIrtaxID,CONVERT(nvarchar(50),N'COMPARE-LATEST') AS ProposedIrtaxID,CONVERT(bit,0) AS NeedsCustomFieldInsert FROM $taskSourceName.dbo.SaleInvoiceCustomField S WHERE S.InvoiceID=@Id AND S.IrtaxID IS NULL" $params
    $actual=Get-TaskResults 'EXEC dbo.Usp_UniqueTaxidGenerator @InvoiceID=@Id,@MaxRows=10' $params
    Compare-TaskResult 'Preview/latest tax id matches the newest local submission' $expected $actual
    $taskTransaction.Rollback('PositivePreviewCase')
    $taskLegacyOverflow=$false
    try{[void](Get-TaskResults "SELECT TOP(1) TaxInnoNumber+1 AS LegacyNextNumber FROM $taskSourceName.dbo.SaleInvoiceCustomField ORDER BY TaxInnoNumber DESC")}
    catch{if($_.Exception.Message -match 'overflow'){$taskLegacyOverflow=$true}else{throw}}
    Add-TaskResult 'Legacy invoice-number overflow documented with a read-only expression' $taskLegacyOverflow 'The original generator was never executed. Its int arithmetic cannot hold the current highest number.'
    $taskNotes.Add('The original invoice-number generator overflows int with current data (maximum is above 2,147,483,647). The new read-only preview uses decimal(38,0); write-back remains disabled.')
    $taskNotes.Add('Result rows are compared as multisets. Only the legacy detail-log result Date=GETDATE() is excluded from value comparison; its schema remains compared.')
}catch{
    $taskNotes.Add('Execution stopped: '+$_.Exception.Message)
    Add-TaskResult 'Test harness completed' $false $_.Exception.Message
}finally{
    if($taskTransaction){try{$taskTransaction.Rollback()}finally{$taskTransaction.Dispose()}}
    try{
        $taskFinalRows=@(Read-Rows $taskTargetConnection 'SELECT t.name AS Name,SUM(p.rows) AS Rows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id AND p.index_id IN(0,1) WHERE t.is_ms_shipped=0 GROUP BY t.name ORDER BY t.name')
        $taskEmpty=@($taskFinalRows|Where-Object {$_.Rows -ne 0}).Count -eq 0
        Add-TaskResult 'All temporary fixture rows rolled back' $taskEmpty ([pscustomobject]@{Tables=$taskFinalRows.Count;Rows=($taskFinalRows|Measure-Object -Property Rows -Sum).Sum})
        if($taskEmpty -and $taskInitialRows.Count -eq 20){
            foreach($taskTable in $taskScope.Tables){Invoke-TargetBatch $taskTargetConnection ('TRUNCATE TABLE dbo.['+$taskTable.Replace(']',']]')+'];')}
        }
        $taskAfterSource=Get-Inventory $taskSourceConnection
        $taskBeforeSource=Get-Content -LiteralPath (Join-Path $taskTestDirectory 'source-before.json') -Raw -Encoding UTF8|ConvertFrom-Json
        $taskSourceUnchanged=$true
        foreach($key in $taskAfterSource.Keys){if(($taskAfterSource[$key]|ConvertTo-Json -Depth 12 -Compress) -cne ($taskBeforeSource.$key|ConvertTo-Json -Depth 12 -Compress)){$taskSourceUnchanged=$false}}
        Add-TaskResult 'Original database schema unchanged' $taskSourceUnchanged 'Full object, column, index, module, constraint and assembly inventory compared.'
        $taskSourceRowsAfter=@(Read-Rows $taskSourceConnection 'SELECT t.name AS Name,SUM(p.rows) AS Rows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id AND p.index_id IN(0,1) WHERE t.is_ms_shipped=0 GROUP BY t.name ORDER BY t.name')
        Add-TaskResult 'Original database row counts unchanged' (($taskSourceRowsBefore|ConvertTo-Json -Compress) -ceq ($taskSourceRowsAfter|ConvertTo-Json -Compress)) 'All original user-table row counts compared; only read-only original routines were executed.'
        $taskApplicationBefore=Get-Content -LiteralPath (Join-Path $taskTestDirectory 'application-before.json') -Raw -Encoding UTF8|ConvertFrom-Json
        $taskChangedFiles=@(foreach($file in $taskApplicationBefore){if((Get-FileHash -LiteralPath (Join-Path $taskWorkspace $file.Path) -Algorithm SHA256).Hash -ne $file.Hash){$file.Path}})
        Add-TaskResult 'Application code and configuration unchanged' ($taskChangedFiles.Count -eq 0) ([pscustomobject]@{Files=$taskApplicationBefore.Count;Changed=$taskChangedFiles})
        $taskExtraTables=@($taskFinalRows|Where-Object {$_.Name -notin $taskScope.Tables})
        Add-TaskResult 'Only the 20 Modian-owned tables exist' ($taskFinalRows.Count -eq 20 -and $taskExtraTables.Count -eq 0) @($taskExtraTables)
    }catch{Add-TaskResult 'Final verification completed' $false $_.Exception.Message}
    $taskSourceConnection.Dispose();$taskTargetConnection.Dispose()
    $taskReport=[ordered]@{OriginalDatabase=$sourceDatabase;NewDatabase=$taskScope.NewDatabase;Tests=@($taskResults.ToArray());Passed=@($taskResults|Where-Object {$_.Passed}).Count;Failed=@($taskResults|Where-Object {-not $_.Passed}).Count;Notes=@($taskNotes.ToArray());CheckedAt=[DateTime]::UtcNow.ToString('o')}
    $taskReport|ConvertTo-Json -Depth 14|Set-Content -LiteralPath (Join-Path $taskTestDirectory 'comparison-report.json') -Encoding UTF8
    Write-Output ("Completed: "+$taskReport.Passed+' passed, '+$taskReport.Failed+' failed.')
}
if(@($taskResults|Where-Object {-not $_.Passed}).Count){exit 1}
