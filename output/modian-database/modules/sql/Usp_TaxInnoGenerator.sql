CREATE OR ALTER PROCEDURE dbo.Usp_TaxInnoGenerator
 @PreviewOnly bit=1,@InvoiceID uniqueidentifier=NULL,@MaxRows int=100
AS
BEGIN
 SET NOCOUNT ON;
 IF ISNULL(@PreviewOnly,0)<>1 THROW 51000,'This staged generator only previews changes; sales writes are disabled.',1;
 IF @MaxRows NOT BETWEEN 1 AND 1000 THROW 51000,'MaxRows must be between 1 and 1000.',1;
 DECLARE @MaxInvoiceNumber decimal(38,0);
 SET @MaxInvoiceNumber=(SELECT TOP(1) TRY_CONVERT(decimal(38,0),TaxInnoNumber) FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceCustomField ORDER BY TaxInnoNumber DESC)+1;
 IF @MaxInvoiceNumber IS NULL THROW 51000,'The current invoice number is missing or non-numeric; no changes were made.',1;
 ;WITH Eligible AS
 (
  SELECT DISTINCT InvoiceID FROM dbo.UV_TaxSaleInvocie
 ), Candidates AS
 (
  SELECT SI.InvoiceID,SI.BookerStoreID,SI.BookerWorkstationID,
   SCF.TaxInnoNumber AS CurrentTaxInnoNumber,
   CONVERT(bit,CASE WHEN SCF.InvoiceID IS NULL THEN 1 ELSE 0 END) AS NeedsCustomFieldInsert,
   ROW_NUMBER() OVER(ORDER BY SI.InvoiceDate)+@MaxInvoiceNumber AS ProposedTaxInnoNumber
  FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoice SI
  LEFT JOIN [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceCustomField SCF ON SCF.InvoiceID=SI.InvoiceID
  LEFT JOIN Eligible E ON E.InvoiceID=SI.InvoiceID
  WHERE SCF.TaxInnoNumber IS NULL AND (SCF.InvoiceID IS NOT NULL OR E.InvoiceID IS NOT NULL)
 )
 SELECT TOP(@MaxRows) InvoiceID,BookerStoreID,BookerWorkstationID,
  CurrentTaxInnoNumber,ProposedTaxInnoNumber,NeedsCustomFieldInsert
 FROM Candidates WHERE @InvoiceID IS NULL OR InvoiceID=@InvoiceID ORDER BY ProposedTaxInnoNumber;
END;

