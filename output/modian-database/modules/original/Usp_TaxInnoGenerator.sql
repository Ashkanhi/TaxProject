 
		
CREATE   PROCEDURE [dbo].[Usp_TaxInnoGenerator]
	
		AS BEGIN 
			


--INSERT INTO SaleInvoiceCustomField
--	SELECT UV.BookerStoreID , UV.BookerWorkstationID , UV.InvoiceID ,  UV.UniqueID 
--	FROM UV_TaxSaleInvocie UV
--		LEFT JOIN SaleInvoiceCustomField SCF 
--			ON UV.InvoiceID = SCF.InvoiceID 
-- WHERE SCF.InvoiceID IS NULL 

		--0000009990
		--SELECT RIGHT(REPLICATE('0', 10) +  cast(0000009990 + 1  as nvarchar(10)), 10)   


	   INSERT INTO SaleInvoiceCustomField
			SELECT UV.BookerStoreID , UV.BookerWorkstationID , UV.InvoiceID ,NULL ,'' 
			FROM UV_TaxSaleInvocie UV
				LEFT JOIN SaleInvoiceCustomField SCF 
					ON UV.InvoiceID = SCF.InvoiceID 
				WHERE SCF.InvoiceID IS NULL 

			DECLARE @MaxInvoiceNumber SYSNAME 
					

			SET @MaxInvoiceNumber  =(  SELECT TOP 1  TaxInnoNumber FROM SaleInvoiceCustomField ORDER BY TaxInnoNumber DESC ) + 1 

			-- SELECT   @MaxInvoiceNumber   			 

		;	WITH 
				C AS (
					SELECT 
			 			ROWID =  ROW_NUMBER() OVER (  ORDER BY ( InvoiceDate ) ) + @MaxInvoiceNumber
						, SCF.*
					  
					  FROM SaleInvoice SI
						INNER JOIN SaleInvoiceCustomField SCF
							ON SI.InvoiceID = SCF.InvoiceID 
					WHERE TaxInnoNumber IS NULL 
						--AND BusinessDate > '2024-03-20'	
				)
					SELECT *
						, CalcInno = ROWID
								-- RIGHT(REPLICATE('9', 10 - LEN(ROWID) ) +  CAST(@MaxInvoiceNumber +ROWID    as nvarchar(10)), 10) 
						, CheckMax =  @MaxInvoiceNumber
														
								INTO #MaxInvoiceGenerator
					FROM C 
					ORDER BY ROWID



						UPDATE SCF SET  TaxInnoNumber = MG.CalcInno 
						 FROM #MaxInvoiceGenerator MG 
							INNER JOIN SaleInvoiceCustomField  SCF 
								ON SCF.InvoiceID = MG.InvoiceID 
						 WHERE SCF.TaxInnoNumber IS NULL 


				END 

