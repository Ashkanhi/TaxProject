$ErrorActionPreference='Stop'
$perfRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$perfConfig=Get-Content (Join-Path $perfRoot 'TaxWebAppCore8/appsettings.json') -Raw|ConvertFrom-Json
$perfScope=Get-Content (Join-Path $perfRoot 'output/modian-database/scope.json') -Raw|ConvertFrom-Json
$perfBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($perfConfig.ConnectionStrings.TaxConfiguration)
$perfBuilder['Initial Catalog']=$perfScope.NewDatabase
$perfBuilder['Application Name']='Read-only cartable performance inspection'
$perfConnection=[Data.SqlClient.SqlConnection]::new($perfBuilder.ConnectionString)
function Read-PerfRows([string]$sql) {
 $perfCommand=$perfConnection.CreateCommand();$perfCommand.CommandText=$sql;$perfCommand.CommandTimeout=15
 try {$perfReader=$perfCommand.ExecuteReader();$perfRows=[Collections.Generic.List[object]]::new()
  try {while($perfReader.Read()){$perfRow=[ordered]@{};for($perfI=0;$perfI -lt $perfReader.FieldCount;$perfI++){$perfValue=$perfReader.GetValue($perfI);$perfRow[$perfReader.GetName($perfI)]=if($perfValue -is [DBNull]){$null}elseif($perfValue -is [DateTime]){$perfValue.ToString('o')}else{$perfValue}};$perfRows.Add([pscustomobject]$perfRow)}}finally{$perfReader.Dispose()};return ,($perfRows.ToArray())
 }finally{$perfCommand.Dispose()}
}
try{
 $perfConnection.Open()
 $perfReport=[ordered]@{CheckedAtUtc=[DateTime]::UtcNow.ToString('o');Database=$perfScope.NewDatabase;ReadOnly=$true}
 $perfReport.Active=Read-PerfRows @'
 SELECT R.session_id,S.program_name,R.status,R.command,R.total_elapsed_time AS ElapsedMs,R.cpu_time AS CpuMs,R.logical_reads,R.reads,R.writes,R.wait_type,R.wait_time,R.blocking_session_id,R.granted_query_memory,
 SUBSTRING(T.text,(R.statement_start_offset/2)+1,((CASE WHEN R.statement_end_offset=-1 THEN DATALENGTH(T.text) ELSE R.statement_end_offset END-R.statement_start_offset)/2)+1) AS CurrentStatement
 FROM sys.dm_exec_requests R JOIN sys.dm_exec_sessions S ON S.session_id=R.session_id
 CROSS APPLY sys.dm_exec_sql_text(R.sql_handle) T
 WHERE R.session_id<>@@SPID AND (R.database_id=DB_ID() OR T.objectid=OBJECT_ID(N'dbo.Usp_UpdateTaxCartable'))
 ORDER BY R.total_elapsed_time DESC;
'@
 $perfReport.ProcedureStats=Read-PerfRows @'
 SELECT OBJECT_NAME(P.object_id) AS ProcedureName,P.execution_count,P.last_elapsed_time/1000 AS LastElapsedMs,P.last_worker_time/1000 AS LastCpuMs,
 P.last_logical_reads,P.last_logical_writes,P.max_elapsed_time/1000 AS MaxElapsedMs,P.last_execution_time
 FROM sys.dm_exec_procedure_stats P WHERE P.database_id=DB_ID() AND P.object_id=OBJECT_ID(N'dbo.Usp_UpdateTaxCartable');
'@
 $perfReport.Tables=Read-PerfRows @'
 SELECT T.name,SUM(P.rows) AS ApproximateRows FROM sys.tables T JOIN sys.partitions P ON P.object_id=T.object_id AND P.index_id IN(0,1)
 WHERE T.name IN(N'TaxpayerInvoiceHeader',N'TaxpayerInvoiceDetail') GROUP BY T.name;
'@
 $perfReport.ReaderColumns=Read-PerfRows @'
 SELECT column_ordinal,name,system_type_name,error_number,error_message
 FROM sys.dm_exec_describe_first_result_set_for_object(OBJECT_ID(N'dbo.Usp_IndependentRima_ReadPreparedInvoice'),0)
 ORDER BY column_ordinal;
'@
 $perfReport.HeavyStatements=Read-PerfRows @'
 SELECT TOP(5) Q.execution_count,Q.last_elapsed_time/1000 AS LastElapsedMs,Q.last_worker_time/1000 AS LastCpuMs,Q.last_logical_reads,Q.last_logical_writes,
 SUBSTRING(T.text,(Q.statement_start_offset/2)+1,((CASE WHEN Q.statement_end_offset=-1 THEN DATALENGTH(T.text) ELSE Q.statement_end_offset END-Q.statement_start_offset)/2)+1) AS StatementText
 FROM sys.dm_exec_query_stats Q CROSS APPLY sys.dm_exec_sql_text(Q.sql_handle) T
 WHERE T.dbid=DB_ID() AND T.objectid=OBJECT_ID(N'dbo.Usp_UpdateTaxCartable')
 ORDER BY Q.last_elapsed_time DESC;
'@
 $perfReport|ConvertTo-Json -Depth 10|Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cartable-performance-current.json') -Encoding UTF8
 [pscustomobject]@{Database=$perfReport.Database;Active=$perfReport.Active;ProcedureStats=$perfReport.ProcedureStats;Tables=$perfReport.Tables;ReaderColumnCount=$perfReport.ReaderColumns.Count;HeavyStatements=$perfReport.HeavyStatements}|ConvertTo-Json -Depth 8
}finally{$perfConnection.Dispose()}
