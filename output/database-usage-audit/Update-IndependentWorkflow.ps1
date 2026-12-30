$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$workflowRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$workflowConfig=Get-Content (Join-Path $workflowRoot 'TaxWebAppCore8/appsettings.json') -Raw | ConvertFrom-Json
$workflowScope=Get-Content (Join-Path $workflowRoot 'output/modian-database/scope.json') -Raw | ConvertFrom-Json
$workflowCatalog=Get-Content (Join-Path $workflowRoot 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json') -Raw | ConvertFrom-Json
$workflowExpected=($workflowCatalog.Items | Where-Object Name -eq 'Usp_IndependentRima_LoadInvoices').Sql
$workflowNew=[IO.File]::ReadAllText((Join-Path $workflowRoot 'TaxWebAppCore8/Models/DBScript/IndependentRimaLoadInvoices.sql'))
function Normalize-WorkflowSql([string]$sql){([regex]::Replace($sql,'\ACREATE(?:\s+OR\s+ALTER)?\s+PROCEDURE','CREATE PROCEDURE',[Text.RegularExpressions.RegexOptions]::IgnoreCase) -replace '\r','').Trim()}
$workflowBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($workflowConfig.ConnectionStrings.TaxConfiguration)
$workflowBuilder['Initial Catalog']=$workflowScope.NewDatabase
$workflowConnection=[Data.SqlClient.SqlConnection]::new($workflowBuilder.ConnectionString)
try{
 $workflowConnection.Open();$workflowTransaction=$workflowConnection.BeginTransaction()
 try{
  $workflowCommand=$workflowConnection.CreateCommand();$workflowCommand.Transaction=$workflowTransaction
  $workflowCommand.CommandText='SELECT DB_NAME();'
  if([string]$workflowCommand.ExecuteScalar() -ne $workflowScope.NewDatabase){throw 'Unexpected target.'}
  $workflowCommand.CommandText="SELECT definition FROM sys.sql_modules WHERE object_id=OBJECT_ID(N'dbo.Usp_IndependentRima_LoadInvoices');"
  $workflowCurrent=[string]$workflowCommand.ExecuteScalar()
  if((Normalize-WorkflowSql $workflowCurrent) -ne (Normalize-WorkflowSql $workflowExpected) -and (Normalize-WorkflowSql $workflowCurrent) -ne (Normalize-WorkflowSql $workflowNew)){throw 'Procedure differs from the reviewed version; preserved without updating.'}
  $workflowCurrent | Set-Content (Join-Path $PSScriptRoot 'independent-load-previous.sql') -Encoding UTF8
  $workflowCommand.CommandText="SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;";[void]$workflowCommand.ExecuteNonQuery()
  $workflowCommand.CommandText=$workflowNew;[void]$workflowCommand.ExecuteNonQuery()
  $workflowTransaction.Commit()
  Write-Output 'Only dbo.Usp_IndependentRima_LoadInvoices was updated in the independent database; no table data was changed.'
 }catch{$workflowTransaction.Rollback();throw}finally{$workflowTransaction.Dispose()}
}finally{$workflowConnection.Dispose()}
& (Join-Path $PSScriptRoot 'Add-IndependentWorkflowCatalog.ps1')
