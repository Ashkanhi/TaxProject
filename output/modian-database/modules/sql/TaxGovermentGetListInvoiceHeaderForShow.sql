CREATE OR ALTER PROCEDURE dbo.TaxGovermentGetListInvoiceHeaderForShow
 @InvoiceType smallint=0,@InvoiceNumberFrom nvarchar(50)='',@InvoiceNumberTo nvarchar(50)='',
 @DateFrom nvarchar(50)='',@DateTo nvarchar(50)='',@Status smallint=0,@JustLast bit=0,
 @CompanyID nvarchar(50)='',@StorID int=0
AS
BEGIN
 SET NOCOUNT ON;
 DECLARE @fromDate date=CASE WHEN @DateFrom='' THEN DATEADD(DAY,-2,GETDATE()) ELSE [RWP_Sale_DB_Bakhshi].dbo.ConvertToGregorianDate(@DateFrom) END;
 DECLARE @toDate date=CASE WHEN @DateTo='' THEN GETDATE() ELSE [RWP_Sale_DB_Bakhshi].dbo.ConvertToGregorianDate(@DateTo) END;
 SELECT V.InvoiceId,V.StoreName AS StorName,V.CustomerName,V.InvoiceNumberSt,
  V.TotalPrice,V.TotalDiscount,V.TotalTax,V.NetPrice,V.CreateDate,
  V.fSendState AS SendStat,V.InvoiceDescription
 FROM dbo.vw_TaxGovermentInvoiceHeaderForShow V
 WHERE V.CreateDate BETWEEN @fromDate AND @toDate AND V.fSendState=@Status;
END;
