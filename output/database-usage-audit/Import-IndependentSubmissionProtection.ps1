$ErrorActionPreference='Stop'
$protectionRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$protectionConfig=Get-Content (Join-Path $protectionRoot 'TaxWebAppCore8/appsettings.json') -Raw|ConvertFrom-Json
$protectionScope=Get-Content (Join-Path $protectionRoot 'output/modian-database/scope.json') -Raw|ConvertFrom-Json
$protectionBuilder=[Data.SqlClient.SqlConnectionStringBuilder]::new($protectionConfig.ConnectionStrings.TaxConfiguration)
$protectionBuilder['Initial Catalog']=$protectionScope.NewDatabase
$protectionConnection=[Data.SqlClient.SqlConnection]::new($protectionBuilder.ConnectionString)
$protectionSource='['+$protectionScope.OriginalDatabase.Replace(']',']]')+']'
try{
 $protectionConnection.Open();$protectionCommand=$protectionConnection.CreateCommand();$protectionCommand.CommandTimeout=45
 $protectionCommand.CommandText=@"
 SET XACT_ABORT ON;
 IF DB_NAME()=@source OR (SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType')<>N'IndependentRimaCalculate' THROW 51000,'Unexpected independent target.',1;
 IF OBJECT_ID(N'dbo.OmidInvoiceSubmission',N'U') IS NULL THROW 51000,'Install the existing historical submission table first.',1;
 SELECT c.name,c.is_identity,c.is_computed FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.OmidInvoiceSubmission') ORDER BY c.column_id;
"@
 [void]$protectionCommand.Parameters.AddWithValue('@source',$protectionScope.OriginalDatabase)
 $protectionAdapter=[Data.SqlClient.SqlDataAdapter]::new($protectionCommand);$protectionColumns=[Data.DataTable]::new();[void]$protectionAdapter.Fill($protectionColumns)
 $protectionColumnList=(@($protectionColumns.Rows|Where-Object {-not $_.is_identity -and -not $_.is_computed}|ForEach-Object {'['+([string]$_.name).Replace(']',']]')+']'}) -join ',')
 $protectionCommand.Parameters.Clear()
 $protectionCommand.CommandText="SELECT InvoiceId,State,TrackingId,RequestId,CreatedUtc,UpdatedUtc FROM dbo.OmidInvoiceSubmission ORDER BY InvoiceId FOR JSON PATH;"
 $protectionBefore=[string]$protectionCommand.ExecuteScalar()
 [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'independent-omid-protection-before.json'),$protectionBefore)
 $protectionCommand.CommandText=@"
 SET XACT_ABORT ON; BEGIN TRANSACTION;
 INSERT dbo.OmidInvoiceSubmission($protectionColumnList)
 SELECT $($protectionColumnList.Replace('[','O.[')) FROM $protectionSource.dbo.OmidInvoiceSubmission O
 WHERE O.State<>N'Failed' AND EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=O.InvoiceId)
 AND NOT EXISTS(SELECT 1 FROM dbo.OmidInvoiceSubmission T WITH(UPDLOCK,HOLDLOCK) WHERE T.InvoiceId=O.InvoiceId);
 DECLARE @added int=@@ROWCOUNT;
 COMMIT TRANSACTION;
 SELECT @added AS AddedHistoricalProtections;
 SELECT State,COUNT_BIG(*) AS InvoiceCount FROM dbo.OmidInvoiceSubmission GROUP BY State;
"@
 $protectionData=[Data.DataSet]::new();[void]$protectionAdapter.Fill($protectionData)
 $protectionReport=[ordered]@{Database=$protectionScope.NewDatabase;SourceReadOnly=$true;AddedHistoricalProtections=[int]$protectionData.Tables[0].Rows[0][0];States=@($protectionData.Tables[1].Rows|ForEach-Object {[pscustomobject]@{State=[string]$_.State;InvoiceCount=[long]$_.InvoiceCount}})}
 $protectionReport|ConvertTo-Json -Depth 6|Tee-Object -FilePath (Join-Path $PSScriptRoot 'independent-omid-protection-import.json')
}finally{$protectionConnection.Dispose()}
