$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskDatabase='Taxpayers_ِDB'
$taskNames=@('UV_TaxInfo','Uv_TaxInvoice','UV_TaxInfoOld','Uv_TaxInvoiceOld')
$taskFolder=Join-Path $PSScriptRoot ('view-removal-'+(Get-Date -Format 'yyyyMMdd-HHmmss'))
[void](New-Item -ItemType Directory -Path $taskFolder)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'catalog.json') -Destination (Join-Path $taskFolder 'catalog-before.json')
$taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new([string]$taskConfig.ConnectionStrings.TaxConfiguration)
$taskBuilder['Initial Catalog']=[string]$taskDatabase
$taskBuilder['Application Name']='Codex authorized independent view removal'
$taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
function Read-TaskRows([string]$sql) {
    $taskCmd=$taskConnection.CreateCommand();$taskCmd.CommandTimeout=30;$taskCmd.CommandText=$sql
    $taskReader=$taskCmd.ExecuteReader()
    try { while($taskReader.Read()) {
        $taskRecord=[ordered]@{}
        for($taskIndex=0;$taskIndex -lt $taskReader.FieldCount;$taskIndex++) {
            $taskRecord[$taskReader.GetName($taskIndex)]=if($taskReader.IsDBNull($taskIndex)){$null}else{$taskReader.GetValue($taskIndex)}
        }
        [pscustomobject]$taskRecord
    }}finally{$taskReader.Dispose();$taskCmd.Dispose()}
}
try {
    $taskConnection.Open()
    $taskActual=@(Read-TaskRows 'SELECT DB_NAME() AS DatabaseName;')[0].DatabaseName
    if($taskActual -cne $taskDatabase){throw 'Unexpected database; stopped.'}
    $taskObjects=@(Read-TaskRows @'
SELECT SCHEMA_NAME(v.schema_id) AS SchemaName,v.name AS ViewName,v.object_id AS ObjectId,
 m.definition AS Definition,m.uses_ansi_nulls AS AnsiNulls,m.uses_quoted_identifier AS QuotedIdentifier,m.is_schema_bound AS SchemaBound,
 USER_NAME(v.principal_id) AS ExplicitOwner
FROM sys.views v JOIN sys.sql_modules m ON m.object_id=v.object_id
WHERE v.schema_id=SCHEMA_ID(N'dbo') AND v.name IN (N'UV_TaxInfo',N'Uv_TaxInvoice',N'UV_TaxInfoOld',N'Uv_TaxInvoiceOld');
'@)
    $taskIncoming=@(Read-TaskRows @'
SELECT OBJECT_SCHEMA_NAME(d.referencing_id) AS RefSchema,OBJECT_NAME(d.referencing_id) AS RefName,
 d.referenced_entity_name AS TargetName,d.referenced_database_name AS TargetDatabase
FROM sys.sql_expression_dependencies d
WHERE (d.referenced_database_name IS NULL OR d.referenced_database_name=DB_NAME())
AND ISNULL(d.referenced_schema_name,N'dbo')=N'dbo'
AND d.referenced_entity_name IN (N'UV_TaxInfo',N'Uv_TaxInvoice',N'UV_TaxInfoOld',N'Uv_TaxInvoiceOld');
'@)
    $taskOutside=@($taskIncoming|Where-Object {$_.RefSchema -ne 'dbo' -or $_.RefName -notin $taskNames})
    if($taskOutside.Count){throw 'An unrequested module depends on a requested view; stopped before deletion.'}
    $taskPermissions=@(Read-TaskRows @'
SELECT OBJECT_NAME(p.major_id) AS ViewName,p.minor_id AS ColumnId,p.permission_name AS PermissionName,
 p.state AS PermissionState,USER_NAME(p.grantee_principal_id) AS Grantee,USER_NAME(p.grantor_principal_id) AS Grantor
FROM sys.database_permissions p
WHERE p.class=1 AND p.major_id IN (SELECT object_id FROM sys.views WHERE schema_id=SCHEMA_ID(N'dbo')
AND name IN (N'UV_TaxInfo',N'Uv_TaxInvoice',N'UV_TaxInfoOld',N'Uv_TaxInvoiceOld'));
'@)
    $taskProperties=@(Read-TaskRows @'
SELECT OBJECT_NAME(e.major_id) AS ViewName,e.minor_id AS ColumnId,e.name AS PropertyName,
 CONVERT(nvarchar(max),e.value) AS PropertyValue,CONVERT(nvarchar(128),SQL_VARIANT_PROPERTY(e.value,'BaseType')) AS ValueType
FROM sys.extended_properties e WHERE e.class=1
AND e.major_id IN (SELECT object_id FROM sys.views WHERE schema_id=SCHEMA_ID(N'dbo')
AND name IN (N'UV_TaxInfo',N'Uv_TaxInvoice',N'UV_TaxInfoOld',N'Uv_TaxInvoiceOld'));
'@)
    $taskIndexes=@(Read-TaskRows @'
SELECT OBJECT_NAME(i.object_id) AS ViewName,i.name AS IndexName FROM sys.indexes i WHERE i.index_id>0
AND i.object_id IN (SELECT object_id FROM sys.views WHERE schema_id=SCHEMA_ID(N'dbo')
AND name IN (N'UV_TaxInfo',N'Uv_TaxInvoice',N'UV_TaxInfoOld',N'Uv_TaxInvoiceOld'));
'@)
    [pscustomobject]@{Database=$taskDatabase;Views=$taskObjects;IncomingDependencies=$taskIncoming;Permissions=$taskPermissions;Properties=$taskProperties;Indexes=$taskIndexes}|
        ConvertTo-Json -Depth 12|Set-Content -LiteralPath (Join-Path $taskFolder 'backup.json') -Encoding UTF8
    # Avoid discarding any extra object metadata without a complete restore script.
    if($taskPermissions.Count -or $taskProperties.Count -or $taskIndexes.Count -or @($taskObjects|Where-Object {$_.ExplicitOwner -or $_.SchemaBound}).Count){throw 'Additional view metadata requires a complete restore script; stopped before deletion.'}
    $taskRestore=[System.Text.StringBuilder]::new()
    [void]$taskRestore.AppendLine('-- Backup of exact existing view definitions before authorized removal.')
    [void]$taskRestore.AppendLine("USE [$taskDatabase];`nGO")
    foreach($taskName in @('Uv_TaxInvoice','Uv_TaxInvoiceOld','UV_TaxInfo','UV_TaxInfoOld')) {
        $taskView=@($taskObjects|Where-Object {$_.ViewName -eq $taskName})
        if(-not $taskView.Count){continue}
        if([string]::IsNullOrWhiteSpace($taskView[0].Definition)){throw 'Missing view definition; stopped.'}
        [void]$taskRestore.AppendLine('SET ANSI_NULLS '+$(if($taskView[0].AnsiNulls){'ON'}else{'OFF'})+";`nGO")
        [void]$taskRestore.AppendLine('SET QUOTED_IDENTIFIER '+$(if($taskView[0].QuotedIdentifier){'ON'}else{'OFF'})+";`nGO")
        $taskDefinition=[regex]::Replace($taskView[0].Definition,'(?is)^\s*(?:CREATE\s+OR\s+ALTER|ALTER|CREATE)\s+VIEW\b','CREATE VIEW')
        [void]$taskRestore.AppendLine($taskDefinition)
        [void]$taskRestore.AppendLine('GO')
    }
    $taskRestore.ToString()|Set-Content -LiteralPath (Join-Path $taskFolder 'restore-views.sql') -Encoding UTF8
    $taskDrop=@'
SET XACT_ABORT ON;
IF DB_NAME() <> N'Taxpayers_ِDB' THROW 51000, N'Unexpected database; stopped.', 1;
DROP VIEW IF EXISTS [dbo].[UV_TaxInfo];
DROP VIEW IF EXISTS [dbo].[UV_TaxInfoOld];
DROP VIEW IF EXISTS [dbo].[Uv_TaxInvoice];
DROP VIEW IF EXISTS [dbo].[Uv_TaxInvoiceOld];
'@
    $taskDrop|Set-Content -LiteralPath (Join-Path $taskFolder 'executed-drop.sql') -Encoding UTF8
    $taskTransaction=$taskConnection.BeginTransaction()
    try {
        $taskCommand=$taskConnection.CreateCommand();$taskCommand.Transaction=$taskTransaction;$taskCommand.CommandTimeout=30;$taskCommand.CommandText=$taskDrop
        [void]$taskCommand.ExecuteNonQuery();$taskCommand.Dispose()
        $taskCheck=$taskConnection.CreateCommand();$taskCheck.Transaction=$taskTransaction
        $taskCheck.CommandText="SELECT COUNT(*) FROM sys.views WHERE schema_id=SCHEMA_ID(N'dbo') AND name IN (N'UV_TaxInfo',N'Uv_TaxInvoice',N'UV_TaxInfoOld',N'Uv_TaxInvoiceOld');"
        if([int]$taskCheck.ExecuteScalar() -ne 0){throw 'Post-delete check failed.'}
        $taskCheck.Dispose();$taskTransaction.Commit()
    }catch{$taskTransaction.Rollback();throw}
    $taskRemaining=@(Read-TaskRows 'SELECT SCHEMA_NAME(schema_id) AS SchemaName,name AS ViewName FROM sys.views ORDER BY name;')
    $taskResult=[pscustomobject]@{Database=$taskDatabase;Dropped=@($taskObjects.ViewName);AlreadyAbsent=@($taskNames|Where-Object {$_ -notin @($taskObjects.ViewName)});RemainingViews=$taskRemaining;BackupDirectory=$taskFolder}
    $taskResult|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $taskFolder 'result.json') -Encoding UTF8
    $taskResult|ConvertTo-Json -Depth 8
}finally{$taskConnection.Dispose()}
