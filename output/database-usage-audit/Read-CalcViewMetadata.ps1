$ErrorActionPreference='Stop'
$taskRoot=Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$taskConfig=Get-Content -LiteralPath (Join-Path $taskRoot 'TaxWebAppCore8/appsettings.json') -Raw -Encoding UTF8|ConvertFrom-Json
$taskBuilder=[System.Data.SqlClient.SqlConnectionStringBuilder]::new([string]$taskConfig.ConnectionStrings.TaxConfiguration)
$taskBuilder['Initial Catalog']='Taxpayers_ِDB'
$taskConnection=[System.Data.SqlClient.SqlConnection]::new($taskBuilder.ConnectionString)
try {
 $taskConnection.Open();$taskCommand=$taskConnection.CreateCommand();$taskCommand.CommandTimeout=120
 $taskCommand.CommandText=@'
SELECT t.name AS TableName,c.name AS ColumnName,ty.name AS TypeName,c.max_length AS MaxLength,c.precision AS [Precision],c.scale AS Scale,c.is_nullable AS Nullable
FROM [RWP_Sale_DB_Bakhshi].sys.tables t
JOIN [RWP_Sale_DB_Bakhshi].sys.columns c ON c.object_id=t.object_id
JOIN [RWP_Sale_DB_Bakhshi].sys.types ty ON ty.user_type_id=c.user_type_id
WHERE (t.name='SaleInvoice' AND c.name IN ('InvoiceID','ExpectedAmount','BusinessDate','InvoiceTypeID'))
OR (t.name='SaleInvoiceLineItem' AND c.name IN ('InvoiceID','LineItemID','ItemID','ManualDiscount','PriceAmount','Quantity','BonusQuantity','DiscountAmount','InvoiceDiscount','IsPriceWithTax','TypeID'))
OR (t.name='Department' AND c.name IN ('DepartmentID','TaxAmount','TollAmount')) ORDER BY t.name,c.column_id;
SELECT COUNT_BIG(*) AS ViewRows,COUNT_BIG(DISTINCT InvoiceID) AS Invoices FROM dbo.Uv_TissInvoice;
SELECT USER_NAME(p.grantee_principal_id) AS Grantee,p.permission_name AS PermissionName,p.state_desc AS StateName,p.minor_id AS ColumnId
FROM sys.database_permissions p WHERE p.class=1 AND p.major_id=OBJECT_ID(N'dbo.Uv_TissInvoice');
'@
 $taskAdapter=[System.Data.SqlClient.SqlDataAdapter]::new($taskCommand);$taskData=[System.Data.DataSet]::new();[void]$taskAdapter.Fill($taskData)
 $taskResult=@(foreach($taskTable in $taskData.Tables){,@(foreach($taskRow in $taskTable.Rows){$taskRecord=[ordered]@{};foreach($taskColumn in $taskTable.Columns){$taskRecord[$taskColumn.ColumnName]=if($taskRow.IsNull($taskColumn)){$null}else{$taskRow[$taskColumn]}};[pscustomobject]$taskRecord})})
 $taskResult|ConvertTo-Json -Depth 8
}finally{$taskConnection.Dispose()}
