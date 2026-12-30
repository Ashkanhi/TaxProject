CREATE OR ALTER PROCEDURE dbo.Usp_IndependentRima_LoadInvoices
    @FromDate datetime2,
    @ToDateExclusive datetime2,
    @StoreIds nvarchar(max)=NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF @FromDate IS NULL OR @ToDateExclusive IS NULL OR @FromDate>=@ToDateExclusive
        THROW 51000,N'بازهٔ تاریخ بارگذاری معتبر نیست.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType' AND LTRIM(RTRIM(SettingValue))=N'IndependentRimaCalculate')
        THROW 51000,N'بارگذاری مستقل فقط برای IndependentRimaCalculate مجاز است.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.TaxUnitMapping)
        THROW 51000,N'نگاشت واحد کالا در دیتابیس مستقل خالی است؛ ابتدا نگاشت معتبر را وارد کنید.',1;
    IF @StoreIds IS NOT NULL AND ISJSON(@StoreIds)<>1
        THROW 51000,N'فهرست فروشگاه‌ها معتبر نیست.',1;
    DECLARE @OwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END;
    IF @OwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION IndependentRimaLoad;
    BEGIN TRY
        DECLARE @LockResult int;
        EXEC @LockResult=sys.sp_getapplock @Resource=N'IndependentRima.LoadInvoices',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=15000;
        IF @LockResult<0 THROW 51000,N'بارگذاری دیگری در حال اجراست؛ دوباره تلاش کنید.',1;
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
        SELECT A.InvoiceId,1,N'',N'' FROM @Added A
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
