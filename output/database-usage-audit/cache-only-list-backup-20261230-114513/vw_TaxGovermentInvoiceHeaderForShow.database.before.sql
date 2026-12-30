CREATE   VIEW dbo.vw_TaxGovermentInvoiceHeaderForShow AS
SELECT H.StoreName,H.CustomerName,H.InvoiceNumber AS InvoiceNumberSt,H.TotalBeforeDiscount AS TotalPrice,
 H.TotalDiscount,H.TotalTax,H.PayableAmount AS NetPrice,H.BusinessDate AS CreateDate,
 CONVERT(nvarchar(100),H.TaxInvoiceSerial) AS InvoiceDescription,H.StoreId AS StoreID,
 COALESCE(S.fSendState,1) AS fSendState,S.fListOfErrorCode,
 COALESCE(NULLIF(S.fListOfErrorCaption,N''),H.PreparationError) AS fListOfErrorCaption,
 S.ReferenceNumber AS fTaxHistoryReferenceNumber,S.fLastSendDate,H.PreparedId AS fID,
 H.WorkstationId AS BookerWorkstationID,S.fTaxID,H.InvoiceDate,H.InvoiceId
FROM dbo.TaxpayerInvoiceHeader H
OUTER APPLY(SELECT TOP(1) T.* FROM dbo.tTaxHistoryStateParallel T WHERE T.fInvoiceID=H.InvoiceId ORDER BY T.fID DESC) S
UNION ALL
SELECT L.StoreName,L.CustomerName,L.InvoiceNumberSt,L.TotalPrice,L.TotalDiscount,L.TotalTax,L.NetPrice,
 L.CreateDate,L.InvoiceDescription,L.StoreID,L.fSendState,L.fListOfErrorCode,L.fListOfErrorCaption,
 L.fTaxHistoryReferenceNumber,L.fLastSendDate,L.fID,L.BookerWorkstationID,L.fTaxID,L.InvoiceDate,L.InvoiceId
FROM dbo.Uv_IndependentRima_LegacyCartable L WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=L.InvoiceId);
