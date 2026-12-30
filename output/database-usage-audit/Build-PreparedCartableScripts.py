"""Generate relational prepared-cartable SQL from the existing 87-column calculation contract."""
import json
from pathlib import Path
from PreparedCartable_Readability import readable_sql

root = Path(__file__).resolve().parents[2]
catalog = json.loads((root / 'TaxWebAppCore8/Resources/DatabaseSetup/Catalog.json').read_text(encoding='utf-8-sig'))
columns = next(x['Columns'] for x in catalog['Items'] if x['Name'] == 'Uv_CalcTaxpayer_Header')
header_names = dict(zip(
    'BookerStoreID BookerWorkstationID InvoiceID bid bpc bbc bpn ft scln scc crn cdcn cdcd billid todam tonw torv tocv setm insp tvop taxid indatim inty inno irtaxid inp ins tins tinb tob Tax17 Indati2m sbc iinn acn trmn pmt trn pcn pid pdt pv InvoiceTypeID InvoiceDate CustomerName BusinessDate InvoiceNumber tprdis tdis tadis tvam tbill cap Ver'.split(),
    'StoreId WorkstationId InvoiceId BuyerIdentityCode BuyerPostalCode BuyerBranchCode BuyerPassportNumber FlightType SellerCustomsLicenseNumber SellerCustomsCode ContractRegistrationNumber CustomsDeclarationNumber CustomsDeclarationDate BillIdentifier TotalOtherDutyAmount TotalNetWeight TotalRialValue TotalCurrencyValue SettlementMethod CreditPaymentAmount TotalVatPaymentAmount SourceTaxIdentifier SourceIssuedAtText InvoiceType TaxInvoiceSerial ReferencedTaxIdentifier InvoicePattern InvoiceSubject SourceSellerTaxNumber BuyerTaxNumber BuyerType LegalArticle17Tax SourceSecondaryIssuedAt SellerBranchCode PaymentSwitchNumber PaymentAcceptorNumber PaymentTerminalNumber PaymentMethod PaymentTrackingNumber PaymentCardNumber PaymentPayerIdentifier PaymentDate PaymentAmount SourceInvoiceTypeId InvoiceDate CustomerName BusinessDate InvoiceNumber TotalBeforeDiscount TotalDiscount TotalAfterDiscount TotalTax PayableAmount CashPaymentAmount CalculationVersion'.split()))
detail_names = dict(zip(
    'BaranTypeId ItemID sstid sstt mu am nw fee cfee cut exr ssrv sscv prdis dis adis vra vam odt odr odam olt olr olam consfee spro bros tcpbs cop vop bsrn tsstam'.split(),
    'SourceDocumentTypeId SourceItemId CommodityCode ItemName TaxUnitCode Quantity NetWeight UnitPrice ForeignUnitPrice CurrencyCode ExchangeRate RialSalesValue ForeignSalesValue LineBeforeDiscount LineDiscount LineAfterDiscount VatRate VatAmount OtherDutyTitle OtherDutyRate OtherDutyAmount OtherLegalTitle OtherLegalRate OtherLegalAmount ConstructionFee SellerProfit BrokerFee TotalConstructionProfitBrokerage ContractorPayment VatPayment SalesContractRegistration LinePayableAmount'.split()))
assert len(header_names) + len(detail_names) == len(columns) == 87
text_names = set('bid bpc bbc bpn scln scc crn cdcn billid taxid inno irtaxid tins tinb sbc iinn acn trmn trn pcn pid cut odt olt bsrn'.split())
def dtype(c):
    n, t = c['Name'], c['TypeName']
    if n in text_names: return 'nvarchar(200)'
    if t in ('decimal','numeric'): return f"{t}({c['Precision']},{c['Scale']})"
    if t in ('varchar','char','nvarchar','nchar'):
        length = c['MaxLength'] // (2 if t.startswith('n') else 1)
        return f"{t}({'max' if c['MaxLength'] < 0 else length})"
    return t
hs = [(c, header_names[c['Name']]) for c in columns if c['Name'] in header_names]
ds = [(c, detail_names[c['Name']]) for c in columns if c['Name'] in detail_names]
q = lambda x: '['+x.replace(']',']]')+']'
hcols = [v for _,v in hs]
dcols = [v for _,v in ds]
hdata = [x for x in hcols if x != 'InvoiceId'] + ['StoreName']
hnames = ','.join(map(q,hcols+['StoreName']))
dnames = ','.join(map(q,dcols))
out = root / 'TaxWebAppCore8/Models/DBScript'
schema = """-- IndependentRimaCalculate only. Existing tables and records are preserved.
IF EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Item',N'Store'))
 THROW 51000,N'این اسکریپت برای دیتابیس فروش نیست.',1;
IF OBJECT_ID(N'dbo.TaxpayerInvoiceHeader',N'U') IS NULL
BEGIN
 CREATE TABLE dbo.TaxpayerInvoiceHeader(
  PreparedId bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_TaxpayerInvoiceHeader PRIMARY KEY,
"""
schema += ',\n'.join('  '+q(n)+' '+dtype(c)+(' NOT NULL' if n=='InvoiceId' else ' NULL') for c,n in hs)
schema += """,
  StoreName nvarchar(512) NULL,
  PreparedAt datetime2(7) NOT NULL,
  PreparationVersion bigint NOT NULL,
  PreparationStatus nvarchar(20) NOT NULL,
  PreparationError nvarchar(1000) NULL,
  FrozenAt datetime2(7) NULL,
  CONSTRAINT UQ_TaxpayerInvoiceHeader_InvoiceId UNIQUE(InvoiceId)
 );
 CREATE INDEX IX_TaxpayerInvoiceHeader_DateStore ON dbo.TaxpayerInvoiceHeader(InvoiceDate,StoreId) INCLUDE(InvoiceNumber,PayableAmount,TotalTax,PreparationStatus);
END;
IF OBJECT_ID(N'dbo.TaxpayerInvoiceDetail',N'U') IS NULL
BEGIN
 CREATE TABLE dbo.TaxpayerInvoiceDetail(
  InvoiceId uniqueidentifier NOT NULL,
  LineNumber bigint NOT NULL,
"""
schema += ',\n'.join('  '+q(n)+' '+dtype(c)+' NULL' for c,n in ds)
schema += """,
  CONSTRAINT PK_TaxpayerInvoiceDetail PRIMARY KEY(InvoiceId,LineNumber),
  CONSTRAINT FK_TaxpayerInvoiceDetail_Header FOREIGN KEY(InvoiceId) REFERENCES dbo.TaxpayerInvoiceHeader(InvoiceId)
 );
END;
"""
support_indexes = """
-- Independent database only: support current-state and send-receipt lookups.
IF OBJECT_ID(N'dbo.tTaxHistoryStateParallel',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.tTaxHistoryStateParallel') AND name=N'IX_IndependentRima_StateInvoice')
 CREATE INDEX IX_IndependentRima_StateInvoice ON dbo.tTaxHistoryStateParallel(fInvoiceID) INCLUDE(fSendState);
IF OBJECT_ID(N'dbo.tSendInvoiceTaxTissLog',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.tSendInvoiceTaxTissLog') AND name=N'IX_IndependentRima_SendInvoice')
 CREATE INDEX IX_IndependentRima_SendInvoice ON dbo.tSendInvoiceTaxTissLog(fInvoiceID,fStatus);
IF OBJECT_ID(N'dbo.TaxGovermentInvoiceInfo',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.TaxGovermentInvoiceInfo') AND name=N'IX_IndependentRima_ReceiptInvoice')
 CREATE INDEX IX_IndependentRima_ReceiptInvoice ON dbo.TaxGovermentInvoiceInfo(InvoiceId) INCLUDE(ReferenceNumber);
"""
schema += support_indexes
(out/'IndependentPreparedCartable.Indexes.sql').write_text(support_indexes,encoding='utf-8')
(out/'IndependentPreparedCartable.Schema.sql').write_text(schema,encoding='utf-8')

raw = ',\n       '.join(f'CAST(R.{q(c["Name"])} AS {dtype(c)}) AS {q(n)}' for c,n in hs+ds)
hdr_max = ',\n       '.join(f'MAX({q(n)}) AS {q(n)}' for n in hdata)
changed_h = ','.join('S.'+q(n) for n in hdata+['PreparationStatus','PreparationError'])
existing_h = ','.join('H.'+q(n) for n in hdata+['PreparationStatus','PreparationError'])
stage_d = ','.join('D.'+q(n) for n in ['LineNumber']+dcols)
stored_d = ','.join('P.'+q(n) for n in ['LineNumber']+dcols)
job = """-- Install this version ONLY in the IndependentRimaCalculate database.
CREATE OR ALTER PROCEDURE dbo.Usp_UpdateTaxCartable
 @FromDate datetime2=NULL,@ToDateExclusive datetime2=NULL,@StoreIds nvarchar(max)=NULL,
 @InvoiceID uniqueidentifier=NULL,@PreviewOnly bit=0
AS
BEGIN
 SET NOCOUNT ON; SET XACT_ABORT ON;
 IF NOT EXISTS(SELECT 1 FROM dbo.TaxConfiguration WHERE SettingKey=N'ServiceType' AND LTRIM(RTRIM(SettingValue))=N'IndependentRimaCalculate')
  THROW 51000,N'این نسخه فقط برای IndependentRimaCalculate است.',1;
 IF @FromDate IS NOT NULL AND @ToDateExclusive IS NOT NULL AND @FromDate>=@ToDateExclusive
  THROW 51000,N'بازهٔ تاریخ معتبر نیست.',1;
 IF @StoreIds IS NOT NULL AND (ISJSON(@StoreIds)<>1 OR LEFT(LTRIM(@StoreIds),1)<>N'[')
  THROW 51000,N'فهرست فروشگاه‌ها معتبر نیست.',1;
 IF NOT EXISTS(SELECT 1 FROM dbo.TaxUnitMapping WHERE UnitOfMeasureID IS NOT NULL)
  THROW 51000,N'نگاشت معتبر واحد کالا وجود ندارد.',1;
 DECLARE @SalesName sysname=(SELECT SettingValue FROM dbo.TaxConfiguration WHERE SettingKey=N'SalesDatabaseName');
 IF NULLIF(@SalesName,N'') IS NULL OR @SalesName=DB_NAME() OR DB_ID(@SalesName) IS NULL
  THROW 51000,N'نام دیتابیس فروش معتبر نیست.',1;
 IF EXISTS(SELECT 1 FROM sys.sql_expression_dependencies WHERE referencing_id IN(OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Header'),OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Detail'),OBJECT_ID(N'dbo.UV_TaxInfo_BulkSale')) AND referenced_database_name IS NOT NULL AND referenced_database_name<>@SalesName AND referenced_database_name<>DB_NAME())
  THROW 51000,N'ارجاع ویوهای محاسباتی با نام فروش ذخیره‌شده یکسان نیست.',1;
 DECLARE @OwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END,@Now datetime2=SYSUTCDATETIME(),@PublishStarted bit=0;
 DECLARE @LockResult int;
 EXEC @LockResult=sys.sp_getapplock @Resource=N'IndependentRima.PreparedCartable',@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=15000;
 IF @LockResult<0 THROW 51000,N'آماده‌سازی دیگری در حال اجراست.',1;
 BEGIN TRY
 CREATE TABLE #Candidates(InvoiceId uniqueidentifier NOT NULL PRIMARY KEY,InvoiceDate datetime NULL,StoreId int NULL,WorkstationId int NULL,InvoiceNumber nvarchar(100) NULL,BusinessDate date NULL,ExpectedLines bigint NOT NULL,SourceKind varchar(10) NOT NULL);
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
 EXEC sys.sp_executesql @Sql,N'@F datetime2,@T datetime2,@ID uniqueidentifier,@Stores nvarchar(max)',@FromDate,@ToDateExclusive,@InvoiceID,@StoreIds;
 CREATE TABLE #Frozen(InvoiceId uniqueidentifier NOT NULL PRIMARY KEY);
 INSERT #Frozen SELECT C.InvoiceId FROM #Candidates C WHERE
 EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=C.InvoiceId AND H.FrozenAt IS NOT NULL)
 OR EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel S WHERE S.fInvoiceID=C.InvoiceId AND (S.fSendState IN(2,4) OR NULLIF(S.ReferenceNumber,N'') IS NOT NULL))
 OR EXISTS(SELECT 1 FROM dbo.tSendInvoiceTaxTissLog L WHERE L.fInvoiceID=C.InvoiceId AND L.fStatus IN(2,4))
 OR EXISTS(SELECT 1 FROM dbo.TaxGovermentInvoiceInfo I WHERE I.InvoiceId=C.InvoiceId AND NULLIF(I.ReferenceNumber,N'') IS NOT NULL);
 DELETE C FROM #Candidates C JOIN #Frozen F ON F.InvoiceId=C.InvoiceId;
 -- One calculation pass; all later list/send reads use persisted relational rows.
 SELECT RAW_FIELDS,S.Name AS StoreName
 INTO #Raw FROM dbo.Uv_CalcTaxpayer_Header R
 INNER JOIN #Candidates C ON C.InvoiceId=R.InvoiceID
 LEFT JOIN dbo.Uv_IndependentRima_Stores S ON S.StoreID=R.BookerStoreID
 OPTION(RECOMPILE);
 SELECT DISTINCT HEADER_NAMES INTO #HeaderVariants FROM #Raw;
 SELECT InvoiceId,HEADER_MAX,CAST(N'Ready' AS nvarchar(20)) AS PreparationStatus,CAST(NULL AS nvarchar(1000)) AS PreparationError
 INTO #Headers FROM #HeaderVariants GROUP BY InvoiceId;
 CREATE UNIQUE CLUSTERED INDEX IX_StageHeaders ON #Headers(InvoiceId);
 SELECT InvoiceId,ROW_NUMBER() OVER(PARTITION BY InvoiceId ORDER BY SourceItemId,UnitPrice,Quantity,LineDiscount,VatAmount) AS LineNumber,DETAIL_NAMES
 INTO #Details FROM #Raw;
 CREATE UNIQUE CLUSTERED INDEX IX_StageDetails ON #Details(InvoiceId,LineNumber);
 INSERT #Headers(InvoiceId,StoreId,WorkstationId,InvoiceDate,InvoiceNumber,BusinessDate,StoreName,PreparationStatus,PreparationError)
 SELECT C.InvoiceId,C.StoreId,C.WorkstationId,C.InvoiceDate,C.InvoiceNumber,C.BusinessDate,S.Name,N'Invalid',N'هیچ قلم قابل‌محاسبه‌ای پیدا نشد؛ نگاشت واحد و گروه مالیاتی کالاها را بررسی کنید.'
 FROM #Candidates C LEFT JOIN dbo.Uv_IndependentRima_Stores S ON S.StoreID=C.StoreId WHERE NOT EXISTS(SELECT 1 FROM #Headers H WHERE H.InvoiceId=C.InvoiceId);
 UPDATE H SET PreparationStatus=N'Invalid',PreparationError=CONCAT(
  CASE WHEN (SELECT COUNT(*) FROM #HeaderVariants V WHERE V.InvoiceId=H.InvoiceId)>1 THEN N'اطلاعات سربرگ بین اقلام یکسان نیست. ' ELSE N'' END,
  CASE WHEN TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,N'-',N'')) IS NULL OR TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,N'-',N''))<=0 THEN N'شمارهٔ مالیاتی معتبر نیست. ' ELSE N'' END,
  CASE WHEN H.InvoiceDate IS NULL OR H.StoreId IS NULL OR H.WorkstationId IS NULL THEN N'مشخصات سربرگ ناقص است. ' ELSE N'' END,
  CASE WHEN C.ExpectedLines<>(SELECT COUNT_BIG(*) FROM #Details D WHERE D.InvoiceId=H.InvoiceId) THEN N'تعداد اقلام محاسبه‌شده با فروش یکسان نیست. ' ELSE N'' END,
  CASE WHEN EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND D.VatRate IS NULL) THEN N'گروه مالیاتی یا نرخ آن مشخص نیست. ' ELSE N'' END,
  CASE WHEN EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND NULLIF(LTRIM(RTRIM(D.CommodityCode)),N'') IS NULL) THEN N'شناسهٔ مالیاتی کالا مشخص نیست. ' ELSE N'' END,
  CASE WHEN EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND (NULLIF(LTRIM(RTRIM(D.CommodityCode)),N'') IS NULL OR D.Quantity IS NULL OR D.UnitPrice IS NULL OR (C.SourceKind='sale' AND D.TaxUnitCode IS NULL))) THEN N'شناسهٔ کالا، واحد یا مبلغ اقلام ناقص است. ' ELSE N'' END)
 FROM #Headers H JOIN #Candidates C ON C.InvoiceId=H.InvoiceId
 WHERE H.PreparationStatus=N'Ready' AND (
 (SELECT COUNT(*) FROM #HeaderVariants V WHERE V.InvoiceId=H.InvoiceId)>1
 OR TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,N'-',N'')) IS NULL OR TRY_CONVERT(bigint,REPLACE(H.TaxInvoiceSerial,N'-',N''))<=0
 OR H.InvoiceDate IS NULL OR H.StoreId IS NULL OR H.WorkstationId IS NULL
 OR C.ExpectedLines<>(SELECT COUNT_BIG(*) FROM #Details D WHERE D.InvoiceId=H.InvoiceId)
 OR (EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND D.VatRate IS NULL))
 OR EXISTS(SELECT 1 FROM #Details D WHERE D.InvoiceId=H.InvoiceId AND (NULLIF(LTRIM(RTRIM(D.CommodityCode)),N'') IS NULL OR D.Quantity IS NULL OR D.UnitPrice IS NULL OR (C.SourceKind='sale' AND D.TaxUnitCode IS NULL))));
 IF @PreviewOnly=1
 BEGIN
  SELECT (SELECT COUNT(*) FROM #Headers S WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=S.InvoiceId)) AS AddedCount,
   (SELECT COUNT(*) FROM #Headers S WHERE EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=S.InvoiceId)) AS ExistingCount,
   (SELECT COUNT(*) FROM #Frozen) AS FrozenCount,(SELECT COUNT(*) FROM #Headers WHERE PreparationStatus=N'Invalid') AS InvalidCount,(SELECT COUNT(*) FROM #Details) AS DetailCount;
  EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';RETURN;
 END;
 IF @OwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION IndependentPreparedCartable;
 SET @PublishStarted=1;
 -- A send may have frozen a row while calculation was running. Recheck under publish locks.
 DECLARE @PublishLock bigint;
 SELECT @PublishLock=COUNT_BIG(*) FROM dbo.TaxpayerInvoiceHeader H WITH(UPDLOCK,HOLDLOCK) JOIN #Headers S ON S.InvoiceId=H.InvoiceId;
 SELECT @PublishLock=COUNT_BIG(*) FROM dbo.tTaxHistoryStateParallel S WITH(UPDLOCK,HOLDLOCK) JOIN #Headers H ON H.InvoiceId=S.fInvoiceID;
 DELETE S FROM #Headers S WHERE EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader H WHERE H.InvoiceId=S.InvoiceId AND H.FrozenAt IS NOT NULL)
 OR EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel T WHERE T.fInvoiceID=S.InvoiceId AND (T.fSendState IN(2,4) OR NULLIF(T.ReferenceNumber,N'') IS NOT NULL));
 CREATE TABLE #Changed(InvoiceId uniqueidentifier NOT NULL PRIMARY KEY,IsNew bit NOT NULL);
 INSERT #Changed SELECT S.InvoiceId,CASE WHEN H.InvoiceId IS NULL THEN 1 ELSE 0 END FROM #Headers S LEFT JOIN dbo.TaxpayerInvoiceHeader H ON H.InvoiceId=S.InvoiceId
 WHERE H.InvoiceId IS NULL OR EXISTS(SELECT CHANGED_HEADER EXCEPT SELECT EXISTING_HEADER)
 OR EXISTS(SELECT STAGE_DETAIL FROM #Details D WHERE D.InvoiceId=S.InvoiceId EXCEPT SELECT STORED_DETAIL FROM dbo.TaxpayerInvoiceDetail P WHERE P.InvoiceId=S.InvoiceId)
 OR EXISTS(SELECT STORED_DETAIL FROM dbo.TaxpayerInvoiceDetail P WHERE P.InvoiceId=S.InvoiceId EXCEPT SELECT STAGE_DETAIL FROM #Details D WHERE D.InvoiceId=S.InvoiceId);
 UPDATE H SET HEADER_UPDATES,PreparedAt=@Now,PreparationVersion=H.PreparationVersion+1,PreparationStatus=S.PreparationStatus,PreparationError=S.PreparationError
 FROM dbo.TaxpayerInvoiceHeader H JOIN #Headers S ON S.InvoiceId=H.InvoiceId JOIN #Changed C ON C.InvoiceId=H.InvoiceId WHERE C.IsNew=0;
 INSERT dbo.TaxpayerInvoiceHeader(HEADER_NAMES,PreparedAt,PreparationVersion,PreparationStatus,PreparationError)
 SELECT STAGED_HEADER,@Now,1,S.PreparationStatus,S.PreparationError FROM #Headers S JOIN #Changed C ON C.InvoiceId=S.InvoiceId WHERE C.IsNew=1;
 DELETE P FROM dbo.TaxpayerInvoiceDetail P JOIN #Changed C ON C.InvoiceId=P.InvoiceId;
 INSERT dbo.TaxpayerInvoiceDetail(InvoiceId,LineNumber,DETAIL_NAMES)
 SELECT D.InvoiceId,D.LineNumber,DETAIL_VALUES FROM #Details D JOIN #Changed C ON C.InvoiceId=D.InvoiceId;
 DECLARE @Added int=(SELECT COUNT(*) FROM #Changed WHERE IsNew=1),@Updated int=(SELECT COUNT(*) FROM #Changed WHERE IsNew=0),@Invalid int=(SELECT COUNT(*) FROM #Headers WHERE PreparationStatus=N'Invalid');
 IF @OwnTransaction=1 COMMIT TRANSACTION;
 EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';
 SELECT @Added AS AddedCount,@Updated AS UpdatedCount,@Invalid AS InvalidCount,(SELECT COUNT(*) FROM #Frozen) AS FrozenCount;
 END TRY
 BEGIN CATCH
  IF @OwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
  ELSE IF @OwnTransaction=0 AND @PublishStarted=1 AND XACT_STATE()=1 ROLLBACK TRANSACTION IndependentPreparedCartable;
  EXEC sys.sp_releaseapplock @Resource=N'IndependentRima.PreparedCartable',@LockOwner=N'Session';THROW;
 END CATCH
END;
"""
replacements = {
 'RAW_FIELDS':raw, 'HEADER_NAMES':hnames, 'HEADER_MAX':hdr_max, 'DETAIL_NAMES':dnames,
 'CHANGED_HEADER':changed_h,'EXISTING_HEADER':existing_h,'STAGE_DETAIL':stage_d,'STORED_DETAIL':stored_d,
 'HEADER_UPDATES':','.join('H.'+q(n)+'=S.'+q(n) for n in hdata),
 'STAGED_HEADER':','.join('S.'+q(n) for n in hcols+['StoreName']),
 'DETAIL_VALUES':','.join('D.'+q(n) for n in dcols),
}
for k,v in replacements.items(): job=job.replace(k,v)
(out/'Usp_UpdateTaxCartable.IndependentRimaCalculate.sql').write_text(readable_sql(job),encoding='utf-8-sig')

projection=[]
for c in columns:
    name=c['Name']
    if name in ('indatim','Indati2m'): value='CAST(NULL AS bigint)'
    elif name in header_names: value='H.'+q(header_names[name])
    else: value='D.'+q(detail_names[name])
    projection.append(value+' AS '+q(name))
read="""CREATE OR ALTER PROCEDURE dbo.Usp_IndependentRima_ReadPreparedInvoice
 @InvoiceID uniqueidentifier,@BookerStoreID int,@BookerWorkstationID int,@ForSend bit=0
AS
BEGIN
 SET NOCOUNT ON;SET XACT_ABORT ON;
 DECLARE @OwnTransaction bit=CASE WHEN @@TRANCOUNT=0 THEN 1 ELSE 0 END;
 IF @OwnTransaction=1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION IndependentPreparedRead;
 BEGIN TRY
 DECLARE @Status nvarchar(20),@Error nvarchar(1000);
 SELECT @Status=PreparationStatus,@Error=PreparationError FROM dbo.TaxpayerInvoiceHeader WITH(UPDLOCK,HOLDLOCK)
 WHERE InvoiceId=@InvoiceID AND StoreId=@BookerStoreID AND WorkstationId=@BookerWorkstationID;
 IF @Status IS NULL THROW 51000,N'صورتحساب هنوز آماده‌سازی نشده است؛ جاب کارتابل را اجرا کنید.',1;
 -- نمایش اقلامِ ذخیره‌شده برای فاکتور نامعتبر هم مجاز است؛ اعتبارسنجی فقط جلوی ارسال را می‌گیرد.
 IF @ForSend=1 AND @Status<>N'Ready' BEGIN SET @Error=COALESCE(NULLIF(@Error,N''),N'صورتحساب آمادهٔ ارسال نیست.');THROW 51000,@Error,1;END;
 IF @ForSend=1 UPDATE dbo.TaxpayerInvoiceHeader SET FrozenAt=COALESCE(FrozenAt,SYSUTCDATETIME()) WHERE InvoiceId=@InvoiceID;
 SELECT PROJECTION FROM dbo.TaxpayerInvoiceHeader H JOIN dbo.TaxpayerInvoiceDetail D ON D.InvoiceId=H.InvoiceId
 WHERE H.InvoiceId=@InvoiceID ORDER BY D.LineNumber;
 IF @OwnTransaction=1 COMMIT TRANSACTION;
 END TRY
 BEGIN CATCH
  IF @OwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
  ELSE IF @OwnTransaction=0 AND XACT_STATE()=1 ROLLBACK TRANSACTION IndependentPreparedRead;
  THROW;
 END CATCH
END;
""".replace('PROJECTION',',\n        '.join(projection))
# The reader includes per-line validation metadata; keep its canonical SQL file intact.
view="""-- IndependentRimaCalculate: date filtering reads only prepared data and local state.
-- Historical compatibility remains in Uv_IndependentRima_LegacyCartable, outside this live list.
CREATE OR ALTER VIEW dbo.vw_TaxGovermentInvoiceHeaderForShow AS
SELECT H.StoreName,H.CustomerName,H.InvoiceNumber AS InvoiceNumberSt,H.TotalBeforeDiscount AS TotalPrice,
 H.TotalDiscount,H.TotalTax,H.PayableAmount AS NetPrice,H.BusinessDate AS CreateDate,
 CONVERT(nvarchar(100),H.TaxInvoiceSerial) AS InvoiceDescription,H.StoreId AS StoreID,
 COALESCE(S.fSendState,1) AS fSendState,S.fListOfErrorCode,
 COALESCE(NULLIF(S.fListOfErrorCaption,N''),H.PreparationError) AS fListOfErrorCaption,
 S.ReferenceNumber AS fTaxHistoryReferenceNumber,S.fLastSendDate,H.PreparedId AS fID,
 H.WorkstationId AS BookerWorkstationID,S.fTaxID,H.InvoiceDate,H.InvoiceId
FROM dbo.TaxpayerInvoiceHeader H
OUTER APPLY(SELECT TOP(1) T.* FROM dbo.tTaxHistoryStateParallel T WHERE T.fInvoiceID=H.InvoiceId ORDER BY T.fID DESC) S;
"""
(out/'IndependentPreparedCartable.List.sql').write_text(view,encoding='utf-8')
print('Generated schema, preparation SP, cached reader and cartable view. No database modified.')
