$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$liveRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$liveConfig=Get-Content (Join-Path $liveRoot 'TaxWebAppCore8/appsettings.json') -Raw|ConvertFrom-Json
$liveScope=Get-Content (Join-Path $liveRoot 'output/modian-database/scope.json') -Raw|ConvertFrom-Json
$liveBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($liveConfig.ConnectionStrings.TaxConfiguration)
$liveBuilder['Initial Catalog']=$liveScope.NewDatabase
$liveBuilder['Application Name']='Independent prepared cartable authorized execution'
$liveConnection=[Data.SqlClient.SqlConnection]::new($liveBuilder.ConnectionString)
$liveReport=[ordered]@{StartedAtUtc=[DateTime]::UtcNow.ToString('o');Database=$liveScope.NewDatabase;SourceDatabase=$liveScope.OriginalDatabase;ExternalApiCalled=$false;Completed=$false}
$liveReportPath=Join-Path $PSScriptRoot 'prepared-cartable-live-execution.json'
function Save-LiveReport { $liveReport|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $liveReportPath -Encoding UTF8 }
function Read-LiveRows([string]$sql){
 $liveRead=$liveConnection.CreateCommand();$liveRead.CommandText=$sql;$liveRead.CommandTimeout=120
 try{$liveReader=$liveRead.ExecuteReader();$liveItems=[Collections.Generic.List[object]]::new()
  try{while($liveReader.Read()){$liveRow=[ordered]@{};for($liveI=0;$liveI -lt $liveReader.FieldCount;$liveI++){ $liveRow[$liveReader.GetName($liveI)]=if($liveReader.IsDBNull($liveI)){$null}else{$liveReader.GetValue($liveI)}};$liveItems.Add([pscustomobject]$liveRow)}}finally{$liveReader.Dispose()}
  return ,($liveItems.ToArray())
 }finally{$liveRead.Dispose()}
}
try{
 $liveConnection.Open()
 $liveGuard=Read-LiveRows "SELECT DB_NAME() AS DatabaseName,(SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType') AS ServiceType,(SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'SalesDatabaseName') AS SalesDatabaseName,(SELECT CONVERT(nvarchar(50),value) FROM sys.extended_properties WHERE major_id=OBJECT_ID(N'dbo.Usp_UpdateTaxCartable') AND minor_id=0 AND name=N'Taxpayer.SqlVersion') AS ProcedureVersion;"
 if($liveGuard[0].DatabaseName -ne $liveScope.NewDatabase -or $liveGuard[0].ServiceType -ne 'IndependentRimaCalculate' -or $liveGuard[0].SalesDatabaseName -ne $liveScope.OriginalDatabase -or $liveGuard[0].ProcedureVersion -ne '2.0.0'){throw 'Independent target/version/source guard failed.'}
 $liveSourceQ='['+$liveScope.OriginalDatabase.Replace(']',']]')+']'
 $liveSourceSnapshotSql="SELECT o.name,o.type,m.definition FROM $liveSourceQ.sys.objects o LEFT JOIN $liveSourceQ.sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.name,o.type FOR JSON PATH;"
 $liveSourceBefore=(Read-LiveRows $liveSourceSnapshotSql)[0].PSObject.Properties.Value
 $liveCountsSql="SELECT N'TaxpayerInvoiceHeader' AS TableName,COUNT_BIG(*) AS [RowCount] FROM dbo.TaxpayerInvoiceHeader UNION ALL SELECT N'TaxpayerInvoiceDetail',COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail UNION ALL SELECT N'TaxHistory',COUNT_BIG(*) FROM dbo.TaxHistory UNION ALL SELECT N'tTaxHistoryStateParallel',COUNT_BIG(*) FROM dbo.tTaxHistoryStateParallel UNION ALL SELECT N'tSendInvoiceTaxTissLog',COUNT_BIG(*) FROM dbo.tSendInvoiceTaxTissLog UNION ALL SELECT N'TaxGovermentInvoiceInfo',COUNT_BIG(*) FROM dbo.TaxGovermentInvoiceInfo;"
 $liveReport.Guard=$liveGuard[0];$liveReport.Before=Read-LiveRows $liveCountsSql;Save-LiveReport
 Write-Output 'Validated independent database, configured source and procedure version 2.0.0. Executing full eligible range.'
 $liveCommand=$liveConnection.CreateCommand();$liveCommand.CommandText='EXEC dbo.Usp_UpdateTaxCartable;';$liveCommand.CommandTimeout=1800
 $liveWatch=[Diagnostics.Stopwatch]::StartNew();$liveTask=$liveCommand.ExecuteReaderAsync()
 while(-not $liveTask.IsCompleted){Start-Sleep -Seconds 20;Write-Output ('Preparing invoices; elapsed {0:n0} seconds.' -f $liveWatch.Elapsed.TotalSeconds)}
 $liveResultReader=$liveTask.GetAwaiter().GetResult()
 try{if(-not $liveResultReader.Read()){throw 'Procedure returned no result.'};$liveResult=[ordered]@{};for($liveI=0;$liveI -lt $liveResultReader.FieldCount;$liveI++){$liveResult[$liveResultReader.GetName($liveI)]=$liveResultReader.GetValue($liveI)}}finally{$liveResultReader.Dispose();$liveCommand.Dispose()}
 $liveWatch.Stop();$liveReport.DurationSeconds=[Math]::Round($liveWatch.Elapsed.TotalSeconds,2);$liveReport.Result=$liveResult;Save-LiveReport
 Write-Output ($liveResult|ConvertTo-Json -Compress)
 $liveReport.After=Read-LiveRows $liveCountsSql
 $liveReport.StatusCounts=Read-LiveRows 'SELECT PreparationStatus,COUNT_BIG(*) AS InvoiceCount,SUM(CASE WHEN FrozenAt IS NOT NULL THEN CONVERT(bigint,1) ELSE CONVERT(bigint,0) END) AS FrozenCount,MIN(InvoiceDate) AS FirstInvoiceDate,MAX(InvoiceDate) AS LastInvoiceDate FROM dbo.TaxpayerInvoiceHeader GROUP BY PreparationStatus;'
 $liveReport.InvalidReasons=Read-LiveRows 'SELECT PreparationError,COUNT_BIG(*) AS InvoiceCount FROM dbo.TaxpayerInvoiceHeader WHERE PreparationStatus=N''Invalid'' GROUP BY PreparationError ORDER BY COUNT_BIG(*) DESC;'
 $liveReport.Integrity=Read-LiveRows 'SELECT (SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceDetail D WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=D.InvoiceId)) AS OrphanDetails,(SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader H WHERE H.PreparationStatus=N''Ready'' AND NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceDetail D WHERE D.InvoiceId=H.InvoiceId)) AS ReadyWithoutDetails,(SELECT COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader H WHERE NOT EXISTS(SELECT 1 FROM dbo.vw_TaxGovermentInvoiceHeaderForShow V WHERE V.InvoiceId=H.InvoiceId)) AS MissingFromList;'
 $liveReport.SourceDefinitionsUnchanged=([string]::Join('', $liveSourceBefore) -ceq [string]::Join('', (Read-LiveRows $liveSourceSnapshotSql)[0].PSObject.Properties.Value))
 $liveReport.Completed=$true;$liveReport.FinishedAtUtc=[DateTime]::UtcNow.ToString('o');Save-LiveReport
 Write-Output ($liveReport|ConvertTo-Json -Depth 12)
}catch{$liveReport.Error=$_.Exception.Message;Save-LiveReport;throw}finally{$liveConnection.Dispose()}
