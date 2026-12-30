
 
CREATE OR ALTER VIEW [dbo].[vw_TaxGovermentInvoiceHeaderForShow]
AS
			SELECT        TH.StoreName
						, TH.CustomerName
						, TH.InvoiceNumberSt
						, TH.TotalPrice
						, TH.TotalDiscount
						, TH.TotalTax
						, TH.NetPrice
						--, TH.BusinessDate AS AlterDate
						, TH.BusinessDate AS CreateDate	 	 
						, SF.TaxInnoNumber AS InvoiceDescription
						, TH.StoreID
						, dbo.tTaxHistoryStateParallel.fSendState
						, dbo.tTaxHistoryStateParallel.fListOfErrorCode
						, dbo.tTaxHistoryStateParallel.fListOfErrorCaption
						, dbo.tTaxHistoryStateParallel.ReferenceNumber AS fTaxHistoryReferenceNumber
						, dbo.tTaxHistoryStateParallel.fLastSendDate
						, TH.fID, SF.BookerWorkstationID
						, dbo.tTaxHistoryStateParallel.fTaxID
						, [SaleInvoice].[InvoiceDate]
						, TH.InvoiceId
					FROM     [dbo].[tTaxHistoryStateParallel] RIGHT OUTER JOIN
                         [dbo].[TaxHistory] AS TH 
							LEFT OUTER JOIN  [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS [SaleInvoice] 
								ON TH.InvoiceId = [SaleInvoice].[InvoiceID] 
								ON dbo.tTaxHistoryStateParallel.fInvoiceID = TH.InvoiceId
							LEFT OUTER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceCustomField] AS SF 
								ON TH.InvoiceId = SF.InvoiceID

