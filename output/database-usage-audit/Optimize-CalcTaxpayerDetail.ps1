$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskDatabase='Taxpayers_ِDB'
$taskFolder=Join-Path $PSScriptRoot ('calc-detail-optimization-'+(Get-Date -Format 'yyyyMMdd-HHmmss'))
[void](New-Item -ItemType Directory -Path $taskFolder)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'catalog.json') -Destination (Join-Path $taskFolder 'catalog-before.json')
$taskSql=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Uv_CalcTaxpayer_Detail.sql') -Raw -Encoding UTF8
$taskSql|Set-Content -LiteralPath (Join-Path $taskFolder 'new-view.sql') -Encoding UTF8
$taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new([string]$taskConfig.ConnectionStrings.TaxConfiguration)
$taskBuilder['Initial Catalog']=$taskDatabase
$taskBuilder['Application Name']='Codex authorized calc-detail view optimization'
$taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
$taskTransaction=$null
function New-TaskCommand([string]$sql) {
    $taskCmd=$taskConnection.CreateCommand();$taskCmd.CommandTimeout=180;$taskCmd.CommandText=$sql
    if($null -ne $taskTransaction){$taskCmd.Transaction=$taskTransaction}
    return $taskCmd
}
function Read-TaskRows([string]$sql) {
    $taskCmd=New-TaskCommand $sql;$taskReader=$taskCmd.ExecuteReader()
    try {while($taskReader.Read()) {
        $taskRecord=[ordered]@{}
        for($taskIndex=0;$taskIndex -lt $taskReader.FieldCount;$taskIndex++){
            $taskRecord[$taskReader.GetName($taskIndex)]=if($taskReader.IsDBNull($taskIndex)){$null}else{$taskReader.GetValue($taskIndex)}
        }
        [pscustomobject]$taskRecord
    }}finally{$taskReader.Dispose();$taskCmd.Dispose()}
}
function Invoke-TaskSql([string]$sql) {
    $taskCmd=New-TaskCommand $sql
    try{[void]$taskCmd.ExecuteNonQuery()}finally{$taskCmd.Dispose()}
}
function Convert-TaskCreateOrAlter([string]$definition) {
    return [regex]::new('(?is)\b(?:CREATE\s+OR\s+ALTER|CREATE|ALTER)\s+VIEW\b').Replace($definition,'CREATE OR ALTER VIEW',1)
}
function Get-TaskColumns([string]$name) {
    return @(Read-TaskRows @"
SELECT c.column_id AS Ordinal,c.name AS Name,c.system_type_id AS TypeId,c.user_type_id AS UserTypeId,
c.max_length AS MaxLength,c.precision AS [Precision],c.scale AS Scale,c.is_nullable AS Nullable,c.collation_name AS Collation
FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.$name') ORDER BY c.column_id;
"@)
}
function Compare-TaskTemp([string]$left,[string]$right,[string]$columns) {
    return @(Read-TaskRows @"
SELECT (SELECT COUNT_BIG(*) FROM $left) AS OldRows,(SELECT COUNT_BIG(*) FROM $right) AS NewRows,
(SELECT COUNT_BIG(*) FROM (
 SELECT $columns,COUNT_BIG(*) AS __Copies FROM $left GROUP BY $columns
 EXCEPT SELECT $columns,COUNT_BIG(*) AS __Copies FROM $right GROUP BY $columns
) x) AS OldOnlyGroups,
(SELECT COUNT_BIG(*) FROM (
 SELECT $columns,COUNT_BIG(*) AS __Copies FROM $right GROUP BY $columns
 EXCEPT SELECT $columns,COUNT_BIG(*) AS __Copies FROM $left GROUP BY $columns
) x) AS NewOnlyGroups OPTION (MAXDOP 1);
"@)[0]
}
try {
    $taskConnection.Open()
    if(@(Read-TaskRows 'SELECT DB_NAME() AS Name;')[0].Name -cne $taskDatabase){throw 'Unexpected database.'}
    $taskSaved=@(Read-TaskRows @'
SELECT v.object_id AS Id,v.name AS Name,m.definition AS Definition,m.uses_ansi_nulls AS AnsiNulls,
m.uses_quoted_identifier AS QuotedIdentifier,m.is_schema_bound AS SchemaBound
FROM sys.views v JOIN sys.sql_modules m ON m.object_id=v.object_id
WHERE v.schema_id=SCHEMA_ID(N'dbo') AND v.name IN (N'Uv_TissInvoice',N'UV_TissInfo',N'Uv_CalcTaxpayer_Detail');
'@)
    if(@($taskSaved|Where-Object Name -eq 'Uv_CalcTaxpayer_Detail').Count){throw 'Target name already exists; stopped.'}
    $taskOld=@($taskSaved|Where-Object Name -eq 'Uv_TissInvoice')
    $taskParent=@($taskSaved|Where-Object Name -eq 'UV_TissInfo')
    if($taskOld.Count -ne 1 -or $taskParent.Count -ne 1){throw 'Expected source/dependent view missing.'}
    if($taskOld[0].SchemaBound -or $taskParent[0].SchemaBound){throw 'Unexpected schema binding.'}
    $taskIncoming=@(Read-TaskRows @'
SELECT OBJECT_SCHEMA_NAME(referencing_id) AS SchemaName,OBJECT_NAME(referencing_id) AS Name
FROM sys.sql_expression_dependencies WHERE referenced_id=OBJECT_ID(N'dbo.Uv_TissInvoice');
'@)
    if(@($taskIncoming|Where-Object {$_.SchemaName -ne 'dbo' -or $_.Name -ne 'UV_TissInfo'}).Count){throw 'Unexpected dependent module; stopped.'}
    if(@(Read-TaskRows "SELECT name FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.Uv_TissInvoice') AND index_id>0;").Count){throw 'Indexed source view requires separate handling.'}
    $taskSaved|ConvertTo-Json -Depth 10|Set-Content -LiteralPath (Join-Path $taskFolder 'view-definitions-before.json') -Encoding UTF8
    $taskOldDdl=Convert-TaskCreateOrAlter $taskOld[0].Definition
    $taskParentDdl=Convert-TaskCreateOrAlter $taskParent[0].Definition
    $taskToken=[regex]::new('(?i)\[dbo\]\.\[Uv_TissInvoice\]')
    if($taskToken.Matches($taskParentDdl).Count -ne 1){throw 'Unexpected dependent view text.'}
    $taskNewParent=$taskToken.Replace($taskParentDdl,'[dbo].[Uv_CalcTaxpayer_Detail]')
    $taskNewParent|Set-Content -LiteralPath (Join-Path $taskFolder 'updated-UV_TissInfo.sql') -Encoding UTF8
    $taskRestore=@"
USE [$taskDatabase];
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
IF OBJECT_ID(N'dbo.Uv_TissInvoice',N'V') IS NULL AND OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Detail',N'V') IS NOT NULL
 EXEC sys.sp_rename N'dbo.Uv_CalcTaxpayer_Detail',N'Uv_TissInvoice',N'OBJECT';
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
$taskOldDdl
GO
$taskParentDdl
GO
COMMIT TRANSACTION;
GO
"@
    $taskRestore|Set-Content -LiteralPath (Join-Path $taskFolder 'restore-previous-views.sql') -Encoding UTF8

    $taskTransaction=$taskConnection.BeginTransaction()
    Invoke-TaskSql 'SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON; SET XACT_ABORT ON;'
    Invoke-TaskSql $taskSql
    $taskOldColumns=Get-TaskColumns 'Uv_TissInvoice'
    $taskNewColumns=Get-TaskColumns 'Uv_CalcTaxpayer_Detail'
    if(($taskOldColumns|ConvertTo-Json -Depth 5 -Compress) -cne ($taskNewColumns|ConvertTo-Json -Depth 5 -Compress)){
        [pscustomobject]@{Old=$taskOldColumns;New=$taskNewColumns}|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $taskFolder 'schema-mismatch.json') -Encoding UTF8
        throw 'Output metadata changed; transaction will roll back.'
    }
    $taskColumns=($taskOldColumns|ForEach-Object {'['+$_.Name.Replace(']',']]')+']'}) -join ','
    Write-Output "Verified identical output schema ($($taskOldColumns.Count) columns)."

    # Controlled, same-input edge cases. Temporary tables only; source data is untouched.
    Invoke-TaskSql @'
SELECT TOP(0) InvoiceID,ExpectedAmount,BusinessDate,InvoiceTypeID INTO #CalcSI FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoice;
SELECT TOP(0) InvoiceID,LineItemID,ItemID,ManualDiscount,PriceAmount,Quantity,BonusQuantity,DiscountAmount,InvoiceDiscount,IsPriceWithTax,TypeID
 INTO #CalcSILI FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceLineItem;
SELECT TOP(0) ItemID,DepartmentID,TypeID INTO #CalcIDA FROM [RWP_Sale_DB_Bakhshi].dbo.ItemDepartmentAssignmentView;
SELECT TOP(0) DepartmentID,TaxAmount,TollAmount INTO #CalcDept FROM [RWP_Sale_DB_Bakhshi].dbo.Department;
SELECT n=ROW_NUMBER() OVER(ORDER BY (SELECT NULL)),InvoiceID=NEWID(),ItemID=NEWID(),
 CAST(p.x AS decimal(18,3)) AS PriceAmount,CAST(q.x AS decimal(18,3)) AS Quantity,
 CAST(b.x AS decimal(18,3)) AS BonusQuantity,CAST(d.x AS decimal(18,3)) AS DiscountAmount,
 CAST(v.x AS bit) AS IsPriceWithTax,CAST(t.x AS decimal(18,3)) AS TaxAmount,CAST(l.x AS decimal(18,3)) AS TollAmount
INTO #CalcCases
FROM (VALUES (NULL),(0),(1.005),(100),(1100),(999999.999)) p(x)
CROSS JOIN (VALUES (NULL),(0),(1),(1.125),(-1)) q(x)
CROSS JOIN (VALUES (NULL),(0),(0.5)) b(x)
CROSS JOIN (VALUES (NULL),(0),(1)) v(x)
CROSS JOIN (VALUES (NULL),(0),(9),(9.5),(10)) t(x)
CROSS JOIN (VALUES (NULL),(0),(1.5)) l(x)
CROSS JOIN (VALUES (NULL),(0),(15.123),(-5)) d(x);
INSERT #CalcSI SELECT InvoiceID,CAST(123.456 AS decimal(18,3)),
 CASE WHEN n%11=0 THEN CONVERT(date,'20240320',112) ELSE CONVERT(date,'20240321',112) END,
 CASE WHEN n%13=0 THEN 1 ELSE NULL END FROM #CalcCases;
INSERT #CalcSILI SELECT InvoiceID,1,ItemID,CASE WHEN n%3=0 THEN NULL ELSE 3.125 END,
 PriceAmount,Quantity,BonusQuantity,DiscountAmount,CASE WHEN n%2=0 THEN NULL ELSE 1.005 END,IsPriceWithTax,1 FROM #CalcCases;
INSERT #CalcIDA SELECT ItemID,ItemID,3 FROM #CalcCases;
INSERT #CalcDept SELECT ItemID,TaxAmount,TollAmount FROM #CalcCases;
SELECT TOP(0) * INTO #FixtureOld FROM dbo.Uv_TissInvoice;
SELECT TOP(0) * INTO #FixtureNew FROM dbo.Uv_CalcTaxpayer_Detail;
'@
    $taskOldAs=[regex]::Match($taskOld[0].Definition,'(?i)\bAS\b')
    $taskNewAs=[regex]::Match($taskSql,'(?i)\bAS\b')
    $taskBodies=@($taskOld[0].Definition.Substring($taskOldAs.Index+$taskOldAs.Length),$taskSql.Substring($taskNewAs.Index+$taskNewAs.Length))
    $taskMap=[ordered]@{'SaleInvoiceLineItem'='#CalcSILI';'ItemDepartmentAssignmentView'='#CalcIDA';'ItemDepartmentAssignment'='#CalcIDA';'SaleInvoice'='#CalcSI';'Department'='#CalcDept'}
    for($taskBodyIndex=0;$taskBodyIndex -lt 2;$taskBodyIndex++){
        $taskBody=$taskBodies[$taskBodyIndex]
        foreach($taskEntry in $taskMap.GetEnumerator()){
            $taskBody=$taskBody.Replace('[RWP_Sale_DB_Bakhshi].[dbo].['+$taskEntry.Key+']',$taskEntry.Value)
        }
        $taskFixtureCmd=New-TaskCommand ('INSERT INTO '+@('#FixtureOld','#FixtureNew')[$taskBodyIndex]+' EXEC sys.sp_executesql @body;')
        [void]$taskFixtureCmd.Parameters.Add('@body',[System.Data.SqlDbType]::NVarChar,-1)
        $taskFixtureCmd.Parameters['@body'].Value=$taskBody
        try{[void]$taskFixtureCmd.ExecuteNonQuery()}finally{$taskFixtureCmd.Dispose()}
    }
    $taskFixture=Compare-TaskTemp '#FixtureOld' '#FixtureNew' $taskColumns
    if($taskFixture.OldRows -ne $taskFixture.NewRows -or $taskFixture.OldOnlyGroups -ne 0 -or $taskFixture.NewOnlyGroups -ne 0){throw 'Synthetic edge-case outputs differ.'}
    $taskFixtureCases=@(Read-TaskRows 'SELECT COUNT_BIG(*) AS N FROM #CalcCases;')[0].N
    Write-Output "Verified $taskFixtureCases synthetic inputs ($($taskFixture.OldRows) eligible output rows)."
    Invoke-TaskSql 'DROP TABLE #FixtureOld,#FixtureNew,#CalcCases,#CalcSI,#CalcSILI,#CalcIDA,#CalcDept;'

    $taskBounds=@(Read-TaskRows @'
WITH Ordered AS (
 SELECT InvoiceID,ROW_NUMBER() OVER(ORDER BY InvoiceID) AS rn,COUNT_BIG(*) OVER() AS total
 FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoice WITH(NOLOCK)
 WHERE BusinessDate>CONVERT(date,'20240320',112) AND InvoiceTypeID IS NULL
)
SELECT InvoiceID FROM Ordered WHERE (rn-1)%((total+15)/16)=0 ORDER BY rn OPTION (MAXDOP 1);
'@)
    $taskPartitionCount=[Math]::Max(1,$taskBounds.Count)
    $taskChecks=[System.Collections.Generic.List[object]]::new()
    $taskTotalRows=[long]0
    for($taskPart=0;$taskPart -lt $taskPartitionCount;$taskPart++){
        $taskFilters=[System.Collections.Generic.List[string]]::new()
        if($taskPart -gt 0){$taskFilters.Add("InvoiceID >= CONVERT(uniqueidentifier,'$($taskBounds[$taskPart].InvoiceID)')")}
        if($taskPart+1 -lt $taskBounds.Count){$taskFilters.Add("InvoiceID < CONVERT(uniqueidentifier,'$($taskBounds[$taskPart+1].InvoiceID)')")}
        $taskWhere=if($taskFilters.Count){' WHERE '+($taskFilters -join ' AND ')}else{''}
        $taskOldMs=0.0;$taskNewMs=0.0
        $taskOrder=if($taskPart%2 -eq 0){@('Old','New')}else{@('New','Old')}
        foreach($taskVersion in $taskOrder){
            $taskView=if($taskVersion -eq 'Old'){'Uv_TissInvoice'}else{'Uv_CalcTaxpayer_Detail'}
            $taskWatch=[Diagnostics.Stopwatch]::StartNew()
            Invoke-TaskSql "SELECT * INTO #Actual$taskVersion FROM dbo.[$taskView]$taskWhere OPTION (MAXDOP 1);"
            $taskWatch.Stop()
            if($taskVersion -eq 'Old'){$taskOldMs=$taskWatch.Elapsed.TotalMilliseconds}else{$taskNewMs=$taskWatch.Elapsed.TotalMilliseconds}
        }
        $taskCheck=Compare-TaskTemp '#ActualOld' '#ActualNew' $taskColumns
        if($taskCheck.OldRows -ne $taskCheck.NewRows -or $taskCheck.OldOnlyGroups -ne 0 -or $taskCheck.NewOnlyGroups -ne 0){throw "Full-data outputs differ in partition $($taskPart+1); transaction will roll back."}
        $taskTotalRows+=$taskCheck.OldRows
        $taskChecks.Add([pscustomobject]@{Partition=$taskPart+1;Rows=$taskCheck.OldRows;OldOnlyGroups=$taskCheck.OldOnlyGroups;NewOnlyGroups=$taskCheck.NewOnlyGroups;OldMaterializeMs=$taskOldMs;NewMaterializeMs=$taskNewMs})
        Invoke-TaskSql 'DROP TABLE #ActualOld,#ActualNew;'
        Write-Output "Verified data partition $($taskPart+1)/$taskPartitionCount; total matched rows: $taskTotalRows."
    }

    # Keep the original object's identity, permissions and extended properties.
    # The temporary candidate name is cleared inside this same transaction.
    Invoke-TaskSql 'DROP VIEW dbo.Uv_CalcTaxpayer_Detail;'
    Invoke-TaskSql "EXEC sys.sp_rename N'dbo.Uv_TissInvoice',N'Uv_CalcTaxpayer_Detail',N'OBJECT';"
    Invoke-TaskSql $taskSql
    Invoke-TaskSql $taskNewParent
    Invoke-TaskSql 'SELECT TOP(0) * FROM dbo.UV_TissInfo;'
    $taskFinal=@(Read-TaskRows @'
SELECT OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Detail',N'V') AS NewId,OBJECT_ID(N'dbo.Uv_TissInvoice',N'V') AS OldId,
(SELECT COUNT(*) FROM sys.sql_expression_dependencies WHERE referenced_entity_name=N'Uv_TissInvoice' AND (referenced_database_name IS NULL OR referenced_database_name=DB_NAME())) AS OldReferences,
(SELECT COUNT(*) FROM sys.sql_expression_dependencies WHERE referencing_id=OBJECT_ID(N'dbo.UV_TissInfo') AND referenced_id=OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Detail')) AS UpdatedParentReferences;
'@)[0]
    if($taskFinal.NewId -ne $taskOld[0].Id -or $null -ne $taskFinal.OldId -or $taskFinal.OldReferences -ne 0 -or $taskFinal.UpdatedParentReferences -ne 1){throw 'Rename/dependency verification failed.'}
    $taskTransaction.Commit();$taskTransaction.Dispose();$taskTransaction=$null
    $taskResult=[pscustomobject]@{Database=$taskDatabase;OldName='Uv_TissInvoice';NewName='Uv_CalcTaxpayer_Detail';PreservedObjectId=$taskFinal.NewId;OutputColumnCount=$taskOldColumns.Count;
        SyntheticInputs=$taskFixtureCases;SyntheticOutputRows=$taskFixture.OldRows;FullDataRowsCompared=$taskTotalRows;AllRowValuesAndDuplicateCountsEqual=$true;
        UpdatedDependentView='UV_TissInfo';Partitions=$taskChecks;MaterializeOldTotalMs=($taskChecks|Measure-Object OldMaterializeMs -Sum).Sum;MaterializeNewTotalMs=($taskChecks|Measure-Object NewMaterializeMs -Sum).Sum;
        TimingNote='Alternating-order partition materialization with MAXDOP 1 on this machine; not a controlled production benchmark. The view itself has no MAXDOP hint.';BackupDirectory=$taskFolder}
    $taskResult|ConvertTo-Json -Depth 10|Set-Content -LiteralPath (Join-Path $taskFolder 'result.json') -Encoding UTF8
    $taskResult|Select-Object Database,OldName,NewName,OutputColumnCount,SyntheticInputs,SyntheticOutputRows,FullDataRowsCompared,AllRowValuesAndDuplicateCountsEqual,MaterializeOldTotalMs,MaterializeNewTotalMs,BackupDirectory|ConvertTo-Json
}catch{
    if($null -ne $taskTransaction){try{$taskTransaction.Rollback()}catch{};$taskTransaction.Dispose();$taskTransaction=$null}
    throw
}finally{$taskConnection.Dispose()}
