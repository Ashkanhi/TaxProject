CREATE OR ALTER VIEW dbo.vwTaxHistory AS
SELECT V.InvoiceId,V.StoreName,V.CustomerName,V.InvoiceNumberSt,V.TotalPrice,V.TotalDiscount,
 V.TotalTax,V.NetPrice,V.CreateDate AS BusinessDate,V.StoreID,V.fSendState,V.fListOfErrorCode,
 V.fListOfErrorCaption,V.fTaxHistoryReferenceNumber AS ReferenceNumber,V.fLastSendDate,
 CONVERT(nvarchar(36),V.InvoiceId) AS fInvoiceID,V.fID,V.fTaxID
FROM dbo.vw_TaxGovermentInvoiceHeaderForShow V;
