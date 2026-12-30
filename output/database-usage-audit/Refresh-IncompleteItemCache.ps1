$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$cacheRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$cacheConfig=Get-Content (Join-Path $cacheRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$cacheScope=Get-Content (Join-Path $cacheRoot 'output/modian-database/scope.json') -Raw -Encoding UTF8|ConvertFrom-Json
$cacheBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($cacheConfig.ConnectionStrings.IndependentTaxpayers)
if($cacheBuilder.InitialCatalog -ne $cacheScope.NewDatabase -or $cacheBuilder.InitialCatalog -eq $cacheScope.OriginalDatabase){throw 'Unexpected independent target'}
$cacheBuilder['Application Name']='Independent incomplete item snapshot refresh'
$cacheConnection=[Data.SqlClient.SqlConnection]::new($cacheBuilder.ConnectionString)
try{
 $cacheConnection.Open();$cacheCommand=$cacheConnection.CreateCommand();$cacheCommand.CommandTimeout=1200
 $cacheCommand.CommandText='EXEC dbo.Usp_UpdateTaxCartable @PreviewOnly=0;'
 $cacheStart=[DateTime]::UtcNow
 Write-Output ('Preparation started at '+$cacheStart.ToString('o'))
 $cacheResult=[Data.DataTable]::new();$cacheAdapter=[Data.SqlClient.SqlDataAdapter]::new($cacheCommand);[void]$cacheAdapter.Fill($cacheResult)
 $cacheReport=[ordered]@{Database=$cacheScope.NewDatabase;StartedUtc=$cacheStart;FinishedUtc=[DateTime]::UtcNow;AddedCount=$cacheResult.Rows[0].AddedCount;UpdatedCount=$cacheResult.Rows[0].UpdatedCount;InvalidCount=$cacheResult.Rows[0].InvalidCount;FrozenCount=$cacheResult.Rows[0].FrozenCount;ExternalApiCalled=$false;SourceWritten=$false}
 $cacheReport|ConvertTo-Json|Set-Content (Join-Path $PSScriptRoot 'incomplete-items-cache-refresh.json') -Encoding UTF8
 $cacheReport|ConvertTo-Json
}finally{$cacheConnection.Dispose()}
