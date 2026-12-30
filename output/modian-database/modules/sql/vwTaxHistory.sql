CREATE OR ALTER VIEW dbo.vwTaxHistory AS
SELECT TH.InvoiceId,TH.StoreName,TH.CustomerName,TH.InvoiceNumberSt,TH.TotalPrice,
 TH.TotalDiscount,TH.TotalTax,TH.NetPrice,TH.BusinessDate,TH.StoreID,
 ST.fSendState,ST.fListOfErrorCode,ST.fListOfErrorCaption,ST.ReferenceNumber,
 ST.fLastSendDate,CONVERT(nvarchar(36),ST.fInvoiceID) AS fInvoiceID,TH.fID,ST.fTaxID
FROM dbo.TaxHistory TH LEFT JOIN dbo.tTaxHistoryStateParallel ST ON ST.fInvoiceID=TH.InvoiceId;
