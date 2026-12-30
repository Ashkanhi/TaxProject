/*
    نسخهٔ توضیح‌دار: 2.1.0 — فقط برای دیتابیس مستقل IndependentRimaCalculate

    کار این SP به زبان ساده:
      باران ← انتخاب فاکتورها ← خواندن ویوی محاسباتی ← جداکردن سربرگ و اقلام
             ← بررسی خطا ← ذخیرهٔ فاکتور جدید یا تغییرکرده در دیتابیس مستقل

    مقصد نهایی فقط این دو جدول است:
      dbo.TaxpayerInvoiceHeader : یک ردیف سربرگ برای هر فاکتور
      dbo.TaxpayerInvoiceDetail : چند ردیف قلم برای همان فاکتور

    فهرست، سربرگ آماده را می‌خواند؛ ارسال، سربرگ و اقلام آماده را می‌خواند.
    این SP هیچ درخواست ارسال/استعلامی به ریما نمی‌فرستد و در باران چیزی نمی‌نویسد.

    ورودی‌ها:
      @FromDate       : ابتدای بازه، شامل همین لحظه؛ NULL یعنی محدودیت ندارد.
      @ToDateExclusive: انتهای بازه، بدون خودِ آن لحظه؛ برای یک روز، ابتدای روز بعد را بدهید.
      @StoreIds       : فهرست فروشگاه‌ها مثل [1,2]؛ NULL یعنی همهٔ فروشگاه‌ها.
      @InvoiceID      : فقط یک فاکتور مشخص؛ NULL یعنی محدودیت شناسه ندارد.
      @PreviewOnly    : مقدار 1 یعنی محاسبه و گزارش تعدادها، بدون ذخیرهٔ فاکتورها.

    نکتهٔ سرعت: بدون پارامتر، تمام فاکتورهای واجد شرایطِ تاریخچه بررسی می‌شوند.
    PreviewOnly محاسبات را حذف نمی‌کند؛ فقط مرحلهٔ ذخیره را رد می‌کند.

    علامت # یعنی جدول موقت همین اجرا؛ این جدول‌ها، جدول جدید دائمی نیستند:
      #Candidates     : فاکتورهای انتخاب‌شده از فروش
      #Frozen         : فاکتورهایی که این اجرا نباید بازنویسی کند
      #Raw            : خروجی محاسبه؛ یک ردیف برای هر قلم
      #HeaderVariants : سربرگ‌های متمایز برای تشخیص اختلاف میان اقلام
      #Headers        : یک سربرگ پیشنهادی برای هر فاکتور، همراه نتیجهٔ بررسی
      #Details        : اقلام پیشنهادی همان فاکتورها
      #Changed        : فقط شناسه‌های جدید یا واقعاً تغییرکرده که باید ذخیره شوند

    در این ویرایش فقط توضیحات، شکست خطوط و تورفتگی اصلاح شده‌اند.
    فرمول‌ها، ترتیب ستون‌ها، نام‌های خروجی و شرایط انتخاب همان نسخهٔ 2.0.0 هستند.
*/

CREATE OR ALTER PROCEDURE dbo.Usp_UpdateTaxCartable
    @FromDate datetime2=NULL,
    @ToDateExclusive datetime2=NULL,
    @StoreIds nvarchar(max)=NULL,
    @InvoiceID uniqueidentifier=NULL,
    @PreviewOnly bit=0
AS
BEGIN

    -- مرحلهٔ 1 — بررسی تنظیمات و ورودی‌ها
    -- NOCOUNT پیام تعداد ردیف هر دستور را کم می‌کند؛ XACT_ABORT خطای SQL را از ذخیرهٔ ناقص بازمی‌دارد.
    -- اگر سرویس مستقل، نام باران، بازه یا نگاشت واحد درست نباشد، اجرا همین‌جا متوقف می‌شود.

    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType' AND LTRIM(RTRIM(SettingValue))=N'IndependentRimaCalculate')
        THROW 51000,N'این نسخه فقط برای IndependentRimaCalculate است.',1;
    IF @FromDate IS NOT NULL AND @ToDateExclusive IS NOT NULL AND @FromDate>=@ToDateExclusive
        THROW 51000,N'بازهٔ تاریخ معتبر نیست.',1;
    IF @StoreIds IS NOT NULL AND (ISJSON(@StoreIds)<>1 OR LEFT(LTRIM(@StoreIds),1)<>N'[')
        THROW 51000,N'فهرست فروشگاه‌ها معتبر نیست.',1;
    IF NOT EXISTS(SELECT 1 FROM dbo.TaxUnitMapping WHERE UnitOfMeasureID IS NOT NULL)
        THROW 51000,N'نگاشت معتبر واحد کالا وجود ندارد.',1;

    -- نام باران از TaxConfiguration خوانده می‌شود؛ اسم دیتابیس فروش در کد ثابت نیست.
    -- ارجاع ویوهای محاسباتی هم باید با همین نام ذخیره‌شده هماهنگ باشد.

    DECLARE @SalesName sysname=(SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'SalesDatabaseName');
    IF NULLIF(@SalesName,N'') IS NULL OR @SalesName=DB_NAME() OR DB_ID(@SalesName) IS NULL
        THROW 51000,N'نام دیتابیس فروش معتبر نیست.',1;
    IF EXISTS(SELECT 1 FROM sys.sql_expression_dependencies WHERE referencing_id IN(OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Header'),
        OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Detail'),OBJECT_ID(N'dbo.UV_TaxInfo_BulkSale')) AND referenced_database_name IS NOT NULL AND referenced_database_name<>@SalesName AND referenced_database_name<>DB_NAME())
        THROW 51000,N'ارجاع ویوهای محاسباتی با نام فروش ذخیره‌شده یکسان نیست.',1;

    -- مرحلهٔ 2 — جلوگیری از اجرای هم‌زمان دو جاب
    -- OwnTransaction مشخص می‌کند تراکنش نهایی را این SP می‌سازد یا فراخواننده ساخته است.
    -- قفل زیر فقط جاب آماده‌سازیِ همین دیتابیس را تک‌اجرا می‌کند؛ داده‌ای در باران قفلِ نوشتن نمی‌شود.

    DECLARE @OwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END,@Now datetime2=SYSUTCDATETIME(),@PublishStarted bit=0;
    DECLARE @LockResult int;
    EXEC @LockResult=sys.sp_getapplock @Resource=N'IndependentRima.PreparedCartable',@LockMode=N'Exclusive',@LockOwner=N'Session',
        @LockTimeout=15000;
    IF @LockResult<0 THROW 51000,N'آماده‌سازی دیگری در حال اجراست.',1;
    BEGIN TRY

        -- مرحلهٔ 3 — انتخاب فاکتورهای داخل محدوده
        -- در این مرحله فقط شناسه و مشخصات اولیه جمع می‌شوند، نه تمام محاسبات مالی.
        -- ExpectedLines تعداد اقلام فروش است؛ بعداً با خروجی محاسبه مقایسه می‌شود.

        CREATE TABLE #Candidates(InvoiceId uniqueidentifier NOT NULL PRIMARY KEY,InvoiceDate datetime NULL,StoreId int NULL,WorkstationId int NULL,
            InvoiceNumber nvarchar(100) NULL,BusinessDate date NULL,ExpectedLines bigint NOT NULL,SourceKind varchar(10) NOT NULL);

        -- این رشته دو SELECT دارد: یکی SaleInvoice و دیگری StockDocument.
        -- فیلترهای موجودِ نوع/تاریخ حفظ شده‌اند: فروش با InvoiceTypeID تهی و BusinessDate بعد از 2024-03-20؛
        -- اسناد انبار با StatusID=246 و DocumentTypeID در 395 و 397.
        -- QUOTENAME فقط نام دیتابیس را داخل کروشه می‌گذارد؛ تاریخ، شناسه و فروشگاه پارامتر باقی می‌مانند.
        -- OPENJSON اینجا فقط فهرست ورودیِ فروشگاه‌ها را می‌خواند؛ محتوای فاکتور JSON ذخیره نمی‌شود.

        DECLARE @Sql nvarchar(max)=N'
 INSERT #Candidates
 SELECT I.InvoiceID,I.InvoiceDate,I.BookerStoreID,I.BookerWorkstationID,CONVERT(nvarchar(100),I.InvoiceNumber),I.BusinessDate,
 (SELECT COUNT_BIG(*) FROM '+QUOTENAME(@SalesName)+N'.dbo.SaleInvoiceLineItem L WHERE L.InvoiceID=I.InvoiceID),''sale''
 FROM '+QUOTENAME(@SalesName)+N'.dbo.SaleInvoice I
 WHERE I.InvoiceTypeID IS NULL AND I.BusinessDate>''20240320''
 AND (@F IS NULL OR I.InvoiceDate>=@F) AND (@T IS NULL OR I.InvoiceDate<@T)
 AND (@ID IS NULL OR I.InvoiceID=@ID)
 AND (@Stores IS NULL OR I.BookerStoreID IN(SELECT TRY_CONVERT(int,value) FROM OPENJSON(@Stores)));
 INSERT #Candidates
 SELECT I.DocumentID,I.DocumentDate,I.BookerStoreID,I.BookerWorkstationID,CONVERT(nvarchar(100),I.DocumentCode),I.BusinessDate,
 (SELECT COUNT_BIG(*) FROM '+QUOTENAME(@SalesName)+N'.dbo.StockDocumentLineItem L WHERE L.DocumentID=I.DocumentID),''stock''
 FROM '+QUOTENAME(@SalesName)+N'.dbo.StockDocument I
 WHERE I.StatusID=246 AND I.DocumentTypeID IN(395,397)
 AND (@F IS NULL OR I.DocumentDate>=@F) AND (@T IS NULL OR I.DocumentDate<@T)
 AND (@ID IS NULL OR I.DocumentID=@ID)
 AND (@Stores IS NULL OR I.BookerStoreID IN(SELECT TRY_CONVERT(int,value) FROM OPENJSON(@Stores)));';

        -- نام‌های کوتاه داخل رشته به ورودی‌های بالای SP وصل می‌شوند:
        -- @F=@FromDate ، @T=@ToDateExclusive ، @ID=@InvoiceID ، @Stores=@StoreIds.

        EXEC sys.sp_executesql @Sql,N'@F datetime2,@T datetime2,@ID uniqueidentifier,@Stores nvarchar(max)',@FromDate,@ToDateExclusive,
            @InvoiceID,@StoreIds;

        -- مرحلهٔ 4 — کنارگذاشتن نسخه‌هایی که نباید بازنویسی شوند
        -- نسخهٔ ثابت‌شده، وضعیت 2/4، لاگ ارسال 2/4 یا رسید دارای مرجع از محاسبهٔ مجدد کنار می‌رود.
        -- FrozenAt فقط به معنی ثابت‌شدن محتواست؛ حتی یک تلاش ارسالِ ردشده ممکن است FrozenAt داشته باشد.
        -- DELETE زیر فقط از جدول موقت انتخاب‌هاست؛ فاکتور فروش یا سابقهٔ ارسال حذف نمی‌شود.

        CREATE TABLE #Frozen(InvoiceId uniqueidentifier NOT NULL PRIMARY KEY);
        INSERT #Frozen SELECT C.InvoiceId FROM #Candidates C WHERE
        EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=C.InvoiceId AND H.FrozenAt IS NOT NULL)
            OR EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel S WHERE S.fInvoiceID=C.InvoiceId AND (S.fSendState IN(2,4) OR NULLIF(S.ReferenceNumber,
                N'') IS NOT NULL))
            OR EXISTS(SELECT 1 FROM dbo.tSendInvoiceTaxTissLog L WHERE L.fInvoiceID=C.InvoiceId AND L.fStatus IN(2,4))
            OR EXISTS(SELECT 1 FROM dbo.TaxGovermentInvoiceInfo I WHERE I.InvoiceId=C.InvoiceId AND NULLIF(I.ReferenceNumber,N'') IS NOT NULL);
        DELETE C FROM #Candidates C JOIN #Frozen F ON F.InvoiceId=C.InvoiceId;

        -- مرحلهٔ 5 — خواندن محاسبات و قرار دادن در #Raw
        -- محاسبهٔ مبلغ/تخفیف/مالیات در ویوهای Uv_CalcTaxpayer_Header و Detail انجام شده است.
        -- اینجا خروجی ویو یک بار برای فاکتورهای انتخاب‌شده خوانده و نوع ستون‌ها مشخص می‌شود.
        -- این معمولاً یکی از بخش‌های سنگین اجراست؛ طول فهرست زیر عمدتاً به قرارداد 87 ستونی مربوط است.
        -- نام‌های داخلی فقط برای جدول آماده‌اند. Usp_IndependentRima_ReadPreparedInvoice آن‌ها را برمی‌گرداند:
        -- PayableAmount → tbill ، Quantity → am ، TaxUnitCode → mu ، UnitPrice → fee.
        -- پس نام‌هایی که مدل ارسال انتظار دارد عوض نشده‌اند.

        SELECT CAST(R.[BookerStoreID] AS int) AS [StoreId],
            CAST(R.[BookerWorkstationID] AS int) AS [WorkstationId],
            CAST(R.[InvoiceID] AS uniqueidentifier) AS [InvoiceId],
            CAST(R.[bid] AS nvarchar(200)) AS [BuyerIdentityCode],
            CAST(R.[bpc] AS nvarchar(200)) AS [BuyerPostalCode],
            CAST(R.[bbc] AS nvarchar(200)) AS [BuyerBranchCode],
            CAST(R.[bpn] AS nvarchar(200)) AS [BuyerPassportNumber],
            CAST(R.[ft] AS int) AS [FlightType],
            CAST(R.[scln] AS nvarchar(200)) AS [SellerCustomsLicenseNumber],
            CAST(R.[scc] AS nvarchar(200)) AS [SellerCustomsCode],
            CAST(R.[crn] AS nvarchar(200)) AS [ContractRegistrationNumber],
            CAST(R.[cdcn] AS nvarchar(200)) AS [CustomsDeclarationNumber],
            CAST(R.[cdcd] AS int) AS [CustomsDeclarationDate],
            CAST(R.[billid] AS nvarchar(200)) AS [BillIdentifier],
            CAST(R.[todam] AS int) AS [TotalOtherDutyAmount],
            CAST(R.[tonw] AS int) AS [TotalNetWeight],
            CAST(R.[torv] AS int) AS [TotalRialValue],
            CAST(R.[tocv] AS int) AS [TotalCurrencyValue],
            CAST(R.[setm] AS int) AS [SettlementMethod],
            CAST(R.[insp] AS int) AS [CreditPaymentAmount],
            CAST(R.[tvop] AS int) AS [TotalVatPaymentAmount],
            CAST(R.[taxid] AS nvarchar(200)) AS [SourceTaxIdentifier],
            CAST(R.[indatim] AS nvarchar(4000)) AS [SourceIssuedAtText],
            CAST(R.[inty] AS int) AS [InvoiceType],
            CAST(R.[inno] AS nvarchar(200)) AS [TaxInvoiceSerial],
            CAST(R.[irtaxid] AS nvarchar(200)) AS [ReferencedTaxIdentifier],
            CAST(R.[inp] AS int) AS [InvoicePattern],
            CAST(R.[ins] AS int) AS [InvoiceSubject],
            CAST(R.[tins] AS nvarchar(200)) AS [SourceSellerTaxNumber],
            CAST(R.[tinb] AS nvarchar(200)) AS [BuyerTaxNumber],
            CAST(R.[tob] AS int) AS [BuyerType],
            CAST(R.[Tax17] AS int) AS [LegalArticle17Tax],
            CAST(R.[Indati2m] AS int) AS [SourceSecondaryIssuedAt],
            CAST(R.[sbc] AS nvarchar(200)) AS [SellerBranchCode],
            CAST(R.[iinn] AS nvarchar(200)) AS [PaymentSwitchNumber],
            CAST(R.[acn] AS nvarchar(200)) AS [PaymentAcceptorNumber],
            CAST(R.[trmn] AS nvarchar(200)) AS [PaymentTerminalNumber],
            CAST(R.[pmt] AS int) AS [PaymentMethod],
            CAST(R.[trn] AS nvarchar(200)) AS [PaymentTrackingNumber],
            CAST(R.[pcn] AS nvarchar(200)) AS [PaymentCardNumber],
            CAST(R.[pid] AS nvarchar(200)) AS [PaymentPayerIdentifier],
            CAST(R.[pdt] AS int) AS [PaymentDate],
            CAST(R.[pv] AS int) AS [PaymentAmount],
            CAST(R.[InvoiceTypeID] AS int) AS [SourceInvoiceTypeId],
            CAST(R.[InvoiceDate] AS datetime) AS [InvoiceDate],
            CAST(R.[CustomerName] AS nvarchar(302)) AS [CustomerName],
            CAST(R.[BusinessDate] AS date) AS [BusinessDate],
            CAST(R.[InvoiceNumber] AS nvarchar(50)) AS [InvoiceNumber],
            CAST(R.[tprdis] AS decimal(38,6)) AS [TotalBeforeDiscount],
            CAST(R.[tdis] AS decimal(38,0)) AS [TotalDiscount],
            CAST(R.[tadis] AS decimal(38,0)) AS [TotalAfterDiscount],
            CAST(R.[tvam] AS decimal(38,0)) AS [TotalTax],
            CAST(R.[tbill] AS decimal(38,0)) AS [PayableAmount],
            CAST(R.[cap] AS decimal(38,0)) AS [CashPaymentAmount],
            CAST(R.[Ver] AS varchar(7)) AS [CalculationVersion],
            CAST(R.[BaranTypeId] AS int) AS [SourceDocumentTypeId],
            CAST(R.[ItemID] AS uniqueidentifier) AS [SourceItemId],
            CAST(R.[sstid] AS nvarchar(100)) AS [CommodityCode],
            CAST(R.[sstt] AS nvarchar(255)) AS [ItemName],
            CAST(R.[mu] AS int) AS [TaxUnitCode],
            CAST(R.[am] AS decimal(38,6)) AS [Quantity],
            CAST(R.[nw] AS int) AS [NetWeight],
            CAST(R.[fee] AS decimal(38,9)) AS [UnitPrice],
            CAST(R.[cfee] AS int) AS [ForeignUnitPrice],
            CAST(R.[cut] AS nvarchar(200)) AS [CurrencyCode],
            CAST(R.[exr] AS int) AS [ExchangeRate],
            CAST(R.[ssrv] AS int) AS [RialSalesValue],
            CAST(R.[sscv] AS int) AS [ForeignSalesValue],
            CAST(R.[prdis] AS decimal(38,6)) AS [LineBeforeDiscount],
            CAST(R.[dis] AS decimal(38,0)) AS [LineDiscount],
            CAST(R.[adis] AS decimal(38,0)) AS [LineAfterDiscount],
            CAST(R.[vra] AS decimal(19,3)) AS [VatRate],
            CAST(R.[vam] AS decimal(38,0)) AS [VatAmount],
            CAST(R.[odt] AS nvarchar(200)) AS [OtherDutyTitle],
            CAST(R.[odr] AS int) AS [OtherDutyRate],
            CAST(R.[odam] AS int) AS [OtherDutyAmount],
            CAST(R.[olt] AS nvarchar(200)) AS [OtherLegalTitle],
            CAST(R.[olr] AS int) AS [OtherLegalRate],
            CAST(R.[olam] AS int) AS [OtherLegalAmount],
            CAST(R.[consfee] AS int) AS [ConstructionFee],
            CAST(R.[spro] AS int) AS [SellerProfit],
            CAST(R.[bros] AS int) AS [BrokerFee],
            CAST(R.[tcpbs] AS int) AS [TotalConstructionProfitBrokerage],
            CAST(R.[cop] AS int) AS [ContractorPayment],
            CAST(R.[vop] AS int) AS [VatPayment],
            CAST(R.[bsrn] AS nvarchar(200)) AS [SalesContractRegistration],
            CAST(R.[tsstam] AS decimal(38,0)) AS [LinePayableAmount],S.Name AS StoreName
        INTO #Raw FROM dbo.Uv_CalcTaxpayer_Header R
        INNER JOIN #Candidates C ON C.InvoiceId=R.InvoiceID
        LEFT JOIN dbo.Uv_IndependentRima_Stores S ON S.StoreID=R.BookerStoreID
        OPTION(RECOMPILE);

        -- مرحلهٔ 6 — جداکردن سربرگ و اقلام از خروجی محاسبه
        -- سربرگ در خروجی ویو کنار هر قلم تکرار شده است؛ DISTINCT تکرارِ کاملاً یکسان را کنار می‌گذارد.
        -- اگر یک فاکتور بیش از یک سربرگ متفاوت داشته باشد، در مرحلهٔ بررسی Invalid می‌شود.

        SELECT DISTINCT [StoreId],[WorkstationId],[InvoiceId],[BuyerIdentityCode],[BuyerPostalCode],[BuyerBranchCode],[BuyerPassportNumber],
            [FlightType],[SellerCustomsLicenseNumber],[SellerCustomsCode],[ContractRegistrationNumber],[CustomsDeclarationNumber],[CustomsDeclarationDate],
            [BillIdentifier],[TotalOtherDutyAmount],[TotalNetWeight],[TotalRialValue],[TotalCurrencyValue],[SettlementMethod],[CreditPaymentAmount],
            [TotalVatPaymentAmount],[SourceTaxIdentifier],[SourceIssuedAtText],[InvoiceType],[TaxInvoiceSerial],[ReferencedTaxIdentifier],
            [InvoicePattern],[InvoiceSubject],[SourceSellerTaxNumber],[BuyerTaxNumber],[BuyerType],[LegalArticle17Tax],[SourceSecondaryIssuedAt],
            [SellerBranchCode],[PaymentSwitchNumber],[PaymentAcceptorNumber],[PaymentTerminalNumber],[PaymentMethod],[PaymentTrackingNumber],
            [PaymentCardNumber],[PaymentPayerIdentifier],[PaymentDate],[PaymentAmount],[SourceInvoiceTypeId],[InvoiceDate],[CustomerName],
            [BusinessDate],[InvoiceNumber],[TotalBeforeDiscount],[TotalDiscount],[TotalAfterDiscount],[TotalTax],[PayableAmount],[CashPaymentAmount],
            [CalculationVersion],[StoreName] INTO #HeaderVariants FROM #Raw;

        -- برای ذخیره، یک ردیف سربرگ می‌خواهیم. MAX زیر جمع‌زدن مجدد مبلغ نیست؛
        -- ستون‌های سربرگ را به یک ردیف تبدیل می‌کند. اختلاف سربرگ‌ها بعداً خطا می‌گیرد و قابل ارسال نیست.

        SELECT InvoiceId,MAX([StoreId]) AS [StoreId],
            MAX([WorkstationId]) AS [WorkstationId],
            MAX([BuyerIdentityCode]) AS [BuyerIdentityCode],
            MAX([BuyerPostalCode]) AS [BuyerPostalCode],
            MAX([BuyerBranchCode]) AS [BuyerBranchCode],
            MAX([BuyerPassportNumber]) AS [BuyerPassportNumber],
            MAX([FlightType]) AS [FlightType],
            MAX([SellerCustomsLicenseNumber]) AS [SellerCustomsLicenseNumber],
            MAX([SellerCustomsCode]) AS [SellerCustomsCode],
            MAX([ContractRegistrationNumber]) AS [ContractRegistrationNumber],
            MAX([CustomsDeclarationNumber]) AS [CustomsDeclarationNumber],
            MAX([CustomsDeclarationDate]) AS [CustomsDeclarationDate],
            MAX([BillIdentifier]) AS [BillIdentifier],
            MAX([TotalOtherDutyAmount]) AS [TotalOtherDutyAmount],
            MAX([TotalNetWeight]) AS [TotalNetWeight],
            MAX([TotalRialValue]) AS [TotalRialValue],
            MAX([TotalCurrencyValue]) AS [TotalCurrencyValue],
            MAX([SettlementMethod]) AS [SettlementMethod],
            MAX([CreditPaymentAmount]) AS [CreditPaymentAmount],
            MAX([TotalVatPaymentAmount]) AS [TotalVatPaymentAmount],
            MAX([SourceTaxIdentifier]) AS [SourceTaxIdentifier],
            MAX([SourceIssuedAtText]) AS [SourceIssuedAtText],
            MAX([InvoiceType]) AS [InvoiceType],
            MAX([TaxInvoiceSerial]) AS [TaxInvoiceSerial],
            MAX([ReferencedTaxIdentifier]) AS [ReferencedTaxIdentifier],
            MAX([InvoicePattern]) AS [InvoicePattern],
            MAX([InvoiceSubject]) AS [InvoiceSubject],
            MAX([SourceSellerTaxNumber]) AS [SourceSellerTaxNumber],
            MAX([BuyerTaxNumber]) AS [BuyerTaxNumber],
            MAX([BuyerType]) AS [BuyerType],
            MAX([LegalArticle17Tax]) AS [LegalArticle17Tax],
            MAX([SourceSecondaryIssuedAt]) AS [SourceSecondaryIssuedAt],
            MAX([SellerBranchCode]) AS [SellerBranchCode],
            MAX([PaymentSwitchNumber]) AS [PaymentSwitchNumber],
            MAX([PaymentAcceptorNumber]) AS [PaymentAcceptorNumber],
            MAX([PaymentTerminalNumber]) AS [PaymentTerminalNumber],
            MAX([PaymentMethod]) AS [PaymentMethod],
            MAX([PaymentTrackingNumber]) AS [PaymentTrackingNumber],
            MAX([PaymentCardNumber]) AS [PaymentCardNumber],
            MAX([PaymentPayerIdentifier]) AS [PaymentPayerIdentifier],
            MAX([PaymentDate]) AS [PaymentDate],
            MAX([PaymentAmount]) AS [PaymentAmount],
            MAX([SourceInvoiceTypeId]) AS [SourceInvoiceTypeId],
            MAX([InvoiceDate]) AS [InvoiceDate],
            MAX([CustomerName]) AS [CustomerName],
            MAX([BusinessDate]) AS [BusinessDate],
            MAX([InvoiceNumber]) AS [InvoiceNumber],
            MAX([TotalBeforeDiscount]) AS [TotalBeforeDiscount],
            MAX([TotalDiscount]) AS [TotalDiscount],
            MAX([TotalAfterDiscount]) AS [TotalAfterDiscount],
            MAX([TotalTax]) AS [TotalTax],
            MAX([PayableAmount]) AS [PayableAmount],
            MAX([CashPaymentAmount]) AS [CashPaymentAmount],
            MAX([CalculationVersion]) AS [CalculationVersion],
            MAX([StoreName]) AS [StoreName],CAST(N'Ready' AS nvarchar(20)) AS PreparationStatus,CAST(NULL AS nvarchar(1000)) AS PreparationError
        INTO #Headers FROM #HeaderVariants GROUP BY InvoiceId;
        CREATE UNIQUE CLUSTERED INDEX IX_StageHeaders ON #Headers(InvoiceId);

        -- اقلام با LineNumber داخل هر فاکتور شماره می‌گیرند تا کلید جدول اقلام مشخص باشد.
        -- در این قسمت مبلغ یا نرخ مالیات دوباره محاسبه نمی‌شود.

        SELECT InvoiceId,ROW_NUMBER() OVER(PARTITION BY InvoiceId ORDER BY SourceItemId,UnitPrice,Quantity,LineDiscount,VatAmount) AS LineNumber,
            [SourceDocumentTypeId],[SourceItemId],[CommodityCode],[ItemName],[TaxUnitCode],[Quantity],[NetWeight],[UnitPrice],[ForeignUnitPrice],
            [CurrencyCode],[ExchangeRate],[RialSalesValue],[ForeignSalesValue],[LineBeforeDiscount],[LineDiscount],[LineAfterDiscount],
            [VatRate],[VatAmount],[OtherDutyTitle],[OtherDutyRate],[OtherDutyAmount],[OtherLegalTitle],[OtherLegalRate],[OtherLegalAmount],
            [ConstructionFee],[SellerProfit],[BrokerFee],[TotalConstructionProfitBrokerage],[ContractorPayment],[VatPayment],[SalesContractRegistration],
            [LinePayableAmount]
        INTO #Details FROM #Raw;
        CREATE UNIQUE CLUSTERED INDEX IX_StageDetails ON #Details(InvoiceId,LineNumber);

        -- مرحلهٔ 7 — ثبت علت نقص فاکتور، بدون ناپدیدشدن آن از کارتابل
        -- اگر فاکتور فروش انتخاب شده ولی هیچ قلمی از ویوی محاسبه برنگشته، سربرگ Invalid می‌گیرد.
        -- مثلاً نبود گروه مالیاتی کالا می‌تواند باعث حذف قلم از خروجی ویو شده باشد.

        INSERT #Headers(InvoiceId,StoreId,WorkstationId,InvoiceDate,InvoiceNumber,BusinessDate,StoreName,PreparationStatus,PreparationError)
        SELECT C.InvoiceId,C.StoreId,C.WorkstationId,C.InvoiceDate,C.InvoiceNumber,C.BusinessDate,S.Name,N'Invalid',N'هیچ قلم قابل‌محاسبه‌ای پیدا نشد؛ نگاشت واحد و گروه مالیاتی کالاها را بررسی کنید.'
        FROM #Candidates C LEFT JOIN dbo.Uv_IndependentRima_Stores S ON S.StoreID=C.StoreId WHERE NOT EXISTS(SELECT 1 FROM #Headers H WHERE H.InvoiceId=C.InvoiceId);

        -- بررسی‌های بعدی: سربرگ یکسان، شمارهٔ مالیاتی عددی و مثبت، مشخصات تاریخ/فروشگاه/صندوق،
        -- برابری تعداد اقلام با فروش، و کامل بودن شناسهٔ کالا/تعداد/قیمت/واحد موردنیاز.
        -- CASEها متن خطا را می‌سازند؛ WHERE پایین همان اشکال‌ها را برای انتخاب ردیفِ خطادار بررسی می‌کند.
        -- Invalid یعنی داده آمادهٔ ارسال معتبر نیست؛ به معنی شکست اجرای خودِ SP نیست.

        UPDATE H SET PreparationStatus=N'Invalid',PreparationError=CONCAT(
        CASE WHEN (SELECT COUNT(*) FROM #HeaderVariants V WHERE V.InvoiceId=H.InvoiceId)>1 THEN N'اطلاعات سربرگ بین اقلام یکسان نیست. ' ELSE N'' END,
            
        CASE WHEN TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,N'-',N'')) IS NULL OR TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,
            N'-',N''))<=0 THEN N'شمارهٔ مالیاتی معتبر نیست. ' ELSE N'' END,
        CASE WHEN H.InvoiceDate IS NULL OR H.StoreId IS NULL OR H.WorkstationId IS NULL THEN N'مشخصات سربرگ ناقص است. ' ELSE N'' END,
            
        CASE WHEN C.ExpectedLines<>(SELECT COUNT_BIG(*) FROM #Details D WHERE D.InvoiceId=H.InvoiceId) THEN N'تعداد اقلام محاسبه‌شده با فروش یکسان نیست. ' ELSE N'' END,

        CASE WHEN EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND D.VatRate IS NULL) THEN N'گروه مالیاتی یا نرخ آن مشخص نیست. ' ELSE N'' END,
        CASE WHEN EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND NULLIF(LTRIM(RTRIM(D.CommodityCode)),N'') IS NULL) THEN N'شناسهٔ مالیاتی کالا مشخص نیست. ' ELSE N'' END,
            
        CASE WHEN EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND (NULLIF(LTRIM(RTRIM(D.CommodityCode)),N'') IS NULL OR D.Quantity IS NULL OR D.UnitPrice IS NULL OR (C.SourceKind='sale' AND D.TaxUnitCode IS NULL))) THEN N'شناسهٔ کالا، واحد یا مبلغ اقلام ناقص است. ' ELSE N'' END)
        FROM #Headers H JOIN #Candidates C ON C.InvoiceId=H.InvoiceId
        WHERE H.PreparationStatus=N'Ready' AND (
        (SELECT COUNT(*) FROM #HeaderVariants V WHERE V.InvoiceId=H.InvoiceId)>1
            OR TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,N'-',N'')) IS NULL OR TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,N'-',
                N''))<=0
            OR H.InvoiceDate IS NULL OR H.StoreId IS NULL OR H.WorkstationId IS NULL
            OR C.ExpectedLines<>(SELECT COUNT_BIG(*) FROM #Details D WHERE D.InvoiceId=H.InvoiceId)
            OR EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND D.VatRate IS NULL)
            OR EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND (NULLIF(LTRIM(RTRIM(D.CommodityCode)),N'') IS NULL OR D.Quantity IS NULL OR D.UnitPrice IS NULL OR (C.SourceKind='sale' AND D.TaxUnitCode IS NULL))));

        -- مرحلهٔ 8 — پایان حالت پیش‌نمایش
        -- تا اینجا فقط جدول موقت ساخته شده است. در حالت Preview تعدادها برمی‌گردند و ذخیره انجام نمی‌شود.
        -- ExistingCount در پیش‌نمایش با UpdatedCount در اجرای واقعی یک مفهوم ندارد.

        IF @PreviewOnly=1
        BEGIN
            SELECT (SELECT COUNT(*) FROM #Headers S WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=S.InvoiceId)) AS AddedCount,
                
            (SELECT COUNT(*) FROM #Headers S WHERE EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=S.InvoiceId)) AS ExistingCount,
                
            (SELECT COUNT(*) FROM #Frozen) AS FrozenCount,(SELECT COUNT(*) FROM #Headers WHERE PreparationStatus=N'Invalid') AS InvalidCount,
                (SELECT COUNT(*) FROM #Details) AS DetailCount;
            EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';RETURN;
        END;

        -- مرحلهٔ 9 — شروع ذخیرهٔ یکپارچه و بررسی دوبارهٔ حفاظت‌ها
        -- محاسبات قبل از تراکنش ذخیره انجام شدند تا قفل‌های نوشتن مدت کمتری نگه داشته شوند.
        -- ممکن است هنگام محاسبه، ارسال دیگری یک نسخه را ثابت کرده باشد؛ اینجا دوباره کنترل می‌شود.
        -- اگر تراکنش از قبل وجود داشته باشد، فقط یک نقطهٔ بازگشت برای همین SP گذاشته می‌شود.

        IF @OwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION IndependentPreparedCartable;
        SET @PublishStarted=1;
        DECLARE @PublishLock bigint;
        SELECT @PublishLock=COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader H WITH(UPDLOCK,HOLDLOCK) JOIN #Headers S ON S.InvoiceId=H.InvoiceId;
        SELECT @PublishLock=COUNT_BIG(*) FROM dbo.tTaxHistoryStateParallel S WITH(UPDLOCK,HOLDLOCK) JOIN #Headers H ON H.InvoiceId=S.fInvoiceID;
        DELETE S FROM #Headers S WHERE EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=S.InvoiceId AND H.FrozenAt IS NOT NULL)
            OR EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel T WHERE T.fInvoiceID=S.InvoiceId AND (T.fSendState IN(2,4) OR NULLIF(T.ReferenceNumber,
                N'') IS NOT NULL));

        -- مرحلهٔ 10 — پیدا کردن فاکتورهای جدید یا واقعاً تغییرکرده
        -- IsNew=1 یعنی هنوز سربرگ آماده نداریم؛ IsNew=0 یعنی نسخهٔ موجود نیاز به به‌روزرسانی دارد.
        -- فاکتور بدون تغییر وارد #Changed نمی‌شود؛ در نتیجه PreparedAt و نسخهٔ آن هم بی‌دلیل عوض نمی‌شوند.

        CREATE TABLE #Changed(InvoiceId uniqueidentifier NOT NULL PRIMARY KEY,IsNew bit NOT NULL);
        INSERT #Changed SELECT S.InvoiceId,CASE WHEN H.InvoiceId IS NULL THEN 1 ELSE 0 END FROM #Headers S LEFT JOIN dbo.TaxpayerInvoiceHeader H ON H.InvoiceId=S.InvoiceId

        -- مقایسهٔ اول: آیا سربرگ تغییر کرده است؟ EXCEPT اختلاف مقادیر را با درنظرگرفتن NULL پیدا می‌کند.
        -- وجود نام‌های زیاد در این قسمت برای مقایسهٔ تمام مشخصات ذخیره‌شده است.

        WHERE H.InvoiceId IS NULL OR EXISTS(SELECT S.[StoreId],S.[WorkstationId],S.[BuyerIdentityCode],S.[BuyerPostalCode],S.[BuyerBranchCode],
            S.[BuyerPassportNumber],S.[FlightType],S.[SellerCustomsLicenseNumber],S.[SellerCustomsCode],S.[ContractRegistrationNumber],
            S.[CustomsDeclarationNumber],S.[CustomsDeclarationDate],S.[BillIdentifier],S.[TotalOtherDutyAmount],S.[TotalNetWeight],
            S.[TotalRialValue],S.[TotalCurrencyValue],S.[SettlementMethod],S.[CreditPaymentAmount],S.[TotalVatPaymentAmount],S.[SourceTaxIdentifier],
            S.[SourceIssuedAtText],S.[InvoiceType],S.[TaxInvoiceSerial],S.[ReferencedTaxIdentifier],S.[InvoicePattern],S.[InvoiceSubject],
            S.[SourceSellerTaxNumber],S.[BuyerTaxNumber],S.[BuyerType],S.[LegalArticle17Tax],S.[SourceSecondaryIssuedAt],S.[SellerBranchCode],
            S.[PaymentSwitchNumber],S.[PaymentAcceptorNumber],S.[PaymentTerminalNumber],S.[PaymentMethod],S.[PaymentTrackingNumber],
            S.[PaymentCardNumber],S.[PaymentPayerIdentifier],S.[PaymentDate],S.[PaymentAmount],S.[SourceInvoiceTypeId],S.[InvoiceDate],
            S.[CustomerName],S.[BusinessDate],S.[InvoiceNumber],S.[TotalBeforeDiscount],S.[TotalDiscount],S.[TotalAfterDiscount],S.[TotalTax],
            S.[PayableAmount],S.[CashPaymentAmount],S.[CalculationVersion],S.[StoreName],S.[PreparationStatus],S.[PreparationError] EXCEPT SELECT H.[StoreId],
            H.[WorkstationId],H.[BuyerIdentityCode],H.[BuyerPostalCode],H.[BuyerBranchCode],H.[BuyerPassportNumber],H.[FlightType],
            H.[SellerCustomsLicenseNumber],H.[SellerCustomsCode],H.[ContractRegistrationNumber],H.[CustomsDeclarationNumber],H.[CustomsDeclarationDate],
            H.[BillIdentifier],H.[TotalOtherDutyAmount],H.[TotalNetWeight],H.[TotalRialValue],H.[TotalCurrencyValue],H.[SettlementMethod],
            H.[CreditPaymentAmount],H.[TotalVatPaymentAmount],H.[SourceTaxIdentifier],H.[SourceIssuedAtText],H.[InvoiceType],H.[TaxInvoiceSerial],
            H.[ReferencedTaxIdentifier],H.[InvoicePattern],H.[InvoiceSubject],H.[SourceSellerTaxNumber],H.[BuyerTaxNumber],H.[BuyerType],
            H.[LegalArticle17Tax],H.[SourceSecondaryIssuedAt],H.[SellerBranchCode],H.[PaymentSwitchNumber],H.[PaymentAcceptorNumber],
            H.[PaymentTerminalNumber],H.[PaymentMethod],H.[PaymentTrackingNumber],H.[PaymentCardNumber],H.[PaymentPayerIdentifier],
            H.[PaymentDate],H.[PaymentAmount],H.[SourceInvoiceTypeId],H.[InvoiceDate],H.[CustomerName],H.[BusinessDate],H.[InvoiceNumber],
            H.[TotalBeforeDiscount],H.[TotalDiscount],H.[TotalAfterDiscount],H.[TotalTax],H.[PayableAmount],H.[CashPaymentAmount],H.[CalculationVersion],
            H.[StoreName],H.[PreparationStatus],H.[PreparationError])

        -- مقایسهٔ دوم: آیا قلم جدیدی اضافه یا مشخصات قلمی تغییر کرده است؟

            OR EXISTS(SELECT D.[LineNumber],D.[SourceDocumentTypeId],D.[SourceItemId],D.[CommodityCode],D.[ItemName],D.[TaxUnitCode],
                D.[Quantity],D.[NetWeight],D.[UnitPrice],D.[ForeignUnitPrice],D.[CurrencyCode],D.[ExchangeRate],D.[RialSalesValue],D.[ForeignSalesValue],
                D.[LineBeforeDiscount],D.[LineDiscount],D.[LineAfterDiscount],D.[VatRate],D.[VatAmount],D.[OtherDutyTitle],D.[OtherDutyRate],
                D.[OtherDutyAmount],D.[OtherLegalTitle],D.[OtherLegalRate],D.[OtherLegalAmount],D.[ConstructionFee],D.[SellerProfit],D.[BrokerFee],
                D.[TotalConstructionProfitBrokerage],D.[ContractorPayment],D.[VatPayment],D.[SalesContractRegistration],D.[LinePayableAmount] FROM #Details D WHERE D.InvoiceId=S.InvoiceId EXCEPT SELECT P.[LineNumber],
                P.[SourceDocumentTypeId],P.[SourceItemId],P.[CommodityCode],P.[ItemName],P.[TaxUnitCode],P.[Quantity],P.[NetWeight],P.[UnitPrice],
                P.[ForeignUnitPrice],P.[CurrencyCode],P.[ExchangeRate],P.[RialSalesValue],P.[ForeignSalesValue],P.[LineBeforeDiscount],
                P.[LineDiscount],P.[LineAfterDiscount],P.[VatRate],P.[VatAmount],P.[OtherDutyTitle],P.[OtherDutyRate],P.[OtherDutyAmount],
                P.[OtherLegalTitle],P.[OtherLegalRate],P.[OtherLegalAmount],P.[ConstructionFee],P.[SellerProfit],P.[BrokerFee],P.[TotalConstructionProfitBrokerage],
                P.[ContractorPayment],P.[VatPayment],P.[SalesContractRegistration],P.[LinePayableAmount] FROM dbo.TaxpayerInvoiceDetail P WHERE P.InvoiceId=S.InvoiceId)

        -- مقایسهٔ سوم: آیا قلمی از نسخهٔ قبلی حذف شده است؟
        -- مقایسه در جهت عکس لازم است تا حذف قلم هم تشخیص داده شود.

            OR EXISTS(SELECT P.[LineNumber],P.[SourceDocumentTypeId],P.[SourceItemId],P.[CommodityCode],P.[ItemName],P.[TaxUnitCode],
                P.[Quantity],P.[NetWeight],P.[UnitPrice],P.[ForeignUnitPrice],P.[CurrencyCode],P.[ExchangeRate],P.[RialSalesValue],P.[ForeignSalesValue],
                P.[LineBeforeDiscount],P.[LineDiscount],P.[LineAfterDiscount],P.[VatRate],P.[VatAmount],P.[OtherDutyTitle],P.[OtherDutyRate],
                P.[OtherDutyAmount],P.[OtherLegalTitle],P.[OtherLegalRate],P.[OtherLegalAmount],P.[ConstructionFee],P.[SellerProfit],P.[BrokerFee],
                P.[TotalConstructionProfitBrokerage],P.[ContractorPayment],P.[VatPayment],P.[SalesContractRegistration],P.[LinePayableAmount] FROM dbo.TaxpayerInvoiceDetail P WHERE P.InvoiceId=S.InvoiceId EXCEPT SELECT D.[LineNumber],
                D.[SourceDocumentTypeId],D.[SourceItemId],D.[CommodityCode],D.[ItemName],D.[TaxUnitCode],D.[Quantity],D.[NetWeight],D.[UnitPrice],
                D.[ForeignUnitPrice],D.[CurrencyCode],D.[ExchangeRate],D.[RialSalesValue],D.[ForeignSalesValue],D.[LineBeforeDiscount],
                D.[LineDiscount],D.[LineAfterDiscount],D.[VatRate],D.[VatAmount],D.[OtherDutyTitle],D.[OtherDutyRate],D.[OtherDutyAmount],
                D.[OtherLegalTitle],D.[OtherLegalRate],D.[OtherLegalAmount],D.[ConstructionFee],D.[SellerProfit],D.[BrokerFee],D.[TotalConstructionProfitBrokerage],
                D.[ContractorPayment],D.[VatPayment],D.[SalesContractRegistration],D.[LinePayableAmount] FROM #Details D WHERE D.InvoiceId=S.InvoiceId);

        -- مرحلهٔ 11 — ذخیره در دو جدول نهایی
        -- الف) به‌روزرسانی فقط سربرگ‌های تغییرکرده؛ PreparedId ثابت می‌ماند و PreparationVersion یک واحد زیاد می‌شود.
        -- PreparationVersion نسخهٔ محتوای این فاکتور است، نه نسخهٔ خودِ SP.

        UPDATE H SET H.[StoreId]=S.[StoreId],H.[WorkstationId]=S.[WorkstationId],H.[BuyerIdentityCode]=S.[BuyerIdentityCode],H.[BuyerPostalCode]=S.[BuyerPostalCode],
            H.[BuyerBranchCode]=S.[BuyerBranchCode],H.[BuyerPassportNumber]=S.[BuyerPassportNumber],H.[FlightType]=S.[FlightType],H.[SellerCustomsLicenseNumber]=S.[SellerCustomsLicenseNumber],
            H.[SellerCustomsCode]=S.[SellerCustomsCode],H.[ContractRegistrationNumber]=S.[ContractRegistrationNumber],H.[CustomsDeclarationNumber]=S.[CustomsDeclarationNumber],
            H.[CustomsDeclarationDate]=S.[CustomsDeclarationDate],H.[BillIdentifier]=S.[BillIdentifier],H.[TotalOtherDutyAmount]=S.[TotalOtherDutyAmount],
            H.[TotalNetWeight]=S.[TotalNetWeight],H.[TotalRialValue]=S.[TotalRialValue],H.[TotalCurrencyValue]=S.[TotalCurrencyValue],
            H.[SettlementMethod]=S.[SettlementMethod],H.[CreditPaymentAmount]=S.[CreditPaymentAmount],H.[TotalVatPaymentAmount]=S.[TotalVatPaymentAmount],
            H.[SourceTaxIdentifier]=S.[SourceTaxIdentifier],H.[SourceIssuedAtText]=S.[SourceIssuedAtText],H.[InvoiceType]=S.[InvoiceType],
            H.[TaxInvoiceSerial]=S.[TaxInvoiceSerial],H.[ReferencedTaxIdentifier]=S.[ReferencedTaxIdentifier],H.[InvoicePattern]=S.[InvoicePattern],
            H.[InvoiceSubject]=S.[InvoiceSubject],H.[SourceSellerTaxNumber]=S.[SourceSellerTaxNumber],H.[BuyerTaxNumber]=S.[BuyerTaxNumber],
            H.[BuyerType]=S.[BuyerType],H.[LegalArticle17Tax]=S.[LegalArticle17Tax],H.[SourceSecondaryIssuedAt]=S.[SourceSecondaryIssuedAt],
            H.[SellerBranchCode]=S.[SellerBranchCode],H.[PaymentSwitchNumber]=S.[PaymentSwitchNumber],H.[PaymentAcceptorNumber]=S.[PaymentAcceptorNumber],
            H.[PaymentTerminalNumber]=S.[PaymentTerminalNumber],H.[PaymentMethod]=S.[PaymentMethod],H.[PaymentTrackingNumber]=S.[PaymentTrackingNumber],
            H.[PaymentCardNumber]=S.[PaymentCardNumber],H.[PaymentPayerIdentifier]=S.[PaymentPayerIdentifier],H.[PaymentDate]=S.[PaymentDate],
            H.[PaymentAmount]=S.[PaymentAmount],H.[SourceInvoiceTypeId]=S.[SourceInvoiceTypeId],H.[InvoiceDate]=S.[InvoiceDate],H.[CustomerName]=S.[CustomerName],
            H.[BusinessDate]=S.[BusinessDate],H.[InvoiceNumber]=S.[InvoiceNumber],H.[TotalBeforeDiscount]=S.[TotalBeforeDiscount],H.[TotalDiscount]=S.[TotalDiscount],
            H.[TotalAfterDiscount]=S.[TotalAfterDiscount],H.[TotalTax]=S.[TotalTax],H.[PayableAmount]=S.[PayableAmount],H.[CashPaymentAmount]=S.[CashPaymentAmount],
            H.[CalculationVersion]=S.[CalculationVersion],H.[StoreName]=S.[StoreName],PreparedAt=@Now,PreparationVersion=H.PreparationVersion+1,
            PreparationStatus=S.PreparationStatus,PreparationError=S.PreparationError
        FROM dbo.TaxpayerInvoiceHeader H JOIN #Headers S ON S.InvoiceId=H.InvoiceId JOIN #Changed C ON C.InvoiceId=H.InvoiceId WHERE C.IsNew=0;

        -- ب) درج سربرگ‌های کاملاً جدید با نسخهٔ اولیهٔ 1.

        INSERT dbo.TaxpayerInvoiceHeader([StoreId],[WorkstationId],[InvoiceId],[BuyerIdentityCode],[BuyerPostalCode],[BuyerBranchCode],
            [BuyerPassportNumber],[FlightType],[SellerCustomsLicenseNumber],[SellerCustomsCode],[ContractRegistrationNumber],[CustomsDeclarationNumber],
            [CustomsDeclarationDate],[BillIdentifier],[TotalOtherDutyAmount],[TotalNetWeight],[TotalRialValue],[TotalCurrencyValue],
            [SettlementMethod],[CreditPaymentAmount],[TotalVatPaymentAmount],[SourceTaxIdentifier],[SourceIssuedAtText],[InvoiceType],
            [TaxInvoiceSerial],[ReferencedTaxIdentifier],[InvoicePattern],[InvoiceSubject],[SourceSellerTaxNumber],[BuyerTaxNumber],
            [BuyerType],[LegalArticle17Tax],[SourceSecondaryIssuedAt],[SellerBranchCode],[PaymentSwitchNumber],[PaymentAcceptorNumber],
            [PaymentTerminalNumber],[PaymentMethod],[PaymentTrackingNumber],[PaymentCardNumber],[PaymentPayerIdentifier],[PaymentDate],
            [PaymentAmount],[SourceInvoiceTypeId],[InvoiceDate],[CustomerName],[BusinessDate],[InvoiceNumber],[TotalBeforeDiscount],
            [TotalDiscount],[TotalAfterDiscount],[TotalTax],[PayableAmount],[CashPaymentAmount],[CalculationVersion],[StoreName],PreparedAt,
            PreparationVersion,PreparationStatus,PreparationError)
        SELECT S.[StoreId],S.[WorkstationId],S.[InvoiceId],S.[BuyerIdentityCode],S.[BuyerPostalCode],S.[BuyerBranchCode],S.[BuyerPassportNumber],
            S.[FlightType],S.[SellerCustomsLicenseNumber],S.[SellerCustomsCode],S.[ContractRegistrationNumber],S.[CustomsDeclarationNumber],
            S.[CustomsDeclarationDate],S.[BillIdentifier],S.[TotalOtherDutyAmount],S.[TotalNetWeight],S.[TotalRialValue],S.[TotalCurrencyValue],
            S.[SettlementMethod],S.[CreditPaymentAmount],S.[TotalVatPaymentAmount],S.[SourceTaxIdentifier],S.[SourceIssuedAtText],S.[InvoiceType],
            S.[TaxInvoiceSerial],S.[ReferencedTaxIdentifier],S.[InvoicePattern],S.[InvoiceSubject],S.[SourceSellerTaxNumber],S.[BuyerTaxNumber],
            S.[BuyerType],S.[LegalArticle17Tax],S.[SourceSecondaryIssuedAt],S.[SellerBranchCode],S.[PaymentSwitchNumber],S.[PaymentAcceptorNumber],
            S.[PaymentTerminalNumber],S.[PaymentMethod],S.[PaymentTrackingNumber],S.[PaymentCardNumber],S.[PaymentPayerIdentifier],
            S.[PaymentDate],S.[PaymentAmount],S.[SourceInvoiceTypeId],S.[InvoiceDate],S.[CustomerName],S.[BusinessDate],S.[InvoiceNumber],
            S.[TotalBeforeDiscount],S.[TotalDiscount],S.[TotalAfterDiscount],S.[TotalTax],S.[PayableAmount],S.[CashPaymentAmount],S.[CalculationVersion],
            S.[StoreName],@Now,1,S.PreparationStatus,S.PreparationError FROM #Headers S JOIN #Changed C ON C.InvoiceId=S.InvoiceId WHERE C.IsNew=1;

        -- ج) جایگزینی اقلامِ فقط همان فاکتورهای داخل #Changed.
        -- این DELETE کل جدول را خالی نمی‌کند. اقلام جدید بلافاصله در همین تراکنش جایگزین می‌شوند؛
        -- اگر ذخیره خطا بخورد، حذف اقلام هم برگشت می‌خورد. وضعیت و رسید ارسال حذف نمی‌شوند.

        DELETE P FROM dbo.TaxpayerInvoiceDetail P JOIN #Changed C ON C.InvoiceId=P.InvoiceId;
        INSERT dbo.TaxpayerInvoiceDetail(InvoiceId,LineNumber,[SourceDocumentTypeId],[SourceItemId],[CommodityCode],[ItemName],
            [TaxUnitCode],[Quantity],[NetWeight],[UnitPrice],[ForeignUnitPrice],[CurrencyCode],[ExchangeRate],[RialSalesValue],[ForeignSalesValue],
            [LineBeforeDiscount],[LineDiscount],[LineAfterDiscount],[VatRate],[VatAmount],[OtherDutyTitle],[OtherDutyRate],[OtherDutyAmount],
            [OtherLegalTitle],[OtherLegalRate],[OtherLegalAmount],[ConstructionFee],[SellerProfit],[BrokerFee],[TotalConstructionProfitBrokerage],
            [ContractorPayment],[VatPayment],[SalesContractRegistration],[LinePayableAmount])
        SELECT D.InvoiceId,D.LineNumber,D.[SourceDocumentTypeId],D.[SourceItemId],D.[CommodityCode],D.[ItemName],D.[TaxUnitCode],
            D.[Quantity],D.[NetWeight],D.[UnitPrice],D.[ForeignUnitPrice],D.[CurrencyCode],D.[ExchangeRate],D.[RialSalesValue],D.[ForeignSalesValue],
            D.[LineBeforeDiscount],D.[LineDiscount],D.[LineAfterDiscount],D.[VatRate],D.[VatAmount],D.[OtherDutyTitle],D.[OtherDutyRate],
            D.[OtherDutyAmount],D.[OtherLegalTitle],D.[OtherLegalRate],D.[OtherLegalAmount],D.[ConstructionFee],D.[SellerProfit],D.[BrokerFee],
            D.[TotalConstructionProfitBrokerage],D.[ContractorPayment],D.[VatPayment],D.[SalesContractRegistration],D.[LinePayableAmount] FROM #Details D JOIN #Changed C ON C.InvoiceId=D.InvoiceId;

        -- مرحلهٔ 12 — پایان و گزارش نتیجه
        -- AddedCount: تعداد فاکتور جدید؛ UpdatedCount: تعداد فاکتور تغییرکرده.
        -- InvalidCount: فاکتورهای نامعتبرِ بررسی‌شده، شامل خطاهای قدیمی؛ تعداد «خطای جدید» نیست.
        -- FrozenCount: فاکتورهای کنارگذاشته‌شده به علت حفاظت محتوا/سابقه؛ تعداد ارسال موفق نیست.

        DECLARE @Added int=(SELECT COUNT(*) FROM #Changed WHERE IsNew=1),@Updated int=(SELECT COUNT(*) FROM #Changed WHERE IsNew=0),
            @Invalid int=(SELECT COUNT(*) FROM #Headers WHERE PreparationStatus=N'Invalid');
        IF @OwnTransaction=1 COMMIT TRANSACTION;
        EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';
        SELECT @Added AS AddedCount,@Updated AS UpdatedCount,@Invalid AS InvalidCount,(SELECT COUNT(*) FROM #Frozen) AS FrozenCount;
    END TRY

    -- اگر خطا رخ دهد: ذخیرهٔ متعلق به این SP برگردانده، قفل جاب آزاد و خود خطا اعلام می‌شود.
    -- در تراکنش متعلق به فراخواننده، نقطهٔ بازگشت استفاده می‌شود؛ تراکنش خراب‌شده را فراخواننده باید برگرداند.

    BEGIN CATCH
        IF @OwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
        ELSE IF @OwnTransaction=0 AND @PublishStarted=1 AND XACT_STATE()=1 ROLLBACK TRANSACTION IndependentPreparedCartable;
        EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';THROW;
    END CATCH
END;
