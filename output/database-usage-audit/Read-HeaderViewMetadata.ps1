$ErrorActionPreference='Stop'
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new([string]$taskConfig.ConnectionStrings.TaxConfiguration)
$taskBuilder['Initial Catalog']='Taxpayers_ِDB'
$taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
try {
 $taskConnection.Open();$taskCommand=$taskConnection.CreateCommand();$taskCommand.CommandTimeout=120
 $taskCommand.CommandText=@'
SELECT c.column_id AS Ordinal,c.name AS Name,TYPE_NAME(c.system_type_id) AS TypeName,c.max_length AS MaxLength,c.precision AS [Precision],c.scale AS Scale,c.is_nullable AS Nullable,c.collation_name AS Collation
FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.UV_TissInfo') ORDER BY c.column_id;
SELECT o.name AS TableName,i.name AS IndexName,i.is_unique AS IsUnique,c.name AS ColumnName,ic.key_ordinal AS KeyOrdinal
FROM [RWP_Sale_DB_Bakhshi].sys.objects o JOIN [RWP_Sale_DB_Bakhshi].sys.indexes i ON i.object_id=o.object_id
JOIN [RWP_Sale_DB_Bakhshi].sys.index_columns ic ON ic.object_id=i.object_id AND ic.index_id=i.index_id
JOIN [RWP_Sale_DB_Bakhshi].sys.columns c ON c.object_id=ic.object_id AND c.column_id=ic.column_id
WHERE o.name IN ('SaleInvoiceCustomField','SaleInvoiceLineItemReference') AND ic.key_ordinal>0 ORDER BY o.name,i.name,ic.key_ordinal;
SELECT
 (SELECT COUNT_BIG(*) FROM dbo.OmidTaxUnitMapping) AS IndependentMappingRows,
 (SELECT COUNT_BIG(*) FROM [RWP_Sale_DB_Bakhshi].dbo.OmidTaxUnitMapping) AS SourceMappingRows,
 (SELECT COUNT_BIG(*) FROM (SELECT InvoiceID,LineItemID FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceLineItemReference GROUP BY InvoiceID,LineItemID HAVING COUNT_BIG(*)>1) q) AS MultipleReferenceGroups;
SELECT CONVERT(varchar(19),x.d,126) AS InputDate,
 CONCAT(CAST(x.d AS date),'T',FORMAT(x.d,'hh\:mm\:ss'),'Z') AS OldText,
 CONCAT(CAST(x.d AS date),'T',CONVERT(char(8),x.d,108),'Z') AS CorrectedText
FROM (VALUES (CONVERT(datetime,'2026-12-27T00:15:30',126)),(CONVERT(datetime,'2026-12-27T11:15:30',126)),
 (CONVERT(datetime,'2026-12-27T12:15:30',126)),(CONVERT(datetime,'2026-12-27T17:15:30',126)),(CONVERT(datetime,NULL))) x(d);
SELECT COUNT_BIG(*) AS ActualHeaderRows FROM dbo.UV_TissInfo OPTION(MAXDOP 1);
'@
 $taskAdapter=[System.Data.SqlClient.SqlDataAdapter]::new($taskCommand);$taskData=[System.Data.DataSet]::new();[void]$taskAdapter.Fill($taskData)
 $taskResult=@(foreach($taskTable in $taskData.Tables){,@(foreach($taskRow in $taskTable.Rows){$taskRecord=[ordered]@{};foreach($taskColumn in $taskTable.Columns){$taskRecord[$taskColumn.ColumnName]=if($taskRow.IsNull($taskColumn)){$null}else{$taskRow[$taskColumn]}};[pscustomobject]$taskRecord})})
 $taskResult|ConvertTo-Json -Depth 9|Set-Content -LiteralPath (Join-Path $PSScriptRoot 'header-diagnostics.json') -Encoding UTF8
 [pscustomobject]@{ColumnCount=$taskData.Tables[0].Rows.Count;Indexes=$taskResult[1];MappingAndReferences=$taskResult[2];TimeExamples=$taskResult[3];ActualRows=$taskResult[4]}|ConvertTo-Json -Depth 9
}finally{$taskConnection.Dispose()}
