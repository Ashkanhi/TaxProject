-- Backup of exact existing view definitions before authorized removal.
USE [Taxpayers_ِDB];
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO
CREATE VIEW [dbo].[Uv_TaxInvoice]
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




GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO




 
 --SELECT  *  FROM UV_TaxInfo
 --SELECT  *  FROM Uv_TaxInvoice
  
        
 CREATE   VIEW [dbo].[UV_TaxInfo]     
 as         
         
 WITH InvoiceType        
  AS         (        
    SELECT         
      SI.InvoiceID        
       , SILI.TypeID                    
        
    FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI         
     INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItem] SILI         
      ON SI.InvoiceID = SILI.InvoiceID        
    WHERE SI.InvoiceTypeID IS NULL         
 --AND   SI.BusinessDate >= DATEADD (MONTH , -2  , GETDATE())          
    GROUP BY         
      SI.InvoiceID        
       , SILI.TypeID             
                     
   )        
        
  ,        
   HeaderSaleInfo        
   AS         
   (        
    SELECT  InvoiceID         
  
   , tprdis =  SUM( ROUND( fee * Quantity , 0)  )                
   , tdis =    SUM( dis    )        
   , tadis =   SUM( UT.adis  )        
   , tvop  =   SUM ( UT.vop )   
   , tvam  =   SUM ( vam )  
   , AlterExpected = SUM (ut.NewPayAmount )
        
    FROM [dbo].[Uv_TaxInvoice] UT       
    GROUP BY InvoiceID         
        
    )        
          
  ,   Cte_Irtaxid AS         
    (        
          
     SELECT 
			SI.InvoiceID 
			, SI.InvoiceDate 
			 --,CAST (  REPLACE ( SI.InvoiceNumber  , '-', '' )  AS BIGINT  ) AlterIrtaxid        			
			 , ( REPLACE ( SI.InvoiceNumber  , '-', '' )  )  AS AlterIrtaxid        			
				
       FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI          
      --LEFT JOIN SaleInvoiceTaxReference TR        
      -- ON SI.BookerStoreID = TR.BookerStoreID        
      -- AND SI.BookerWorkstationID = TR.BookerWorkstationID        
      -- AND SI.InvoiceID = TR.InvoiceID        
   WHERE     
      SI.InvoiceTypeID IS NULL         
  --AND  SI.BusinessDate >= DATEADD (MONTH , -1  , GETDATE())      
     --AND TR.InvoiceID IS NULL        
            
     )        
          
        
  SELECT         
    
  /*---------------------------------------HeaderInfo ----------------------------------------------------*/        
  --   id = si.InvoiceID  
  SI.BookerStoreID  
     ,  SI.BookerWorkstationID  
  ,  SI.InvoiceID    
  ,  302 AS TypeID  
  ,  TI.ItemID  
     ,  cap    = AlterExpected     -- مبلغ قابل پرداخت نقد        
     ,  bid    = NULL       --شناسه ملی خریدار        
     ,  bpc    = NULL   -- کد پستی خریدار برای حقیق ها اجباری        
     ,  bbc    = NULL        
     ,  bpn    = NULL         
     ,  ft     = NULL         
     ,  scln   = NULL   
     ,  scc    = NULL         
     ,  crn    = NULL         
     , cdcn   = NULL       
  ,  cdcd   = NULL         
     ,  billid = NULL  
     ,  tprdis = Round( tprdis , 0 )  -- ه ازای کل فاکتور مبلغ قبل از تخفیف        
     ,  tdis   =  tdis        
     , tadis  =  tadis  -- مجموع مبلغ کل بعد از تفیفات        
     ,  tvam   = ISNULL (HS.tvam     , 0   )  
     ,  todam  = NULL  
     ,  tbill  = AlterExpected  -- مجموع کل صورتحساب حتی اگر اقساط        
     ,  tonw   = NULL        
     ,  torv   = NULL        
     ,  tocv   = NULL        
     ,  setm   =  1    --نوع پرداخت 1 نقدی 2 نسیه 3 نقدی نسیه            
     ,  insp   =  NULL -- مبلغ نسیه        
     ,  tvop   = NULL        
     ,  taxid = ''    -- پاس داده شود سرویس ایجاد می کند Null         
     ,  indatim =CONCAT( CAST ( SI.InvoiceDate AS DATE  ),'T' , FORMAT(SI.InvoiceDate, 'hh\:mm\:ss')  , 'Z' )   -- تاریخ صدور صورتحساب        
        
     ,  inty  = 2 --نوع صورتحساب ، نوع یک آن ها صاحب کارپوشه هستند        
          -- نوع 2 مصرف کننده نهایی - اشخاص عادی         
    ,  inno = SIF.TaxInnoNumber
    , irtaxid = CASE WHEN IT.TypeID  IN (303  )
					AND 	AlterIrtaxid IS NOT NULL 
					AND AlterIrtaxid<> '' 
        THEN  RIGHT (CAST ( SR.AlterIrtaxid AS bigint ), 12 ) -- اگر فاکتور برگشتی باشد شماره فاکتور فروش مرتبط پر می شود         
      ELSE NULL         
      END           
    , inp  = 1        
    , ins = CASE WHEN IT.TypeID  IN (302 )         
             THEN 1        
         WHEN IT.TypeID  IN (303 )         
            THEN 4         
         WHEN SI.InvoiceTypeID IN ( 360 )         
          THEN 3              
       END        
        
     , tins ='1229724990'--  شناسه ملی فروشنده      --NeedChange   
     , tinb = null--  شماره اقتصادی خریدار        
     , tob= CASE WHEN IsIndividual = 1         
         THEN 1         
       ELSE 2        
 END         
        
    , Tax17 = null         
    , Indati2m  = null        
        
 /*---------------------------------------DetailInfo ----------------------------------------------------*/        
        
     , sstid = ICF.CommodityID    --شناسه کالا و خدمات        
    , sstt =   I.Name    
    , mu =null  -- واحد اندازه گیری        
    , [am]     =  TI.Quantity        
    ,  nw  = null         
    ,  fee = fee  
    ,  [cfee]  =    NULL         
    ,  [cut]   =    NULL        
    ,  [exr]   =    NULL        
    ,  [ssrv] =     NULL        
    ,  [sscv] =    NULL        
    ,  [prdis] =  ROUND (  fee * Quantity  ,0 )
    ,  [dis] =  dis  
    ,  [adis] = adis  
    ,  [vra] =  vra  
    ,  [vam]  = TI.vam          
    ,  [odt] = NULL         
    ,  [odr] = NULL         
    ,  [odam] = NULL         
    ,  [olt]  = ''         
    ,  [olr] = 0         
 ,  [sbc] =NULL   
    ,  [olam] = 0        
    ,  [consfee] = 0         
    ,  [spro] = 0         
    ,  [bros] = 0        
    ,  [tcpbs] = 0         
    ,  [cop] =  0         
    ,  [vop] = ISNULL ( vop   , 0   )  
 ,  [bsrn] = NULL         
    ,  [tsstam] =NewPayAmount   
          
 /*------------------------------------------Payment ----------------------------------------------------*/        
  
    , [iinn] = NULL         
    , [acn] = NULL         
    , [trmn] = NULL         
    , [pmt] =NULL         
    , [trn]=NULL         
    , [pcn]=NULL         
    , [pid]=NULL         
    , [pdt]=NULL         
    , [pv] = NULL     
	, SI.InvoiceTypeID 
	, SI.InvoiceDate
	, CV.CustomerName
	, SI.BusinessDate
        
 /*----------------------------------------------------------------------------------------------------------*/        
        
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI   WITH (NOLOCK)      
	INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceCustomField] SIF 
		ON SIF.InvoiceID = SI.InvoiceID 
 INNER JOIN [dbo].[Uv_TaxInvoice] TI  
  ON  TI.InvoiceID = SI.InvoiceID        
 INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Item] I      WITH (NOLOCK)          
  ON I.ItemID = TI.ItemID        
 INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemCustomField] ICF   WITH (NOLOCK)      
  ON ICF.ItemID = I.ItemID   
 --LEFT JOIN Cte_inno CI         
 -- ON CI.InvoiceID = SI.InvoiceID         
       
 LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItemReference] SILIR    WITH (NOLOCK)            
  ON  SILIR.InvoiceID  = TI.InvoiceID         
  AND SILIR.LineItemID = TI.LineItemID          
        
 LEFT JOIN Cte_Irtaxid SR         
  ON SR.InvoiceID = SILIR.ReferInvoiceID        
        
    LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[CustomerView] CV         
  ON CV.CustomerID = SI.CustomerID         
  AND CV.LanguageID = 314         
        
 LEFT JOIN HeaderSaleInfo HS         
  ON HS.InvoiceID = SI.InvoiceID         
        
 LEFT JOIN InvoiceType IT         
  ON IT.InvoiceID = SI.InvoiceID        
        
 LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceTaxReference] TR      
  ON SI.BookerStoreID = TR.BookerStoreID      
  AND SI.BookerWorkstationID = TR.BookerWorkstationID      
  AND SI.InvoiceID = TR.InvoiceID      
    
        
        
        
        




GO

