/* Read-only diagnosis: run in the portal's sales database. No invoice is sent. */
SET NOCOUNT ON;

DECLARE @InvoiceNumber nvarchar(50) = N'2-9-5004956';

SELECT DB_NAME() AS DatabaseName, SI.InvoiceID, SI.InvoiceNumber,
       SI.BookerStoreID, SI.BookerWorkstationID, SI.InvoiceDate, SI.InvoiceTypeID,
       (SELECT COUNT(*) FROM dbo.SaleInvoiceLineItem LI WHERE LI.InvoiceID = SI.InvoiceID) AS LineCount,
       (SELECT COUNT(*) FROM dbo.SaleInvoiceLineItem LI
        WHERE LI.InvoiceID = SI.InvoiceID AND NOT EXISTS
          (SELECT 1 FROM dbo.ItemDepartmentAssignmentView A
           INNER JOIN dbo.Department D ON D.DepartmentID = A.DepartmentID
           WHERE A.ItemID = LI.ItemID AND A.TypeID = 3)) AS LinesWithoutTaxDepartment,
       (SELECT COUNT(*) FROM dbo.SaleInvoiceLineItem LI
        WHERE LI.InvoiceID = SI.InvoiceID AND NOT EXISTS
          (SELECT 1 FROM dbo.ItemCustomField C WHERE C.ItemID = LI.ItemID)) AS LinesWithoutItemCustomField
FROM dbo.SaleInvoice SI
WHERE SI.InvoiceNumber = @InvoiceNumber;

SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.Usp_TaxCartable_DetailInfo')) AS InstalledDetailProcedure;
