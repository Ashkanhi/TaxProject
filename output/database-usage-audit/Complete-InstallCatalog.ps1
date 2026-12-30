$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskPath=Join-Path $taskRoot 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json'
$taskDocument=Get-Content -LiteralPath $taskPath -Raw -Encoding UTF8|ConvertFrom-Json
$taskScope=Get-Content -LiteralPath (Join-Path $taskRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new([string]$taskConfig.ConnectionStrings.TaxConfiguration)
$taskBuilder['Initial Catalog']=[string]$taskScope.OriginalDatabase
$taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
try{
 $taskConnection.Open()
 foreach($taskItem in $taskDocument.Items|Where-Object {$_.External -and $_.Kind -in @('U','V')}){
  $taskCommand=$taskConnection.CreateCommand()
  $taskCommand.CommandText='SELECT c.name AS Name,c.column_id AS Ordinal,TYPE_NAME(c.system_type_id) AS TypeName,c.max_length AS MaxLength,c.precision AS [Precision],c.scale AS Scale,c.is_nullable AS Nullable,c.is_identity AS IsIdentity FROM sys.columns c WHERE object_id=OBJECT_ID(@name) ORDER BY c.column_id;'
  [void]$taskCommand.Parameters.Add('@name',[Data.SqlDbType]::NVarChar,256)
  $taskCommand.Parameters['@name'].Value='dbo.'+$taskItem.Name.Substring(6)
  $taskReader=$taskCommand.ExecuteReader()
  $taskItem.Columns=@(try{while($taskReader.Read()){$v=[ordered]@{};for($i=0;$i -lt $taskReader.FieldCount;$i++){$v[$taskReader.GetName($i)]=$taskReader.GetValue($i)};[pscustomobject]$v}}finally{$taskReader.Dispose();$taskCommand.Dispose()})
  if($taskItem.Columns.Count -eq 0){throw 'Source column metadata is unavailable.'}
 }
}finally{$taskConnection.Dispose()}
$taskCancel=[IO.File]::ReadAllText((Join-Path $taskRoot 'TaxWebAppCore8/Models/DBScript/RimaCancellation.sql'),[Text.Encoding]::UTF8)
$taskNames=@('RimaCancellationSerial','RimaInvoiceCancellation','RimaCancellationEvent')
$taskStart=@($taskNames|ForEach-Object {$taskCancel.IndexOf("IF OBJECT_ID(N'dbo.$_'",[StringComparison]::Ordinal)})
foreach($i in 0..2){
 $taskItem=@($taskDocument.Items|Where-Object Name -eq $taskNames[$i])[0]
 $taskEnd=if($i -lt 2){$taskStart[$i+1]}else{$taskCancel.LastIndexOf('COMMIT;',[StringComparison]::Ordinal)}
 if($taskStart[$i] -lt 0 -or $taskEnd -le $taskStart[$i]){throw 'Cancellation SQL boundaries changed.'}
 $taskItem.Sql=$taskCancel.Substring($taskStart[$i],$taskEnd-$taskStart[$i]).Trim()
 $taskItem.Dependencies=@(if($i -eq 1){'RimaCancellationSerial'}elseif($i -eq 2){'RimaInvoiceCancellation'})
}
function New-TaskColumn([string]$name,[int]$ordinal,[string]$type,[int]$length,[int]$precision,[int]$scale,[bool]$nullable,[bool]$identity=$false){
 [pscustomobject]@{Name=$name;Ordinal=$ordinal;TypeName=$type;MaxLength=$length;Precision=$precision;Scale=$scale;Nullable=$nullable;IsIdentity=$identity}
}
$taskInvoice=@($taskDocument.Items|Where-Object Name -eq 'RimaInvoiceCancellation')[0]
$taskInvoice.Columns=@(
 (New-TaskColumn 'Id' 1 'uniqueidentifier' 16 0 0 $false),
 (New-TaskColumn 'InvoiceId' 2 'uniqueidentifier' 16 0 0 $false),
 (New-TaskColumn 'MemoryId' 3 'nvarchar' 40 0 0 $false),
 (New-TaskColumn 'OriginalTaxId' 4 'nvarchar' 44 0 0 $false),
 (New-TaskColumn 'Serial' 5 'bigint' 8 19 0 $false),
 (New-TaskColumn 'State' 6 'varchar' 20 0 0 $false),
 (New-TaskColumn 'BlocksDuplicate' 7 'bit' 1 1 0 $false),
 (New-TaskColumn 'TrackingId' 8 'uniqueidentifier' 16 0 0 $true),
 (New-TaskColumn 'Payload' 9 'nvarchar' -1 0 0 $true),
 (New-TaskColumn 'Message' 10 'nvarchar' 4000 0 0 $false),
 (New-TaskColumn 'CreatedUtc' 11 'datetime2' 7 23 3 $false),
 (New-TaskColumn 'UpdatedUtc' 12 'datetime2' 7 23 3 $false)
)
$taskEvent=@($taskDocument.Items|Where-Object Name -eq 'RimaCancellationEvent')[0]
$taskEvent.Columns=@(
 (New-TaskColumn 'Id' 1 'bigint' 8 19 0 $false $true),
 (New-TaskColumn 'CancellationId' 2 'uniqueidentifier' 16 0 0 $false),
 (New-TaskColumn 'Operation' 3 'varchar' 20 0 0 $false),
 (New-TaskColumn 'State' 4 'varchar' 20 0 0 $false),
 (New-TaskColumn 'HttpStatus' 5 'int' 4 10 0 $true),
 (New-TaskColumn 'Message' 6 'nvarchar' 4000 0 0 $false),
 (New-TaskColumn 'ResponseJson' 7 'nvarchar' -1 0 0 $true),
 (New-TaskColumn 'CreatedUtc' 8 'datetime2' 7 23 3 $false)
)
$taskDocument|ConvertTo-Json -Depth 7|Set-Content -LiteralPath $taskPath -Encoding UTF8
Write-Output 'Source column counts and isolated cancellation definitions prepared; database metadata only read.'
