-- Additional empty dependencies for optional legacy-object installation tests.
ALTER TABLE dbo.ItemCustomField ADD TaxBarcode nvarchar(50) NULL;
ALTER TABLE dbo.SaleInvoiceLineItem ADD RoundAmount decimal(18,3) NULL,
 TaxAmount decimal(18,3) NULL,TollAmount decimal(18,3) NULL;
CREATE TABLE dbo.Calendar(BusinessDate date,LanguageID int);
GO
CREATE VIEW dbo.ItemForMobileView AS SELECT CAST(NULL AS uniqueidentifier) AS ItemID,
 CAST(314 AS int) AS LanguageID,CAST(NULL AS nvarchar(100)) AS Name,CAST(248 AS int) AS UnitOfMeasureID WHERE 1=0;
GO
CREATE VIEW dbo.Uv_TissInvoice AS SELECT CAST(NULL AS uniqueidentifier) AS InvoiceID,
 CAST(NULL AS uniqueidentifier) AS ItemID,CAST(NULL AS decimal(18,3)) AS fee,
 CAST(NULL AS decimal(18,3)) AS Quantity,CAST(NULL AS decimal(18,3)) AS dis,
 CAST(NULL AS decimal(18,3)) AS adis,CAST(NULL AS decimal(18,3)) AS vop,
 CAST(NULL AS decimal(18,3)) AS vam,CAST(NULL AS decimal(18,3)) AS vra,
 CAST(NULL AS decimal(18,3)) AS NewPayAmount WHERE 1=0;
