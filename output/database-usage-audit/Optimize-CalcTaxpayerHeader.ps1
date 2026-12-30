$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskDatabase='Taxpayers_ِDB'
$taskFolder=Join-Path $PSScriptRoot ('calc-header-optimization-'+(Get-Date -Format 'yyyyMMdd-HHmmss'))
[void](New-Item -ItemType Directory -Path $taskFolder)
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'catalog.json') -Destination (Join-Path $taskFolder 'catalog-before.json')
$taskSql=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Uv_CalcTaxpayer_Header.sql') -Raw -Encoding UTF8
$taskSql|Set-Content -LiteralPath (Join-Path $taskFolder 'new-view.sql') -Encoding UTF8
$taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new([string]$taskConfig.ConnectionStrings.TaxConfiguration)
$taskBuilder['Initial Catalog']=$taskDatabase
$taskBuilder['Application Name']='Codex authorized calc-header view optimization'
$taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
$taskTransaction=$null
function New-TaskCommand([string]$sql) {
 $taskCmd=$taskConnection.CreateCommand();$taskCmd.CommandTimeout=180;$taskCmd.CommandText=$sql
 if($null -ne $taskTransaction){$taskCmd.Transaction=$taskTransaction}
 return $taskCmd
}
function Read-TaskRows([string]$sql) {
 $taskCmd=New-TaskCommand $sql;$taskReader=$taskCmd.ExecuteReader()
 try{while($taskReader.Read()){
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
function Convert-TaskCreateOrAlter([string]$definition,[string]$kind) {
 return [regex]::new('(?is)\b(?:CREATE\s+OR\s+ALTER|CREATE|ALTER)\s+'+$kind+'\b').Replace($definition,('CREATE OR ALTER '+$kind),1)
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
) x) AS NewOnlyGroups OPTION(MAXDOP 1);
"@)[0]
}
function Get-TaskViewBody([string]$definition) {
 $taskAs=[regex]::Match($definition,'(?im)^\s*AS\s*$')
 if(-not $taskAs.Success){throw 'View AS boundary not found.'}
 return $definition.Substring($taskAs.Index+$taskAs.Length).Trim().TrimEnd(';')
}
try {
 $taskConnection.Open()
 if(@(Read-TaskRows 'SELECT DB_NAME() AS Name;')[0].Name -cne $taskDatabase){throw 'Unexpected database.'}
 $taskSaved=@(Read-TaskRows @'
SELECT o.object_id AS Id,o.name AS Name,RTRIM(o.type) AS Type,m.definition AS Definition,
m.uses_ansi_nulls AS AnsiNulls,m.uses_quoted_identifier AS QuotedIdentifier,m.is_schema_bound AS SchemaBound
FROM sys.objects o JOIN sys.sql_modules m ON m.object_id=o.object_id WHERE o.schema_id=SCHEMA_ID(N'dbo')
AND o.name IN(N'UV_TissInfo',N'Uv_CalcTaxpayer_Header',N'TaxGovermentGetInvoiceDetailForSend',N'Usp_UpdateTaxCartable');
'@)
 if(@($taskSaved|Where-Object Name -eq 'Uv_CalcTaxpayer_Header').Count){throw 'Target name already exists.'}
 $taskOld=@($taskSaved|Where-Object Name -eq 'UV_TissInfo')
 $taskParents=@($taskSaved|Where-Object {$_.Name -in @('TaxGovermentGetInvoiceDetailForSend','Usp_UpdateTaxCartable')})
 if($taskOld.Count -ne 1 -or $taskParents.Count -ne 2){throw 'Expected view/procedures missing.'}
 if(@($taskSaved|Where-Object {$_.SchemaBound -or -not $_.AnsiNulls -or -not $_.QuotedIdentifier}).Count){throw 'Unexpected module SET options or schema binding.'}
 $taskIncoming=@(Read-TaskRows @'
SELECT OBJECT_SCHEMA_NAME(referencing_id) AS SchemaName,OBJECT_NAME(referencing_id) AS Name
FROM sys.sql_expression_dependencies WHERE referenced_id=OBJECT_ID(N'dbo.UV_TissInfo');
'@)
 if(@($taskIncoming|Where-Object {$_.SchemaName -ne 'dbo' -or $_.Name -notin @($taskParents.Name)}).Count){throw 'Unexpected dependent module.'}
 if(@(Read-TaskRows "SELECT name FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.UV_TissInfo') AND index_id>0;").Count){throw 'Indexed view requires separate handling.'}
 if(@(Read-TaskRows "SELECT major_id FROM sys.crypt_properties WHERE class=1 AND major_id IN(OBJECT_ID(N'dbo.TaxGovermentGetInvoiceDetailForSend'),OBJECT_ID(N'dbo.Usp_UpdateTaxCartable'));").Count){throw 'Signed dependent module requires preservation of its signature.'}
 $taskSaved|ConvertTo-Json -Depth 10|Set-Content -LiteralPath (Join-Path $taskFolder 'module-definitions-before.json') -Encoding UTF8
 $taskToken=[regex]::new('(?i)\[dbo\]\.\[UV_TissInfo\]')
 $taskUpdates=[System.Collections.Generic.List[object]]::new()
 foreach($taskParent in $taskParents){
  if($taskParent.Type -ne 'P' -or $taskToken.Matches($taskParent.Definition).Count -lt 1){throw 'Unexpected parent module format.'}
  $taskDefinition=Convert-TaskCreateOrAlter $taskParent.Definition 'PROCEDURE'
  $taskUpdated=$taskToken.Replace($taskDefinition,'[dbo].[Uv_CalcTaxpayer_Header]')
  $taskUpdates.Add([pscustomobject]@{Name=$taskParent.Name;Id=$taskParent.Id;Definition=$taskUpdated})
  $taskUpdated|Set-Content -LiteralPath (Join-Path $taskFolder ($taskParent.Name+'.sql')) -Encoding UTF8
 }
 $taskOldDdl=Convert-TaskCreateOrAlter $taskOld[0].Definition 'VIEW'
 $taskRestore="USE [$taskDatabase];`nGO`nSET XACT_ABORT ON;`nBEGIN TRANSACTION;`nIF OBJECT_ID(N'dbo.UV_TissInfo',N'V') IS NULL AND OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Header',N'V') IS NOT NULL`n EXEC sys.sp_rename N'dbo.Uv_CalcTaxpayer_Header',N'UV_TissInfo',N'OBJECT';`nGO`nSET ANSI_NULLS ON;`nGO`nSET QUOTED_IDENTIFIER ON;`nGO`n$taskOldDdl`nGO`n"
 foreach($taskParent in $taskParents){$taskRestore+=(Convert-TaskCreateOrAlter $taskParent.Definition 'PROCEDURE')+"`nGO`n"}
 $taskRestore+="COMMIT TRANSACTION;`nGO`n"
 $taskRestore|Set-Content -LiteralPath (Join-Path $taskFolder 'restore-previous-modules.sql') -Encoding UTF8

 $taskTransaction=$taskConnection.BeginTransaction()
 Invoke-TaskSql 'SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON; SET XACT_ABORT ON;'
 Invoke-TaskSql $taskSql
 $taskOldColumns=Get-TaskColumns 'UV_TissInfo';$taskNewColumns=Get-TaskColumns 'Uv_CalcTaxpayer_Header'
 if(($taskOldColumns|ConvertTo-Json -Depth 5 -Compress) -cne ($taskNewColumns|ConvertTo-Json -Depth 5 -Compress)){
  [pscustomobject]@{Old=$taskOldColumns;New=$taskNewColumns}|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $taskFolder 'schema-mismatch.json') -Encoding UTF8
  throw 'The output schema differs.'
 }
 $taskColumns=($taskOldColumns|ForEach-Object {'['+$_.Name.Replace(']',']]')+']'}) -join ','
 $taskCanonical="CONVERT(nvarchar(4000),CONCAT(CAST(h.InvoiceDate AS date),'T',CONVERT(char(8),h.InvoiceDate,108),'Z'))"
 $taskProjection=($taskOldColumns|ForEach-Object {if($_.Name -eq 'indatim'){"$taskCanonical AS [indatim]"}else{'h.['+$_.Name.Replace(']',']]')+']'}}) -join ','
 Write-Output "Verified identical output schema ($($taskOldColumns.Count) columns)."

 # Test every hour at minute/second boundaries on a leap date and year boundary.
 $taskClock=@(Read-TaskRows @'
WITH Hours AS (SELECT n FROM (VALUES(0),(1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12),(13),(14),(15),(16),(17),(18),(19),(20),(21),(22),(23)) q(n)),
Cases AS (SELECT DATEADD(second,h.n*3600+m.n*60+s.n,d.dt) AS InvoiceDate FROM Hours h
CROSS JOIN(VALUES(0),(15),(59)) m(n) CROSS JOIN(VALUES(0),(30),(59)) s(n)
CROSS JOIN(VALUES(CONVERT(datetime,'20240229',112)),(CONVERT(datetime,'20261231',112))) d(dt)
UNION ALL SELECT CONVERT(datetime,NULL)),
Strings AS (SELECT InvoiceDate,CONCAT(CAST(InvoiceDate AS date),'T',FORMAT(InvoiceDate,'hh\:mm\:ss'),'Z') AS OldText,
CONVERT(nvarchar(4000),CONCAT(CAST(InvoiceDate AS date),'T',CONVERT(char(8),InvoiceDate,108),'Z')) AS NewText,
CASE WHEN InvoiceDate IS NULL THEN 'TZ' ELSE CONVERT(char(19),InvoiceDate,126)+'Z' END AS Expected FROM Cases)
SELECT COUNT_BIG(*) AS Cases,SUM(CASE WHEN NewText<>Expected THEN CONVERT(bigint,1) ELSE 0 END) AS WrongNewTimes,
SUM(CASE WHEN OldText<>NewText THEN CONVERT(bigint,1) ELSE 0 END) AS OldClockErrors,
SUM(CASE WHEN InvoiceDate IS NULL AND NewText='TZ' THEN 1 ELSE 0 END) AS LegacyNullCasesPreserved FROM Strings OPTION(MAXDOP 1);
'@)[0]
 if($taskClock.WrongNewTimes -ne 0 -or $taskClock.LegacyNullCasesPreserved -ne 1){throw 'Clock conversion cases failed.'}
 Write-Output "Verified $($taskClock.Cases) timestamp cases; $($taskClock.OldClockErrors) old 12-hour errors corrected."

 # Actual independent view, without filling any application table.
 $taskWatch=[Diagnostics.Stopwatch]::StartNew()
 Invoke-TaskSql "SELECT $taskProjection,h.indatim AS __OldIndatim INTO #ActualOld FROM dbo.UV_TissInfo h OPTION(MAXDOP 1);"
 $taskWatch.Stop();$taskActualOldMs=$taskWatch.Elapsed.TotalMilliseconds
 $taskWatch.Restart();Invoke-TaskSql 'SELECT * INTO #ActualNew FROM dbo.Uv_CalcTaxpayer_Header OPTION(MAXDOP 1);'
 $taskWatch.Stop();$taskActualNewMs=$taskWatch.Elapsed.TotalMilliseconds
 $taskActual=Compare-TaskTemp '#ActualOld' '#ActualNew' $taskColumns
 if($taskActual.OldRows -ne $taskActual.NewRows -or $taskActual.OldOnlyGroups -ne 0 -or $taskActual.NewOnlyGroups -ne 0){throw 'Actual outputs differ beyond the approved clock fix.'}
 $taskActualClockRows=@(Read-TaskRows 'SELECT COUNT_BIG(*) AS N FROM #ActualOld WHERE __OldIndatim COLLATE Latin1_General_100_BIN2<>indatim COLLATE Latin1_General_100_BIN2;')[0].N
 $taskActualVersions=@(Read-TaskRows 'SELECT Ver,COUNT_BIG(*) AS Rows FROM #ActualNew GROUP BY Ver;')
 Invoke-TaskSql 'DROP TABLE #ActualOld,#ActualNew;'
 $taskMapping=@(Read-TaskRows 'SELECT COUNT_BIG(*) AS Rows FROM dbo.OmidTaxUnitMapping;')[0].Rows
 Write-Output "Verified actual independent output: $($taskActual.OldRows) rows; only $taskActualClockRows intentional timestamp corrections."

 # Supplemental real-data coverage: copy only mappings to a session-local temp
 # table. Both SELECT bodies use it. The independent mapping table remains intact.
 Invoke-TaskSql 'SELECT * INTO #HeaderAuditMapping FROM [RWP_Sale_DB_Bakhshi].dbo.OmidTaxUnitMapping; CREATE INDEX IX_HeaderAuditMapping ON #HeaderAuditMapping(UnitOfMeasureID) INCLUDE(TaxUnitID);'
 $taskSupplementalMapping=@(Read-TaskRows 'SELECT COUNT_BIG(*) AS Rows FROM #HeaderAuditMapping;')[0].Rows
 if($taskSupplementalMapping -eq 0){throw 'Source mapping unavailable for supplemental retail coverage.'}
 $taskOldBody=Get-TaskViewBody $taskOld[0].Definition
 $taskNewBody=Get-TaskViewBody $taskSql
 $taskMappingToken=[regex]::new('(?i)\[dbo\]\.\[OmidTaxUnitMapping\]')
 if($taskMappingToken.Matches($taskOldBody).Count -ne 1 -or $taskMappingToken.Matches($taskNewBody).Count -ne 1){throw 'Unexpected mapping reference text.'}
 $taskOldBody=$taskMappingToken.Replace($taskOldBody,'#HeaderAuditMapping')
 $taskNewBody=$taskMappingToken.Replace($taskNewBody,'#HeaderAuditMapping')
 # Range predicates outside a windowed UNION can stay above the window operator.
 # Put the same complete-invoice range in each branch for bounded validation.
 $taskOldBody=[regex]::Replace($taskOldBody,'(?i)FROM\s+\[dbo\]\.\[UV_TaxInfo_BulkSale\]', 'FROM [dbo].[UV_TaxInfo_BulkSale] AS B')
 $taskOldParts=[regex]::Split($taskOldBody,'(?im)^\s*UNION\s+ALL\s*$')
 $taskNewParts=[regex]::Split($taskNewBody,'(?im)^\s*UNION\s+ALL\s*$')
 if($taskOldParts.Count -ne 2 -or $taskNewParts.Count -ne 2){throw 'Expected two UNION branches.'}
 $taskBounds=@(Read-TaskRows @'
WITH Ordered AS (
 SELECT InvoiceID,ROW_NUMBER() OVER(ORDER BY InvoiceID) AS rn,COUNT_BIG(*) OVER() AS total
 FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoice WITH(NOLOCK)
 WHERE BusinessDate>CONVERT(date,'20240320',112) AND InvoiceTypeID IS NULL
)
SELECT InvoiceID FROM Ordered WHERE (rn-1)%((total+15)/16)=0 ORDER BY rn OPTION(MAXDOP 1);
'@)
 $taskPartitionCount=[Math]::Max(1,$taskBounds.Count)
 $taskChecks=[System.Collections.Generic.List[object]]::new();$taskTotalRows=[long]0;$taskTotalCorrections=[long]0
 for($taskPart=0;$taskPart -lt $taskPartitionCount;$taskPart++){
  $taskFilters=[System.Collections.Generic.List[string]]::new()
  if($taskPart -gt 0){$taskFilters.Add("h.InvoiceID>=CONVERT(uniqueidentifier,'$($taskBounds[$taskPart].InvoiceID)')")}
  if($taskPart+1 -lt $taskBounds.Count){$taskFilters.Add("h.InvoiceID<CONVERT(uniqueidentifier,'$($taskBounds[$taskPart+1].InvoiceID)')")}
  $taskWhere=if($taskFilters.Count){' WHERE '+($taskFilters -join ' AND ')}else{''}
  $taskRetailWhere=$taskWhere.Replace('h.InvoiceID','SI.InvoiceID')
  $taskBulkWhere=$taskWhere.Replace('h.InvoiceID','B.DocumentID')
  $taskOldMs=0.0;$taskNewMs=0.0
  $taskOrder=if($taskPart%2 -eq 0){@('Old','New')}else{@('New','Old')}
  foreach($taskVersion in $taskOrder){
   $taskParts=if($taskVersion -eq 'Old'){$taskOldParts}else{$taskNewParts}
   $taskBody=$taskParts[0]+"`n"+$taskRetailWhere+"`nUNION ALL`n"+$taskParts[1]+"`n"+$taskBulkWhere
   $taskSelect=if($taskVersion -eq 'Old'){"$taskProjection,h.indatim AS __OldIndatim"}else{'h.*'}
   $taskWatch.Restart()
   Invoke-TaskSql "SELECT $taskSelect INTO #Full$taskVersion FROM (`n$taskBody`n) h OPTION(MAXDOP 1);"
   $taskWatch.Stop()
   if($taskVersion -eq 'Old'){$taskOldMs=$taskWatch.Elapsed.TotalMilliseconds}else{$taskNewMs=$taskWatch.Elapsed.TotalMilliseconds}
  }
  $taskCheck=Compare-TaskTemp '#FullOld' '#FullNew' $taskColumns
  if($taskCheck.OldRows -ne $taskCheck.NewRows -or $taskCheck.OldOnlyGroups -ne 0 -or $taskCheck.NewOnlyGroups -ne 0){throw "Supplemental outputs differ beyond the clock fix in partition $($taskPart+1)."}
  $taskCorrections=@(Read-TaskRows 'SELECT COUNT_BIG(*) AS N FROM #FullOld WHERE __OldIndatim COLLATE Latin1_General_100_BIN2<>indatim COLLATE Latin1_General_100_BIN2;')[0].N
  $taskTotalRows+=$taskCheck.OldRows;$taskTotalCorrections+=$taskCorrections
  $taskChecks.Add([pscustomobject]@{Partition=$taskPart+1;Rows=$taskCheck.OldRows;IntentionalTimestampCorrections=$taskCorrections;OtherDifferenceGroups=0;OldMaterializeMs=$taskOldMs;NewMaterializeMs=$taskNewMs})
  Invoke-TaskSql 'DROP TABLE #FullOld,#FullNew;'
  Write-Output "Verified supplemental partition $($taskPart+1)/$taskPartitionCount; matched rows: $taskTotalRows."
 }
 if(@(Read-TaskRows 'SELECT COUNT_BIG(*) AS Rows FROM dbo.OmidTaxUnitMapping;')[0].Rows -ne $taskMapping){throw 'Independent mapping changed during validation.'}
 Invoke-TaskSql 'DROP TABLE #HeaderAuditMapping;'

 Invoke-TaskSql 'DROP VIEW dbo.Uv_CalcTaxpayer_Header;'
 Invoke-TaskSql "EXEC sys.sp_rename N'dbo.UV_TissInfo',N'Uv_CalcTaxpayer_Header',N'OBJECT';"
 Invoke-TaskSql $taskSql
 foreach($taskUpdate in $taskUpdates){Invoke-TaskSql $taskUpdate.Definition}
 Invoke-TaskSql 'SELECT TOP(0) * FROM dbo.Uv_CalcTaxpayer_Header;'
 $taskFinal=@(Read-TaskRows @'
SELECT OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Header',N'V') AS NewId,OBJECT_ID(N'dbo.UV_TissInfo',N'V') AS OldId,
(SELECT COUNT(*) FROM sys.sql_expression_dependencies WHERE referenced_entity_name=N'UV_TissInfo' AND (referenced_database_name IS NULL OR referenced_database_name=DB_NAME())) AS OldReferences,
(SELECT COUNT(DISTINCT referencing_id) FROM sys.sql_expression_dependencies WHERE referenced_id=OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Header')
 AND referencing_id IN(OBJECT_ID(N'dbo.TaxGovermentGetInvoiceDetailForSend'),OBJECT_ID(N'dbo.Usp_UpdateTaxCartable'))) AS UpdatedParentCount;
'@)[0]
 if($taskFinal.NewId -ne $taskOld[0].Id -or $null -ne $taskFinal.OldId -or $taskFinal.OldReferences -ne 0 -or $taskFinal.UpdatedParentCount -ne 2){throw 'Final rename/dependency check failed.'}
 $taskTransaction.Commit();$taskTransaction.Dispose();$taskTransaction=$null
 $taskResult=[pscustomobject]@{Database=$taskDatabase;OldName='UV_TissInfo';NewName='Uv_CalcTaxpayer_Header';PreservedObjectId=$taskFinal.NewId;OutputColumnCount=$taskOldColumns.Count;
  ClockTests=$taskClock;ActualRowsCompared=$taskActual.OldRows;ActualIntentionalTimestampCorrections=$taskActualClockRows;ActualOutputVersions=$taskActualVersions;
  ActualOldMaterializeMs=$taskActualOldMs;ActualNewMaterializeMs=$taskActualNewMs;IndependentMappingRows=$taskMapping;
  SupplementalTempMappingRows=$taskSupplementalMapping;SupplementalRowsCompared=$taskTotalRows;SupplementalIntentionalTimestampCorrections=$taskTotalCorrections;
  AllOtherValuesAndDuplicateCountsEqual=$true;UpdatedProcedures=@($taskUpdates.Name);Partitions=$taskChecks;
  SupplementalOldTotalMs=($taskChecks|Measure-Object OldMaterializeMs -Sum).Sum;SupplementalNewTotalMs=($taskChecks|Measure-Object NewMaterializeMs -Sum).Sum;
  TimingNote='MAXDOP 1, alternating partition order, old canonical timestamp normalization included in the old query. Supplemental mappings exist only in a local temp table. Not a controlled production benchmark.';
  IntentionalBehaviorChange='indatim uses a 24-hour clock in both retail and bulk branches; legacy NULL-date TZ and Z suffix retained.';BackupDirectory=$taskFolder}
 $taskResult|ConvertTo-Json -Depth 12|Set-Content -LiteralPath (Join-Path $taskFolder 'result.json') -Encoding UTF8
 $taskResult|Select-Object Database,OldName,NewName,OutputColumnCount,ActualRowsCompared,ActualIntentionalTimestampCorrections,IndependentMappingRows,SupplementalRowsCompared,SupplementalIntentionalTimestampCorrections,AllOtherValuesAndDuplicateCountsEqual,SupplementalOldTotalMs,SupplementalNewTotalMs,BackupDirectory|ConvertTo-Json
}catch{
 if($null -ne $taskTransaction){try{$taskTransaction.Rollback()}catch{};$taskTransaction.Dispose();$taskTransaction=$null}
 throw
}finally{$taskConnection.Dispose()}
