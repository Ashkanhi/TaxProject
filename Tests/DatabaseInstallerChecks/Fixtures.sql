-- Empty sales schema for isolated installer tests only. Never used by the installer.
CREATE TABLE dbo.Store(StoreID int,Name nvarchar(50),StatusID int,TypeID int,ParentID int);
CREATE TABLE dbo.SaleInvoice(InvoiceID uniqueidentifier,InvoiceDate datetime,CustomerID uniqueidentifier,
 ExpectedAmount decimal(18,3),InvoiceTypeID int,BusinessDate date,InvoiceNumber nvarchar(50),
 BookerStoreID int,BookerWorkstationID int);
CREATE TABLE dbo.SaleInvoiceCustomField(InvoiceID uniqueidentifier,TaxInnoNumber nvarchar(50),
 IrtaxID nvarchar(50),BookerWorkstationID int);
CREATE TABLE dbo.SaleInvoiceLineItem(InvoiceID uniqueidentifier,LineItemID int,ItemID uniqueidentifier,
 ManualDiscount decimal(18,3),PriceAmount decimal(18,3),Quantity decimal(18,3),BonusQuantity decimal(18,3),
 DiscountAmount decimal(18,3),InvoiceDiscount decimal(18,3),IsPriceWithTax bit,TypeID int);
CREATE TABLE dbo.StockDocument(DocumentID uniqueidentifier,DocumentDate datetime,DocumentCode nvarchar(50),
 DocumentTypeID int,StatusID int,BookerStoreID int,BookerWorkstationID int,ThirdPartyID uniqueidentifier,BusinessDate date);
CREATE TABLE dbo.StockDocumentLineItem(DocumentID uniqueidentifier,ItemID uniqueidentifier,
 UnitCount decimal(18,3),PackCount decimal(18,3),PackUnitCount decimal(18,3),SalePrice decimal(18,3),
 Discount decimal(18,3),Tax decimal(18,3),Toll decimal(18,3));
CREATE TABLE dbo.Item(ItemID uniqueidentifier,Name nvarchar(100));
CREATE TABLE dbo.ItemCustomField(ItemID uniqueidentifier,CommodityID nvarchar(50));
CREATE TABLE dbo.Department(DepartmentID uniqueidentifier,TaxAmount decimal(18,3),TollAmount decimal(18,3));
CREATE TABLE dbo.SaleInvoiceTaxReference(BookerStoreID int,BookerWorkstationID int,InvoiceID uniqueidentifier);
GO
CREATE VIEW dbo.ItemDepartmentAssignmentView AS
SELECT CAST(NULL AS uniqueidentifier) AS ItemID,CAST(NULL AS uniqueidentifier) AS DepartmentID,
 CAST(3 AS int) AS TypeID,CAST(10 AS decimal(18,3)) AS TaxAmount,CAST(0 AS decimal(18,3)) AS TollAmount WHERE 1=0;
GO
CREATE VIEW dbo.CustomerView AS SELECT CAST(NULL AS uniqueidentifier) AS CustomerID,
 CAST(314 AS int) AS LanguageID,CAST(NULL AS nvarchar(100)) AS CustomerName,CAST(1 AS bit) AS IsIndividual WHERE 1=0;
GO
CREATE VIEW dbo.ThirdPartyView AS SELECT CAST(NULL AS uniqueidentifier) AS ThirdPartyID,
 CAST(NULL AS uniqueidentifier) AS CustomerID,CAST(NULL AS uniqueidentifier) AS SupplierID,
 CAST(NULL AS uniqueidentifier) AS EmployeeID,CAST(314 AS int) AS LanguageID WHERE 1=0;
GO
CREATE VIEW dbo.SupplierView AS SELECT CAST(NULL AS uniqueidentifier) AS SupplierID,
 CAST(NULL AS nvarchar(100)) AS Name,CAST(314 AS int) AS LanguageID,CAST(1 AS bit) AS IsIndividual WHERE 1=0;
GO
CREATE VIEW dbo.EmployeeView AS SELECT CAST(NULL AS uniqueidentifier) AS EmployeeID,
 CAST(NULL AS nvarchar(100)) AS EmployeeName,CAST(314 AS int) AS LanguageID WHERE 1=0;
