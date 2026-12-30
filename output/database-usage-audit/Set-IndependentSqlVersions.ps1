$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$versionRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$versionConfig=Get-Content (Join-Path $versionRoot 'TaxWebAppCore8/appsettings.json') -Raw|ConvertFrom-Json
$versionScope=Get-Content (Join-Path $versionRoot 'output/modian-database/scope.json') -Raw|ConvertFrom-Json
$versionCatalog=Get-Content (Join-Path $versionRoot 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json') -Raw|ConvertFrom-Json
$versionBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($versionConfig.ConnectionStrings.TaxConfiguration);$versionBuilder['Initial Catalog']=$versionScope.NewDatabase
$versionConnection=[Data.SqlClient.SqlConnection]::new($versionBuilder.ConnectionString)
try{
 $versionConnection.Open();$versionTransaction=$versionConnection.BeginTransaction()
 try{
  $versionCommand=$versionConnection.CreateCommand();$versionCommand.Transaction=$versionTransaction
  $versionCommand.CommandText="IF DB_NAME()<>@target OR EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Item',N'Store')) THROW 51000,'Unexpected independent database.',1;DECLARE @L int;EXEC @L=sys.sp_getapplock @Resource=N'Taxpayers.Setup',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=15000;IF @L<0 THROW 51000,'Setup lock failed.',1;"
  [void]$versionCommand.Parameters.Add('@target',[Data.SqlDbType]::NVarChar,128);$versionCommand.Parameters['@target'].Value=$versionScope.NewDatabase;[void]$versionCommand.ExecuteNonQuery();$versionCommand.Parameters.Clear()
  $versionCommand.CommandText="SELECT o.name,m.definition FROM sys.objects o JOIN sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.name FOR XML PATH('Module'),ROOT('Modules'),TYPE;"
  $versionDefinitionsBefore=[string]$versionCommand.ExecuteScalar()
  $versionApplied=@()
  foreach($versionItem in $versionCatalog.Items|Where-Object {!$_.External -and $_.Kind -in @('V','P')}){
   if($versionItem.SqlVersion -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$'){throw "Missing expected version for $($versionItem.Name)"}
   $versionCommand.CommandText=@'
DECLARE @ObjectId int=OBJECT_ID(N'dbo.'+@object);
IF @ObjectId IS NULL THROW 51000,'Versioned module is missing.',1;
IF NOT EXISTS(SELECT 1 FROM sys.objects WHERE object_id=@ObjectId AND RTRIM(type)=@kind) THROW 51000,'Module type mismatch.',1;
DECLARE @Previous nvarchar(32)=(SELECT CONVERT(nvarchar(32),value) FROM sys.extended_properties WHERE class=1 AND major_id=@ObjectId AND minor_id=0 AND name=N'Taxpayer.SqlVersion');
IF @Previous IS NOT NULL AND @Previous<>@version THROW 51000,'Existing version differs; run the reviewed SQL upgrade rather than relabel it.',1;
IF @Previous IS NULL
BEGIN
 DECLARE @Level nvarchar(20)=CASE WHEN @kind=N'V' THEN N'VIEW' ELSE N'PROCEDURE' END;
 EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=@version,@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=@Level,@level1name=@object;
END;
SELECT @Previous;
'@
   [void]$versionCommand.Parameters.Add('@object',[Data.SqlDbType]::NVarChar,128);$versionCommand.Parameters['@object'].Value=$versionItem.Name
   [void]$versionCommand.Parameters.Add('@kind',[Data.SqlDbType]::NVarChar,2);$versionCommand.Parameters['@kind'].Value=$versionItem.Kind
   [void]$versionCommand.Parameters.Add('@version',[Data.SqlDbType]::NVarChar,32);$versionCommand.Parameters['@version'].Value=$versionItem.SqlVersion
   $versionPrevious=$versionCommand.ExecuteScalar();$versionCommand.Parameters.Clear()
   $versionApplied+=,[pscustomobject]@{Name=$versionItem.Name;Version=$versionItem.SqlVersion;PreviouslyRegistered=($versionPrevious -isnot [DBNull] -and $null -ne $versionPrevious)}
  }
  $versionCommand.CommandText="SELECT o.name,m.definition FROM sys.objects o JOIN sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.name FOR XML PATH('Module'),ROOT('Modules'),TYPE;"
  if([string]$versionCommand.ExecuteScalar() -ne $versionDefinitionsBefore){throw 'Module SQL definitions changed while registering versions.'}
  $versionTransaction.Commit()
  [pscustomobject]@{Database=$versionScope.NewDatabase;Property='Taxpayer.SqlVersion';ObjectCount=$versionApplied.Count;DefinitionsUnchanged=$true;Objects=$versionApplied}|ConvertTo-Json -Depth 4|Set-Content (Join-Path $PSScriptRoot 'independent-sql-versions.json') -Encoding UTF8
  Write-Output "Registered SQL versions on $($versionApplied.Count) independent views/procedures; SQL bodies and financial data were not changed."
 }catch{$versionTransaction.Rollback();throw}finally{$versionTransaction.Dispose()}
}finally{$versionConnection.Dispose()}
