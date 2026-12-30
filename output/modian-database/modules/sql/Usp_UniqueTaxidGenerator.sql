CREATE OR ALTER PROCEDURE dbo.Usp_UniqueTaxidGenerator
 @PreviewOnly bit=1,@InvoiceID uniqueidentifier=NULL,@MaxRows int=100
AS
BEGIN
 SET NOCOUNT ON;
 IF ISNULL(@PreviewOnly,0)<>1 THROW 51000,'This staged generator only previews changes; sales writes are disabled.',1;
 IF @MaxRows NOT BETWEEN 1 AND 1000 THROW 51000,'MaxRows must be between 1 and 1000.',1;
 ;WITH Latest AS
 (
  SELECT InvoiceId,InvoiceUniqueId,ROW_NUMBER() OVER(PARTITION BY InvoiceId ORDER BY SendDate DESC) AS Position
  FROM dbo.TaxGovermentInvoiceInfo
 ), Eligible AS
 (
  SELECT DISTINCT InvoiceID FROM dbo.UV_TaxSaleInvocie
 )
 SELECT TOP(@MaxRows) L.InvoiceId,SCF.IrtaxID AS CurrentIrtaxID,L.InvoiceUniqueId AS ProposedIrtaxID,
  CONVERT(bit,CASE WHEN SCF.InvoiceID IS NULL THEN 1 ELSE 0 END) AS NeedsCustomFieldInsert
 FROM Latest L
 LEFT JOIN [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceCustomField SCF ON SCF.InvoiceID=L.InvoiceId
 LEFT JOIN Eligible E ON E.InvoiceID=L.InvoiceId
 WHERE L.Position=1 AND SCF.IrtaxID IS NULL AND (SCF.InvoiceID IS NOT NULL OR E.InvoiceID IS NOT NULL)
  AND (@InvoiceID IS NULL OR L.InvoiceId=@InvoiceID)
 ORDER BY L.InvoiceId;
END;

