-- Restore previous independent definitions; prepared tables/data are preserved.
USE [Taxpayers_ِDB];
SET XACT_ABORT ON;SET ANSI_NULLS ON;SET QUOTED_IDENTIFIER ON;
IF DB_NAME()<>N'Taxpayers_ِDB' THROW 51000,'Unexpected rollback target.',1;
BEGIN TRY
BEGIN TRANSACTION;
EXEC sys.sp_executesql N'CREATE OR ALTER PROCEDURE dbo.Usp_IndependentRima_LoadInvoices
    @FromDate datetime2,
    @ToDateExclusive datetime2,
    @StoreIds nvarchar(max)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @FromDate IS NULL OR @ToDateExclusive IS NULL OR @FromDate>=@ToDateExclusive
        THROW 51000,N''بازهٔ تاریخ بارگذاری معتبر نیست.'',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N''ServiceType'' AND LTRIM(RTRIM(SettingValue))=N''IndependentRimaCalculate'')
        THROW 51000,N''بارگذاری مستقل فقط برای IndependentRimaCalculate مجاز است.'',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.TaxUnitMapping)
        THROW 51000,N''نگاشت واحد کالا در دیتابیس مستقل خالی است؛ ابتدا نگاشت معتبر را وارد کنید.'',1;
    IF @StoreIds IS NOT NULL AND ISJSON(@StoreIds)<>1
        THROW 51000,N''فهرست فروشگاه‌ها معتبر نیست.'',1;
    DECLARE @OwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END;
    IF @OwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION IndependentRimaLoad;
    BEGIN TRY
        DECLARE @LockResult int;
        EXEC @LockResult=sys.sp_getapplock @Resource=N''IndependentRima.LoadInvoices'',@LockMode=N''Exclusive'',@LockOwner=N''Transaction'',@LockTimeout=15000;
        IF @LockResult<0 THROW 51000,N''بارگذاری دیگری در حال اجراست؛ دوباره تلاش کنید.'',1;
        DECLARE @Added table(InvoiceId uniqueidentifier NOT NULL);
        ;WITH SourceInvoices AS
        (
            SELECT H.InvoiceID,MAX(H.CustomerName) AS CustomerName,MAX(H.InvoiceNumber) AS InvoiceNumber,
                   MAX(H.tbill) AS TotalPrice,MAX(H.tdis) AS TotalDiscount,MAX(H.tvam) AS TotalTax,
                   MAX(H.tadis) AS NetPrice,MAX(H.BusinessDate) AS BusinessDate,MAX(H.BookerStoreID) AS StoreID
            FROM dbo.Uv_CalcTaxpayer_Header H
            WHERE H.InvoiceDate>=@FromDate AND H.InvoiceDate<@ToDateExclusive
              AND (@StoreIds IS NULL OR H.BookerStoreID IN (SELECT TRY_CONVERT(int,value) FROM OPENJSON(@StoreIds)))
            GROUP BY H.InvoiceID
        )
        INSERT dbo.TaxHistory(InvoiceId,StoreName,CustomerName,InvoiceNumberSt,TotalPrice,TotalDiscount,TotalTax,NetPrice,BusinessDate,StoreID)
        OUTPUT inserted.InvoiceId INTO @Added(InvoiceId)
        SELECT S.InvoiceID,ST.Name,S.CustomerName,S.InvoiceNumber,S.TotalPrice,S.TotalDiscount,S.TotalTax,S.NetPrice,S.BusinessDate,S.StoreID
        FROM SourceInvoices S INNER JOIN dbo.Uv_IndependentRima_Stores ST ON ST.StoreID=S.StoreID
        WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxHistory H WITH(UPDLOCK,HOLDLOCK) WHERE H.InvoiceId=S.InvoiceID);
        INSERT dbo.tTaxHistoryStateParallel(fInvoiceID,fSendState,fListOfErrorCode,fListOfErrorCaption)
        SELECT A.InvoiceId,1,N'''',N'''' FROM @Added A
        WHERE NOT EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel S WITH(UPDLOCK,HOLDLOCK) WHERE S.fInvoiceID=A.InvoiceId);
        DECLARE @AddedCount int=(SELECT COUNT(*) FROM @Added);
        IF @OwnTransaction=1 COMMIT TRANSACTION;
        SELECT @AddedCount AS AddedCount;
    END TRY
    BEGIN CATCH
        IF @OwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
        ELSE IF @OwnTransaction=0 AND XACT_STATE()=1 ROLLBACK TRANSACTION IndependentRimaLoad;
        THROW;
    END CATCH
END;
';
EXEC sys.sp_executesql N'CREATE OR ALTER PROCEDURE dbo.Usp_UpdateTaxCartable AS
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
	FROM [dbo].[Uv_CalcTaxpayer_Header]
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
EXEC sys.sp_executesql N'
 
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
EXEC sys.sp_executesql N'CREATE OR ALTER VIEW dbo.vwTaxHistory AS
SELECT TH.InvoiceId,TH.StoreName,TH.CustomerName,TH.InvoiceNumberSt,TH.TotalPrice,
 TH.TotalDiscount,TH.TotalTax,TH.NetPrice,TH.BusinessDate,TH.StoreID,
 ST.fSendState,ST.fListOfErrorCode,ST.fListOfErrorCaption,ST.ReferenceNumber,
 ST.fLastSendDate,CONVERT(nvarchar(36),ST.fInvoiceID) AS fInvoiceID,TH.fID,ST.fTaxID
FROM dbo.TaxHistory TH LEFT JOIN dbo.tTaxHistoryStateParallel ST ON ST.fInvoiceID=TH.InvoiceId;';
-- Restore previous SQL object version labels.
IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(N'dbo.Usp_IndependentRima_LoadInvoices') AND minor_id=0 AND name=N'Taxpayer.SqlVersion')
 EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_IndependentRima_LoadInvoices';
ELSE
 EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_IndependentRima_LoadInvoices';
IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(N'dbo.Usp_UpdateTaxCartable') AND minor_id=0 AND name=N'Taxpayer.SqlVersion')
 EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_UpdateTaxCartable';
ELSE
 EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'PROCEDURE',@level1name=N'Usp_UpdateTaxCartable';
IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(N'dbo.vw_TaxGovermentInvoiceHeaderForShow') AND minor_id=0 AND name=N'Taxpayer.SqlVersion')
 EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'vw_TaxGovermentInvoiceHeaderForShow';
ELSE
 EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'vw_TaxGovermentInvoiceHeaderForShow';
IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(N'dbo.vwTaxHistory') AND minor_id=0 AND name=N'Taxpayer.SqlVersion')
 EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'vwTaxHistory';
ELSE
 EXEC sys.sp_addextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'1.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'vwTaxHistory';
COMMIT TRANSACTION;
END TRY
BEGIN CATCH
IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;THROW;
END CATCH;
