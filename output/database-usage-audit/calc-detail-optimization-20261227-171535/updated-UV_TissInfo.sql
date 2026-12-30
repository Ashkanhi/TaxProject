

 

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
     ,  taxid = ''    -- پاس داده شود سرویس ایجاد می کند Null         
     ,  indatim =CONCAT( CAST ( SI.InvoiceDate AS DATE  ),'T' , FORMAT(SI.InvoiceDate, 'hh\:mm\:ss')  , 'Z' )   -- تاریخ صدور صورتحساب        
        
     ,  inty  = 2 --نوع صورتحساب ، نوع یک آن ها صاحب کارپوشه هستند        
          -- نوع 2 مصرف کننده نهایی - اشخاص عادی         
    ,  inno = SCF.TaxInnoNumber       
    , irtaxid = N''         
    , inp  = 1        

    , ins = CASE WHEN  SI.ExpectedAmount < 0 
						THEN 4
					ELSE 1
					END     
        
     , tins ='10100812474'--  شناسه ملی فروشنده      --NeedChange   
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
	, Ver = '1.0.0.2'
        
 /*----------------------------------------------------------------------------------------------------------*/        
        
 FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] SI   WITH (NOLOCK)         

	INNER JOIN [dbo].[Uv_CalcTaxpayer_Detail] TI  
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
		, Ver = '1.0.0.1'
		
		FROM [dbo].[UV_TaxInfo_BulkSale]







