param([switch]$VerifyOnly)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$notesRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$notesBackup=(Get-ChildItem $PSScriptRoot -Directory -Filter 'readable-cartable-backup-*'|Sort-Object Name -Descending|Select-Object -First 1).FullName
$notesBefore=[IO.File]::ReadAllText((Join-Path $notesBackup 'Usp_UpdateTaxCartable.source.before.sql'))
$notesAfter=[IO.File]::ReadAllText((Join-Path $notesRoot 'TaxWebAppCore8/Models/DBScript/Usp_UpdateTaxCartable.IndependentRimaCalculate.sql'))
[void][Reflection.Assembly]::LoadFrom('C:/Program Files (x86)/Microsoft SQL Server Management Studio 19/Common7/IDE/Extensions/Application/Microsoft.SqlServer.TransactSql.ScriptDom.dll')
function Get-NotesTokens([string]$sql){
 $notesParser=[Microsoft.SqlServer.TransactSql.ScriptDom.TSql160Parser]::new($true)
 $notesErrors=$null
 [void]$notesParser.Parse([IO.StringReader]::new($sql),[ref]$notesErrors)
 if($notesErrors.Count -gt 0){throw ('SQL parse failed: '+($notesErrors|ForEach-Object {$_.Message}|Out-String))}
 $notesTokens=$notesParser.GetTokenStream([IO.StringReader]::new($sql),[ref]$notesErrors)
 return ,(@($notesTokens|Where-Object {$_.TokenType.ToString() -notin @('WhiteSpace','SingleLineComment','MultilineComment','EndOfFile')}|ForEach-Object {$_.TokenType.ToString()+':'+$_.Text}))
}
function Assert-NotesSame([string]$first,[string]$second,[switch]$NormalizeDeclaration){
 $notesLeft=Get-NotesTokens $first;$notesRight=Get-NotesTokens $second
 if($NormalizeDeclaration){
  # SQL Server stores CREATE OR ALTER as CREATE in OBJECT_DEFINITION; normalize only the declaration verb.
  foreach($notesSide in @('left','right')){
   $notesList=[Collections.Generic.List[string]]::new()
   if($notesSide -eq 'left'){foreach($notesValue in $notesLeft){$notesList.Add($notesValue)}}else{foreach($notesValue in $notesRight){$notesList.Add($notesValue)}}
   if($notesList[0] -match '^(Create|Alter):'){
    if($notesList.Count -gt 3 -and $notesList[1] -match '^Or:' -and $notesList[2] -match '^Alter:'){$notesList.RemoveRange(1,2)}
    $notesList[0]='ProcedureDeclaration:CREATE_OR_ALTER'
   }
   if($notesSide -eq 'left'){$notesLeft=$notesList.ToArray()}else{$notesRight=$notesList.ToArray()}
  }
 }
 if($notesLeft.Count -ne $notesRight.Count){throw "Executable token counts differ: $($notesLeft.Count) vs $($notesRight.Count)"}
 for($notesTokenIndex=0;$notesTokenIndex -lt $notesLeft.Count;$notesTokenIndex++){if($notesLeft[$notesTokenIndex] -cne $notesRight[$notesTokenIndex]){throw "Executable SQL differs at token $notesTokenIndex"}}
 return $notesLeft.Count
}
$notesCount=Assert-NotesSame $notesBefore $notesAfter
if($VerifyOnly){Write-Output "Verified SQL parse and all $notesCount executable tokens: only comments/whitespace changed.";return}
$notesConfig=Get-Content (Join-Path $notesRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$notesScope=Get-Content (Join-Path $notesRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$notesBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($notesConfig.ConnectionStrings.TaxConfiguration)
$notesBuilder['Initial Catalog']=$notesScope.NewDatabase
$notesBuilder['Application Name']='Independent cartable comments upgrade only'
$notesConnection=[Data.SqlClient.SqlConnection]::new($notesBuilder.ConnectionString)
$notesLockAcquired=$false
try{
 $notesConnection.Open();$notesCommand=$notesConnection.CreateCommand();$notesCommand.CommandTimeout=20
 $notesCommand.CommandText=@'
 IF DB_NAME()<>@target OR DB_NAME()=@source OR (SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType')<>N'IndependentRimaCalculate' THROW 51000,'Unexpected independent target.',1;
 IF EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Item',N'Store')) THROW 51000,'Target contains sales tables.',1;
 IF EXISTS(SELECT 1 FROM sys.crypt_properties WHERE class=1 AND major_id=OBJECT_ID(N'dbo.Usp_UpdateTaxCartable')) THROW 51000,'A signed module must preserve its signature; no alteration performed.',1;
 DECLARE @lock int;EXEC @lock=sys.sp_getapplock @Resource=N'IndependentRima.PreparedCartable',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0;
 IF @lock<0 THROW 51000,'Preparation is running; leave it unchanged and retry the comments upgrade later.',1;
 SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.Usp_UpdateTaxCartable'));
'@
 [void]$notesCommand.Parameters.AddWithValue('@target',$notesScope.NewDatabase);[void]$notesCommand.Parameters.AddWithValue('@source',$notesScope.OriginalDatabase)
 $notesLive=[string]$notesCommand.ExecuteScalar();$notesCommand.Parameters.Clear()
 $notesLockAcquired=$true
 [void](Assert-NotesSame $notesBefore $notesLive -NormalizeDeclaration)
 [IO.File]::WriteAllText((Join-Path $notesBackup 'Usp_UpdateTaxCartable.database.before.sql'),$notesLive,[Text.UTF8Encoding]::new($true))
 $notesSource='['+$notesScope.OriginalDatabase.Replace(']',']]')+']'
 $notesCommand.CommandText="SELECT definition FROM $notesSource.sys.sql_modules WHERE object_id=(SELECT object_id FROM $notesSource.sys.objects WHERE name=N'Usp_UpdateTaxCartable' AND schema_id=1);"
 $notesBaranBefore=[string]$notesCommand.ExecuteScalar()
 $notesRowsSql="SELECT T.name,P.index_id,P.partition_number,P.rows FROM sys.tables T JOIN sys.partitions P ON P.object_id=T.object_id WHERE T.name IN(N'TaxpayerInvoiceHeader',N'TaxpayerInvoiceDetail') AND P.index_id IN(0,1) ORDER BY T.name,P.index_id,P.partition_number FOR JSON PATH;"
 $notesCommand.CommandText=$notesRowsSql;$notesRowsBefore=[string]$notesCommand.ExecuteScalar()
 $notesTransaction=$notesConnection.BeginTransaction()
 try{
  $notesCommand.Transaction=$notesTransaction
  $notesCommand.CommandText='SET LOCK_TIMEOUT 5000;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;SET XACT_ABORT ON;';[void]$notesCommand.ExecuteNonQuery()
  $notesCommand.CommandText=$notesAfter;[void]$notesCommand.ExecuteNonQuery()
  $notesCommand.CommandText=@'
 IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(N'dbo.Usp_UpdateTaxCartable') AND minor_id=0 AND name=N'Taxpayer.SqlVersion')
  EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'2.0.1',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_UpdateTaxCartable';
 ELSE
  EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'2.0.1',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_UpdateTaxCartable';
'@
  [void]$notesCommand.ExecuteNonQuery()
  $notesCommand.CommandText=$notesRowsSql
  if([string]$notesCommand.ExecuteScalar() -cne $notesRowsBefore){throw 'Prepared row counts changed during the comments-only upgrade.'}
  $notesTransaction.Commit()
 }catch{$notesTransaction.Rollback();throw}finally{$notesCommand.Transaction=$null;$notesTransaction.Dispose()}
 $notesCommand.CommandText="SELECT definition FROM $notesSource.sys.sql_modules WHERE object_id=(SELECT object_id FROM $notesSource.sys.objects WHERE name=N'Usp_UpdateTaxCartable' AND schema_id=1);"
 if([string]$notesCommand.ExecuteScalar() -cne $notesBaranBefore){throw 'Baran module changed concurrently; review the source.'}
 $notesCommand.CommandText="EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';";[void]$notesCommand.ExecuteNonQuery()
 $notesLockAcquired=$false
 [pscustomobject]@{Database=$notesScope.NewDatabase;Version='2.0.1';ExecutableTokensUnchanged=$true;TokenCount=$notesCount;SqlParseErrors=0;PreparedRowCountsUnchanged=$true;BaranProcedureUnchanged=$true;ProcedureExecuted=$false;ExternalApiCalled=$false;Backup=$notesBackup}|ConvertTo-Json -Depth 4|Tee-Object -FilePath (Join-Path $PSScriptRoot 'readable-cartable-install.json')
}finally{
 if($notesLockAcquired -and $notesConnection.State -eq [Data.ConnectionState]::Open){try{$notesRelease=$notesConnection.CreateCommand();$notesRelease.CommandText="EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';";[void]$notesRelease.ExecuteNonQuery()}catch{}}
 $notesConnection.Dispose()
}
