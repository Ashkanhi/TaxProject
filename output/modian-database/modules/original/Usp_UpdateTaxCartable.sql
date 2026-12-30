 

 CREATE   PROCEDURE  [dbo].[Usp_UpdateTaxCartable]
as begin 



		TRUNCATE TABLE  TaxHistory

--IF   OBJECT_ID ( 'RWP_Sale_DB..TaxHistory' ) IS NOT NULL DROP TABLE TaxHistory
IF   OBJECT_ID('TempDB..#UV_TissInfo') IS NOT NULL DROP TABLE  #UV_TissInfo

SELECT InvoiceID,tprdis,tdis,tadis,tvam,inno , CustomerName , tbill , BusinessDate , InvoiceNumber , BookerStoreID
					INTO #UV_TissInfo
	FROM UV_TissInfo
	GROUP BY  InvoiceID,tprdis,tdis,tadis,tvam,inno , CustomerName , tbill , BusinessDate , InvoiceNumber ,BookerStoreID


	INSERT INTO TaxHistory
					(
					 [InvoiceId]
					 ,[StoreName]
					 ,[CustomerName]
					 ,[InvoiceNumberSt]
					 ,[TotalPrice]
					 ,[TotalDiscount]
					 ,[TotalTax]
					 ,[NetPrice]
					 ,[BusinessDate]
					 ,[StoreID] 
					 
					)

			 SELECT	       
				  
			        CAST (SI.InvoiceID  as nvarchar(100))InvoiceId
		  		  , StoreName          = ST.Name 
				  , SI.CustomerName         
				  , InvoiceNumberSt    = SI.InvoiceNumber
				  , TotalPrice   =  SI.tbill 
		   		  , TotalDiscount  = SI.tdis  
				  , TotalTax = tvam 
				  , NetPrice   =tadis
				  , SI.BusinessDate
				  , StoreID =  SI.BookerStoreID 
											 

		  FROM		dbo.#UV_TissInfo SI
					INNER JOIN  Store ST
						ON ST.StoreID=SI.BookerStoreID 				 


		
		
	;	WITH LastStatus 
			AS 
			(
				SELECT 
						SortID = ROW_NUMBER () OVER ( PARTITION BY  InvoiceID  ORDER BY  LastResponseCheckTime DESC  )

						,* 
				
				
				 FROM TaxGovermentInvoiceFinal
			
			
			
			)


			INSERT INTO [dbo].[tTaxHistoryStateParallel]
						(
						  fInvoiceID
						, fSendState
						, ReferenceNumber
						, fLastSendDate
						, fListOfErrorCode
						, fListOfErrorCaption
						, fTaxID
						)

		SELECT  TH.InvoiceId 
				, CASE WHEN  LastStatus = 'SUCCESS'
							THEN 4 
						WHEN LastStatus = 'FAILED'
							THEN 3 
						WHEN LastStatus = 'Sent'
							THEN 2 
						WHEN  ISNULL (LastStatus, 1  )=  1 
							THEN 1
					ELSE 1 
					END 

				, TGI.LastRefrenceId
				, LastResponseCheckTime
				, N'' 
				, N''
				, N''
		 FROM TaxHistory TH 
			LEFT JOIN LastStatus TGI 
				ON TH.InvoiceId = TGI.InvoiceId 
				AND TGI.SortID = 1 
			WHERE TH.InvoiceId NOT IN  (SELECT fInvoiceID FROM [dbo].[tTaxHistoryStateParallel])
			

			UPDATE TP SET fSendState =2, fListOfErrorCode = N'در حال بررسی', fListOfErrorCaption = N'در حال بررسی'
			FROM TaxGovermentInvoiceFinal TF 
					INNER JOIN tTaxHistoryStateParallel TP 
						ON TF.LastRefrenceId = TP.ReferenceNumber 
			WHERE LastStatus = 'FAILED'
				AND TP.fSendState <> 4 and fSendState=1 and ReferenceNumber is not null
	        	


			UPDATE TP SET fSendState =2, fListOfErrorCode = N'در حال بررسی', fListOfErrorCaption = N'در حال بررسی'
			FROM TaxGovermentInvoiceFinal TF 
					INNER JOIN tTaxHistoryStateParallel TP 
						ON TF.LastRefrenceId = TP.ReferenceNumber 
			WHERE LastStatus = 'Sent'
				AND TP.fSendState <> 4 and fSendState=1 and ReferenceNumber is not null
	        	


			UPDATE TP SET fSendState = 4, fListOfErrorCode = N'ثبت موفق', fListOfErrorCaption = N'ثبت موفق', ReferenceNumber = TF.LastRefrenceId
			FROM TaxGovermentInvoiceFinal TF 
					INNER JOIN tTaxHistoryStateParallel TP 
						ON TF.InvoiceId = TP.fInvoiceID 
			WHERE LastStatus = 'SUCCESS'
				AND TP.fSendState <> 4 
	        
			

end 



