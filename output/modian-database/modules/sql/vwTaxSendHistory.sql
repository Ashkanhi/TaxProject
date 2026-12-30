CREATE OR ALTER VIEW [dbo].[vwTaxSendHistory]
AS
SELECT        dbo.tErrorsOfLog.fID, dbo.tErrorsOfLog.fLogUID, dbo.tErrorsOfLog.fErrorType, dbo.tErrorsOfLog.fCaption, dbo.tErrorsOfLog.fErrorCode, dbo.tSendInvoiceTaxTissLog.fReferencedID, dbo.tSendInvoiceTaxTissLog.fLastSendDate, 
                         dbo.tSendInvoiceTaxTissLog.fDeleted, dbo.tSendInvoiceTaxTissLog.fOrder, dbo.tSendInvoiceTaxTissLog.fStatus, dbo.TaxHistory.StoreName, dbo.TaxHistory.CustomerName, dbo.TaxHistory.InvoiceNumberSt, 
                         dbo.TaxHistory.TotalPrice, dbo.TaxHistory.TotalDiscount, dbo.TaxHistory.TotalTax, dbo.TaxHistory.NetPrice, dbo.TaxHistory.BusinessDate, dbo.TaxHistory.StoreID, dbo.tErrorsOfLog.fSendLogUID, 
                         dbo.tTaxHistoryStateParallel.fListOfErrorCode, dbo.tTaxHistoryStateParallel.fListOfErrorCaption, dbo.tTaxHistoryStateParallel.fSendState, dbo.tTaxHistoryStateParallel.fTaxID, dbo.tSendInvoiceTaxTissLog.fInvoiceID, 
                         dbo.TaxHistory.InvoiceId
FROM            [dbo].[tTaxHistoryStateParallel] RIGHT OUTER JOIN
                         [dbo].[TaxHistory] ON dbo.tTaxHistoryStateParallel.fInvoiceID = dbo.TaxHistory.InvoiceId RIGHT OUTER JOIN
                         [dbo].[tSendInvoiceTaxTissLog] ON dbo.TaxHistory.InvoiceId = dbo.tSendInvoiceTaxTissLog.fInvoiceID RIGHT OUTER JOIN
                         [dbo].[tErrorsOfLog] ON dbo.tSendInvoiceTaxTissLog.fLogUID = dbo.tErrorsOfLog.fLogUID LEFT OUTER JOIN
                         [dbo].[tTisTaxErrorType] ON dbo.tErrorsOfLog.fErrorType = dbo.tTisTaxErrorType.fID

