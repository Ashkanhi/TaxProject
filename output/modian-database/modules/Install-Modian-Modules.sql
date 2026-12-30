SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
IF @@TRANCOUNT<>0 THROW 51000,'Run outside any existing transaction.',1;
IF DB_ID(N'Taxpayers_ِDB') IS NULL THROW 51000,'The Modian target database does not exist.',1;
IF DB_ID(N'Taxpayers_ِDB')=DB_ID(N'RWP_Sale_DB_Bakhshi') THROW 51000,'Source and target must differ.',1;
BEGIN TRY
 BEGIN TRANSACTION;
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'
 
 
 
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
--	and  si.InvoiceID=''4B99D1ED-A89D-4663-A4DB-264DB0535C7F''  
  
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
	 --WHERE InvoiceID=''46E0DF30-AA44-43E1-BEA5-193CF567573E''



';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N' 

 
 
CREATE OR ALTER VIEW [dbo].[Uv_TissInvoice]   --- Uv_TaxInvoice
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
 
   , SILI.TypeID 

  
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI  WITH (NOLOCK )  
  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItem] SILI WITH (NOLOCK )  
	    ON SI.InvoiceID = SILI.InvoiceID  


  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemDepartmentAssignmentView] IDA_3  
   ON IDA_3.ItemID = SILI.ItemID   
   AND IDA_3.TypeID = 3   

  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Department] D_3    
   ON D_3 .DepartmentID =  IDA_3.DepartmentID   
	
 --WHERE    SI.BusinessDate >= DATEADD (MONTH , -2  , GETDATE())   
 WHERE SI.BusinessDate > ''2024-03-20''
	AND InvoiceTypeID IS NULL 
--	and  si.InvoiceID=''4B99D1ED-A89D-4663-A4DB-264DB0535C7F''  
  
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
	  ,	r.TypeID	  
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

		, fee=  ROUND(  
								CAST ( CASE WHEN IsPriceWithTax  = 1                    
												THEN r.PriceAmount /  ( ( ( D_3_TaxAmount + D_3_TollAmount ) / 100 ) +1 )              
											ELSE r.PriceAmount        
											END   AS DECIMAL( 18 ,8 )    
										) 										
						 ,0  )  
		
		
		FROM Result_2 R
 
	)
	
	, Result_4 
		AS (
		SELECT R.* 
		
     				, [dis] = FLOOR ( 
						      ( ROUND ( (  fee  *    Quantity) , 0,1 )  * TotalDiscountPercent) /100
						  )

	  ,   [adis] = FLOOR (   ROUND( ( fee * Quantity ) , 0,1) - FLOOR( (( ROUND ( (  fee  *    Quantity) , 0 ,1 )  * TotalDiscountPercent) /100))
					     )
		      


		FROM Result_3 R
		)
			SELECT 
			 
					*  
			
				,   vam =  floor ( ( [vra] / 100 )  *  adis  )
				,  [NewPayAmount] = ( [adis]   +  floor ( ( [vra] / 100 )  *  adis   )  )
				 , Ver = ''1.0.0.2''
			
			FROM Result_4 R 
	 --WHERE InvoiceID=''46E0DF30-AA44-43E1-BEA5-193CF567573E''










';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'


CREATE OR ALTER VIEW [dbo].[UV_TaxSaleInvocie]
as 

SELECT -- UniqueID=   RIGHT(REPLICATE(''9'', 10 - LEN(ID) ) +  CAST(ID AS NVARCHAR(10)), 10)
		--, 
		UniqueID= ID , 
		* 
		
FROM (

SELECT
	   ID = ROW_NUMBER() OVER (  ORDER BY ( InvoiceDate ) ) + 1000000000
	  ,[BookerStoreID]
      ,[BookerWorkstationID]
      ,[InvoiceID]
      ,[InvoiceDate]
      ,[BusinessDate]
      ,[InvoiceNumber]
      ,[InvoiceTypeID]
      ,[CustomerID]
      ,[ExpectedAmount]
      ,[CreationUser]
      ,[CreationDate]
      ,[ModifyUser]
      ,[ModifyDate]
      ,[AuthorizeUser]
      ,[IsOnlineSale]
      ,[ScanCount]
      ,[InvoiceTime]
      ,[SaleChannelID]
      ,[StockID]
	 
  FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] TS 
  WHERE  TS.BusinessDate > ''2024-03-20''	
  ) AS T 
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N' 
 
 CREATE OR ALTER VIEW [dbo].[UV_TaxInfo_BulkSale]       
   AS           
  
   WITH     
      Cte_Irtaxid AS           
    (          
            
     SELECT   
     SD.DocumentID   
   , SD.DocumentDate       
   , ( REPLACE ( SD.DocumentCode  , ''-'', '''' )  )  AS AlterIrtaxid             
      
      FROM [RWP_Sale_DB_Bakhshi].[dbo].[StockDocument] SD   
   WHERE   SD.DocumentTypeID IN ( 395 , 397 )            
   AND SD.StatusID = 246   
     )          
            
          
  SELECT           
      
  /*---------------------------------------HeaderInfo ----------------------------------------------------*/          
  --   id = si.InvoiceID    
  SD.BookerStoreID    
     ,  SD.BookerWorkstationID    
  ,  SD.DocumentID    
   , SD.DocumentTypeID TypeID  
     ,  SDLI.ItemID    
     ,  cap    = SUM(( ROUND (  SalePrice * ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )  ,0 ) - Discount ) + ( Tax + Toll  ) )  OVER (PARTITION BY SD.DocumentID  )     -- مبلغ قابل پرداخت نقد          
     ,  bid    = NULL    --شناسه ملی خریدار          
     ,  bpc    = NULL    -- کد پستی خریدار برای حقیق ها اجباری          
     ,  bbc    = NULL          
     ,  bpn    = NULL           
     ,  ft     = NULL           
     ,  scln   = NULL     
     ,  scc    = NULL           
     ,  crn    = NULL           
     ,  cdcn   = NULL         
     ,  cdcd   = NULL           
     ,  billid = NULL    
     ,  tprdis =  SUM( ROUND (  SalePrice * ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )  ,0 )) OVER (PARTITION BY SD.DocumentID  )  -- ه ازای کل فاکتور مبلغ قبل از تخفیف          
     ,  tdis   =  SUM( ROUND (  Discount  ,0 )) OVER (PARTITION BY SD.DocumentID  )          
     ,  tadis  =  SUM( ROUND (  SalePrice * ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )  ,0 ) - Discount ) OVER (PARTITION BY SD.DocumentID  )  -- مجموع مبلغ کل بعد از تفیفات          
     ,  tvam   = SUM( Tax + Toll  ) OVER (PARTITION BY SD.DocumentID  )  
     ,  todam  = NULL    
     ,  tbill  = SUM(( ROUND (  SalePrice * ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )  ,0 ) - Discount ) + ( Tax + Toll  ) )  OVER (PARTITION BY SD.DocumentID  ) -- مجموع کل صورتحساب حتی اگر اقساط          
     ,  tonw   = NULL          
     ,  torv   = NULL          
     ,  tocv   = NULL          
     ,  setm   =  1    --نوع پرداخت 1 نقدی 2 نسیه 3 نقدی نسیه              
     ,  insp   =  NULL -- مبلغ نسیه          
     ,  tvop   = NULL          
     ,  taxid = ''''    -- پاس داده شود سرویس ایجاد می کند Null           
     ,  indatim =CONCAT( CAST ( SD.DocumentDate AS DATE  ),''T'' , FORMAT(SD.DocumentDate , ''hh\:mm\:ss'')  , ''Z'' )   -- تاریخ صدور صورتحساب          
          
     ,  inty  = 1 --نوع صورتحساب ، نوع یک آن ها صاحب کارپوشه هستند          
          -- نوع 2 مصرف کننده نهایی - اشخاص عادی           
    ,  inno = CAST ( RIGHT(   CONCAT (SD.DocumentTypeID , RIGHT( SD.DocumentCode , 7) , SD.BookerStoreID , SD.BookerWorkstationID   ),10)  AS BIGINT  )          
  
    , irtaxid =N''''      
    , inp  = 1          
    , ins = CASE WHEN SD.DocumentTypeID IN (395)           
     THEN 1          
    WHEN SD.DocumentTypeID IN (303 )           
     THEN 4           
   END          
          
     , tins =''14005809943''--  شناسه ملی فروشنده      --NeedChange     
     , tinb = null--  شماره اقتصادی خریدار          
     , tob= CASE WHEN COALESCE ( CV.IsIndividual, SV.IsIndividual,1   ) = 1           
      THEN 1           
    ELSE 2          
    END           
          
    , Tax17 = null           
    , Indati2m  = null          
          
 /*---------------------------------------DetailInfo ----------------------------------------------------*/          
          
     , sstid = ICF.CommodityID   --شناسه کالا و خدمات          
    , sstt =   I.Name      
    , mu =null  -- واحد اندازه گیری          
    , [am]     =  ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )          
    ,  nw  = null           
    ,  fee = SDLI.SalePrice     
    ,  [cfee]  =    NULL           
    ,  [cut]   =    NULL          
    ,  [exr]   =    NULL          
    ,  [ssrv] =     NULL          
    ,  [sscv] =    NULL          
    ,  [prdis] =  ROUND (  SalePrice * ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )  ,0 )  
    ,  [dis] =  Discount   
    ,  [adis] = ROUND (  SalePrice * ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )  ,0 ) - Discount   
    ,  [vra] =  IDA_Type_3.TaxAmount + IDA_Type_3.TollAmount  
    ,  [vam]  = SDLI.Tax + SDLI.Toll   
    ,  [odt] = NULL           
    ,  [odr] = NULL           
    ,  [odam] = NULL           
    ,  [olt]  = ''''           
    ,  [olr] = 0           
 ,  [sbc] =NULL     
    ,  [olam] = 0          
    ,  [consfee] = 0           
    ,  [spro] = 0           
    ,  [bros] = 0          
    ,  [tcpbs] = 0           
    ,  [cop] =  0           
    ,  [vop] = 0  
 ,  [bsrn] = NULL           
    ,  [tsstam] =(ROUND (  SalePrice * ( SDLI.UnitCount + ( SDLI.PackCount * SDLI.PackUnitCount ) )  ,0 ) - Discount )  + (Tax + Toll  )  
            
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
 , SD.DocumentTypeID   
 , SD.DocumentDate  
 , CustomerName = COALESCE (CV.CustomerName , SV.Name, EV.EmployeeName )  
 , SD.BusinessDate   
 , SD.DocumentCode 
          
 /*----------------------------------------------------------------------------------------------------------*/          
          
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[StockDocument] SD   WITH (NOLOCK)        
 INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[StockDocumentLineItem]  SDLI  
  ON  SD.DocumentID  = SDLI.DocumentID  
 LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ThirdPartyView] TPV  
  ON TPV.ThirdPartyID = SD.ThirdPartyID   
  AND TPV.LanguageID = 314   
 LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[CustomerView] CV   
  ON CV.CustomerID = TPV.CustomerID   
  AND CV.LanguageID = 314   
 LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SupplierView] SV   
  ON SV.SupplierID = TPV.SupplierID   
  AND SV.LanguageID =314   
 LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[EmployeeView] EV  
  ON EV.EmployeeID = TPV.EmployeeID   
  AND EV.LanguageID =314   
 INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemDepartmentAssignmentView] IDA_Type_3  
  ON IDA_Type_3.ItemID = SDLI.ItemID  
  AND IDA_Type_3.TypeID = 3   
 INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Item] I      WITH (NOLOCK)            
  ON I.ItemID = SDLI.ItemID          
 INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemCustomField] ICF   WITH (NOLOCK)        
  ON ICF.ItemID = I.ItemID                                
 LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceTaxReference] TR        
  ON  SD.BookerStoreID = TR.BookerStoreID        
  AND SD.BookerWorkstationID = TR.BookerWorkstationID        
  AND SD.DocumentID = TR.InvoiceID        
   WHERE SD.StatusID = 246   
 AND SD.DocumentTypeID IN (395,397  )  
          
          
          
          
  
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'



 
 --SELECT  *  FROM UV_TaxInfo
 --SELECT  *  FROM Uv_TaxInvoice
  
        
 CREATE OR ALTER VIEW [dbo].[UV_TaxInfo]     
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
			 --,CAST (  REPLACE ( SI.InvoiceNumber  , ''-'', '''' )  AS BIGINT  ) AlterIrtaxid        			
			 , ( REPLACE ( SI.InvoiceNumber  , ''-'', '''' )  )  AS AlterIrtaxid        			
				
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
     ,  taxid = ''''    -- پاس داده شود سرویس ایجاد می کند Null         
     ,  indatim =CONCAT( CAST ( SI.InvoiceDate AS DATE  ),''T'' , FORMAT(SI.InvoiceDate, ''hh\:mm\:ss'')  , ''Z'' )   -- تاریخ صدور صورتحساب        
        
     ,  inty  = 2 --نوع صورتحساب ، نوع یک آن ها صاحب کارپوشه هستند        
          -- نوع 2 مصرف کننده نهایی - اشخاص عادی         
    ,  inno = SIF.TaxInnoNumber
    , irtaxid = CASE WHEN IT.TypeID  IN (303  )
					AND 	AlterIrtaxid IS NOT NULL 
					AND AlterIrtaxid<> '''' 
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
        
     , tins =''1229724990''--  شناسه ملی فروشنده      --NeedChange   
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
    ,  [olt]  = ''''         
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
    
        
        
        
        



';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'

 

 CREATE OR ALTER VIEW [dbo].[UV_TissInfo]
 as         
         

        
  SELECT         
    
  /*---------------------------------------HeaderInfo ----------------------------------------------------*/        
 
   SI.BookerStoreID  
  ,  SI.BookerWorkstationID  
  ,  SI.InvoiceID      
   , BaranTypeId = TI.TypeID
  ,  TI.ItemID       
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
     ,  todam  = NULL       
     ,  tonw   = NULL        
     ,  torv   = NULL        
     ,  tocv   = NULL        
     ,  setm   =  1    --نوع پرداخت 1 نقدی 2 نسیه 3 نقدی نسیه            
     ,  insp   =  NULL -- مبلغ نسیه        
     ,  tvop   = NULL        
     ,  taxid = ''''    -- پاس داده شود سرویس ایجاد می کند Null         
     ,  indatim =CONCAT( CAST ( SI.InvoiceDate AS DATE  ),''T'' , FORMAT(SI.InvoiceDate, ''hh\:mm\:ss'')  , ''Z'' )   -- تاریخ صدور صورتحساب        
        
     ,  inty  = 2 --نوع صورتحساب ، نوع یک آن ها صاحب کارپوشه هستند        
          -- نوع 2 مصرف کننده نهایی - اشخاص عادی         
    ,  inno = SCF.TaxInnoNumber       
    , irtaxid = N''''         
    , inp  = 1        

    , ins = CASE WHEN  SI.ExpectedAmount < 0 
						THEN 4
					ELSE 1
					END     
        
     , tins =''10100812474''--  شناسه ملی فروشنده      --NeedChange   
     , tinb = null--  شماره اقتصادی خریدار        
     , tob= CASE WHEN IsIndividual = 1         
					THEN 1         
			   WHEN  IsIndividual = 0  THEN 2        
			   END 
           
        
    , Tax17 = null         
    , Indati2m  = null        
        
 /*---------------------------------------DetailInfo ----------------------------------------------------*/        
        
     , sstid = ICF.CommodityID   --شناسه کالا و خدمات        
    ,  sstt =   I.Name    
    ,  mu =OTM.TaxUnitID  -- واحد اندازه گیری        
    ,  [am]     =  TI.Quantity        
    ,  nw  = NULL         
    ,  fee = fee  
    ,  [cfee]  =    NULL         
    ,  [cut]   =    NULL        
    ,  [exr]   =    NULL        
    ,  [ssrv] =     NULL        
    ,  [sscv] =    NULL        
    ,  [prdis] =  ROUND (  fee * Quantity  ,0 ,1)
    ,  [dis] =  dis  
    ,  [adis] = adis  
    ,  [vra] =  vra  
    ,  [vam]  = TI.vam          
    ,  [odt] = NULL         
    ,  [odr] = NULL         
    ,  [odam] = NULL         
    ,  [olt]  = NULL         
    ,  [olr] = NULL         
    ,  [sbc] =NULL   
    ,  [olam] = NULL        
    ,  [consfee] = NULL         
    ,  [spro] = NULL         
    ,  [bros] = NULL      
    ,  [tcpbs] = NULL         
    ,  [cop] = NULL         
    ,  [vop] = NULL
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
	, SI.InvoiceNumber 
	, tprdis =  SUM( ROUND( fee * Quantity , 0,1)  ) OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  tdis =    SUM( dis    )						 OVER  (PARTITION BY  SI.InvoiceID  )                  
   ,  tadis =   SUM( TI.adis  )						 OVER  (PARTITION BY  SI.InvoiceID  )                      	
   ,  tvam  =   SUM ( vam )							 OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  tbill  =  SUM (TI.NewPayAmount )				 OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  cap   =   SUM (TI.NewPayAmount )				 OVER  (PARTITION BY  SI.InvoiceID  )                
	, Ver = ''1.0.0.2''
        
 /*----------------------------------------------------------------------------------------------------------*/        
        
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI   WITH (NOLOCK)         

	INNER JOIN [dbo].[Uv_TissInvoice] TI  
		ON  TI.InvoiceID = SI.InvoiceID 
		
	INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Item] I      WITH (NOLOCK)          
		ON I.ItemID = TI.ItemID  

	INNER JOIN [dbo].[OmidTaxUnitMapping] OTM 
		ON OTM.UnitOfMeasureID = I.UnitOfMeasureID

	INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemCustomField] ICF   WITH (NOLOCK)      
			ON ICF.ItemID = I.ItemID   

	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceCustomField] SCF  WITH (NOLOCK )  
		ON SCF.InvoiceID = SI.InvoiceID 

	LEFT JOIN   [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItemReference] SILIR WITH (NOLOCK )  
		ON SILIR.InvoiceID = TI.InvoiceID 
		AND SILIR.LineItemID = TI.LineItemID 

	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceCustomField] SCFR  WITH (NOLOCK )  
		ON SCFR.InvoiceID = SILIR.ReferInvoiceID 
        
	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[CustomerView] CV         
		 ON CV.CustomerID = SI.CustomerID         
		AND CV.LanguageID = 314         
      
 
            
      UNION  ALL         
	  
SELECT 
		BookerStoreID
		,BookerWorkstationID
		,DocumentID
		, TypeID
		,ItemID		
		,bid
		,bpc
		,bbc
		,bpn
		,ft
		,scln
		,scc
		,crn
		,cdcn
		,cdcd
		,billid		
		,todam		
		,tonw
		,torv
		,tocv
		,setm
		,insp
		,tvop
		,taxid
		,indatim
		,inty
		,inno
		,irtaxid
		,inp
		,ins
		,tins
		,tinb
		,tob
		,Tax17
		,Indati2m
		,sstid
		,sstt
		,mu
		,am
		,nw
		,fee
		,cfee
		,cut
		,exr
		,ssrv
		,sscv
		,prdis
		,dis
		,adis
		,vra
		,vam
		,odt
		,odr
		,odam
		,olt
		,olr
		,sbc
		,olam
		,consfee
		,spro
		,bros
		,tcpbs
		,cop
		,vop
		,bsrn
		,tsstam
		,iinn
		,acn
		,trmn
		,pmt
		,trn
		,pcn
		,pid
		,pdt
		,pv
		,DocumentTypeID
		,DocumentDate
		,CustomerName
		,BusinessDate
		, DocumentCode
		, tprdis
		, tdis 
		, tadis 		
		, tvam  
		, tbill  
		,  cap   
		, Ver = ''1.0.0.1''
		
		FROM [dbo].[UV_TaxInfo_BulkSale]






';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'
 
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
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER VIEW [dbo].[vwTaxSendHistory]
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
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER VIEW dbo.vwTaxHistory AS
SELECT TH.InvoiceId,TH.StoreName,TH.CustomerName,TH.InvoiceNumberSt,TH.TotalPrice,
 TH.TotalDiscount,TH.TotalTax,TH.NetPrice,TH.BusinessDate,TH.StoreID,
 ST.fSendState,ST.fListOfErrorCode,ST.fListOfErrorCaption,ST.ReferenceNumber,
 ST.fLastSendDate,CONVERT(nvarchar(36),ST.fInvoiceID) AS fInvoiceID,TH.fID,ST.fTaxID
FROM dbo.TaxHistory TH LEFT JOIN dbo.tTaxHistoryStateParallel ST ON ST.fInvoiceID=TH.InvoiceId;';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentSaveInvoiceInsert]
@InvoiceId UNIQUEIDENTIFIER,@ReferenceNumber NVARCHAR(100),@Status NVARCHAR(50),@InvoiceUniqueId NVARCHAR(100),@UId NVARCHAR(100)
AS
BEGIN
	
	SET NOCOUNT ON;
	IF NOT EXISTS(SELECT InvoiceId FROM [dbo].[TaxGovermentInvoiceInfo] WHERE InvoiceId = @InvoiceId) OR 1 = 1 
	BEGIN
		INSERT INTO [dbo].[TaxGovermentInvoiceInfo](InvoiceId,ReferenceNumber,[Status],InvoiceUniqueId,UId)
			SELECT @InvoiceId,@ReferenceNumber,@Status,@InvoiceUniqueId,@UId
	END
	--Else
	--Begin 
	--	Update [dbo].[TaxGovermentInvoiceInfo] Set ReferenceNumber = @ReferenceNumber,UId = @UId   Where InvoiceId = @InvoiceId
	--End
END';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentSaveInvoiceLogInsert]
@ReferenceNumber NVARCHAR(100),@Status NVARCHAR(50),@UId NVARCHAR(100),@Data NVARCHAR(MAX),@PacketType NVARCHAR(50)
AS
BEGIN
	SET NOCOUNT ON;

	DECLARE @TaxGovermentInvoiceInfoId BIGINT;
	SELECT @TaxGovermentInvoiceInfoId = TaxGovermentInvoiceInfoId FROM [dbo].[TaxGovermentInvoiceInfo] WHERE ReferenceNumber = @ReferenceNumber;

	INSERT INTO [dbo].[TaxGovermentSendLog](TaxGovermentInvoiceInfoId,RefrenceId,[Status],[UId],[Date],Json,PacketType)
		SELECT @TaxGovermentInvoiceInfoId,@ReferenceNumber,@Status,@UId,GETDATE(),@Data,@PacketType
END
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N' 

CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentInvoiceFinalInsertUpdate]
    @InvoiceId NVARCHAR(50),
    @LastStatus NVARCHAR(100),
    @Done BIT,
    @TaxId NVARCHAR(50),
    @LastRefrenceId NVARCHAR(50),
    @Cancel BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    -- =============================================
    -- اصلاح هوشمند برای اینکه به کد C# دست نزنید:
    -- چون از سمت برنامه مقدار Done به صورت NULL می آید،
    -- اینجا چک میکنیم اگر وضعیت Sent بود، یعنی کار تمام است (1 شود)
    -- =============================================
    IF (@LastStatus = ''Sent'' AND @Done IS NULL)
    BEGIN
        SET @Done = 1;
    END

    -- 1. سناریوی ابطال (Cancel)
    IF @Cancel = 1 
    BEGIN
        SET @LastStatus = ''Cancel'';
        -- وقتی کنسل میشود هم یعنی تکلیف فاکتور روشن شده است
        SET @Done = 1; 
    END

    -- 2. اگر InvoiceId نداریم، فقط بر اساس رفرنس آپدیت کن
    IF (@InvoiceId IS NULL OR LEN(@InvoiceId) = 0)
    BEGIN
        UPDATE [dbo].[TaxGovermentInvoiceFinal]
        SET LastStatus = @LastStatus,
            Done = ISNULL(@Done, Done), -- اگر نال بود مقدار قبلی بماند
            LastResponseCheckTime = GETDATE()
        WHERE LastRefrenceId = @LastRefrenceId;
        
        RETURN;
    END

    -- 3. الگوی استاندارد UPSERT (اول آپدیت، اگر نبود اینسرت)
    -- این روش از تولید رکوردهای تکراری جلوگیری میکند
    UPDATE [dbo].[TaxGovermentInvoiceFinal]
    SET LastStatus = @LastStatus,
        Done = ISNULL(@Done, Done), -- اولویت با مقدار جدید، اگر نال بود مقدار دیتابیس
        TaxId = ISNULL(@TaxId, TaxId), 
        LastRefrenceId = ISNULL(@LastRefrenceId, LastRefrenceId),
        LastResponseCheckTime = GETDATE()
    WHERE InvoiceId = @InvoiceId;

    -- اگر آپدیت روی هیچ ردیفی اثر نکرد (یعنی رکورد وجود ندارد)، اینسرت کن
    IF @@ROWCOUNT = 0
    BEGIN
        INSERT INTO [dbo].[TaxGovermentInvoiceFinal]
        (
            InvoiceId,
            LastStatus,
            Done,
            TaxId,
            LastRefrenceId,
            LastResponseCheckTime
        )
        VALUES
        (
            @InvoiceId,
            @LastStatus,
            ISNULL(@Done, 0), -- اگر نال بود، پیش فرض 0 درج شود
            @TaxId,
            @LastRefrenceId,
            GETDATE()
        );
    END
END;
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentLastRefrenceId]
AS
BEGIN
    DECLARE @time INT;
    SELECT @time = ISNULL(ResponseCheckerTimeInSec, 180)
    FROM [dbo].[TaxGovermentSettingInfo];

    SELECT TOP 1
           LastRefrenceId
    FROM [dbo].[TaxGovermentInvoiceFinal]
    WHERE LOWER(LastStatus) IN ( ''pending'', ''sent'' )
          AND
          (
              DATEADD(SECOND, @time, LastResponseCheckTime) < GETDATE()
              OR LastResponseCheckTime IS NULL
          ) 
END;';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N' 


CREATE OR ALTER PROCEDURE [dbo].[Usp_TaxCartable_DetailInfo]  
		(  @InvoiceID UNIQUEIDENTIFIER
		  , @BookerStoreID INT 
		  , @BookerWorkstationID INT )
	AS 

		DECLARE   @DateNow		 DATETIME 
				, @InvocieDate   DATETIME 
				, @DocumentDate  DATETIME 
				, @TissInvoiceDate		NVARCHAR (50)
				, @CalcTissInvoiceDate  DATETIME 
				, @CalcTissDocmentDate  DATETIME 
				, @TissDocumentDate		NVARCHAR (50)
		--		, @InvoiceId  uniqueidentifier = ''d7681c8a-c715-44bc-ad1a-9e411d523c06''

			
		SET @DateNow = GETDATE()
		SET @InvocieDate  = ( SELECT  TOP 1 InvoiceDate  FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS [SaleInvoice] WHERE InvoiceID = @InvoiceId  )	
		SET @InvocieDate  = (SELECT  TOP 1  FORMAT(CONVERT(DATETIME,  InvoiceDate  ), ''yyyy-MM-ddTHH:mm:ssZ'') FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS [SaleInvoice] WHERE InvoiceID = @InvoiceId  )  	
		SET @DocumentDate = ( SELECT  TOP 1 DocumentDate FROM [RWP_Sale_DB_Bakhshi].[dbo].[StockDocument] AS [StockDocument] WHERE DocumentID = @InvoiceId   )

SET @CalcTissInvoiceDate  = (SELECT  TOP 1    DATEADD ( HOUR   ,-3 , InvoiceDate )    FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS [SaleInvoice] WHERE InvoiceID = @InvoiceId  )  		
		SET  @TissInvoiceDate  = ( CONVERT (NVARCHAR(500 ),  CONVERT(bigint,( DATEDIFF(SECOND, ''1970-01-01'',   DATEADD( MINUTE ,      -30 , @CalcTissInvoiceDate	)	   )) )*1000  )   )  	


		SET @CalcTissDocmentDate  = (SELECT  TOP 1    DATEADD ( HOUR ,  -3 , DocumentDate )    FROM [RWP_Sale_DB_Bakhshi].[dbo].[StockDocument] AS [StockDocument] WHERE DocumentID = @InvoiceId  ) 		
		SET @TissDocumentDate  = ( CONVERT (NVARCHAR(500 ), CONVERT(bigint,( DATEDIFF(SECOND, ''1970-01-01'',   DATEADD( MINUTE ,    -30 , @CalcTissDocmentDate	)	   )) )*1000  )  )  	


	 

		IF OBJECT_ID(''TempDB..#SendInfo'' )  IS NOT NULL DROP TABLE #SendInfo
		IF  OBJECT_ID(''TempDB..#DetailInfo'' ) IS NOT NULL DROP TABLE #DetailInfo



	;WITH Result  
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
		   , SILI.TypeID 
		
		  
		 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI  WITH (NOLOCK )  
		  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItem] SILI WITH (NOLOCK )  
			    ON SI.InvoiceID = SILI.InvoiceID  
		
		  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemDepartmentAssignmentView] IDA_3  
		   ON IDA_3.ItemID = SILI.ItemID   
		   AND IDA_3.TypeID = 3   
		
		  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Department] D_3    
		   ON D_3 .DepartmentID =  IDA_3.DepartmentID   
			 
		 WHERE  InvoiceTypeID IS NULL 
			AND  SI.InvoiceID= @InvoiceID   
			AND SI.BookerStoreID = @BookerStoreID
			AND SI.BookerWorkstationID = @BookerWorkstationID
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
	  ,	r.TypeID	  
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

		, fee=  ROUND(  
								CAST ( CASE WHEN IsPriceWithTax  = 1                    
												THEN r.PriceAmount /  ( ( ( D_3_TaxAmount + D_3_TollAmount ) / 100 ) +1 )              
											ELSE r.PriceAmount        
											END   AS DECIMAL( 18 ,8 )    
										) 										
						 ,0  )  
		
		
		FROM Result_2 R
 
	)
	
	, Result_4 
		AS (
		SELECT R.* 
		
     				, [dis] = FLOOR ( 
						      ( ROUND ( (  fee  *    Quantity) , 0,1 )  * TotalDiscountPercent) /100
						  )

	  ,   [adis] = FLOOR (   ROUND( ( fee * Quantity ) , 0,1) - FLOOR( (( ROUND ( (  fee  *    Quantity) , 0 ,1 )  * TotalDiscountPercent) /100))
					     )
		      


		FROM Result_3 R
		)
			SELECT 
			 
					*  							
				,   vam =  floor ( ( [vra] / 100 )  *  adis  )
				,  [NewPayAmount] = ( [adis]   +  floor ( ( [vra] / 100 )  *  adis   )  )
				 , Ver = ''3.0.0.0''
							
								INTO #DetailInfo 
			
			FROM Result_4 R 



  SELECT         

  /*---------------------------------------HeaderInfo ----------------------------------------------------*/        
 
   SI.BookerStoreID  
  ,  SI.BookerWorkstationID  
  ,  SI.InvoiceID 

   , BaranTypeId = TI.TypeID
  ,  TI.ItemID       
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
     ,  todam  = NULL       
     ,  tonw   = NULL        
     ,  torv   = NULL        
     ,  tocv   = NULL        
     ,  setm   =  1    --نوع پرداخت 1 نقدی 2 نسیه 3 نقدی نسیه            
     ,  insp   =  NULL -- مبلغ نسیه        
     ,  tvop   = NULL        
     ,  taxid = ''''    -- پاس داده شود سرویس ایجاد می کند Null         
     ,  indatim =ISNULL (@TissInvoiceDate , @TissDocumentDate  )
	 --CONCAT( CAST ( SI.InvoiceDate AS DATE  ),''T'' , FORMAT(SI.InvoiceDate, ''hh\:mm\:ss'')  , ''Z'' )   -- تاریخ صدور صورتحساب        
        
     ,  inty  = 2 --نوع صورتحساب ، نوع یک آن ها صاحب کارپوشه هستند        
          -- نوع 2 مصرف کننده نهایی - اشخاص عادی         
    ,  inno = SCF.TaxInnoNumber       
    , irtaxid =  CASE WHEN  TI.TypeID = 302 
						  THEN NULL 
					ELSE SCF.IrtaxID
					END 
    , inp  = 1        

    , ins = CASE WHEN  SI.ExpectedAmount < 0 
						THEN 4
					ELSE 1
					END     
        
     , tins =''10100812474''--  شناسه ملی فروشنده      --NeedChange   
     , tinb = null--  شماره اقتصادی خریدار        
     , tob= CASE WHEN IsIndividual = 1         
					THEN 1         
			   WHEN  IsIndividual = 0  THEN 2        
			   END 
           
        
    , Tax17 = null         
    , Indati2m  = null        
        
 /*---------------------------------------DetailInfo ----------------------------------------------------*/        
        
     , sstid = ICF.CommodityID   --شناسه کالا و خدمات        
    ,  sstt =   I.Name    
    ,  mu =CAST ( OTM.TaxUnitID AS INT  )  -- واحد اندازه گیری        
    ,  [am]     =  TI.Quantity        
    ,  nw  = NULL         
    ,  fee = fee  
    ,  [cfee]  =    NULL         
    ,  [cut]   =    NULL        
    ,  [exr]   =    NULL        
    ,  [ssrv] =     NULL        
    ,  [sscv] =    NULL        
    ,  [prdis] =  ROUND (  fee * Quantity  ,0 ,1)
    ,  [dis] =  dis  
    ,  [adis] = adis  
    ,  [vra] =  vra  
    ,  [vam]  = TI.vam          
    ,  [odt] = NULL         
    ,  [odr] = NULL         
    ,  [odam] = NULL         
    ,  [olt]  = NULL         
    ,  [olr] = NULL         
    ,  [sbc] =NULL   
    ,  [olam] = NULL        
    ,  [consfee] = NULL         
    ,  [spro] = NULL         
    ,  [bros] = NULL      
    ,  [tcpbs] = NULL         
    ,  [cop] = NULL         
    ,  [vop] = NULL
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
	, SI.InvoiceNumber 
	, tprdis =  SUM( ROUND( fee * Quantity , 0,1)  ) OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  tdis =    SUM( dis    )						 OVER  (PARTITION BY  SI.InvoiceID  )                  
   ,  tadis =   SUM( TI.adis  )						 OVER  (PARTITION BY  SI.InvoiceID  )                      	
   ,  tvam  =   SUM ( vam )							 OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  tbill  =  SUM (TI.NewPayAmount )				 OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  cap   =   SUM (TI.NewPayAmount )				 OVER  (PARTITION BY  SI.InvoiceID  ) 
   
	, Ver = ''3.0.0.0''
        
 /*----------------------------------------------------------------------------------------------------------*/        
        
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI   WITH (NOLOCK)         

	INNER JOIN #DetailInfo TI  
		ON  TI.InvoiceID = SI.InvoiceID 
		
	INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Item] I      WITH (NOLOCK)          
		ON I.ItemID = TI.ItemID  

	INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemCustomField] ICF   WITH (NOLOCK)      
			ON ICF.ItemID = I.ItemID   

	INNER JOIN [dbo].[OmidTaxUnitMapping] OTM
			ON OTM.UnitOfMeasureID = I.UnitOfMeasureID 

	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceCustomField] SCF  WITH (NOLOCK )  
		ON SCF.InvoiceID = SI.InvoiceID 
 
        
	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[CustomerView] CV         
		 ON CV.CustomerID = SI.CustomerID         
		AND CV.LanguageID = 314         
   
 
            
      UNION  ALL         
	  
SELECT 
		BookerStoreID
		,BookerWorkstationID
		,DocumentID
		, TypeID
		,ItemID		
		,bid
		,bpc
		,bbc
		,bpn
		,ft
		,scln
		,scc
		,crn
		,cdcn
		,cdcd
		,billid		
		,todam		
		,tonw
		,torv
		,tocv
		,setm
		,insp
		,tvop
		,taxid
		,indatim
		,inty
		,inno
		,irtaxid
		,inp
		,ins
		,tins
		,tinb
		,tob
		,Tax17
		,Indati2m
		,sstid
		,sstt
		,mu
		,am
		,nw
		,fee
		,cfee
		,cut
		,exr
		,ssrv
		,sscv
		,prdis
		,dis
		,adis
		,vra
		,vam
		,odt
		,odr
		,odam
		,olt
		,olr
		,sbc
		,olam
		,consfee
		,spro
		,bros
		,tcpbs
		,cop
		,vop
		,bsrn
		,tsstam
		,iinn
		,acn
		,trmn
		,pmt
		,trn
		,pcn
		,pid
		,pdt
		,pv
		,DocumentTypeID
		,DocumentDate
		,CustomerName
		,BusinessDate
		, DocumentCode
		, tprdis
		, tdis 
		, tadis 		
		, tvam  
		, tbill  
		,  cap   
		, Ver = ''3.0.0.0''
			
		
		FROM [dbo].[UV_TaxInfo_BulkSale] TB
		WHERE   TB.DocumentID= @InvoiceID  					
			AND TB.BookerStoreID = @BookerStoreID
			AND TB.BookerWorkstationID = @BookerWorkstationID





				--SELECT *  FROM SaleInvoice WHERE InvoiceNumber =''2-19-3043945''
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'
CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentGetInvoiceHeaderForSend] --1,''BE35E750-BDDE-457B-B163-072730D7B93C'',1
    @InvoiceType SMALLINT = 1,
    @InvoiceId NVARCHAR(50) = '''',
	@IsForTis bit=0
AS
BEGIN
		DECLARE   @DateNow		 DATETIME 
				, @InvocieDate   DATETIME 
				, @DocumentDate  DATETIME 
				, @TissInvoiceDate		NVARCHAR (50)
				, @CalcTissInvoiceDate  DATETIME 
				, @CalcTissDocmentDate  DATETIME 
				, @TissDocumentDate		NVARCHAR (50)
		--		, @InvoiceId  uniqueidentifier = ''d7681c8a-c715-44bc-ad1a-9e411d523c06''

			
		SET @DateNow = GETDATE()
		SET @InvocieDate  = ( SELECT  TOP 1 InvoiceDate  FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS [SaleInvoice] WHERE InvoiceID = @InvoiceId  )	
		SET @InvocieDate  = (SELECT  TOP 1  FORMAT(CONVERT(DATETIME,  InvoiceDate  ), ''yyyy-MM-ddTHH:mm:ssZ'') FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS [SaleInvoice] WHERE InvoiceID = @InvoiceId  )  	
		SET @DocumentDate = ( SELECT  TOP 1 DocumentDate FROM [RWP_Sale_DB_Bakhshi].[dbo].[StockDocument] AS [StockDocument] WHERE DocumentID = @InvoiceId   )


		SET @CalcTissInvoiceDate  = (SELECT  TOP 1    DATEADD ( HOUR   ,-3 , InvoiceDate )    FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS [SaleInvoice] WHERE InvoiceID = @InvoiceId  )  		
		SET  @TissInvoiceDate  = ( CONVERT (NVARCHAR(500 ),  CONVERT(bigint,( DATEDIFF(SECOND, ''1970-01-01'',   DATEADD( MINUTE ,      -30 , @CalcTissInvoiceDate	)	   )) )*1000  )   )  	


		SET @CalcTissDocmentDate  = (SELECT  TOP 1    DATEADD ( HOUR ,  -3 , DocumentDate )    FROM [RWP_Sale_DB_Bakhshi].[dbo].[StockDocument] AS [StockDocument] WHERE DocumentID = @InvoiceId  ) 		
		SET @TissDocumentDate  = ( CONVERT (NVARCHAR(500 ), CONVERT(bigint,( DATEDIFF(SECOND, ''1970-01-01'',   DATEADD( MINUTE ,    -30 , @CalcTissDocmentDate	)	   )) )*1000  )  )  	


	 

		IF OBJECT_ID(''TempDB..#SendInfo'' )  IS NOT NULL DROP TABLE #SendInfo


		--					SELECT  TOP 1 
									
										
		--							 	T.InvoiceId
		--							,	BookerStoreID
		--							,	BookerWorkstationID 
		--							,	CreateDate = T.InvoiceDate
		--							,	SaveDate = T.InvoiceDate 
		--							,   Indatim=CONVERT(bigint,( DATEDIFF(SECOND, ''1970-01-01'',  T.InvoiceDate)))*1000
		--							,   Indati2m=CONVERT(bigint,( DATEDIFF(SECOND, ''1970-01-01'', T.InvoiceDate)))*1000
		--							,	Inty=2
		--							,	Inno = CONVERT (NVARCHAR(10) ,  Inno  )
		--							,	Inp=1
		--							,	Ins= T.ins   
		--							,	Tins=''10100812474''
		--							,	Tob= tob        
		--							,	Bid =NULL
		--							,	Tinb=NULL
		--							,	Sbc=NULL
		--							,	Bpc=NULL
		--							,	Bbc=NULL
		--							,	Ft =NULL
		--							,	Scln=NULL
		--							,	Scc=NULL
		--							,	Crn=NULL
		--							,	Billid=NULL
		--							,	Tprdis= CONVERT(DECIMAL(18,0),TPrdis)
		--							,	Tdis  = CONVERT(DECIMAL(18,0),tdis)
		--							,	Tadis =	CONVERT(DECIMAL(18,0),tadis)
		--							,	Tvam  =	CONVERT(DECIMAL(18,0),ISNULL(tvam,0))
		--							,	Todam = CONVERT(DECIMAL(18,0),ISNULL(Todam,0))
		--							,	Tbill = CONVERT(DECIMAL(18,0),tbill)
		--							,	Setm=1
		--							,	Cap =   CONVERT(DECIMAL(18,0),tbill)
		--							,	Insp=NULL--CONVERT(DECIMAL(18,0), Insp)
		--							,	Tvop =  CONVERT(DECIMAL(18,0), Tvop)
		--							,	Tax17=NULL--CONVERT(DECIMAL(18,0), Tax17)
		--							,	Cdcn=NULL
		--							,	Cdcd =NULL
		--							,	Tonw =null--CONVERT(DECIMAL,isnull(ton 1)
		--							,	Torv =NULL--CONVERT(DECIMAL, 1)
		--							,	Tocv=NULL--CONVERT(DECIMAL, 1)
		--							,	Date = @DateNow
		--							,	Irtaxid = CASE WHEN ISNULL (irtaxid ,'''')= ''''
		--													THEN NULL 
		--											ELSE irtaxid
		--											END 

		--											INTO #SendInfo 	
		--					FROM dbo.UV_TissInfo T  	
		--					WHERE T.InvoiceID =@InvoiceID --''293D88C9-0D4A-469A-90C9-0024EC8B1C0E''-- @InvoiceId
							



		--				INSERT INTO TaxGovermentInvoiceHeaderLog
		--						SELECT  [InvoiceId]
		--						      ,	[CreateDate]
		--						      ,	[SaveDate]
		--						      ,	[Inty]
		--						      ,	''''
		--						      ,	[Inno]
		--						      ,	[Inp]
		--						      ,	[Ins]
		--						      ,	[Tins]
		--						      ,	[Tob]
		--						      ,	[Bid]
		--						      ,	[Tinb]
		--						      ,	[Sbc]
		--						      ,	[Bpc]
		--						      ,	[Bbc]
		--						      ,	[Ft]
		--						      ,	[Scln]
		--						      ,	[Scc]
		--						      ,	[Crn]
		--						      ,	[Billid]
		--						      ,	[Tprdis]
		--						      ,	[Tdis]
		--						      ,	[Tadis]
		--						      ,	[Tvam]
		--						      ,	[Todam]
		--						      ,	[Tbill]
		--						      ,	[Setm]
		--						      ,	[Cap]
		--						      ,	[Insp]
		--						      ,	[Tvop]
		--						      ,	[Tax17]
		--						      ,	[Cdcn]
		--						      ,	[Cdcd]
		--						      ,	[Tonw]
		--						      ,	[Torv]
		--						      ,	[Tocv]
		--						      ,	[Date]  
		--						      ,	Irtaxid
								  
		--						FROM #SendInfo  


		--IF(@IsForTis=0)
		--		BEGIN   
		--				SELECT *  FROM #SendInfo 
		--		END
	 --   ELSE 
		--	BEGIN 
						
		--				SELECT inty=2
		--					  ,	CreateDate
		--					  ,	SaveDate
		--					  --,	indatim = CONCAT( CAST ( ISNULL (@InvocieDate , @DocumentDate) AS DATE  ),''T'' , FORMAT(ISNULL (@InvocieDate , @DocumentDate), ''hh\:mm\:ss'')  , ''Z'' ) 
		--					 -- ,  indatim  =   FORMAT(CONVERT(DATETIME,  CreateDate    ), ''yyyy-MM-ddTHH:mm:ssZ'') 
		--					  , indatim  = ISNULL (@TissInvoiceDate , @TissDocumentDate  )
		--					  ,	indati2m = NULL 
		--					  ,	inno = CONVERT( BIGINT ,  RIGHT (inno , 10 ) ) 
		--					  ,	inp
		--					  ,	ins
		--					  ,	tins
		--					  ,	tob
		--					  ,	bid
		--					  ,	tinb
		--					  ,	sbc
		--					  ,	bpc
		--					  ,	bbc
		--					  ,	ft
		--					  ,	scln
		--					  ,	scc
		--					  ,	crn
		--					  ,	billid
		--					  ,	tprdis = CAST(ISNULL(tprdis,0)	AS INT )
		--					  ,	tdis = CAST(ISNULL(tdis,0)		AS INT )
		--					  ,	tadis = CAST(ISNULL(tadis,0)	AS INT )
		--					  ,	tvam = CAST(ISNULL(tvam,0)		AS INT )
		--					  ,	todam = NULL 
		--					  ,	tbill = CAST(ISNULL(tbill,0) AS INT)
		--					  ,	setm
		--					  ,	cap = CAST(ISNULL(cap,0)   AS INT)
		--					  ,	insp
		--					  ,	tvop
		--					  ,	Tax17
		--					  ,	cdcn
		--					  ,	cdcd
		--					  ,	tonw
		--					  ,	torv
		--					  ,	tocv
		--					  , CAST(InvoiceID AS NVARCHAR(100)) InvoiceId 
		--					  ,	irtaxid = null

		--				  FROM #SendInfo 
	  
		--	END 


			IF  OBJECT_ID(''TempDB..#DetailInfo'' ) IS NOT NULL DROP TABLE #DetailInfo

	;WITH Result  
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
		   , SILI.TypeID 
		
		  
		 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI  WITH (NOLOCK )  
		  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItem] SILI WITH (NOLOCK )  
			    ON SI.InvoiceID = SILI.InvoiceID  
		
		  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemDepartmentAssignmentView] IDA_3  
		   ON IDA_3.ItemID = SILI.ItemID   
		   AND IDA_3.TypeID = 3   
		
		  INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Department] D_3    
		   ON D_3 .DepartmentID =  IDA_3.DepartmentID   
			 
		 WHERE  InvoiceTypeID IS NULL 
			AND  SI.InvoiceID= @InvoiceID   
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
	  ,	r.TypeID	  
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

		, fee=  ROUND(  
								CAST ( CASE WHEN IsPriceWithTax  = 1                    
												THEN r.PriceAmount /  ( ( ( D_3_TaxAmount + D_3_TollAmount ) / 100 ) +1 )              
											ELSE r.PriceAmount        
											END   AS DECIMAL( 18 ,8 )    
										) 										
						 ,0  )  
		
		
		FROM Result_2 R
 
	)
	
	, Result_4 
		AS (
		SELECT R.* 
		
     				, [dis] = FLOOR ( 
						      ( ROUND ( (  fee  *    Quantity) , 0,1 )  * TotalDiscountPercent) /100
						  )

	  ,   [adis] = FLOOR (   ROUND( ( fee * Quantity ) , 0,1) - FLOOR( (( ROUND ( (  fee  *    Quantity) , 0 ,1 )  * TotalDiscountPercent) /100))
					     )
		      


		FROM Result_3 R
		)
			SELECT 
			 
					*  							
				,   vam =  floor ( ( [vra] / 100 )  *  adis  )
				,  [NewPayAmount] = ( [adis]   +  floor ( ( [vra] / 100 )  *  adis   )  )
				 , Ver = ''1.0.0.1''
							
								INTO #DetailInfo 
			
			FROM Result_4 R 



  SELECT         
    
  /*---------------------------------------HeaderInfo ----------------------------------------------------*/        
 
   SI.BookerStoreID  
  ,  SI.BookerWorkstationID  
  ,  SI.InvoiceID      
   , BaranTypeId = TI.TypeID
  ,  TI.ItemID       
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
     ,  todam  = NULL       
     ,  tonw   = NULL        
     ,  torv   = NULL        
     ,  tocv   = NULL        
     ,  setm   =  1    --نوع پرداخت 1 نقدی 2 نسیه 3 نقدی نسیه            
     ,  insp   =  NULL -- مبلغ نسیه        
     ,  tvop   = NULL        
     ,  taxid = ''''    -- پاس داده شود سرویس ایجاد می کند Null         
     ,  indatim =ISNULL (@TissInvoiceDate , @TissDocumentDate  )
	 --CONCAT( CAST ( SI.InvoiceDate AS DATE  ),''T'' , FORMAT(SI.InvoiceDate, ''hh\:mm\:ss'')  , ''Z'' )   -- تاریخ صدور صورتحساب        
        
     ,  inty  = 2 --نوع صورتحساب ، نوع یک آن ها صاحب کارپوشه هستند        
          -- نوع 2 مصرف کننده نهایی - اشخاص عادی         
    ,  inno = SCF.TaxInnoNumber       
    , irtaxid = SCFR .IrtaxID
    , inp  = 1        

    , ins =  CASE WHEN  SI.ExpectedAmount < 0 
						THEN 4
					ELSE 1
					END        
        
     , tins =''10100812474''--  شناسه ملی فروشنده      --NeedChange   
     , tinb = null--  شماره اقتصادی خریدار        
     , tob= CASE WHEN IsIndividual = 1         
					THEN 1         
			   WHEN  IsIndividual = 0  THEN 2        
			   END 
           
        
    , Tax17 = null         
    , Indati2m  = null        
        
 /*---------------------------------------DetailInfo ----------------------------------------------------*/        
        
     , sstid = ICF.CommodityID   --شناسه کالا و خدمات        
    ,  sstt =   I.Name    
    ,  mu =null  -- واحد اندازه گیری        
    ,  [am]     =  TI.Quantity        
    ,  nw  = NULL         
    ,  fee = fee  
    ,  [cfee]  =    NULL         
    ,  [cut]   =    NULL        
    ,  [exr]   =    NULL        
    ,  [ssrv] =     NULL        
    ,  [sscv] =    NULL        
    ,  [prdis] =  ROUND (  fee * Quantity  ,0 ,1)
    ,  [dis] =  dis  
    ,  [adis] = adis  
    ,  [vra] =  vra  
    ,  [vam]  = TI.vam          
    ,  [odt] = NULL         
    ,  [odr] = NULL         
    ,  [odam] = NULL         
    ,  [olt]  = NULL         
    ,  [olr] = NULL         
    ,  [sbc] =NULL   
    ,  [olam] = NULL        
    ,  [consfee] = NULL         
    ,  [spro] = NULL         
    ,  [bros] = NULL      
    ,  [tcpbs] = NULL         
    ,  [cop] = NULL         
    ,  [vop] = NULL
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
	, SI.InvoiceNumber 
	, tprdis =  SUM( ROUND( fee * Quantity , 0,1)  ) OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  tdis =    SUM( dis    )						 OVER  (PARTITION BY  SI.InvoiceID  )                  
   ,  tadis =   SUM( TI.adis  )						 OVER  (PARTITION BY  SI.InvoiceID  )                      	
   ,  tvam  =   SUM ( vam )							 OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  tbill  =  SUM (TI.NewPayAmount )				 OVER  (PARTITION BY  SI.InvoiceID  )                
   ,  cap   =   SUM (TI.NewPayAmount )				 OVER  (PARTITION BY  SI.InvoiceID  )                
	, Ver = ''1.0.0.1''
        
 /*----------------------------------------------------------------------------------------------------------*/        
        
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI   WITH (NOLOCK)         

	INNER JOIN #DetailInfo TI  
		ON  TI.InvoiceID = SI.InvoiceID 
		
	INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Item] I      WITH (NOLOCK)          
		ON I.ItemID = TI.ItemID  

	INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemCustomField] ICF   WITH (NOLOCK)      
			ON ICF.ItemID = I.ItemID   

	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceCustomField] SCF  WITH (NOLOCK )  
		ON SCF.InvoiceID = SI.InvoiceID 

	LEFT JOIN   [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItemReference] SILIR WITH (NOLOCK )  
		ON SILIR.InvoiceID = TI.InvoiceID 
		AND SILIR.LineItemID = TI.LineItemID 

	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceCustomField] SCFR  WITH (NOLOCK )  
		ON SCFR.InvoiceID = SILIR.ReferInvoiceID 
        
	LEFT JOIN [RWP_Sale_DB_Bakhshi].[dbo].[CustomerView] CV         
		 ON CV.CustomerID = SI.CustomerID         
		AND CV.LanguageID = 314         
   
 
            
      UNION  ALL         
	  
SELECT 
		BookerStoreID
		,BookerWorkstationID
		,DocumentID
		, TypeID
		,ItemID		
		,bid
		,bpc
		,bbc
		,bpn
		,ft
		,scln
		,scc
		,crn
		,cdcn
		,cdcd
		,billid		
		,todam		
		,tonw
		,torv
		,tocv
		,setm
		,insp
		,tvop
		,taxid
		,indatim
		,inty
		,inno
		,irtaxid
		,inp
		,ins
		,tins
		,tinb
		,tob
		,Tax17
		,Indati2m
		,sstid
		,sstt
		,mu
		,am
		,nw
		,fee
		,cfee
		,cut
		,exr
		,ssrv
		,sscv
		,prdis
		,dis
		,adis
		,vra
		,vam
		,odt
		,odr
		,odam
		,olt
		,olr
		,sbc
		,olam
		,consfee
		,spro
		,bros
		,tcpbs
		,cop
		,vop
		,bsrn
		,tsstam
		,iinn
		,acn
		,trmn
		,pmt
		,trn
		,pcn
		,pid
		,pdt
		,pv
		,DocumentTypeID
		,DocumentDate
		,CustomerName
		,BusinessDate
		, DocumentCode
		, tprdis
		, tdis 
		, tadis 		
		, tvam  
		, tbill  
		,  cap   
		, Ver = ''1.0.0.1''
		
		FROM [dbo].[UV_TaxInfo_BulkSale] TB
		WHERE   TB.DocumentID= @InvoiceID   

		END;

';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N' 


CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentGetInvoiceDetailForSend] --''E5034264-BFF6-4B15-A692-31E7C5861DEB'',1,0
(
    @InvoiceID NVARCHAR(50) = '''',
    @IsReturn BIT = 0,
	@IsForTis bit=0
)
AS
BEGIN
if(@IsForTis=0)
begin
		select 
				[Sstid]
			  ,[Sstt]
			  ,[Mu]= Mu
			  ,[Am]=convert(decimal(26,8),am)
			  ,[Fee]=convert(decimal(26,8),fee)
			  ,Cfee=NULL--CONVERT(nvarchar, cfee)
			  ,Cut=NULL--CONVERT(nvarchar, cut)
			  ,Exr=NULL--CONVERT(DECIMAL, cfee)
			  ,[Prdis]=cast(prdis as decimal(18,0))
			  ,[Dis]=convert(decimal(18,0),Dis)
			  ,[Adis]=convert(decimal(18,0),Adis)
			  ,[Vra]=convert(decimal(5,2),vra)
			  ,[Vam]=CONVERT(DECIMAL(18,0), ISNULL(Vam,0))
			  ,[Odt]=NULL--CONVERT(nvarchar, odt)
			  ,[Odr]=NULL--CONVERT(DECIMAL(5,2), odr)
			  ,[Odam]=NULL--CONVERT(DECIMAL(18,0), odam)
			 ,[Olt]=NULL
			  ,[Olr]=CONVERT(DECIMAL(18,0),isnull( Olr,0))
			  ,[Olam]=CONVERT(DECIMAL(18,0),isnull (olam,0))
			  ,[Consfee]=NULL--CONVERT(DECIMAL, Consfee)
			  ,[Spro]=NULL--CONVERT(DECIMAL, Spro)
			  ,[Bros]=NULL--CONVERT(DECIMAL, Bros)
			  ,[Tcpbs]=NULL--CONVERT(DECIMAL, Tcpbs)
			  ,[Cop]=CONVERT(DECIMAL(18,0), 0)
			  ,[Vop]=CONVERT(DECIMAL, Vop)
			  ,[Bsrn]=NULL--CONVERT(nvarchar, bsrn)
			  ,[Tsstam]=convert(decimal(18,0),floor((isnull(vam,0)+isnull(adis,0))))--+isnull(ada,0)+isnull(vam,0)
			  ,[Nw]=NULL--CONVERT(DECIMAL, Nw)
			  ,[Ssrv]=CONVERT(DECIMAL(18,0), ssrv)
			  ,[Sscv]=NULL--CONVERT(DECIMAL, Sscv)
			  ,[InvoiceId]
			  ,[Date]  = GETDATE() 

				into #tmp
		from [dbo].[UV_TissInfo]
		where InvoiceID =@InvoiceID--''87BF88F0-9E29-446A-B41A-780FDFC2341A''-- 

    INSERT INTO [dbo].[TaxGovermentInoiceDetailLog]
    SELECT [Sstid]
			  ,[Sstt]
			  ,[Mu]= Mu
			  ,[Am]
			  ,[Fee]
			  ,[Prdis]
			  ,[Dis]
			  ,[Adis]
			  ,[Vra]
			  ,[Vam]
			  ,[Odt]
			  ,[Odr]
			  ,[Odam]
			  ,[Olt]
			  ,[Olr]
			  ,[Olam]
			  ,[Consfee]=CONVERT(DECIMAL, Consfee)
			  ,[Spro]=CONVERT(DECIMAL, Spro)
			  ,[Bros]=CONVERT(DECIMAL, Bros)
			  ,[Tcpbs]=CONVERT(DECIMAL, Tcpbs)
			  ,[Cop]=CONVERT(DECIMAL, Cop)
			  ,[Vop]=CONVERT(DECIMAL, Vop)
			  ,[Bsrn]
			  ,[Tsstam]
			  ,[Nw]=CONVERT(DECIMAL, Nw)
			  ,[Ssrv]=CONVERT(DECIMAL, Ssrv)
			  ,[Sscv]=CONVERT(DECIMAL, Sscv)
			  ,[InvoiceId]
			  ,[Date]  = [Date]
    FROM #tmp;
    SELECT *
    FROM #tmp;
    DROP TABLE #tmp;
	end
	else
	begin
		select 
				*
			  ,[Date]  = GETDATE() 

				into #tmpTis
		from [dbo].[UV_TissInfo]
		where InvoiceID =@InvoiceID--''87BF88F0-9E29-446A-B41A-780FDFC2341A''-- 

    INSERT INTO [dbo].[TaxGovermentInoiceDetailLog]
    SELECT [Sstid]
			  ,[Sstt]
			  ,[Mu]
			  ,[Am]
			  ,[Fee]
			  ,[Prdis]
			  ,[Dis]
			  ,[Adis]
			  ,[Vra]
			  ,[Vam]
			  ,[Odt]
			  ,[Odr]
			  ,[Odam]
			  ,[Olt]
			  ,[Olr]
			  ,[Olam]
			  ,[Consfee]
			  ,[Spro]
			  ,[Bros]
			  ,[Tcpbs]
			  ,[Cop]
			  ,[Vop]
			  ,[Bsrn]
			  ,[Tsstam]
			  ,[Nw]
			  ,[Ssrv]
			  ,[Sscv]
			  ,[InvoiceId]
			  ,[Date]  =[Date]
    FROM #tmpTis;
    SELECT 
			   sstid
			  ,sstt
			  ,mu
			  ,cast(isnull(am,0) as money )am
			  ,cast(isnull(fee,0) as int)fee
			  ,cfee
			  ,cut
			  ,exr
			  ,cast(isnull(prdis,0) as int)prdis
			  ,cast(isnull(Dis,0) as int)dis
			  ,cast(isnull(Adis,0) as int)adis
			  ,cast(isnull(Vra,0) as int)vra
			  ,cast(isnull(Vam,0) as int)vam
			  ,odt
			  ,odr
			  ,odam
			 ,olt
			  ,olr
			  ,olam
			  ,consfee
			  ,spro
			  ,bros
			  ,tcpbs
			  ,cop
			  ,vop
			  ,Bsrn
			  ,cast(isnull(Tsstam,0) as int)tsstam
			  ,nw
			  ,ssrv
			  ,sscv
			  ,InvoiceID
			  ,[Date] 
    FROM #tmpTis;
    DROP TABLE #tmpTis;
	end
END;
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER PROCEDURE dbo.Usp_UpdateTaxCartable AS
BEGIN
 SET XACT_ABORT ON;
 DECLARE @ModianOwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END;
 IF @ModianOwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION ModianCartableRefresh;
 BEGIN TRY
 



		TRUNCATE TABLE  [dbo].[TaxHistory]

--IF   OBJECT_ID ( ''RWP_Sale_DB..TaxHistory'' ) IS NOT NULL DROP TABLE TaxHistory
IF   OBJECT_ID(''TempDB..#UV_TissInfo'') IS NOT NULL DROP TABLE  #UV_TissInfo

SELECT InvoiceID,tprdis,tdis,tadis,tvam,inno , CustomerName , tbill , BusinessDate , InvoiceNumber , BookerStoreID
					INTO #UV_TissInfo
	FROM [dbo].[UV_TissInfo]
	GROUP BY  InvoiceID,tprdis,tdis,tadis,tvam,inno , CustomerName , tbill , BusinessDate , InvoiceNumber ,BookerStoreID


	INSERT INTO [dbo].[TaxHistory]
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
					INNER JOIN  [RWP_Sale_DB_Bakhshi].[dbo].[Store] ST
						ON ST.StoreID=SI.BookerStoreID 				 


		
		
	;	WITH LastStatus 
			AS 
			(
				SELECT 
						SortID = ROW_NUMBER () OVER ( PARTITION BY  InvoiceID  ORDER BY  LastResponseCheckTime DESC  )

						,* 
				
				
				 FROM [dbo].[TaxGovermentInvoiceFinal]
			
			
			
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
				, CASE WHEN  LastStatus = ''SUCCESS''
							THEN 4 
						WHEN LastStatus = ''FAILED''
							THEN 3 
						WHEN LastStatus = ''Sent''
							THEN 2 
						WHEN  ISNULL (LastStatus, 1  )=  1 
							THEN 1
					ELSE 1 
					END 

				, TGI.LastRefrenceId
				, LastResponseCheckTime
				, N'''' 
				, N''''
				, N''''
		 FROM [dbo].[TaxHistory] TH 
			LEFT JOIN LastStatus TGI 
				ON TH.InvoiceId = TGI.InvoiceId 
				AND TGI.SortID = 1 
			WHERE TH.InvoiceId NOT IN  (SELECT fInvoiceID FROM [dbo].[tTaxHistoryStateParallel])
			

			UPDATE TP SET fSendState =2, fListOfErrorCode = N''در حال بررسی'', fListOfErrorCaption = N''در حال بررسی''
			FROM [dbo].[TaxGovermentInvoiceFinal] TF 
					INNER JOIN [dbo].[tTaxHistoryStateParallel] TP 
						ON TF.LastRefrenceId = TP.ReferenceNumber 
			WHERE LastStatus = ''FAILED''
				AND TP.fSendState <> 4 and fSendState=1 and ReferenceNumber is not null
	        	


			UPDATE TP SET fSendState =2, fListOfErrorCode = N''در حال بررسی'', fListOfErrorCaption = N''در حال بررسی''
			FROM [dbo].[TaxGovermentInvoiceFinal] TF 
					INNER JOIN [dbo].[tTaxHistoryStateParallel] TP 
						ON TF.LastRefrenceId = TP.ReferenceNumber 
			WHERE LastStatus = ''Sent''
				AND TP.fSendState <> 4 and fSendState=1 and ReferenceNumber is not null
	        	


			UPDATE TP SET fSendState = 4, fListOfErrorCode = N''ثبت موفق'', fListOfErrorCaption = N''ثبت موفق'', ReferenceNumber = TF.LastRefrenceId
			FROM [dbo].[TaxGovermentInvoiceFinal] TF 
					INNER JOIN [dbo].[tTaxHistoryStateParallel] TP 
						ON TF.InvoiceId = TP.fInvoiceID 
			WHERE LastStatus = ''SUCCESS''
				AND TP.fSendState <> 4 
	        
			


  IF @ModianOwnTransaction=1 COMMIT TRANSACTION;
 END TRY
 BEGIN CATCH
  IF @ModianOwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
  ELSE IF @ModianOwnTransaction=0 AND XACT_STATE()=1 ROLLBACK TRANSACTION ModianCartableRefresh;
  THROW;
 END CATCH
END;';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER PROCEDURE dbo.TaxGovermentGetListInvoiceHeaderForShow
 @InvoiceType smallint=0,@InvoiceNumberFrom nvarchar(50)='''',@InvoiceNumberTo nvarchar(50)='''',
 @DateFrom nvarchar(50)='''',@DateTo nvarchar(50)='''',@Status smallint=0,@JustLast bit=0,
 @CompanyID nvarchar(50)='''',@StorID int=0
AS
BEGIN
 SET NOCOUNT ON;
 DECLARE @fromDate date=CASE WHEN @DateFrom='''' THEN DATEADD(DAY,-2,GETDATE()) ELSE [RWP_Sale_DB_Bakhshi].dbo.ConvertToGregorianDate(@DateFrom) END;
 DECLARE @toDate date=CASE WHEN @DateTo='''' THEN GETDATE() ELSE [RWP_Sale_DB_Bakhshi].dbo.ConvertToGregorianDate(@DateTo) END;
 SELECT V.InvoiceId,V.StoreName AS StorName,V.CustomerName,V.InvoiceNumberSt,
  V.TotalPrice,V.TotalDiscount,V.TotalTax,V.NetPrice,V.CreateDate,
  V.fSendState AS SendStat,V.InvoiceDescription
 FROM dbo.vw_TaxGovermentInvoiceHeaderForShow V
 WHERE V.CreateDate BETWEEN @fromDate AND @toDate AND V.fSendState=@Status;
END;';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER PROCEDURE dbo.Usp_TaxInnoGenerator
 @PreviewOnly bit=1,@InvoiceID uniqueidentifier=NULL,@MaxRows int=100
AS
BEGIN
 SET NOCOUNT ON;
 IF ISNULL(@PreviewOnly,0)<>1 THROW 51000,''This staged generator only previews changes; sales writes are disabled.'',1;
 IF @MaxRows NOT BETWEEN 1 AND 1000 THROW 51000,''MaxRows must be between 1 and 1000.'',1;
 DECLARE @MaxInvoiceNumber decimal(38,0);
 SET @MaxInvoiceNumber=(SELECT TOP(1) TRY_CONVERT(decimal(38,0),TaxInnoNumber) FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceCustomField ORDER BY TaxInnoNumber DESC)+1;
 IF @MaxInvoiceNumber IS NULL THROW 51000,''The current invoice number is missing or non-numeric; no changes were made.'',1;
 ;WITH Eligible AS
 (
  SELECT DISTINCT InvoiceID FROM dbo.UV_TaxSaleInvocie
 ), Candidates AS
 (
  SELECT SI.InvoiceID,SI.BookerStoreID,SI.BookerWorkstationID,
   SCF.TaxInnoNumber AS CurrentTaxInnoNumber,
   CONVERT(bit,CASE WHEN SCF.InvoiceID IS NULL THEN 1 ELSE 0 END) AS NeedsCustomFieldInsert,
   ROW_NUMBER() OVER(ORDER BY SI.InvoiceDate)+@MaxInvoiceNumber AS ProposedTaxInnoNumber
  FROM [RWP_Sale_DB_Bakhshi].dbo.SaleInvoice SI
  LEFT JOIN [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceCustomField SCF ON SCF.InvoiceID=SI.InvoiceID
  LEFT JOIN Eligible E ON E.InvoiceID=SI.InvoiceID
  WHERE SCF.TaxInnoNumber IS NULL AND (SCF.InvoiceID IS NOT NULL OR E.InvoiceID IS NOT NULL)
 )
 SELECT TOP(@MaxRows) InvoiceID,BookerStoreID,BookerWorkstationID,
  CurrentTaxInnoNumber,ProposedTaxInnoNumber,NeedsCustomFieldInsert
 FROM Candidates WHERE @InvoiceID IS NULL OR InvoiceID=@InvoiceID ORDER BY ProposedTaxInnoNumber;
END;
';
 EXEC [Taxpayers_ِDB].[sys].[sp_executesql] N'CREATE OR ALTER PROCEDURE dbo.Usp_UniqueTaxidGenerator
 @PreviewOnly bit=1,@InvoiceID uniqueidentifier=NULL,@MaxRows int=100
AS
BEGIN
 SET NOCOUNT ON;
 IF ISNULL(@PreviewOnly,0)<>1 THROW 51000,''This staged generator only previews changes; sales writes are disabled.'',1;
 IF @MaxRows NOT BETWEEN 1 AND 1000 THROW 51000,''MaxRows must be between 1 and 1000.'',1;
 ;WITH Latest AS
 (
  SELECT InvoiceId,InvoiceUniqueId,ROW_NUMBER() OVER(PARTITION BY InvoiceId ORDER BY SendDate DESC) AS Position
  FROM dbo.TaxGovermentInvoiceInfo
 ), Eligible AS
 (
  SELECT DISTINCT InvoiceID FROM dbo.UV_TaxSaleInvocie
 )
 SELECT TOP(@MaxRows) L.InvoiceId,SCF.IrtaxID AS CurrentIrtaxID,L.InvoiceUniqueId AS ProposedIrtaxID,
  CONVERT(bit,CASE WHEN SCF.InvoiceID IS NULL THEN 1 ELSE 0 END) AS NeedsCustomFieldInsert
 FROM Latest L
 LEFT JOIN [RWP_Sale_DB_Bakhshi].dbo.SaleInvoiceCustomField SCF ON SCF.InvoiceID=L.InvoiceId
 LEFT JOIN Eligible E ON E.InvoiceID=L.InvoiceId
 WHERE L.Position=1 AND SCF.IrtaxID IS NULL AND (SCF.InvoiceID IS NOT NULL OR E.InvoiceID IS NOT NULL)
  AND (@InvoiceID IS NULL OR L.InvoiceId=@InvoiceID)
 ORDER BY L.InvoiceId;
END;
';
 COMMIT TRANSACTION;
END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK TRANSACTION; THROW; END CATCH;
