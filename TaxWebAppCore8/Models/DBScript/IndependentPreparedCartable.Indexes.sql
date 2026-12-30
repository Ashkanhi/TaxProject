
-- Independent database only: support current-state and send-receipt lookups.
IF OBJECT_ID(N'dbo.tTaxHistoryStateParallel',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.tTaxHistoryStateParallel') AND name=N'IX_IndependentRima_StateInvoice')
 CREATE INDEX IX_IndependentRima_StateInvoice ON dbo.tTaxHistoryStateParallel(fInvoiceID) INCLUDE(fSendState);
IF OBJECT_ID(N'dbo.tSendInvoiceTaxTissLog',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.tSendInvoiceTaxTissLog') AND name=N'IX_IndependentRima_SendInvoice')
 CREATE INDEX IX_IndependentRima_SendInvoice ON dbo.tSendInvoiceTaxTissLog(fInvoiceID,fStatus);
IF OBJECT_ID(N'dbo.TaxGovermentInvoiceInfo',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.TaxGovermentInvoiceInfo') AND name=N'IX_IndependentRima_ReceiptInvoice')
 CREATE INDEX IX_IndependentRima_ReceiptInvoice ON dbo.TaxGovermentInvoiceInfo(InvoiceId) INCLUDE(ReferenceNumber);
