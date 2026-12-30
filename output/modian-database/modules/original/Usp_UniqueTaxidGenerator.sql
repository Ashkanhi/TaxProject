 
  CREATE procedure   [dbo].[Usp_UniqueTaxidGenerator]
	as 
	begin 
		INSERT INTO  SaleInvoiceCustomField
		SELECT  SI.BookerStoreID , SI.BookerWorkstationID ,  SI.InvoiceID ,NULL , NULL  
		  FROM UV_TaxSaleInvocie SI 
			LEFT JOIN SaleInvoiceCustomField SCF 
				ON SI.InvoiceID = SCF.InvoiceID
		WHERE SCF.InvoiceID IS NULL 


;WITH 
	LastInvoice
	 AS 
	 (
	 SELECT 
				ID = ROW_NUMBER() OVER (PARTITION BY T.InvoiceID    ORDER BY T.SendDate  DESC )
			 , T.SendDate
			 , InvoiceID
			 , T.InvoiceUniqueId
			 		
	 FROM	  TaxGovermentInvoiceInfo  T
	 )
		SELECT    LI.InvoiceId 
				, LI.InvoiceUniqueId 
								INTO #IrtaxID
		 FROM LastInvoice LI 
			 INNER JOIN SaleInvoiceCustomField LCF 
				ON LI.InvoiceId =LCF.InvoiceID
		WHERE ID = 1


		UPDATE SCF SET IrtaxID = I.InvoiceUniqueId
		 FROM  #IrtaxID I
			INNER JOIN SaleInvoiceCustomField SCF 
				ON I.InvoiceId = SCF.InvoiceID 
		 WHERE SCF.IrtaxID IS NULL 
end 
