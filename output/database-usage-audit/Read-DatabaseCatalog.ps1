$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskScope=Get-Content -LiteralPath (Join-Path $taskRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskBase=[System.Data.SqlClient.SqlConnectionStringBuilder]::new($taskConfig.ConnectionStrings.TaxConfiguration)
$taskCatalogs=[System.Collections.Generic.List[object]]::new()
foreach($taskDatabase in @($taskBase.InitialCatalog,$taskScope.NewDatabase)|Select-Object -Unique){
    $taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new($taskBase.ConnectionString)
    $taskBuilder['Initial Catalog']=$taskDatabase
    $taskBuilder['Application Name']='Codex read-only object usage audit'
    $taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
    try{
        $taskConnection.Open()
        $taskCommand=$taskConnection.CreateCommand();$taskCommand.CommandTimeout=30
        $taskCommand.CommandText=@'
SELECT DB_NAME() AS DatabaseName,CONVERT(nvarchar(128),SERVERPROPERTY('ServerName')) AS ServerName;
SELECT o.object_id AS Id,SCHEMA_NAME(o.schema_id) AS [Schema],o.name AS Name,RTRIM(o.type) AS Type,o.type_desc AS TypeDescription,
 OBJECT_SCHEMA_NAME(o.parent_object_id) AS ParentSchema,OBJECT_NAME(o.parent_object_id) AS ParentName,
 m.definition AS Definition,m.is_schema_bound AS SchemaBound
FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id=o.object_id
WHERE o.is_ms_shipped=0 ORDER BY 2,3;
SELECT referencing_id AS ReferencingId,referenced_id AS ReferencedId,
 referenced_server_name AS ReferencedServer,referenced_database_name AS ReferencedDatabase,
 referenced_schema_name AS ReferencedSchema,referenced_entity_name AS ReferencedName,
 is_schema_bound_reference AS SchemaBound,is_ambiguous AS Ambiguous
FROM sys.sql_expression_dependencies ORDER BY referencing_id,referenced_entity_name;
SELECT i.object_id AS TableId,SCHEMA_NAME(o.schema_id) AS [Schema],o.name AS ParentName,
 i.name AS Name,i.type_desc AS TypeDescription,i.is_unique AS IsUnique,i.is_primary_key AS IsPrimaryKey,
 i.is_unique_constraint AS IsUniqueConstraint
FROM sys.indexes i JOIN sys.objects o ON o.object_id=i.object_id
WHERE o.is_ms_shipped=0 AND i.index_id>0 ORDER BY 2,3,4;
SELECT SCHEMA_NAME(schema_id) AS [Schema],name AS Name,'TT' AS Type FROM sys.table_types WHERE is_user_defined=1;
'@
        $taskAdapter=[System.Data.SqlClient.SqlDataAdapter]::new($taskCommand);$taskData=[System.Data.DataSet]::new();[void]$taskAdapter.Fill($taskData)
        $taskLists=@()
        foreach($taskTable in $taskData.Tables){
            $taskRows=@(foreach($taskRow in $taskTable.Rows){$taskRecord=[ordered]@{};foreach($taskColumn in $taskTable.Columns){$taskRecord[$taskColumn.ColumnName]=if($taskRow.IsNull($taskColumn)){$null}else{$taskRow[$taskColumn]}};[pscustomobject]$taskRecord})
            $taskLists+=,@($taskRows)
        }
        $taskCatalogs.Add([pscustomobject]@{Database=$taskDatabase;Server=$taskLists[0][0].ServerName;Objects=$taskLists[1];Dependencies=$taskLists[2];Indexes=$taskLists[3];TableTypes=$taskLists[4]})
    }finally{$taskConnection.Dispose()}
}
$taskCatalogs.ToArray()|ConvertTo-Json -Depth 14|Set-Content -LiteralPath (Join-Path $PSScriptRoot 'catalog.json') -Encoding UTF8
$taskCatalogs|ForEach-Object {[pscustomobject]@{Database=$_.Database;Objects=$_.Objects.Count;Dependencies=$_.Dependencies.Count;Indexes=$_.Indexes.Count}|ConvertTo-Json -Compress}
