USE [Taxpayers_ِDB];
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;
IF OBJECT_ID(N'dbo.UV_TissInfo',N'V') IS NULL AND OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Header',N'V') IS NOT NULL
 EXEC sys.sp_rename N'dbo.Uv_CalcTaxpayer_Header',N'UV_TissInfo',N'OBJECT';
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO


 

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







GO
 


CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentGetInvoiceDetailForSend] --'E5034264-BFF6-4B15-A692-31E7C5861DEB',1,0
(
    @InvoiceID NVARCHAR(50) = '',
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
		where InvoiceID =@InvoiceID--'87BF88F0-9E29-446A-B41A-780FDFC2341A'-- 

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
		where InvoiceID =@InvoiceID--'87BF88F0-9E29-446A-B41A-780FDFC2341A'-- 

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

GO
CREATE OR ALTER PROCEDURE dbo.Usp_UpdateTaxCartable AS
BEGIN
 SET XACT_ABORT ON;
 DECLARE @ModianOwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END;
 IF @ModianOwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION ModianCartableRefresh;
 BEGIN TRY
 



		TRUNCATE TABLE  [dbo].[TaxHistory]

--IF   OBJECT_ID ( 'RWP_Sale_DB..TaxHistory' ) IS NOT NULL DROP TABLE TaxHistory
IF   OBJECT_ID('TempDB..#UV_TissInfo') IS NOT NULL DROP TABLE  #UV_TissInfo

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
		 FROM [dbo].[TaxHistory] TH 
			LEFT JOIN LastStatus TGI 
				ON TH.InvoiceId = TGI.InvoiceId 
				AND TGI.SortID = 1 
			WHERE TH.InvoiceId NOT IN  (SELECT fInvoiceID FROM [dbo].[tTaxHistoryStateParallel])
			

			UPDATE TP SET fSendState =2, fListOfErrorCode = N'در حال بررسی', fListOfErrorCaption = N'در حال بررسی'
			FROM [dbo].[TaxGovermentInvoiceFinal] TF 
					INNER JOIN [dbo].[tTaxHistoryStateParallel] TP 
						ON TF.LastRefrenceId = TP.ReferenceNumber 
			WHERE LastStatus = 'FAILED'
				AND TP.fSendState <> 4 and fSendState=1 and ReferenceNumber is not null
	        	


			UPDATE TP SET fSendState =2, fListOfErrorCode = N'در حال بررسی', fListOfErrorCaption = N'در حال بررسی'
			FROM [dbo].[TaxGovermentInvoiceFinal] TF 
					INNER JOIN [dbo].[tTaxHistoryStateParallel] TP 
						ON TF.LastRefrenceId = TP.ReferenceNumber 
			WHERE LastStatus = 'Sent'
				AND TP.fSendState <> 4 and fSendState=1 and ReferenceNumber is not null
	        	


			UPDATE TP SET fSendState = 4, fListOfErrorCode = N'ثبت موفق', fListOfErrorCaption = N'ثبت موفق', ReferenceNumber = TF.LastRefrenceId
			FROM [dbo].[TaxGovermentInvoiceFinal] TF 
					INNER JOIN [dbo].[tTaxHistoryStateParallel] TP 
						ON TF.InvoiceId = TP.fInvoiceID 
			WHERE LastStatus = 'SUCCESS'
				AND TP.fSendState <> 4 
	        
			


  IF @ModianOwnTransaction=1 COMMIT TRANSACTION;
 END TRY
 BEGIN CATCH
  IF @ModianOwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
  ELSE IF @ModianOwnTransaction=0 AND XACT_STATE()=1 ROLLBACK TRANSACTION ModianCartableRefresh;
  THROW;
 END CATCH
END;
GO
COMMIT TRANSACTION;
GO

