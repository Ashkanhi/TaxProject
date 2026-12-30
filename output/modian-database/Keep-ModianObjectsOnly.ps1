$ErrorActionPreference = 'Stop'
throw 'This one-time cleanup is retired after the database rename and module deployment. Do not rerun it. Use the reviewed modules installer for future module updates.'
Set-StrictMode -Version Latest
$taskWorkspace = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskArtifactDirectory = $PSScriptRoot
. (Join-Path $taskWorkspace 'output/database-clone/Copy-RimaDatabaseStructure.ps1') -Mode FunctionsOnly

# Explicit application ownership, not a dependency-based copy of the sales DB.
$taskTables = @(
    'OmidApiAttemptLog', 'OmidInvoiceSubmission', 'OmidTaxUnitMapping',
    'Rima_TaxConfiguration', 'TaxConfiguration',
    'TaxGovermentInoiceDetailLog', 'TaxGovermentInoiceHeaderLog',
    'TaxGovermentInvoiceDetailLog', 'TaxGovermentInvoiceFinal',
    'TaxGovermentInvoiceHeaderLog', 'TaxGovermentInvoiceInfo',
    'TaxGovermentSendLog', 'TaxGovermentSettingInfo', 'TaxHistory', 'TaxIDImport',
    'tEntityComments', 'tErrorsOfLog', 'tSendInvoiceTaxTissLog',
    'tTaxHistoryStateParallel', 'tTisTaxErrorType'
)
$taskProcedures = @(
    'TaxGovermentSaveInvoiceInsert', 'TaxGovermentSaveInvoiceLogInsert',
    'TaxGovermentInvoiceFinalInsertUpdate', 'TaxGovermentLastRefrenceId'
)
$taskViews = @('vwTaxSendHistory')
$taskModuleNames = @($taskProcedures + $taskViews)
$taskAllowedNames = @($taskTables + $taskModuleNames)
$taskQuotedTables = ($taskTables | ForEach-Object { "N'$_'" }) -join ','
$taskQuotedProcedures = ($taskProcedures | ForEach-Object { "N'$_'" }) -join ','
$taskQuotedViews = ($taskViews | ForEach-Object { "N'$_'" }) -join ','
$taskQuotedAll = ($taskAllowedNames | ForEach-Object { "N'$_'" }) -join ','
$taskOldMetadata = Get-Content -LiteralPath (Join-Path $taskWorkspace 'output/database-clone/metadata.json') -Raw | ConvertFrom-Json
if ($sourceDatabase -ne 'RWP_Sale_DB_Bakhshi' -or $TargetDatabase -ne 'RWP_Sale_DB_Bakhshi_Rima_Structure' -or $builder.DataSource -ne $taskOldMetadata.Server) {
    throw 'Source/target differ from the task-owned databases. Nothing will be removed.'
}

function Quote-TaskIdentifier([string]$name) { '[' + $name.Replace(']', ']]') + ']' }
function Assert-TaskSourceUnchanged($inventory, $baseline) {
    foreach ($key in $inventory.Keys) {
        if (($inventory[$key] | ConvertTo-Json -Depth 12 -Compress) -cne ($baseline.$key | ConvertTo-Json -Depth 12 -Compress)) {
            throw "The source schema differs from its original snapshot: $key. No source changes are allowed."
        }
    }
}

$taskSourceConnection = $null
$taskTargetConnection = $null
try {
    $taskSourceConnection = Open-Database $sourceDatabase
    $taskTargetConnection = Open-Database $TargetDatabase
    $taskActualDatabase = @(Read-Rows $taskTargetConnection 'SELECT DB_NAME() AS Name')[0].Name
    if ($taskActualDatabase -cne 'RWP_Sale_DB_Bakhshi_Rima_Structure') { throw 'Cleanup is only allowed in the task-owned new database.' }
    $taskBaseline = Get-Content -LiteralPath (Join-Path $taskWorkspace 'output/database-clone/source-inventory.json') -Raw | ConvertFrom-Json
    $taskBefore = Get-Inventory $taskSourceConnection
    Assert-TaskSourceUnchanged $taskBefore $taskBaseline
    $taskRows = @(Read-Rows $taskTargetConnection 'SELECT COALESCE(SUM(p.rows),0) AS Rows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id AND p.index_id IN (0,1) WHERE t.is_ms_shipped=0')[0].Rows
    if ($taskRows -ne 0) { throw 'The new database contains data; cleanup was stopped.' }
    $taskDependencies = @(Read-Rows $taskTargetConnection @"
SELECT f.name AS Name FROM sys.foreign_keys f
JOIN sys.tables p ON p.object_id=f.parent_object_id
JOIN sys.tables r ON r.object_id=f.referenced_object_id
WHERE p.name IN ($taskQuotedTables) AND r.name NOT IN ($taskQuotedTables)
"@)
    if ($taskDependencies.Count) { throw 'A retained Modian table has a foreign key to an excluded sales table; review required.' }

    $taskManifest = [ordered]@{
        Server=$builder.DataSource; OriginalDatabase=$sourceDatabase; NewDatabase=$TargetDatabase
        Tables=$taskTables; Procedures=$taskProcedures; Views=$taskViews
        Excluded='Sales, stock, products, customers, gift cards, general functions, CLR assemblies and sales-reading modules.'
        SalesReadingModules='Remain in the original database. No cross-database connection or application routing is introduced.'
        DataCopied=$false; ApplicationConfigurationChanged=$false
    }
    $taskManifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $taskArtifactDirectory 'scope.json') -Encoding UTF8
    $taskExpectedObjects = @(Read-Rows $taskSourceConnection @"
SELECT SCHEMA_NAME(o.schema_id) AS [Schema],o.name AS Name,o.type AS Type
FROM sys.objects o WHERE o.is_ms_shipped=0 AND
 ((o.schema_id=SCHEMA_ID(N'dbo') AND o.name IN ($taskQuotedAll))
 OR o.parent_object_id IN (SELECT object_id FROM sys.tables WHERE schema_id=SCHEMA_ID(N'dbo') AND name IN ($taskQuotedTables)))
ORDER BY 1,2,3
"@)

    $taskTransaction = $taskTargetConnection.BeginTransaction()
    try {
        $taskModulesToRemove = @(Read-Rows $taskTargetConnection @"
SELECT SCHEMA_NAME(schema_id) AS [Schema],name AS Name,type AS Type FROM sys.objects
WHERE is_ms_shipped=0 AND type IN ('P','V','FN','IF','TF','FS','FT','AF')
AND NOT (schema_id=SCHEMA_ID(N'dbo') AND ((type='P' AND name IN ($taskQuotedProcedures)) OR (type='V' AND name IN ($taskQuotedViews))))
ORDER BY CASE type WHEN 'P' THEN 0 WHEN 'V' THEN 1 ELSE 2 END,name
"@ $taskTransaction)
        foreach ($taskObject in $taskModulesToRemove) {
            $taskKind = switch ($taskObject.Type.Trim()) { 'P' {'PROCEDURE'} 'V' {'VIEW'} 'AF' {'AGGREGATE'} default {'FUNCTION'} }
            Invoke-TargetBatch $taskTargetConnection ("DROP $taskKind " + (Quote-TaskIdentifier $taskObject.Schema) + '.' + (Quote-TaskIdentifier $taskObject.Name) + ';') $taskTransaction
        }
        $taskForeignKeys = @(Read-Rows $taskTargetConnection @"
SELECT SCHEMA_NAME(p.schema_id) AS [Schema],p.name AS [Table],f.name AS Name
FROM sys.foreign_keys f JOIN sys.tables p ON p.object_id=f.parent_object_id
JOIN sys.tables r ON r.object_id=f.referenced_object_id
WHERE p.name NOT IN ($taskQuotedTables) OR r.name NOT IN ($taskQuotedTables)
"@ $taskTransaction)
        foreach ($taskForeignKey in $taskForeignKeys) {
            Invoke-TargetBatch $taskTargetConnection ('ALTER TABLE ' + (Quote-TaskIdentifier $taskForeignKey.Schema) + '.' + (Quote-TaskIdentifier $taskForeignKey.Table) + ' DROP CONSTRAINT ' + (Quote-TaskIdentifier $taskForeignKey.Name) + ';') $taskTransaction
        }
        $taskTablesToRemove = @(Read-Rows $taskTargetConnection "SELECT SCHEMA_NAME(schema_id) AS [Schema],name AS Name FROM sys.tables WHERE is_ms_shipped=0 AND NOT(schema_id=SCHEMA_ID(N'dbo') AND name IN ($taskQuotedTables)) ORDER BY name" $taskTransaction)
        foreach ($taskTable in $taskTablesToRemove) {
            Invoke-TargetBatch $taskTargetConnection ('DROP TABLE ' + (Quote-TaskIdentifier $taskTable.Schema) + '.' + (Quote-TaskIdentifier $taskTable.Name) + ';') $taskTransaction
        }
        foreach ($taskType in @(Read-Rows $taskTargetConnection 'SELECT SCHEMA_NAME(schema_id) AS [Schema],name AS Name FROM sys.types WHERE is_user_defined=1' $taskTransaction)) {
            Invoke-TargetBatch $taskTargetConnection ('DROP TYPE ' + (Quote-TaskIdentifier $taskType.Schema) + '.' + (Quote-TaskIdentifier $taskType.Name) + ';') $taskTransaction
        }
        foreach ($taskAssembly in @(Read-Rows $taskTargetConnection 'SELECT name AS Name FROM sys.assemblies WHERE is_user_defined=1' $taskTransaction)) {
            Invoke-TargetBatch $taskTargetConnection ('DROP ASSEMBLY ' + (Quote-TaskIdentifier $taskAssembly.Name) + ';') $taskTransaction
        }
        Invoke-TargetBatch $taskTargetConnection "IF EXISTS(SELECT 1 FROM sys.database_principals WHERE name=N'Dashboard' AND type='S') DROP USER [Dashboard];" $taskTransaction
        $taskRemaining = @(Read-Rows $taskTargetConnection 'SELECT SCHEMA_NAME(schema_id) AS [Schema],name AS Name,type AS Type FROM sys.objects WHERE is_ms_shipped=0 ORDER BY 1,2,3' $taskTransaction)
        if (($taskExpectedObjects | ConvertTo-Json -Compress) -cne ($taskRemaining | ConvertTo-Json -Compress)) { throw 'The remaining objects do not exactly match the approved Modian scope.' }
        $taskTransaction.Commit()
        Write-Output "Removed $($taskTablesToRemove.Count) unrelated tables and $($taskModulesToRemove.Count) unrelated modules from the NEW database only."
    } catch { $taskTransaction.Rollback(); throw } finally { $taskTransaction.Dispose() }

    $taskAfterSource = Get-Inventory $taskSourceConnection
    Assert-TaskSourceUnchanged $taskAfterSource $taskBaseline
    $taskNewInventory = Get-Inventory $taskTargetConnection
    $taskExpected = [ordered]@{
        Objects=$taskExpectedObjects
        Columns=@($taskAfterSource.Columns | Where-Object { $_.Schema -eq 'dbo' -and $_.Object -in @($taskTables + $taskViews) })
        Indexes=@($taskAfterSource.Indexes | Where-Object { $_.Schema -eq 'dbo' -and $_.Object -in @($taskTables + $taskViews) })
        ForeignKeys=@($taskAfterSource.ForeignKeys | Where-Object { $_.Schema -eq 'dbo' -and $_.Table -in $taskTables })
        Modules=@($taskAfterSource.Modules | Where-Object { $_.Schema -eq 'dbo' -and $_.Name -in $taskModuleNames })
        Defaults=@($taskAfterSource.Defaults | Where-Object { $_.Name -in @($taskExpectedObjects | ForEach-Object { $_.Name }) })
        Checks=@($taskAfterSource.Checks | Where-Object { $_.Name -in @($taskExpectedObjects | ForEach-Object { $_.Name }) })
        Assemblies=@()
    }
    $taskComparisons = [ordered]@{}
    foreach ($taskCategory in $taskExpected.Keys) {
        $taskExpectedJson = @(Get-ComparableRows $taskCategory $taskExpected[$taskCategory]) | ConvertTo-Json -Depth 12 -Compress
        $taskActualJson = @(Get-ComparableRows $taskCategory $taskNewInventory[$taskCategory]) | ConvertTo-Json -Depth 12 -Compress
        $taskComparisons[$taskCategory] = [ordered]@{ExpectedCount=@($taskExpected[$taskCategory]).Count; ActualCount=@($taskNewInventory[$taskCategory]).Count; Equal=($taskExpectedJson -ceq $taskActualJson)}
    }
    $taskReport = [ordered]@{
        OriginalDatabase=$sourceDatabase; NewDatabase=$TargetDatabase; Server=$builder.DataSource
        SourceSchemaUnchanged=$true
        ApplicationConfigurationUnchanged=((Get-FileHash -LiteralPath $configPath -Algorithm SHA256).Hash -eq $taskOldMetadata.SourceConfigHash)
        TableCount=@($taskNewInventory.Objects | Where-Object { $_.Type.Trim() -eq 'U' }).Count
        ViewCount=@($taskNewInventory.Objects | Where-Object { $_.Type.Trim() -eq 'V' }).Count
        ProcedureCount=@($taskNewInventory.Objects | Where-Object { $_.Type.Trim() -eq 'P' }).Count
        CopiedDataRows=0; Comparisons=$taskComparisons; VerifiedAt=[DateTime]::UtcNow.ToString('o')
    }
    $taskReport | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $taskArtifactDirectory 'verification.json') -Encoding UTF8
    $taskReport | ConvertTo-Json -Depth 10
    if (@($taskComparisons.Values | Where-Object { -not $_.Equal }).Count -or -not $taskReport.ApplicationConfigurationUnchanged) { throw 'Final verification did not pass.' }
} finally {
    if ($taskTargetConnection) { $taskTargetConnection.Dispose() }
    if ($taskSourceConnection) { $taskSourceConnection.Dispose() }
}
