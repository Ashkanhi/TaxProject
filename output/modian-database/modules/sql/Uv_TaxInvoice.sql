
 
 
 
CREATE OR ALTER VIEW [dbo].[Uv_TaxInvoice]
 AS   
  
WITH Result  
 AS  
 (  
 SELECT     
    SILI.InvoiceID      
   , SILI.LineItemID   
   ,   SILI.ItemID  
      ,  [vra] =  D_3.TaxAmount + D_3.TollAmount      
   ,  SILI.ManualDiscount   
         
   , PriceAmount   
   ,Quantity=  Quantity   + BonusQuantity
   , TotalDiscount   = ISNULL (DiscountAmount ,0 ) + ISNULL (InvoiceDiscount,0 ) + ISNULL (ManualDiscount,0 ) 
  
   , TotalDiscountPerLine =CASE WHEN (Quantity   + BonusQuantity)   > 0  
           THEN ( ISNULL (DiscountAmount ,0 ) + ISNULL (InvoiceDiscount,0 )+ ISNULL (ManualDiscount,0 )  ) / (Quantity   + BonusQuantity)   
          ELSE 0  
          END      
   , SI.ExpectedAmount 
   , SILI.IsPriceWithTax
   , D_3_TaxAmount  = D_3  .TaxAmount 
   , D_3_TollAmount = D_3 .TollAmount 

  
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI  WITH (NOLOCK )  
  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItem] SILI WITH (NOLOCK )  
   ON SI.InvoiceID = SILI.InvoiceID  
  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemDepartmentAssignmentView] IDA_3  
   ON IDA_3.ItemID = SILI.ItemID   
   AND IDA_3.TypeID = 3   
  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Department] D_3    
   ON D_3 .DepartmentID =  IDA_3.DepartmentID   
 --WHERE    SI.BusinessDate >= DATEADD (MONTH , -2  , GETDATE())   
	AND InvoiceTypeID IS NULL 
--	and  si.InvoiceID='4B99D1ED-A89D-4663-A4DB-264DB0535C7F'  
  
  )  
    
 , Result_2 AS   
    (  
  
   SELECT      
      *  
      , TotalDiscountPercent = CASE WHEN PriceAmount  > 0   
              THEN ( TotalDiscountPerLine / PriceAmount   ) * 100   
            ELSE 0   
            END   
  
        
  
   FROM Result  R   
    ) 

 , Result_3
 AS  (
 SELECT 
				
	    r.ExpectedAmount
	  ,	r.[InvoiceID]
      , r.[LineItemID]
      , r.[ItemID]	  
      , r.[vra]	  
      , r.[ManualDiscount]            
      ,r.[PriceAmount]
      ,r.[Quantity]
      ,r.[TotalDiscount]
      ,r.[TotalDiscountPerLine]      
      ,r.[TotalDiscountPercent]            
      , [vop]       = 0 

		, fee=  ROUND(  CASE WHEN r.LineItemID = 1 
						THEN 		
								CAST ( CASE WHEN IsPriceWithTax  = 1                    
												THEN r.PriceAmount /  ( ( ( D_3_TaxAmount + D_3_TollAmount ) / 100 ) +1 )              
											ELSE r.PriceAmount        
											END   AS DECIMAL( 18 ,8 )    
										) 
										--+ CAST ( UH.TotalDiffAmount  AS decimal(18,5) )
						ELSE 
							CAST ( CASE WHEN IsPriceWithTax  = 1                    
												THEN R.PriceAmount /  ( ( ( D_3_TaxAmount + D_3_TollAmount ) / 100 ) +1 )              
											ELSE r.PriceAmount        
											END   AS DECIMAL( 18 ,8 )    
										) 
				END ,0  )  

		-- , UH.TotalDiffAmount
 

		
		FROM Result_2 R
			--LEFT JOIN Uv_TissInvoiceHelper UH 
			--	ON R.InvoiceID = UH.InvoiceID 
			--	AND R.LineItemID = UH.LineItemID 
	)
	
	, Result_4 
		AS (
		SELECT R.* 
		
     				, [dis] = FLOOR ( 
						      ( ROUND ( (  fee  *    Quantity) , 0 )  * TotalDiscountPercent) /100
						  )

	  ,   [adis] = FLOOR (   ROUND( ( fee * Quantity ) , 0) - FLOOR( (( ROUND ( (  fee  *    Quantity) , 0 )  * TotalDiscountPercent) /100))
					     )
		      


		FROM Result_3 R
		)
			SELECT 
			 
					*  
			
				,   vam =  floor ( ( [vra] / 100 )  *  adis  )
				,  [NewPayAmount] = ( [adis]   +  floor ( ( [vra] / 100 )  *  adis   )  )
			
			FROM Result_4 R 
	 --WHERE InvoiceID='46E0DF30-AA44-43E1-BEA5-193CF567573E'




