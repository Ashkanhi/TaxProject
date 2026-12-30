param(
    [ValidateSet('Export', 'Create', 'CompleteMetadata', 'Verify', 'FunctionsOnly')][string]$Mode = 'Export',
    [string]$TargetDatabase = 'RWP_Sale_DB_Bakhshi_Rima_Structure',
    [switch]$ResumeEmptyTarget
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$workspace = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$artifactDirectory = $PSScriptRoot
$configPath = Join-Path $workspace 'TaxWebAppCore8/appsettings.json'
$config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
$builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new($config.ConnectionStrings.TaxConfiguration)
$sourceDatabase = $builder.InitialCatalog
if ($TargetDatabase -notmatch '^[A-Za-z][A-Za-z0-9_]{0,127}$' -or $TargetDatabase -eq $sourceDatabase) {
    throw 'The target must be a separate database with a simple SQL identifier.'
}
if ($Mode -in @('Export', 'Create', 'CompleteMetadata')) {
    throw 'Full-database cloning is retired. Scope is limited to Modian-owned objects; see output/modian-database.'
}
$schemaPath = Join-Path $artifactDirectory 'schema.sql'
$batchPath = Join-Path $artifactDirectory 'schema-batches.clixml'
$inventoryPath = Join-Path $artifactDirectory 'source-inventory.json'
$reportPath = Join-Path $artifactDirectory 'verification.json'

function Open-Database([string]$name) {
    $connectionBuilder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new($builder.ConnectionString)
    $connectionBuilder['Initial Catalog'] = $name
    $connectionBuilder['Application Name'] = 'Codex schema-only copy'
    $connection = [System.Data.SqlClient.SqlConnection]::new($connectionBuilder.ConnectionString)
    $connection.Open()
    return $connection
}

function Read-Rows($connection, [string]$sql, $transaction = $null) {
    $command = $connection.CreateCommand()
    $command.CommandTimeout = 120
    $command.CommandText = $sql
    if ($transaction) { $command.Transaction = $transaction }
    $reader = $command.ExecuteReader()
    try {
        while ($reader.Read()) {
            $row = [ordered]@{}
            for ($i = 0; $i -lt $reader.FieldCount; $i++) {
                $row[$reader.GetName($i)] = if ($reader.IsDBNull($i)) { $null } else { $reader.GetValue($i) }
            }
            [pscustomobject]$row
        }
    } finally { $reader.Dispose(); $command.Dispose() }
}

function Get-Inventory($connection) {
    [ordered]@{
        Objects = @(Read-Rows $connection "SELECT SCHEMA_NAME(schema_id) AS [Schema], name AS Name, type AS Type FROM sys.objects WHERE is_ms_shipped=0 ORDER BY 1,2,3")
        Columns = @(Read-Rows $connection @'
SELECT SCHEMA_NAME(o.schema_id) AS [Schema], o.name AS [Object], c.column_id AS Ordinal,
 c.name AS Name, SCHEMA_NAME(t.schema_id) AS TypeSchema, t.name AS Type,
 c.max_length AS MaxLength, c.precision AS [Precision], c.scale AS Scale,
 c.is_nullable AS Nullable, c.is_identity AS IsIdentity, c.is_computed AS IsComputed,
 c.collation_name AS Collation, cc.definition AS ComputedDefinition,
 CONVERT(nvarchar(100), ic.seed_value) AS IdentitySeed, CONVERT(nvarchar(100), ic.increment_value) AS IdentityIncrement
FROM sys.columns c JOIN sys.objects o ON o.object_id=c.object_id
JOIN sys.types t ON t.user_type_id=c.user_type_id
LEFT JOIN sys.computed_columns cc ON cc.object_id=c.object_id AND cc.column_id=c.column_id
LEFT JOIN sys.identity_columns ic ON ic.object_id=c.object_id AND ic.column_id=c.column_id
WHERE o.is_ms_shipped=0 ORDER BY 1,2,3
'@)
        Indexes = @(Read-Rows $connection @'
SELECT SCHEMA_NAME(o.schema_id) AS [Schema], o.name AS [Object], i.name AS Name,
 i.type AS Type, i.is_unique AS IsUnique, i.is_primary_key AS IsPrimaryKey,
 i.is_unique_constraint AS IsUniqueConstraint, i.filter_definition AS FilterDefinition,
 i.is_disabled AS IsDisabled, c.name AS ColumnName, ic.key_ordinal AS KeyOrdinal,
 ic.index_column_id AS IndexOrdinal, ic.is_descending_key AS IsDescending, ic.is_included_column AS IsIncluded
FROM sys.indexes i JOIN sys.objects o ON o.object_id=i.object_id
LEFT JOIN sys.index_columns ic ON ic.object_id=i.object_id AND ic.index_id=i.index_id
LEFT JOIN sys.columns c ON c.object_id=ic.object_id AND c.column_id=ic.column_id
WHERE o.is_ms_shipped=0 AND i.index_id>0 ORDER BY 1,2,3,11
'@)
        ForeignKeys = @(Read-Rows $connection @'
SELECT SCHEMA_NAME(o.schema_id) AS [Schema], o.name AS [Table], fk.name AS Name,
 SCHEMA_NAME(ro.schema_id) AS ReferencedSchema, ro.name AS ReferencedTable,
 fkc.constraint_column_id AS Ordinal, c.name AS ColumnName, rc.name AS ReferencedColumn,
 fk.delete_referential_action AS DeleteAction, fk.update_referential_action AS UpdateAction,
 fk.is_disabled AS IsDisabled, fk.is_not_trusted AS IsNotTrusted, fk.is_not_for_replication AS NotForReplication
FROM sys.foreign_keys fk JOIN sys.objects o ON o.object_id=fk.parent_object_id
JOIN sys.objects ro ON ro.object_id=fk.referenced_object_id
JOIN sys.foreign_key_columns fkc ON fkc.constraint_object_id=fk.object_id
JOIN sys.columns c ON c.object_id=fkc.parent_object_id AND c.column_id=fkc.parent_column_id
JOIN sys.columns rc ON rc.object_id=fkc.referenced_object_id AND rc.column_id=fkc.referenced_column_id
WHERE o.is_ms_shipped=0 ORDER BY 1,2,3,6
'@)
        Modules = @(Read-Rows $connection "SELECT SCHEMA_NAME(o.schema_id) AS [Schema], o.name AS Name, m.definition AS Definition, m.uses_ansi_nulls AS AnsiNulls, m.uses_quoted_identifier AS QuotedIdentifier FROM sys.sql_modules m JOIN sys.objects o ON o.object_id=m.object_id WHERE o.is_ms_shipped=0 ORDER BY 1,2")
        Defaults = @(Read-Rows $connection "SELECT SCHEMA_NAME(schema_id) AS [Schema], name AS Name, definition AS Definition FROM sys.default_constraints ORDER BY 1,2")
        Checks = @(Read-Rows $connection "SELECT SCHEMA_NAME(schema_id) AS [Schema], name AS Name, definition AS Definition, is_disabled AS IsDisabled, is_not_trusted AS IsNotTrusted FROM sys.check_constraints ORDER BY 1,2")
        Assemblies = @(Read-Rows $connection "SELECT a.name AS Name, a.clr_name AS ClrName, a.permission_set_desc AS PermissionSet, af.file_id AS FileId, af.name AS FileName, CONVERT(varchar(64), HASHBYTES('SHA2_256', af.content), 2) AS ContentHash FROM sys.assemblies a JOIN sys.assembly_files af ON af.assembly_id=a.assembly_id WHERE a.is_user_defined=1 ORDER BY 1,4")
    }
}

function Invoke-TargetBatch($connection, [string]$sql, $transaction = $null) {
    $command = $connection.CreateCommand()
    $command.CommandTimeout = 180
    $command.CommandText = $sql
    if ($transaction) { $command.Transaction = $transaction }
    try { [void]$command.ExecuteNonQuery() } finally { $command.Dispose() }
}

function Invoke-PreservedBatch($connection, [string]$sql, $transaction, $sourceConnection) {
    try { Invoke-TargetBatch $connection $sql $transaction }
    catch {
        $originalFailure = $_
        $procedure = [regex]::Match($sql, '(?i)\bCREATE\s+PROC(?:EDURE)?\s+(?:\[(?<schema>[^\]]+)\]\.)?\[(?<name>[^\]]+)\]')
        if (-not $procedure.Success -or $_.Exception.Message -notmatch 'Invalid column name|binding errors|Invalid object name') { throw }
        $schema = if ($procedure.Groups['schema'].Success) { $procedure.Groups['schema'].Value } else { 'dbo' }
        $procedureName = $procedure.Groups['name'].Value
        $qualifiedProcedure = ('[' + $schema.Replace(']', ']]') + '].[' + $procedureName.Replace(']', ']]') + ']').Replace("'", "''")
        $dependencies = @(Read-Rows $sourceConnection @"
SELECT DISTINCT SCHEMA_NAME(t.schema_id) AS [Schema], t.name AS Name
FROM sys.sql_expression_dependencies d JOIN sys.objects t ON t.object_id=d.referenced_id
WHERE d.referencing_id=OBJECT_ID(N'$qualifiedProcedure') AND t.is_ms_shipped=0 AND t.type IN ('U','V')
ORDER BY 1,2
"@)
        if (-not $dependencies.Count) { throw $originalFailure }
        $renamed = [System.Collections.Generic.List[object]]::new()
        try {
            foreach ($dependency in $dependencies) {
                $qualified = '[' + $dependency.Schema.Replace(']', ']]') + '].[' + $dependency.Name.Replace(']', ']]') + ']'
                $temporaryName = '__SchemaCopy_' + $dependency.Name
                if ($temporaryName.Length -gt 128) { throw 'Temporary dependency name is too long.' }
                Invoke-TargetBatch $connection ("EXEC sys.sp_rename N'" + $qualified.Replace("'", "''") + "', N'" + $temporaryName.Replace("'", "''") + "', N'OBJECT';") $transaction
                $renamed.Add([pscustomobject]@{Schema=$dependency.Schema; Name=$dependency.Name; Temporary=$temporaryName})
            }
            Invoke-TargetBatch $connection $sql $transaction
            Write-Output "Preserved legacy procedure [$schema].[$procedureName] using deferred name resolution."
        } finally {
            for ($j=$renamed.Count-1; $j -ge 0; $j--) {
                $entry = $renamed[$j]
                $qualified = '[' + $entry.Schema.Replace(']', ']]') + '].[' + $entry.Temporary.Replace(']', ']]') + ']'
                Invoke-TargetBatch $connection ("EXEC sys.sp_rename N'" + $qualified.Replace("'", "''") + "', N'" + $entry.Name.Replace("'", "''") + "', N'OBJECT';") $transaction
            }
        }
    }
}

function Complete-TargetMetadata($connection, $sourceConnection, $transaction) {
    # Graph tables automatically receive an extra unique index on creation.
    # Retain exactly the graph indexes already present in the source.
    foreach ($tableName in @('People', 'FriendOf')) {
        $original = @(Read-Rows $sourceConnection "SELECT i.name AS Name FROM sys.indexes i JOIN sys.tables t ON t.object_id=i.object_id WHERE t.schema_id=SCHEMA_ID(N'dbo') AND t.name=N'$tableName' AND i.name LIKE N'GRAPH_UNIQUE_INDEX[_]%'")
        $created = @(Read-Rows $connection "SELECT i.name AS Name FROM sys.indexes i JOIN sys.tables t ON t.object_id=i.object_id WHERE t.schema_id=SCHEMA_ID(N'dbo') AND t.name=N'$tableName' AND i.name LIKE N'GRAPH_UNIQUE_INDEX[_]%'" $transaction)
        foreach ($index in $created) {
            if ($index.Name -notin @($original | ForEach-Object { $_.Name })) {
                foreach ($expected in $original) {
                    if ($expected.Name -notin @($created | ForEach-Object { $_.Name })) { throw 'Expected source graph index was not recreated.' }
                }
                Invoke-TargetBatch $connection ("DROP INDEX [" + $index.Name.Replace(']', ']]') + "] ON dbo.[$tableName];") $transaction
            }
        }
    }
    # This old view has persisted 152-character CustomerName metadata even though
    # its current dependency exposes 302 characters. Preserve its original
    # definition and stale column metadata without changing the source.
    $originalColumn = @(Read-Rows $sourceConnection "SELECT max_length AS MaxLength FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.UV_TaxInfoOld') AND name=N'CustomerName'")
    $createdColumn = @(Read-Rows $connection "SELECT max_length AS MaxLength FROM sys.columns WHERE object_id=OBJECT_ID(N'dbo.UV_TaxInfoOld') AND name=N'CustomerName'" $transaction)
    if ($originalColumn.Count -eq 1 -and $createdColumn.Count -eq 1 -and $originalColumn[0].MaxLength -ne $createdColumn[0].MaxLength) {
        if ($originalColumn[0].MaxLength -ne 304 -or $createdColumn[0].MaxLength -ne 604) { throw 'Unexpected legacy view metadata; review required.' }
        $definition = @(Read-Rows $connection "SELECT definition AS Definition FROM sys.sql_modules WHERE object_id=OBJECT_ID(N'dbo.UV_TaxInfoOld')" $transaction)[0].Definition
        $alterDefinition = $definition -replace '(?im)^(\s*)CREATE\s+VIEW\b', '$1ALTER VIEW'
        Invoke-TargetBatch $connection "EXEC sys.sp_rename N'dbo.CustomerView', N'__SchemaCopy_CustomerView', N'OBJECT'; CREATE TABLE dbo.CustomerView (CustomerID uniqueidentifier NOT NULL, LanguageID int NOT NULL, CustomerName nvarchar(152) NULL, IsIndividual bit NULL);" $transaction
        Invoke-TargetBatch $connection $alterDefinition $transaction
        Invoke-TargetBatch $connection "DROP TABLE dbo.CustomerView; EXEC sys.sp_rename N'dbo.__SchemaCopy_CustomerView', N'CustomerView', N'OBJECT';" $transaction
    }
}

function Get-ComparableRows([string]$category, $rows) {
    $ordinals = @{}
    foreach ($originalRow in $rows) {
        $row = $originalRow | Select-Object *
        if ($category -eq 'Columns') {
            $objectKey = $row.Schema + '.' + $row.Object
            if (-not $ordinals.ContainsKey($objectKey)) { $ordinals[$objectKey] = 0 }
            $ordinals[$objectKey]++
            $row.Ordinal = $ordinals[$objectKey]
            $row.Name = $row.Name -replace '^(graph_id|from_id|from_obj_id|to_id|to_obj_id|\$node_id|\$edge_id|\$from_id|\$to_id)_[A-F0-9]{32}$', '$1_INTERNAL'
        } elseif ($category -eq 'Indexes') {
            $row.ColumnName = $row.ColumnName -replace '^(graph_id|from_id|from_obj_id|to_id|to_obj_id|\$node_id|\$edge_id|\$from_id|\$to_id)_[A-F0-9]{32}$', '$1_INTERNAL'
        } elseif ($category -eq 'Modules') {
            # SQL Server keeps the old declaration text after sp_rename. SMO
            # uses the actual current name when recreating that same module.
            $row.Definition = [regex]::Replace($row.Definition,
                '(?im)^(\s*)(?:CREATE\s+OR\s+ALTER|ALTER|CREATE)\s+(PROCEDURE|PROC|FUNCTION|VIEW|TRIGGER)\s+(?:(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)\s*\.\s*)?(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)',
                { param($match) $match.Groups[1].Value + 'CREATE ' + $match.Groups[2].Value.ToUpperInvariant() + ' [__MODULE__]' })
        }
        $row
    }
}

if ($Mode -eq 'FunctionsOnly') { return }

$source = $null
$target = $null
$master = $null
$smoConnection = $null
try {
    $source = Open-Database $sourceDatabase
    if ($Mode -eq 'Export') {
        $smoRoot = 'C:/Program Files (x86)/Microsoft SQL Server Management Studio 19/Common7/IDE'
        $assemblyResolver = [ResolveEventHandler]{
            param($sender, $eventArgs)
            $simpleName = ([Reflection.AssemblyName]::new($eventArgs.Name)).Name
            foreach ($loaded in [AppDomain]::CurrentDomain.GetAssemblies()) {
                if ($loaded.GetName().Name -eq $simpleName) { return $loaded }
            }
            foreach ($directory in @($smoRoot, (Join-Path $smoRoot 'Extensions/Application'))) {
                $candidate = Join-Path $directory ($simpleName + '.dll')
                if (Test-Path -LiteralPath $candidate) { return [Reflection.Assembly]::LoadFrom($candidate) }
            }
            return $null
        }
        [AppDomain]::CurrentDomain.add_AssemblyResolve($assemblyResolver)
        [void][Reflection.Assembly]::LoadFrom((Join-Path $smoRoot 'Extensions/Application/Microsoft.Identity.Client.dll'))
        foreach ($assemblyName in @('Microsoft.SqlServer.ConnectionInfo.dll', 'Microsoft.SqlServer.Smo.dll', 'Microsoft.SqlServer.SmoExtended.dll', 'Microsoft.SqlServer.SqlEnum.dll')) {
            [void][Reflection.Assembly]::LoadFrom((Join-Path $smoRoot $assemblyName))
        }
        $smoConnection = [Microsoft.SqlServer.Management.Common.ServerConnection]::new()
        $smoConnection.ConnectionString = $builder.ConnectionString
        $smoConnection.StatementTimeout = 180
        $server = [Microsoft.SqlServer.Management.Smo.Server]::new($smoConnection)
        if ($server.Databases.Contains($TargetDatabase)) { throw 'Target already exists; no objects will be overwritten.' }
        $database = $server.Databases[$sourceDatabase]
        $transfer = [Microsoft.SqlServer.Management.Smo.Transfer]::new($database)
        $transfer.CopyAllObjects = $true
        $transfer.CopyAllUsers = $false
        $transfer.CopyAllRoles = $false
        $transfer.CopyAllLogins = $false
        $transfer.CopyData = $false
        $transfer.CopySchema = $true
        $transfer.CreateTargetDatabase = $false
        $transfer.DropDestinationObjectsFirst = $false
        $options = $transfer.Options
        $options.ScriptSchema = $true
        $options.ScriptData = $false
        $options.DriAll = $true
        $options.DriIncludeSystemNames = $true
        $options.Indexes = $true
        $options.Triggers = $true
        $options.ExtendedProperties = $true
        $options.Permissions = $false
        $options.ScriptOwner = $false
        $options.IncludeDatabaseContext = $false
        $options.ScriptBatchTerminator = $false
        $options.NoCollation = $false
        $options.ContinueScriptingOnError = $false
        $batches = @($transfer.ScriptTransfer() | ForEach-Object { [string]$_ })
        if ($batches.Count -eq 0) { throw 'Schema export returned no batches.' }
        foreach ($batch in $batches) {
            if ($batch -match '(?im)^\s*(USE\s|(?:CREATE|ALTER|DROP)\s+DATABASE\b|(?:CREATE|ALTER|DROP)\s+LOGIN\b)') {
                throw 'Export contains a database context or server-level operation; review required.'
            }
        }
        $inventory = Get-Inventory $source
        $inventory | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $inventoryPath -Encoding UTF8
        $batches | Export-Clixml -LiteralPath $batchPath -Encoding UTF8
        $header = "-- Schema only. Source: [$sourceDatabase]. Target: [$TargetDatabase]. No application configuration is changed.`r`nUSE [$TargetDatabase];`r`nGO`r`n"
        $header + ($batches -join "`r`nGO`r`n") + "`r`nGO`r`n" | Set-Content -LiteralPath $schemaPath -Encoding UTF8
        $metadata = [ordered]@{Server=$builder.DataSource; Source=$sourceDatabase; Target=$TargetDatabase; Collation=$database.Collation; Compatibility=[int]$database.CompatibilityLevel; BatchCount=$batches.Count; SourceConfigHash=(Get-FileHash -LiteralPath $configPath -Algorithm SHA256).Hash; ExportedAt=[DateTime]::UtcNow.ToString('o')}
        $metadata | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $artifactDirectory 'metadata.json') -Encoding UTF8
        $metadata | ConvertTo-Json
    } elseif ($Mode -eq 'Create') {
        $metadata = Get-Content -LiteralPath (Join-Path $artifactDirectory 'metadata.json') -Raw | ConvertFrom-Json
        if ($metadata.Source -ne $sourceDatabase -or $metadata.Target -ne $TargetDatabase -or $metadata.Server -ne $builder.DataSource) { throw 'Export does not match the selected source and target.' }
        $exportedInventory = Get-Content -LiteralPath $inventoryPath -Raw | ConvertFrom-Json
        $currentInventory = Get-Inventory $source
        foreach ($key in $currentInventory.Keys) {
            if (($exportedInventory.$key | ConvertTo-Json -Depth 12 -Compress) -cne ($currentInventory[$key] | ConvertTo-Json -Depth 12 -Compress)) { throw "Source schema changed after export: $key" }
        }
        $master = Open-Database 'master'
        $existing = @(Read-Rows $master "SELECT name FROM sys.databases WHERE name=N'$TargetDatabase'")
        if ($existing.Count -and -not $ResumeEmptyTarget) { throw 'Target already exists; no objects will be overwritten.' }
        if ($metadata.Collation -notmatch '^[A-Za-z0-9_]+$') { throw 'Unexpected collation name.' }
        if (-not $existing.Count) {
            Invoke-TargetBatch $master "CREATE DATABASE [$TargetDatabase] COLLATE $($metadata.Collation);"
            Invoke-TargetBatch $master "ALTER DATABASE [$TargetDatabase] SET COMPATIBILITY_LEVEL = $([int]$metadata.Compatibility);"
        }
        $target = Open-Database $TargetDatabase
        $targetObjects = @(Read-Rows $target 'SELECT name FROM sys.objects WHERE is_ms_shipped=0')
        $targetAssemblies = @(Read-Rows $target 'SELECT name FROM sys.assemblies WHERE is_user_defined=1')
        if ($targetObjects.Count -or $targetAssemblies.Count) { throw 'The target is not empty; no objects will be overwritten.' }
        $batches = @(Import-Clixml -LiteralPath $batchPath)
        $transaction = $target.BeginTransaction()
        try {
            # Two existing source views have stale metadata and reference four
            # absent tables. Temporary empty dependencies allow their original
            # definitions and column metadata to be recreated. These tables are
            # removed within this same target-only transaction before commit.
            $temporaryDependencies = @('DistributeData', 'DistributeDataLocations', 'SystemUpdate', 'SystemUpdateLocation')
            foreach ($dependency in $temporaryDependencies) {
                $sourceDependency = @(Read-Rows $source "SELECT name FROM sys.objects WHERE schema_id=SCHEMA_ID(N'dbo') AND name=N'$dependency'")
                if ($sourceDependency.Count) { throw "The source dependency $dependency now exists; temporary definitions must be reviewed." }
            }
            Invoke-TargetBatch $target @'
CREATE TABLE dbo.DistributeData (
 ID uniqueidentifier NOT NULL, SystemID int NULL, MessageType smallint NULL,
 EntityID nvarchar(50) NULL, EntityName nvarchar(100) NULL, EntityInfo nvarchar(max) NULL,
 Direction smallint NULL, Priority smallint NULL, GenerationTime datetime NULL,
 SynchTime datetime NULL, SendTime datetime NULL
);
CREATE TABLE dbo.DistributeDataLocations (
 ID uniqueidentifier NOT NULL, Status smallint NULL, StoreID int NOT NULL, WorkstationID int NOT NULL
);
CREATE TABLE dbo.SystemUpdate (
 ID uniqueidentifier NOT NULL, UpdateVersion nvarchar(50) NULL, UpdateTime datetime NULL,
 PatchFile varbinary(max) NULL, Description nvarchar(500) NULL
);
CREATE TABLE dbo.SystemUpdateLocation (
 ID uniqueidentifier NOT NULL, StoreID int NOT NULL, WorkstationID int NOT NULL, Status int NULL
);
'@ $transaction
            for ($i=0; $i -lt $batches.Count; $i++) {
                try { Invoke-PreservedBatch $target $batches[$i] $transaction $source }
                catch { throw "Schema batch $($i+1)/$($batches.Count) failed: $($_.Exception.Message)" }
                if (($i+1) % 100 -eq 0) { Write-Output "Applied $($i+1)/$($batches.Count) schema batches." }
            }
            foreach ($dependency in $temporaryDependencies) {
                Invoke-TargetBatch $target "DROP TABLE dbo.[$dependency];" $transaction
            }
            Complete-TargetMetadata $target $source $transaction
            $transaction.Commit()
            Write-Output "Created [$TargetDatabase] and committed $($batches.Count) schema batches."
        } catch { $transaction.Rollback(); throw } finally { $transaction.Dispose() }
    } elseif ($Mode -eq 'CompleteMetadata') {
        $target = Open-Database $TargetDatabase
        $transaction = $target.BeginTransaction()
        try {
            Complete-TargetMetadata $target $source $transaction
            $transaction.Commit()
            Write-Output 'Target graph indexes and legacy view metadata now match the source.'
        } catch { $transaction.Rollback(); throw } finally { $transaction.Dispose() }
    } else {
        $target = Open-Database $TargetDatabase
        $sourceInventory = Get-Inventory $source
        $targetInventory = Get-Inventory $target
        $targetInventory | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $artifactDirectory 'target-inventory.json') -Encoding UTF8
        $baseline = Get-Content -LiteralPath $inventoryPath -Raw | ConvertFrom-Json
        $sourceUnchanged = $true
        $comparisons = [ordered]@{}
        foreach ($key in $sourceInventory.Keys) {
            $sourceJson = $sourceInventory[$key] | ConvertTo-Json -Depth 12 -Compress
            $targetJson = $targetInventory[$key] | ConvertTo-Json -Depth 12 -Compress
            if ($sourceJson -cne ($baseline.$key | ConvertTo-Json -Depth 12 -Compress)) { $sourceUnchanged = $false }
            $sourceJson = @(Get-ComparableRows $key $sourceInventory[$key]) | ConvertTo-Json -Depth 12 -Compress
            $targetJson = @(Get-ComparableRows $key $targetInventory[$key]) | ConvertTo-Json -Depth 12 -Compress
            $comparisons[$key] = [ordered]@{SourceCount=@($sourceInventory[$key]).Count; TargetCount=@($targetInventory[$key]).Count; Equal=($sourceJson -ceq $targetJson)}
        }
        $rowCounts = @(Read-Rows $target "SELECT SUM(p.rows) AS TotalRows FROM sys.tables t JOIN sys.partitions p ON p.object_id=t.object_id AND p.index_id IN (0,1) WHERE t.is_ms_shipped=0")
        $metadata = Get-Content -LiteralPath (Join-Path $artifactDirectory 'metadata.json') -Raw | ConvertFrom-Json
        $report = [ordered]@{Server=$builder.DataSource; Source=$sourceDatabase; Target=$TargetDatabase; Compared=$comparisons; SourceSchemaUnchanged=$sourceUnchanged; TargetTotalRows=$rowCounts[0].TotalRows; ApplicationConfigurationUnchanged=((Get-FileHash -LiteralPath $configPath -Algorithm SHA256).Hash -eq $metadata.SourceConfigHash); VerifiedAt=[DateTime]::UtcNow.ToString('o')}
        $report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $reportPath -Encoding UTF8
        $report | ConvertTo-Json -Depth 12
    }
} catch {
    $failure = $_.Exception
    while ($failure.InnerException) { $failure = $failure.InnerException }
    Write-Error $failure.Message
    exit 1
} finally {
    if ($smoConnection) { $smoConnection.Disconnect() }
    if ($source) { $source.Dispose() }
    if ($target) { $target.Dispose() }
    if ($master) { $master.Dispose() }
}
