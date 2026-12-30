$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskCatalog=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'catalog.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskKnownNames=@($taskCatalog.Objects.Name|Sort-Object -Unique)
$taskRoslyn=Join-Path $PSHOME 'Microsoft.CodeAnalysis.dll'
$taskCSharp=Join-Path $PSHOME 'Microsoft.CodeAnalysis.CSharp.dll'
$taskSqlDom='C:/Program Files (x86)/Microsoft SQL Server Management Studio 19/Common7/IDE/Extensions/Application/Microsoft.SqlServer.TransactSql.ScriptDom.dll'
[void][Reflection.Assembly]::LoadFrom($taskRoslyn);[void][Reflection.Assembly]::LoadFrom($taskCSharp);[void][Reflection.Assembly]::LoadFrom($taskSqlDom)
Add-Type -Path (Join-Path $PSScriptRoot 'SourceScanner.cs') -ReferencedAssemblies @($taskRoslyn,$taskCSharp,'System.Collections.Immutable.dll','System.Linq.dll','System.Collections.dll','System.Text.RegularExpressions.dll') -IgnoreWarnings -WarningAction SilentlyContinue
Add-Type -Path (Join-Path $PSScriptRoot 'SqlReferences.cs') -ReferencedAssemblies @($taskSqlDom,'mscorlib.dll','System.Runtime.dll','System.Linq.dll','System.Collections.dll','System.Text.RegularExpressions.dll') -IgnoreWarnings -WarningAction SilentlyContinue
$taskRoots=@('TaxWebAppCore8','TaxServiceAndApp','DBSqlLitePlatform','ClsTools','NewTaxSdk','NPSServiceWatcher','NPSTools','TestTemp','Tests')
$taskFiles=@(rg --files @taskRoots -g '*.cs' -g '!**/bin/**' -g '!**/obj/**' -g '!**/packages/**' -g '!**/.nuget/**' -g '!**/Scripts/**'|ForEach-Object {[IO.Path]::GetFullPath((Join-Path $taskRoot $_))})
$taskScan=[DbUsageSourceScanner]::Scan($taskRoot,[string[]]$taskFiles,[string[]]$taskKnownNames)
foreach($taskMethod in $taskScan.Methods){$taskMethod.Body=$null}
$taskScan|ConvertTo-Json -Depth 20|Set-Content -LiteralPath (Join-Path $PSScriptRoot 'source.json') -Encoding UTF8
$taskSql=[System.Collections.Generic.List[object]]::new()
$taskSqlItems=@($taskScan.Methods|ForEach-Object {$owner=$_;foreach($literal in $owner.Literals){[pscustomobject]@{Owner=$owner.Id;Project=$owner.Project;File=$owner.File;Line=$literal.Line;Context=$literal.Context;Dynamic=$literal.Dynamic;Value=$literal.Value}}})
$taskSqlItems+=@($taskScan.Fields|ForEach-Object {$owner=$_;foreach($literal in $owner.Literals){[pscustomobject]@{Owner=$owner.Id;Project=$owner.Project;File=$owner.File;Line=$literal.Line;Context=$literal.Context;Dynamic=$literal.Dynamic;Value=$literal.Value}}})
foreach($item in $taskSqlItems){
    $parsed=[DbUsageSqlReferences]::Parse($item.Value)
    $taskSql.Add([pscustomobject]@{Owner=$item.Owner;Project=$item.Project;File=$item.File;Line=$item.Line;Context=$item.Context;Dynamic=$item.Dynamic;IsSql=($item.Value -match '(?is)^\s*(?:SELECT|INSERT|UPDATE|DELETE|EXEC(?:UTE)?|CREATE|ALTER|DROP|TRUNCATE|WITH|DECLARE|IF|BEGIN|SET|MERGE|PRAGMA)\b' -or $item.Value -match '(?is)^\s*(?:dbo\.)?(?:TaxGoverment|Usp_)\w+\s+(?:N?''|\{|@)');References=$parsed.References;Definitions=$parsed.Definitions;Errors=$parsed.Errors;DynamicExecs=$parsed.DynamicExecs;BareValue=if($item.Value.Length -lt 256){$item.Value}else{$null}})
}
$taskSqlFiles=@(rg --files -g '*.sql' -g '!**/bin/**' -g '!**/obj/**' -g '!**/packages/**' -g '!**/.nuget/**' -g '!node_modules/**' -g '!output/**' -g '!Backups/**' -g '!artifacts/**')
foreach($taskFile in $taskSqlFiles){
    $reader=[IO.StreamReader]::new([IO.Path]::GetFullPath($taskFile),[Text.Encoding]::UTF8,$true)
    try{$text=$reader.ReadToEnd()}finally{$reader.Dispose()}
    $parsed=[DbUsageSqlReferences]::Parse($text)
    $taskSql.Add([pscustomobject]@{Owner='SQL-FILE';Project='SQL scripts';File=$taskFile.Replace('\','/');Line=1;Context='sql-file';Dynamic=$false;References=$parsed.References;Definitions=$parsed.Definitions;Errors=$parsed.Errors;DynamicExecs=$parsed.DynamicExecs;BareValue=$null})
}
$taskSql|ConvertTo-Json -Depth 16|Set-Content -LiteralPath (Join-Path $PSScriptRoot 'sql-references.json') -Encoding UTF8
[pscustomobject]@{SourceFiles=$taskFiles.Count;Methods=$taskScan.Methods.Count;Fields=$taskScan.Fields.Count;ModelMappings=$taskScan.Models.Count;DbSets=$taskScan.Sets.Count;SqlSources=$taskSql.Count;ParseDiagnostics=$taskScan.ParseDiagnostics.Count}|ConvertTo-Json
