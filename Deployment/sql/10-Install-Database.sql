/*
نصب یکپارچه دیتابیس TaxWebAppCore8 — فایل مستقل، بدون SQLCMD و بدون فایل جانبی.
فقط مقادیر بخش تنظیمات زیر را تغییر دهید و کل فایل را در یک اتصال SSMS اجرا کنید.
روی دیتابیس فروش موجود اجرا شود؛ جدول‌های اصلی باران را ایجاد یا تغییر نمی‌دهد.
قبل از ارتقای نصب موجود، پشتیبان تهیه و عملیات ارسال/استعلام را متوقف کنید.
فایل تولیدشده است؛ منبع تولید: Deployment/tools/Build-DatabaseInstaller.py
SQL Server 2012+، Compatibility Level >= 110. هیچ USE با نام ثابت وجود ندارد.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;

-- ======================= تنظیمات نصب =======================
DECLARE @ExpectedDatabase sysname = N'REPLACE_DATABASE_NAME';
DECLARE @SellerEconomicCode nvarchar(50) = N'REPLACE_TINS';
DECLARE @InstallMode nvarchar(20) = N'All'; -- All / Application / Configuration
DECLARE @InstallOmid bit = 1;
DECLARE @InstallLegacyObjects bit = 0;
DECLARE @UpdateExistingViews bit = 1;      -- ویوهای داخلی برنامه
DECLARE @UpdateExistingBulkView bit = 0;   -- حفظ ویوی عمده اختصاصی مشتری
DECLARE @UpdateExistingProcedures bit = 0; -- حفظ منطق SPهای نصب موجود
DECLARE @ConvertLegacyInvoiceIds bit = 1;  -- فقط GUID معتبر؛ داده ناسازگار => Rollback
-- ===========================================================

IF DB_NAME() <> @ExpectedDatabase OR @ExpectedDatabase = N'REPLACE_DATABASE_NAME'
    THROW 51000, N'نام دیتابیس انتخاب‌شده با ExpectedDatabase یکسان نیست؛ نصب اجرا نشد.', 1;
IF DB_NAME() IN (N'master', N'model', N'msdb', N'tempdb')
    THROW 51000, N'نصب روی دیتابیس سیستمی مجاز نیست.', 1;
IF @@TRANCOUNT <> 0
    THROW 51000, N'اسکریپت باید خارج از تراکنش باز اجرا شود.', 1;
IF @InstallMode NOT IN (N'All', N'Application', N'Configuration')
    THROW 51000, N'InstallMode نامعتبر است.', 1;
IF (SELECT compatibility_level FROM sys.databases WHERE database_id=DB_ID()) < 110
    THROW 51000, N'Compatibility Level باید حداقل 110 باشد.', 1;
IF @InstallMode <> N'Configuration' AND
   (@SellerEconomicCode IS NULL OR @SellerEconomicCode=N'REPLACE_TINS'
    OR LEN(@SellerEconomicCode)=0 OR @SellerEconomicCode LIKE N'%[^0-9]%')
    THROW 51000, N'SellerEconomicCode را با شماره اقتصادی صحیح همین مشتری تکمیل کنید.', 1;

DECLARE @Tables TABLE (InstallOrder int,Name sysname PRIMARY KEY,Scope nvarchar(20),Sql nvarchar(max));
INSERT @Tables VALUES
(1,N'TaxConfiguration',N'Configuration',N'CREATE TABLE [dbo].[TaxConfiguration] (
  [SettingKey] nvarchar(128) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT [PK_TaxConfiguration] PRIMARY KEY,
  [SettingValue] nvarchar(max) NOT NULL,
  [SettingType] nvarchar(16) NOT NULL CONSTRAINT [DF_TaxConfiguration_SettingType] DEFAULT (N''Public'')
);'),
(2,N'TaxHistory',N'Application',N'CREATE TABLE [dbo].[TaxHistory] (
  [InvoiceId] uniqueidentifier NOT NULL,
  [StoreName] nvarchar(50) NULL,
  [CustomerName] nvarchar(152) NULL,
  [InvoiceNumberSt] nvarchar(50) NULL,
  [TotalPrice] decimal(38,0) NULL,
  [TotalDiscount] decimal(38,0) NULL,
  [TotalTax] decimal(38,0) NULL,
  [NetPrice] decimal(38,0) NULL,
  [BusinessDate] date NULL,
  [StoreID] int NULL,
  [fID] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_TaxHistory] PRIMARY KEY
);'),
(3,N'tTaxHistoryStateParallel',N'Application',N'CREATE TABLE [dbo].[tTaxHistoryStateParallel] (
  [fID] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_tTaxHistoryStateParallel] PRIMARY KEY,
  [fInvoiceID] uniqueidentifier NOT NULL,
  [fSendState] int NOT NULL,
  [fListOfErrorCode] nvarchar(max) NOT NULL,
  [fListOfErrorCaption] nvarchar(max) NOT NULL,
  [ReferenceNumber] nvarchar(max) NULL,
  [fLastSendDate] datetime NULL,
  [fTaxID] nvarchar(max) NULL
);'),
(4,N'tTisTaxErrorType',N'Application',N'CREATE TABLE [dbo].[tTisTaxErrorType] (
  [fID] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_tTisTaxErrorType] PRIMARY KEY,
  [fType] smallint NOT NULL CONSTRAINT [DF_tTisTaxErrorType_fType] DEFAULT (0),
  [fCaption] nvarchar(max) NOT NULL,
  [fDescription] nvarchar(max) NOT NULL,
  [fCreatedDateTime] datetime NOT NULL CONSTRAINT [DF_tTisTaxErrorType_fCreatedDateTime] DEFAULT (SYSDATETIME()),
  [fCode] nvarchar(max) NOT NULL
);'),
(5,N'tEntityComments',N'Application',N'CREATE TABLE [dbo].[tEntityComments] (
  [fID] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_tEntityComments] PRIMARY KEY,
  [fComment] nvarchar(max) NOT NULL,
  [fPersonUniqueID] uniqueidentifier NOT NULL,
  [fEntityUniqueID] uniqueidentifier NOT NULL,
  [fDeleted] bit NOT NULL,
  [fCreatedDate] datetime NOT NULL,
  [fCommentUniqueID] uniqueidentifier NOT NULL,
  [fSubject] nvarchar(max) NULL,
  [fConvertID] bigint NULL,
  [fEventDate] datetime NULL,
  [fIsSelfComment] bit NOT NULL CONSTRAINT [DF_tEntityComments_fIsSelfComment] DEFAULT (0),
  [fIP] nvarchar(max) NULL
);'),
(6,N'tSendInvoiceTaxTissLog',N'Application',N'CREATE TABLE [dbo].[tSendInvoiceTaxTissLog] (
  [fID] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_tSendInvoiceTaxTissLog] PRIMARY KEY,
  [fReferencedID] nvarchar(max) NOT NULL,
  [fInvoiceID] uniqueidentifier NOT NULL,
  [fLastSendDate] datetime NOT NULL,
  [fDeleted] bit NOT NULL,
  [fOrder] smallint NOT NULL,
  [fStatus] smallint NOT NULL,
  [fLogUID] uniqueidentifier NOT NULL,
  [fTaxID] nvarchar(max) NULL
);'),
(7,N'tErrorsOfLog',N'Application',N'CREATE TABLE [dbo].[tErrorsOfLog] (
  [fID] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_tErrorsOfLog] PRIMARY KEY,
  [fLogUID] uniqueidentifier NOT NULL,
  [fErrorType] bigint NOT NULL,
  [fCaption] nvarchar(max) NULL,
  [fErrorCode] nvarchar(max) NULL,
  [fSendLogUID] uniqueidentifier NULL,
  [fInvoiceId] nvarchar(100) NULL
);'),
(8,N'TaxGovermentInvoiceInfo',N'Application',N'CREATE TABLE [dbo].[TaxGovermentInvoiceInfo] (
  [TaxGovermentInvoiceInfoId] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_TaxGovermentInvoiceInfo] PRIMARY KEY,
  [InvoiceId] uniqueidentifier NOT NULL,
  [ReferenceNumber] nvarchar(100) NULL,
  [Status] nvarchar(50) NULL,
  [InvoiceUniqueId] nvarchar(50) NULL,
  [UId] nvarchar(100) NULL,
  [SendDate] datetime NULL CONSTRAINT [DF_TaxGovermentInvoiceInfo_SendDate] DEFAULT (GETDATE()),
  [IsReturn] bit NULL,
  [Done] bit NULL
);'),
(9,N'TaxGovermentInvoiceFinal',N'Application',N'CREATE TABLE [dbo].[TaxGovermentInvoiceFinal] (
  [Id] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_TaxGovermentInvoiceFinal] PRIMARY KEY,
  [InvoiceId] nvarchar(50) NOT NULL,
  [LastStatus] nvarchar(50) NULL,
  [Done] bit NULL,
  [TaxId] nvarchar(50) NULL,
  [LastRefrenceId] nvarchar(50) NULL,
  [LastResponseCheckTime] datetime NULL CONSTRAINT [DF_TaxGovermentInvoiceFinal_LastResponseCheckTime] DEFAULT (GETDATE())
);'),
(10,N'TaxGovermentSendLog',N'Application',N'CREATE TABLE [dbo].[TaxGovermentSendLog] (
  [LogId] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_TaxGovermentSendLog] PRIMARY KEY,
  [Date] datetime NULL,
  [Status] nvarchar(50) NULL,
  [RefrenceId] nvarchar(100) NULL,
  [UId] nvarchar(100) NULL,
  [Json] nvarchar(max) NULL,
  [TaxGovermentInvoiceInfoId] nchar(10) NULL,
  [PacketType] nvarchar(50) NULL
);'),
(11,N'OmidInvoiceSubmission',N'Omid',N'CREATE TABLE [dbo].[OmidInvoiceSubmission] (
  [InvoiceId] uniqueidentifier NOT NULL CONSTRAINT [PK_OmidInvoiceSubmission] PRIMARY KEY,
  [State] nvarchar(20) NOT NULL,
  [RequestId] nvarchar(100) NULL,
  [TrackingId] nvarchar(100) NULL,
  [InvoiceNumber] nvarchar(100) NULL,
  [Fingerprint] nvarchar(100) NULL,
  [LastError] nvarchar(1000) NULL,
  [LastErrorStage] nvarchar(40) NULL,
  [LastInquiryResponseJson] nvarchar(max) NULL,
  [LastInquiryUtc] datetime2(3) NULL,
  [CreatedUtc] datetime2(3) NOT NULL CONSTRAINT [DF_OmidInvoiceSubmission_CreatedUtc] DEFAULT (SYSUTCDATETIME()),
  [UpdatedUtc] datetime2(3) NOT NULL CONSTRAINT [DF_OmidInvoiceSubmission_UpdatedUtc] DEFAULT (SYSUTCDATETIME())
);'),
(12,N'OmidApiAttemptLog',N'Omid',N'CREATE TABLE [dbo].[OmidApiAttemptLog] (
  [Id] bigint IDENTITY(1,1) NOT NULL CONSTRAINT [PK_OmidApiAttemptLog] PRIMARY KEY,
  [InvoiceId] uniqueidentifier NULL,
  [Operation] nvarchar(40) NOT NULL,
  [Endpoint] nvarchar(200) NOT NULL,
  [HttpStatusCode] int NULL,
  [Outcome] nvarchar(30) NOT NULL,
  [ErrorMessage] nvarchar(2000) NOT NULL,
  [CreatedUtc] datetime2(3) NOT NULL CONSTRAINT [DF_OmidApiAttemptLog_CreatedUtc] DEFAULT (SYSUTCDATETIME())
);'),
(13,N'TaxGovermentSettingInfo',N'Application',N'CREATE TABLE [dbo].[TaxGovermentSettingInfo] (
  [StoreId] int NOT NULL,
  [PrivateKey] nvarchar(max) NOT NULL,
  [ClientId] nvarchar(50) NULL,
  [PrivateKeyPath] nvarchar(500) NULL,
  [ResponseCheckerTimeInSec] int NULL,
  [Url] nvarchar(max) NULL,
  [Tins] nvarchar(50) NULL
);'),
(14,N'TaxGovermentInoiceDetailLog',N'Legacy',N'CREATE TABLE [dbo].[TaxGovermentInoiceDetailLog] (
  [Sstid] nvarchar(255) NULL,
  [Sstt] nvarchar(255) NULL,
  [Mu] varchar(50) NULL,
  [Am] decimal(19,3) NULL,
  [Fee] decimal(18,0) NULL,
  [Prdis] decimal(38,6) NULL,
  [Dis] decimal(20,3) NULL,
  [Adis] decimal(38,6) NULL,
  [Vra] decimal(18,0) NULL,
  [Vam] decimal(18,0) NULL,
  [Odt] varchar(50) NULL,
  [Odr] decimal(18,0) NULL,
  [Odam] decimal(18,0) NULL,
  [Olt] varchar(50) NULL,
  [Olr] decimal(18,0) NULL,
  [Olam] decimal(18,0) NULL,
  [Consfee] decimal(18,0) NULL,
  [Spro] decimal(18,0) NULL,
  [Bros] decimal(18,0) NULL,
  [Tcpbs] decimal(18,0) NULL,
  [Cop] decimal(38,6) NULL,
  [Vop] decimal(18,0) NULL,
  [Bsrn] varchar(1) NOT NULL,
  [Tsstam] decimal(38,6) NULL,
  [Nw] decimal(18,0) NULL,
  [Ssrv] decimal(18,0) NULL,
  [Sscv] decimal(18,0) NULL,
  [InvoiceId] uniqueidentifier NULL,
  [Date] datetime NULL CONSTRAINT [DF_TaxGovermentInoiceDetailLog_Date] DEFAULT (GETDATE())
);'),
(15,N'TaxGovermentInoiceHeaderLog',N'Legacy',N'CREATE TABLE [dbo].[TaxGovermentInoiceHeaderLog] (
  [InvoiceId] uniqueidentifier NOT NULL,
  [CreateDate] datetime NULL,
  [SaveDate] datetime NULL,
  [Inty] int NOT NULL,
  [Taxid] nvarchar(50) NULL,
  [Inno] nvarchar(50) NULL,
  [Inp] int NOT NULL,
  [Ins] int NULL,
  [Tins] varchar(50) NOT NULL,
  [Tob] int NOT NULL,
  [Bid] varchar(50) NOT NULL,
  [Tinb] varchar(50) NOT NULL,
  [Sbc] varchar(50) NOT NULL,
  [Bpc] varchar(50) NOT NULL,
  [Bbc] varchar(50) NOT NULL,
  [Ft] int NOT NULL,
  [Scln] varchar(50) NOT NULL,
  [Scc] varchar(50) NOT NULL,
  [Crn] varchar(50) NOT NULL,
  [Billid] varchar(50) NOT NULL,
  [Tprdis] decimal(18,0) NULL,
  [Tdis] decimal(18,0) NULL,
  [Tadis] decimal(18,0) NULL,
  [Tvam] decimal(18,0) NULL,
  [Todam] decimal(18,0) NULL,
  [Tbill] decimal(18,0) NULL,
  [Setm] int NOT NULL,
  [Cap] decimal(18,0) NULL,
  [Insp] decimal(18,0) NULL,
  [Tvop] decimal(18,0) NULL,
  [Tax17] decimal(18,0) NULL,
  [Cdcn] varchar(50) NOT NULL,
  [Cdcd] int NOT NULL,
  [Tonw] decimal(18,0) NULL,
  [Torv] decimal(18,0) NULL,
  [Tocv] decimal(18,0) NULL,
  [Date] datetime NULL CONSTRAINT [DF_TaxGovermentInoiceHeaderLog_Date] DEFAULT (GETDATE())
);');
DECLARE @Columns TABLE
(TableName sysname,Name sysname,SqlType nvarchar(128),BaseType sysname,MaxBytes int NULL,
 PrecisionValue int NULL,ScaleValue int NULL,IsNullable bit,IsIdentity bit,IsPrimaryKey bit,
 DefaultExpression nvarchar(300) NULL,CollationName sysname NULL);
INSERT @Columns VALUES
(N'TaxConfiguration',N'SettingKey',N'nvarchar(128)',N'nvarchar',256,NULL,NULL,0,0,1,NULL,N'Latin1_General_100_BIN2'),
(N'TaxConfiguration',N'SettingValue',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxConfiguration',N'SettingType',N'nvarchar(16)',N'nvarchar',32,NULL,NULL,0,0,0,N'N''Public''',NULL),
(N'TaxHistory',N'InvoiceId',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxHistory',N'StoreName',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxHistory',N'CustomerName',N'nvarchar(152)',N'nvarchar',304,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxHistory',N'InvoiceNumberSt',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxHistory',N'TotalPrice',N'decimal(38,0)',N'decimal',NULL,38,0,1,0,0,NULL,NULL),
(N'TaxHistory',N'TotalDiscount',N'decimal(38,0)',N'decimal',NULL,38,0,1,0,0,NULL,NULL),
(N'TaxHistory',N'TotalTax',N'decimal(38,0)',N'decimal',NULL,38,0,1,0,0,NULL,NULL),
(N'TaxHistory',N'NetPrice',N'decimal(38,0)',N'decimal',NULL,38,0,1,0,0,NULL,NULL),
(N'TaxHistory',N'BusinessDate',N'date',N'date',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxHistory',N'StoreID',N'int',N'int',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxHistory',N'fID',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'tTaxHistoryStateParallel',N'fID',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'tTaxHistoryStateParallel',N'fInvoiceID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tTaxHistoryStateParallel',N'fSendState',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tTaxHistoryStateParallel',N'fListOfErrorCode',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'tTaxHistoryStateParallel',N'fListOfErrorCaption',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'tTaxHistoryStateParallel',N'ReferenceNumber',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'tTaxHistoryStateParallel',N'fLastSendDate',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'tTaxHistoryStateParallel',N'fTaxID',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'tTisTaxErrorType',N'fID',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'tTisTaxErrorType',N'fType',N'smallint',N'smallint',NULL,NULL,NULL,0,0,0,N'0',NULL),
(N'tTisTaxErrorType',N'fCaption',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'tTisTaxErrorType',N'fDescription',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'tTisTaxErrorType',N'fCreatedDateTime',N'datetime',N'datetime',NULL,NULL,NULL,0,0,0,N'SYSDATETIME()',NULL),
(N'tTisTaxErrorType',N'fCode',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'tEntityComments',N'fID',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'tEntityComments',N'fComment',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'tEntityComments',N'fPersonUniqueID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tEntityComments',N'fEntityUniqueID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tEntityComments',N'fDeleted',N'bit',N'bit',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tEntityComments',N'fCreatedDate',N'datetime',N'datetime',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tEntityComments',N'fCommentUniqueID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tEntityComments',N'fSubject',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'tEntityComments',N'fConvertID',N'bigint',N'bigint',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'tEntityComments',N'fEventDate',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'tEntityComments',N'fIsSelfComment',N'bit',N'bit',NULL,NULL,NULL,0,0,0,N'0',NULL),
(N'tEntityComments',N'fIP',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fID',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fReferencedID',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fInvoiceID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fLastSendDate',N'datetime',N'datetime',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fDeleted',N'bit',N'bit',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fOrder',N'smallint',N'smallint',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fStatus',N'smallint',N'smallint',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fLogUID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tSendInvoiceTaxTissLog',N'fTaxID',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'tErrorsOfLog',N'fID',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'tErrorsOfLog',N'fLogUID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tErrorsOfLog',N'fErrorType',N'bigint',N'bigint',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'tErrorsOfLog',N'fCaption',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'tErrorsOfLog',N'fErrorCode',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'tErrorsOfLog',N'fSendLogUID',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'tErrorsOfLog',N'fInvoiceId',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'TaxGovermentInvoiceInfoId',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'InvoiceId',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'ReferenceNumber',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'Status',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'InvoiceUniqueId',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'UId',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'SendDate',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,N'GETDATE()',NULL),
(N'TaxGovermentInvoiceInfo',N'IsReturn',N'bit',N'bit',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceInfo',N'Done',N'bit',N'bit',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceFinal',N'Id',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'TaxGovermentInvoiceFinal',N'InvoiceId',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInvoiceFinal',N'LastStatus',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceFinal',N'Done',N'bit',N'bit',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceFinal',N'TaxId',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceFinal',N'LastRefrenceId',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInvoiceFinal',N'LastResponseCheckTime',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,N'GETDATE()',NULL),
(N'TaxGovermentSendLog',N'LogId',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'TaxGovermentSendLog',N'Date',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSendLog',N'Status',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSendLog',N'RefrenceId',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSendLog',N'UId',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSendLog',N'Json',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSendLog',N'TaxGovermentInvoiceInfoId',N'nchar(10)',N'nchar',20,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSendLog',N'PacketType',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'InvoiceId',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,1,NULL,NULL),
(N'OmidInvoiceSubmission',N'State',N'nvarchar(20)',N'nvarchar',40,NULL,NULL,0,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'RequestId',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'TrackingId',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'InvoiceNumber',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'Fingerprint',N'nvarchar(100)',N'nvarchar',200,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'LastError',N'nvarchar(1000)',N'nvarchar',2000,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'LastErrorStage',N'nvarchar(40)',N'nvarchar',80,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'LastInquiryResponseJson',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'LastInquiryUtc',N'datetime2(3)',N'datetime2',NULL,NULL,3,1,0,0,NULL,NULL),
(N'OmidInvoiceSubmission',N'CreatedUtc',N'datetime2(3)',N'datetime2',NULL,NULL,3,0,0,0,N'SYSUTCDATETIME()',NULL),
(N'OmidInvoiceSubmission',N'UpdatedUtc',N'datetime2(3)',N'datetime2',NULL,NULL,3,0,0,0,N'SYSUTCDATETIME()',NULL),
(N'OmidApiAttemptLog',N'Id',N'bigint',N'bigint',NULL,NULL,NULL,0,1,1,NULL,NULL),
(N'OmidApiAttemptLog',N'InvoiceId',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidApiAttemptLog',N'Operation',N'nvarchar(40)',N'nvarchar',80,NULL,NULL,0,0,0,NULL,NULL),
(N'OmidApiAttemptLog',N'Endpoint',N'nvarchar(200)',N'nvarchar',400,NULL,NULL,0,0,0,NULL,NULL),
(N'OmidApiAttemptLog',N'HttpStatusCode',N'int',N'int',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'OmidApiAttemptLog',N'Outcome',N'nvarchar(30)',N'nvarchar',60,NULL,NULL,0,0,0,NULL,NULL),
(N'OmidApiAttemptLog',N'ErrorMessage',N'nvarchar(2000)',N'nvarchar',4000,NULL,NULL,0,0,0,NULL,NULL),
(N'OmidApiAttemptLog',N'CreatedUtc',N'datetime2(3)',N'datetime2',NULL,NULL,3,0,0,0,N'SYSUTCDATETIME()',NULL),
(N'TaxGovermentSettingInfo',N'StoreId',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentSettingInfo',N'PrivateKey',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentSettingInfo',N'ClientId',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSettingInfo',N'PrivateKeyPath',N'nvarchar(500)',N'nvarchar',1000,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSettingInfo',N'ResponseCheckerTimeInSec',N'int',N'int',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSettingInfo',N'Url',N'nvarchar(max)',N'nvarchar',-1,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentSettingInfo',N'Tins',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Sstid',N'nvarchar(255)',N'nvarchar',510,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Sstt',N'nvarchar(255)',N'nvarchar',510,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Mu',N'varchar(50)',N'varchar',50,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Am',N'decimal(19,3)',N'decimal',NULL,19,3,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Fee',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Prdis',N'decimal(38,6)',N'decimal',NULL,38,6,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Dis',N'decimal(20,3)',N'decimal',NULL,20,3,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Adis',N'decimal(38,6)',N'decimal',NULL,38,6,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Vra',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Vam',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Odt',N'varchar(50)',N'varchar',50,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Odr',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Odam',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Olt',N'varchar(50)',N'varchar',50,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Olr',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Olam',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Consfee',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Spro',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Bros',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Tcpbs',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Cop',N'decimal(38,6)',N'decimal',NULL,38,6,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Vop',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Bsrn',N'varchar(1)',N'varchar',1,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Tsstam',N'decimal(38,6)',N'decimal',NULL,38,6,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Nw',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Ssrv',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Sscv',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'InvoiceId',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceDetailLog',N'Date',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,N'GETDATE()',NULL),
(N'TaxGovermentInoiceHeaderLog',N'InvoiceId',N'uniqueidentifier',N'uniqueidentifier',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'CreateDate',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'SaveDate',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Inty',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Taxid',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Inno',N'nvarchar(50)',N'nvarchar',100,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Inp',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Ins',N'int',N'int',NULL,NULL,NULL,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tins',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tob',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Bid',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tinb',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Sbc',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Bpc',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Bbc',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Ft',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Scln',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Scc',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Crn',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Billid',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tprdis',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tdis',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tadis',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tvam',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Todam',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tbill',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Setm',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Cap',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Insp',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tvop',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tax17',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Cdcn',N'varchar(50)',N'varchar',50,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Cdcd',N'int',N'int',NULL,NULL,NULL,0,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tonw',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Torv',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Tocv',N'decimal(18,0)',N'decimal',NULL,18,0,1,0,0,NULL,NULL),
(N'TaxGovermentInoiceHeaderLog',N'Date',N'datetime',N'datetime',NULL,NULL,NULL,1,0,0,N'GETDATE()',NULL);
DECLARE @External TABLE(Name sysname,ColumnName sysname);
INSERT @External VALUES
(N'Store',N'StoreID'),
(N'Store',N'Name'),
(N'Store',N'StatusID'),
(N'Store',N'TypeID'),
(N'Store',N'ParentID'),
(N'SaleInvoice',N'InvoiceID'),
(N'SaleInvoice',N'InvoiceDate'),
(N'SaleInvoice',N'CustomerID'),
(N'SaleInvoice',N'ExpectedAmount'),
(N'SaleInvoice',N'InvoiceTypeID'),
(N'SaleInvoice',N'BusinessDate'),
(N'SaleInvoice',N'InvoiceNumber'),
(N'SaleInvoice',N'BookerStoreID'),
(N'SaleInvoice',N'BookerWorkstationID'),
(N'SaleInvoiceCustomField',N'InvoiceID'),
(N'SaleInvoiceCustomField',N'TaxInnoNumber'),
(N'SaleInvoiceCustomField',N'IrtaxID'),
(N'SaleInvoiceCustomField',N'BookerWorkstationID'),
(N'StockDocument',N'DocumentID'),
(N'StockDocument',N'DocumentDate'),
(N'SaleInvoiceLineItem',N'InvoiceID'),
(N'SaleInvoiceLineItem',N'LineItemID'),
(N'SaleInvoiceLineItem',N'ItemID'),
(N'SaleInvoiceLineItem',N'ManualDiscount'),
(N'SaleInvoiceLineItem',N'PriceAmount'),
(N'SaleInvoiceLineItem',N'Quantity'),
(N'SaleInvoiceLineItem',N'BonusQuantity'),
(N'SaleInvoiceLineItem',N'DiscountAmount'),
(N'SaleInvoiceLineItem',N'InvoiceDiscount'),
(N'SaleInvoiceLineItem',N'IsPriceWithTax'),
(N'SaleInvoiceLineItem',N'TypeID'),
(N'Item',N'ItemID'),
(N'Item',N'Name'),
(N'ItemCustomField',N'ItemID'),
(N'ItemCustomField',N'CommodityID'),
(N'Department',N'DepartmentID'),
(N'Department',N'TaxAmount'),
(N'Department',N'TollAmount'),
(N'ItemDepartmentAssignmentView',N'ItemID'),
(N'ItemDepartmentAssignmentView',N'DepartmentID'),
(N'ItemDepartmentAssignmentView',N'TypeID'),
(N'CustomerView',N'CustomerID'),
(N'CustomerView',N'LanguageID'),
(N'CustomerView',N'CustomerName'),
(N'CustomerView',N'IsIndividual');
DECLARE @Modules TABLE(InstallOrder int,Name sysname PRIMARY KEY,Kind char(1),Scope nvarchar(20),
 ArgumentCount int NULL,Sql nvarchar(max),Source nvarchar(300));
INSERT @Modules VALUES
(1,N'UV_TaxInfo_BulkSale',N'V',N'Application',NULL,N'CREATE VIEW   [dbo].[UV_TaxInfo_BulkSale]       
   AS           
  
   WITH     
      Cte_Irtaxid AS           
    (          
            
     SELECT   
     SD.DocumentID   
   , SD.DocumentDate       
   , ( REPLACE ( SD.DocumentCode  , ''-'', '''' )  )  AS CreateIrtaxid             
      
      FROM StockDocument SD   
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
          
     , tins = __SELLER_SQL_LITERAL__--  شناسه ملی فروشنده      --NeedChange     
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
          
 
 , SD.DocumentCode AS DocumentCode
/*----------------------------------------------------------------------------------------------------------*/          
          
 FROM StockDocument SD   WITH (NOLOCK)        
 INNER JOIN StockDocumentLineItem  SDLI  
  ON  SD.DocumentID  = SDLI.DocumentID  
 LEFT JOIN ThirdPartyView TPV  
  ON TPV.ThirdPartyID = SD.ThirdPartyID   
  AND TPV.LanguageID = 314   
 LEFT JOIN CustomerView CV   
  ON CV.CustomerID = TPV.CustomerID   
  AND CV.LanguageID = 314   
 LEFT JOIN SupplierView SV   
  ON SV.SupplierID = TPV.SupplierID   
  AND SV.LanguageID =314   
 LEFT JOIN EmployeeView EV  
  ON EV.EmployeeID = TPV.EmployeeID   
  AND EV.LanguageID =314   
 INNER JOIN ItemDepartmentAssignmentView IDA_Type_3  
  ON IDA_Type_3.ItemID = SDLI.ItemID  
  AND IDA_Type_3.TypeID = 3   
 INNER JOIN Item I      WITH (NOLOCK)            
  ON I.ItemID = SDLI.ItemID          
 INNER JOIN ItemCustomField ICF   WITH (NOLOCK)        
  ON ICF.ItemID = I.ItemID                                
 LEFT JOIN SaleInvoiceTaxReference TR        
  ON  SD.BookerStoreID = TR.BookerStoreID        
  AND SD.BookerWorkstationID = TR.BookerWorkstationID        
  AND SD.DocumentID = TR.InvoiceID        
   WHERE SD.StatusID = 246   
 AND SD.DocumentTypeID IN (395,397  )',N'Script/UV_TaxInfo_BulkSale.sql + DocumentCode projection'),
(2,N'vw_TaxGovermentInvoiceHeaderForShow',N'V',N'Application',NULL,N'CREATE VIEW dbo.vw_TaxGovermentInvoiceHeaderForShow AS
            SELECT TH.InvoiceId, TH.StoreName, TH.CustomerName, TH.InvoiceNumberSt,
                TH.TotalPrice, TH.TotalDiscount, TH.TotalTax, TH.NetPrice,
                TH.BusinessDate AS CreateDate, SF.TaxInnoNumber AS InvoiceDescription,
                TH.StoreID, ST.fSendState, ST.fListOfErrorCode, ST.fListOfErrorCaption,
                ST.ReferenceNumber AS fTaxHistoryReferenceNumber, ST.fLastSendDate,
                TH.fID, SF.BookerWorkstationID, ST.fTaxID, SI.InvoiceDate
            FROM dbo.TaxHistory TH
            LEFT JOIN dbo.tTaxHistoryStateParallel ST ON TH.InvoiceId = ST.fInvoiceID
            LEFT JOIN dbo.SaleInvoiceCustomField SF ON SF.InvoiceID = TH.InvoiceId
            LEFT JOIN dbo.SaleInvoice SI ON SI.InvoiceID = TH.InvoiceId',N'TaxWebAppCore8/BI/Omid/OmidSetupCatalog.cs'),
(3,N'vwTaxHistory',N'V',N'Application',NULL,N'CREATE VIEW dbo.vwTaxHistory AS
SELECT TH.InvoiceId,TH.StoreName,TH.CustomerName,TH.InvoiceNumberSt,TH.TotalPrice,
 TH.TotalDiscount,TH.TotalTax,TH.NetPrice,TH.BusinessDate,TH.StoreID,
 ST.fSendState,ST.fListOfErrorCode,ST.fListOfErrorCaption,ST.ReferenceNumber,
 ST.fLastSendDate,CONVERT(nvarchar(100),ST.fInvoiceID) AS fInvoiceID,TH.fID,ST.fTaxID
FROM dbo.TaxHistory TH LEFT JOIN dbo.tTaxHistoryStateParallel ST ON ST.fInvoiceID=TH.InvoiceId;',N'vwTaxHistory-8.sql + current model columns and string fInvoiceID'),
(4,N'vwTaxSendHistory',N'V',N'Application',NULL,N'CREATE VIEW dbo.vwTaxSendHistory AS
SELECT E.fID,E.fLogUID,E.fErrorType,E.fCaption,E.fErrorCode,L.fReferencedID,
 CONVERT(nvarchar(100),L.fInvoiceID) AS fInvoiceID,L.fLastSendDate,L.fDeleted,
 L.fOrder,L.fStatus,H.StoreName,H.CustomerName,H.InvoiceNumberSt,H.TotalPrice,
 H.TotalDiscount,H.TotalTax,H.NetPrice,H.BusinessDate,H.StoreID,H.InvoiceId,
 E.fSendLogUID,L.fTaxID
FROM dbo.tSendInvoiceTaxTissLog L
LEFT JOIN dbo.TaxHistory H ON L.fInvoiceID=H.InvoiceId
RIGHT JOIN dbo.tErrorsOfLog E ON L.fLogUID=E.fLogUID
LEFT JOIN dbo.tTisTaxErrorType T ON E.fErrorType=T.fID;',N'vwTaxSendHistory-7.sql + current model columns and string fInvoiceID'),
(5,N'Usp_TaxCartable_DetailInfo',N'P',N'Application',3,N'CREATE PROCEDURE [dbo].[Usp_TaxCartable_DetailInfo]  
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
		SET @InvocieDate  = ( SELECT  TOP 1 InvoiceDate  FROM SaleInvoice WHERE InvoiceID = @InvoiceId  )	
		SET @InvocieDate  = (SELECT  TOP 1  FORMAT(CONVERT(DATETIME,  InvoiceDate  ), ''yyyy-MM-ddTHH:mm:ssZ'') FROM SaleInvoice WHERE InvoiceID = @InvoiceId  )  	
		SET @DocumentDate = ( SELECT  TOP 1 DocumentDate FROM StockDocument WHERE DocumentID = @InvoiceId   )

SET @CalcTissInvoiceDate  = (SELECT  TOP 1    DATEADD ( HOUR   ,-3 , InvoiceDate )    FROM SaleInvoice WHERE InvoiceID = @InvoiceId  )  		
		SET  @TissInvoiceDate  = ( CONVERT (NVARCHAR(500 ),  CONVERT(bigint,( DATEDIFF(SECOND, ''1970-01-01'',   DATEADD( MINUTE ,      -30 , @CalcTissInvoiceDate	)	   )) )*1000  )   )  	


		SET @CalcTissDocmentDate  = (SELECT  TOP 1    DATEADD ( HOUR ,  -3 , DocumentDate )    FROM StockDocument WHERE DocumentID = @InvoiceId  ) 		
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
		
		  
		 FROM SaleInvoice SI  WITH (NOLOCK )  
		  INNER JOIN SaleInvoiceLineItem SILI WITH (NOLOCK )  
			    ON SI.InvoiceID = SILI.InvoiceID  
		
		  INNER JOIN ItemDepartmentAssignmentView IDA_3  
		   ON IDA_3.ItemID = SILI.ItemID   
		   AND IDA_3.TypeID = 3   
		
		  INNER JOIN Department D_3    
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
        
     , tins = __SELLER_SQL_LITERAL__--  شناسه ملی فروشنده      --NeedChange   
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
   
	, Ver = ''3.0.0.0''
        
 /*----------------------------------------------------------------------------------------------------------*/        
        
 FROM SaleInvoice SI   WITH (NOLOCK)         

	INNER JOIN #DetailInfo TI  
		ON  TI.InvoiceID = SI.InvoiceID 
		
	INNER JOIN Item I      WITH (NOLOCK)          
		ON I.ItemID = TI.ItemID  

	INNER JOIN ItemCustomField ICF   WITH (NOLOCK)      
			ON ICF.ItemID = I.ItemID   

	LEFT JOIN SaleInvoiceCustomField SCF  WITH (NOLOCK )  
		ON SCF.InvoiceID = SI.InvoiceID 
 
        
	LEFT JOIN CustomerView CV         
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
			
		
		FROM [UV_TaxInfo_BulkSale] TB
		WHERE   TB.DocumentID= @InvoiceID  					
			AND TB.BookerStoreID = @BookerStoreID
			AND TB.BookerWorkstationID = @BookerWorkstationID





				--SELECT *  FROM SaleInvoice WHERE InvoiceNumber =''2-19-3043945''',N'TaxWebAppCore8/Models/DBScript/Usp_TaxCartable_DetailInfo-10.sql'),
(6,N'TaxGovermentSaveInvoiceInsert',N'P',N'Application',5,N'CREATE PROCEDURE [dbo].[TaxGovermentSaveInvoiceInsert]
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
END',N'GenerateModel.sql'),
(7,N'TaxGovermentInvoiceFinalInsertUpdate',N'P',N'Application',6,N'CREATE PROCEDURE [dbo].[TaxGovermentInvoiceFinalInsertUpdate]
    @InvoiceId NVARCHAR(50),
    @LastStatus NVARCHAR(100),
    @Done BIT,
    @TaxId NVARCHAR(100),
    @LastRefrenceId NVARCHAR(50),
	@Cancel bit = 0
AS
BEGIN

    SET NOCOUNT ON;
	IF @Cancel = 1
	Begin
		Delete From [dbo].[TaxGovermentInvoiceFinal] WHere InvoiceId = @InvoiceId + ''#R''
		INSERT INTO [dbo].[TaxGovermentInvoiceFinal]
            (
                InvoiceId,
                LastStatus,
                Done,
                TaxId,
                LastRefrenceId,
                LastResponseCheckTime
            )
            SELECT @InvoiceId + ''#R'',
                   ''Cancel'',
                   @Done,
                   @TaxId,
                   @LastRefrenceId,
                   GETDATE();
			UPDATE [dbo].[TaxGovermentInvoiceFinal]
					SET LastStatus = ''Cancel'',
						Done = @Done,
						LastRefrenceId = @LastRefrenceId,
						LastResponseCheckTime = GETDATE()
					WHERE InvoiceId = @InvoiceId;
	End
	Else
	Begin
		IF @InvoiceId IS NULL
       OR @InvoiceId = ''''
       OR LEN(@InvoiceId) = 0
    BEGIN
		PRINT''InvoiceId IS NULL''
        UPDATE [dbo].[TaxGovermentInvoiceFinal]
        SET LastStatus = @LastStatus,
            Done = @Done,
            LastRefrenceId = @LastRefrenceId,
			LastResponseCheckTime = GETDATE()
        WHERE LastRefrenceId = @LastRefrenceId;
    END;
    ELSE
    BEGIN
        IF NOT EXISTS
        (
            SELECT InvoiceId
            FROM [dbo].[TaxGovermentInvoiceFinal]
            WHERE InvoiceId = @InvoiceId
        )
        BEGIN
            PRINT ''Insert'';
            INSERT INTO [dbo].[TaxGovermentInvoiceFinal]
            (
                InvoiceId,
                LastStatus,
                Done,
                TaxId,
                LastRefrenceId,
                LastResponseCheckTime
            )
            SELECT @InvoiceId,
                   @LastStatus,
                   @Done,
                   @TaxId,
                   @LastRefrenceId,
                   GETDATE();
        END;
        ELSE
            PRINT ''Update'';
        UPDATE [dbo].[TaxGovermentInvoiceFinal]
        SET LastStatus = @LastStatus,
            Done = @Done,
            LastRefrenceId = @LastRefrenceId,
            TaxId = @TaxId,
            LastResponseCheckTime = GETDATE()
        WHERE InvoiceId = @InvoiceId;
    END;
	ENd
END;',N'GenerateModel.sql'),
(8,N'TaxGovermentSaveInvoiceLogInsert',N'P',N'Application',5,N'CREATE PROCEDURE [dbo].[TaxGovermentSaveInvoiceLogInsert]
@ReferenceNumber NVARCHAR(100),@Status NVARCHAR(50),@UId NVARCHAR(100),@Data NVARCHAR(MAX),@PacketType NVARCHAR(50)
AS
BEGIN
	SET NOCOUNT ON;

	DECLARE @TaxGovermentInvoiceInfoId BIGINT;
	SELECT @TaxGovermentInvoiceInfoId = TaxGovermentInvoiceInfoId FROM [dbo].[TaxGovermentInvoiceInfo] WHERE ReferenceNumber = @ReferenceNumber;

	INSERT INTO [dbo].[TaxGovermentSendLog](TaxGovermentInvoiceInfoId,RefrenceId,[Status],[UId],[Date],Json,PacketType)
		SELECT @TaxGovermentInvoiceInfoId,@ReferenceNumber,@Status,@UId,GETDATE(),@Data,@PacketType
END',N'GenerateModel.sql'),
(9,N'TaxGovermentLastRefrenceId',N'P',N'Application',0,N'CREATE PROCEDURE [dbo].[TaxGovermentLastRefrenceId]
AS
BEGIN
    DECLARE @time INT = 180;
    SELECT @time = ISNULL(ResponseCheckerTimeInSec, 180)
    FROM dbo.TaxGovermentSettingInfo;

    SELECT TOP 1
           LastRefrenceId
    FROM dbo.TaxGovermentInvoiceFinal
    WHERE LOWER(LastStatus) IN ( ''pending'', ''sent'' )
          AND
          (
              DATEADD(SECOND, @time, LastResponseCheckTime) < GETDATE()
              OR LastResponseCheckTime IS NULL
          ) 
END;',N'GenerateModel.sql'),
(10,N'TaxGovermentGetInvoiceDetailForSend',N'P',N'Legacy',2,N'CREATE PROCEDURE [dbo].[TaxGovermentGetInvoiceDetailForSend]
(
    @InvoiceID NVARCHAR(50) = '''',
    @IsReturn BIT = 0
)
AS
BEGIN

    DECLARE @Fee DECIMAL(18, 0),
            @DiscountP INT,
            @PriceAfterDiscount DECIMAL(18, 0),
            @Qty DECIMAL(18, 3);

    SELECT *
    INTO #tmpItems
    FROM dbo.SaleInvoiceLineItem
    WHERE InvoiceID = @InvoiceID;

    SELECT sili.InvoiceID,
           sili.LineItemID,
           DiscountPercent = ((sili.DiscountAmount + sili.ManualDiscount + sili.InvoiceDiscount)
                              / (PriceAmount * (Quantity + BonusQuantity))
                             ) * 100,
           Qty = (Quantity + BonusQuantity),
           Fee = (CASE
                      WHEN IsPriceWithTax = 1 THEN
                          PriceAmount - (PriceAmount * 0.09)
                      ELSE
                          PriceAmount
                  END
                 ),
           FullPrice = ((CASE
                             WHEN IsPriceWithTax = 1 THEN
                                 PriceAmount - (PriceAmount * 0.09)
                             ELSE
                                 PriceAmount
                         END
                        )
                       ) * ((Quantity + BonusQuantity))
    INTO #tmpCalcItems
    FROM dbo.SaleInvoiceLineItem sili
    WHERE InvoiceID = @InvoiceID;




    SELECT  Sstid = ICF.TaxBarcode,
           Sstt = ifmv.Name,
           Mu = (CASE
                     WHEN ifmv.UnitOfMeasureID = 248 THEN
                         N''1627''
                     ELSE
                         ''1627''
                 END
                ),
           Am = CI.Qty,                                                                      -- تعداد
           Fee = CONVERT(DECIMAL(18, 0), CI.Fee),                                            --- Fee,
           Prdis = CONVERT(DECIMAL(18, 0), CI.FullPrice),                                    --مبلغ قبل تخفیف
           Dis = CONVERT(DECIMAL(18, 0), ((CI.FullPrice * CI.DiscountPercent) / 100)),       --مبلغ تخفیف
           Adis = CONVERT(DECIMAL(18, 0), (CI.FullPrice) - ((CI.FullPrice * CI.DiscountPercent) / 100)), --مبلغ بعد از تخفیف
           Vra = CONVERT(   DECIMAL(18, 2),
                            (CASE
                                 WHEN sili.IsPriceWithTax = 1 THEN
                                     9--0.09
                                 ELSE
                                     0
                             END
                            )
                        ),                                                                   --نرخ مالیات بر ارزش افزوده
           Vam = 
		   CONVERT(   DECIMAL(18, 0),
                            (CASE
                                 WHEN sili.IsPriceWithTax = 1 THEN
                            (CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) * 0.09
                                 ELSE
                                     0
                             END
                            )
                        ),                                                                   --مبلغ مالیات بر ارزش افزوده                                                --sili.TaxAmount + sili.TollAmount,
                                                                                             --Tsstam = CASE
                                                                                             --             WHEN sili.IsPriceWithTax = 1 THEN
                                                                                             --((sili.Quantity + sili.BonusQuantity) * sili.PriceAmount) - sili.DiscountAmount - sili.InvoiceDiscount
                                                                                             --- sili.ManualDiscount - sili.RoundAmount
                                                                                             --             ELSE
                                                                                             --((sili.Quantity + sili.BonusQuantity) * sili.PriceAmount) - sili.DiscountAmount - sili.InvoiceDiscount
                                                                                             --- sili.ManualDiscount - sili.RoundAmount --+ sili.TaxAmount + sili.TollAmount 
                                                                                             --END,
           Odt = '''',
           Odr = CONVERT(DECIMAL, 0),
           Odam = CONVERT(DECIMAL, 0),
           Olt = '''',
           Olr = CONVERT(DECIMAL, 0),
           Olam = CONVERT(DECIMAL, 0),
           Consfee = CONVERT(DECIMAL, 0),
           Spro = CONVERT(DECIMAL, 0),
           Bros = CONVERT(DECIMAL, 0),
           Tcpbs = CONVERT(DECIMAL, 0),
           Cop = CONVERT(DECIMAL, 0),
                                                                                             --CONVERT(   DECIMAL(18, 0),
                                                                                             --                       (CASE
                                                                                             --                            WHEN sili.IsPriceWithTax = 1 THEN
                                                                                             --                       (CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) * 0.09
                                                                                             --                            ELSE
                                                                                             --                                0
                                                                                             --                        END
                                                                                             --                       )
                                                                                             --                   ),
                                                                                             --CASE
                                                                                             --               WHEN sili.IsPriceWithTax = 1 THEN
                                                                                             --     ((sili.Quantity + sili.BonusQuantity) * sili.PriceAmount) - sili.TaxAmount - sili.TollAmount
                                                                                             --     - sili.DiscountAmount - sili.InvoiceDiscount - sili.ManualDiscount - sili.RoundAmount
                                                                                             --               ELSE
                                                                                             --     ((sili.Quantity + sili.BonusQuantity) * sili.PriceAmount) - sili.DiscountAmount - sili.InvoiceDiscount
                                                                                             --     - sili.ManualDiscount - sili.RoundAmount
                                                                                             --           END + (sili.TaxAmount + sili.TollAmount),                                                       --سهم نقدی از پرداخت
           Vop = CONVERT(DECIMAL(18, 0),0),--CONVERT(DECIMAL, 0),
           --CONVERT(   DECIMAL(18, 0),
           --           (CASE
           --                WHEN sili.IsPriceWithTax = 1 THEN
           --           (CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) * 0.09
           --                ELSE
           --                    0
           --            END
           --           )
           --       ),                                                                         --سهم ارزش افزوده از پرداخت                                                --sili.TaxAmount + sili.TollAmount,
           Bsrn = ''0'',
           Tsstam = 
		   CONVERT(
                               DECIMAL(18, 0),
                               (CASE
                                    WHEN sili.IsPriceWithTax = 1 THEN
                               ((CI.FullPrice) - ((CI.FullPrice * CI.DiscountPercent) / 100))
                               + ((CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) * 0.09)
                                    ELSE
                               ((CI.FullPrice) - ((CI.FullPrice * CI.DiscountPercent) / 100))
                                END
                               )
                           ),                                                                --مبلغ کل کالا و خدمات
           Nw = CONVERT(DECIMAL, 0),
           Ssrv = CONVERT(DECIMAL, 0),
           Sscv = CONVERT(DECIMAL, 0),
           si.InvoiceID,
           GETDATE() [Date]
    INTO #tmp
    FROM dbo.SaleInvoice AS si
        INNER JOIN dbo.SaleInvoiceLineItem AS sili
            ON si.InvoiceID = sili.InvoiceID
        INNER JOIN dbo.ItemForMobileView AS ifmv
            ON sili.ItemID = ifmv.ItemID
               AND ifmv.LanguageID = 314
		inner Join ItemCustomField ICF On Ifmv.itemId = ICF.ItemId
        INNER JOIN #tmpCalcItems CI
            ON sili.InvoiceID = CI.InvoiceID
               AND sili.LineItemID = CI.LineItemID
        LEFT JOIN dbo.Calendar AS c
            ON c.BusinessDate = si.BusinessDate
               AND c.LanguageID = 314
        LEFT JOIN dbo.CustomerView AS cv
            ON cv.CustomerID = si.CustomerID
               AND cv.LanguageID = 314
    WHERE si.InvoiceTypeID IS NULL
          AND si.InvoiceID = @InvoiceID
          AND sili.TypeID = (CASE
                                 WHEN @IsReturn = 1 THEN
                                     303
                                 ELSE
                                     302
                             END
                            );

    INSERT INTO TaxGovermentInoiceDetailLog
    SELECT *
    FROM #tmp;
    SELECT *
    FROM #tmp;
    DROP TABLE #tmp;

END;',N'GenerateModel.sql'),
(11,N'TaxGovermentGetInvoiceHeaderForSend',N'P',N'Legacy',2,N'CREATE PROCEDURE [dbo].[TaxGovermentGetInvoiceHeaderForSend]
    @InvoiceType SMALLINT = 1,
    @InvoiceId NVARCHAR(50) = ''''
AS
BEGIN
    --@InvoiceType {1 main 2 edit 3 cancel 4 return}
    DECLARE @refReturnTransID NVARCHAR(50) = '''',
            @TaxID NVARCHAR(50) = '''',
            @IsReturn BIT = 0;

    IF @InvoiceType = 3
    BEGIN

        SELECT @refReturnTransID = ReferenceNumber,
               @TaxID = InvoiceUniqueId
        FROM dbo.TaxGovermentInvoiceInfo
        WHERE InvoiceId = @InvoiceId;

    END;



    IF (@InvoiceType <> 3)
    BEGIN
        SELECT TOP 1
            @InvoiceId = si.InvoiceID,
            @IsReturn = 0
			--(CASE
   --                          WHEN sili.TypeID = 302 THEN
   --                              0
   --                          ELSE
   --                              1
   --                      END
   --                     )
        FROM dbo.SaleInvoice AS si
            --INNER JOIN (Select InvoiceID, From dbo.SaleInvoiceLineItem Group By InvoiceID Having Count(TypeId)) AS sili
            --    ON si.InvoiceID = sili.InvoiceID
            --INNER JOIN dbo.ItemForMobileView AS ifmv
            --    ON sili.ItemID = ifmv.ItemID
            --       AND ifmv.LanguageID = 314
            --LEFT JOIN dbo.Calendar AS c
            --    ON c.BusinessDate = si.BusinessDate
            --       AND c.LanguageID = 314
            --LEFT JOIN dbo.CustomerView AS cv
            --    ON cv.CustomerID = si.CustomerID
            --       AND cv.LanguageID = 314
			LEFT JOIN dbo.TaxGovermentInvoiceFinal TGov
                ON TGov.InvoiceId = si.InvoiceID
        WHERE si.InvoiceID Not In (Select InvoiceID From dbo.SaleInvoiceLineItem Where TypeId = 303)
		And si.InvoiceID Not In (Select InvoiceID From dbo.SaleInvoiceLineItem SLi Inner join 
			itemcustomfield ICF On SLI.ItemId = ICF.ItemId Where TaxBarcode Is Null)
		ANd
		 si.InvoiceTypeID IS NULL
              AND
              (
                  si.InvoiceID = (CASE
                                      WHEN @InvoiceType = 3 THEN
                                          @InvoiceId
                                      ELSE
                                          ''00000000-0000-0000-0000-000000000000''
                                  END
                                 )
                  OR @InvoiceType <> 3
              )
              --AND
              --(
              --    TGov.InvoiceId IS NULL
              --    OR ISNULL(TGov.ReferenceNumber, '''') = ''''
              --    OR @InvoiceType = 3

              --)
			  AND
              (
                  TGov.InvoiceId IS NULL
                  OR TGov.Done = 0
              ) AND si.InvoiceID <> ''74D55B1F-4E24-99EB-501B-B7CBA25E21A5'' AND ISNULL(TGov.LastStatus,'''') <> ''PENDING'' AND ISNULL(TGov.LastStatus,'''') <> ''SUCCESS''
              --AND si.InvoiceID = ''616F6671-B073-4F6D-B30E-00010A6C9C93''
			  AND si.InvoiceDate >= CONVERT(date,getdate()) 
        ORDER BY si.InvoiceDate;

    END;
    --SELECT @InvoiceId,
    --@IsReturn;
    IF (LEN(@InvoiceId) = 0 OR @InvoiceId IS NULL)
        SET @InvoiceId = ''00000000-0000-0000-0000-000000000000'';

    SELECT sili.InvoiceID,
           sili.LineItemID,
           DiscountPercent = ((sili.DiscountAmount + sili.ManualDiscount + sili.InvoiceDiscount)
                              / (PriceAmount * (Quantity + BonusQuantity))
                             ) * 100,
           Qty = (Quantity + BonusQuantity),
           Fee = (CASE
                      WHEN IsPriceWithTax = 1 THEN
                          PriceAmount - (PriceAmount * 0.09)
                      ELSE
                          PriceAmount
                  END
                 ),
           FullPrice = ((CASE
                             WHEN IsPriceWithTax = 1 THEN
                                 PriceAmount - (PriceAmount * 0.09)
                             ELSE
                                 PriceAmount
                         END
                        )
                       ) * ((Quantity + BonusQuantity))
    INTO #tmpCalcItems
    FROM dbo.SaleInvoiceLineItem sili
    WHERE InvoiceID = @InvoiceId;

    SELECT TOP 1
        InvoiceId = si.InvoiceID,
        CreateDate = si.InvoiceDate,
        SaveDate = si.InvoiceDate,
        Inty = 2,                                                                                  --Type{1 - 2 - 3}
        Taxid = (CASE
                   WHEN @InvoiceType = 3 THEN
                       @InvoiceType
                   ELSE NULL End),
        Inno = Left(si.InvoiceNumber,10),                                                                   -- si.InvoiceID,
        --Irtaxid = @refReturnTransID,
        Inp = 1,                                                                                   -- Pattern {1 sale 2 currency 3 gold 4 partner 5 service payroll 6 airplane}
        Ins = (CASE
                   WHEN @InvoiceType = 3 THEN
                       @InvoiceType
                   ELSE
        (CASE
             WHEN @IsReturn = 1 THEN
                 4
             ELSE
                 1
         END
        )
               END
              ),                                                                                   -- subject {1 main 2 edit 3 cancel 4 return}
        tins = __SELLER_SQL_LITERAL__,                                                                      -- seller eco num
        Tob = 1,                                                                                   -- buyer type {1 haghighi 2 hoghoghi 3 madani 4 Atba 5 MasrafKonande}
        --Bid = ''0'',
        --Tinb = '''',
        --Sbc = ''0'',
        --Bpc = ''0'',
        --Bbc = ''0'',
        --Ft = 0,
        --Bpn = '''',
        --Scln = ''0'',
        --Scc = ''0'',
        --Crn = ''0'',
        --Billid = ''0'',
        Tprdis = CONVERT(DECIMAL(18, 0), SUM((CI.Fee * CI.Qty)) OVER (PARTITION BY si.InvoiceID)), /*مجموع مبلغ قبل از تخفیف */
        Tdis = CONVERT(
                          DECIMAL(18, 0),
                          SUM(((CI.FullPrice * CI.DiscountPercent) / 100)) OVER (PARTITION BY si.InvoiceID),
                          0
                      ),                                                                           --مجموع تخفیف
        Tadis = CONVERT(
                           DECIMAL(18, 0),
                           SUM(CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) OVER (PARTITION BY si.InvoiceID),
                           0
                       ),                                                                          --مجموع مبلغ پس از تخفیف
        Tvam = CONVERT(DECIMAL(18, 0),
                       SUM(   CASE
                                  WHEN sili.IsPriceWithTax = 1 THEN
                              (CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) * 0.09
                                  ELSE
                                      0
                              END
                          ) OVER (PARTITION BY si.InvoiceID),
                       0
                      ),                                                                           --مجموع مالیات و ارزش افزوده
        Todam = CONVERT(DECIMAL, 0),
        Tbill = CONVERT(
                           DECIMAL(18, 0),
                           SUM(   (CASE
                                       WHEN sili.IsPriceWithTax = 1 THEN
                                  ((CI.FullPrice) - ((CI.FullPrice * CI.DiscountPercent) / 100))
                                  + ((CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) * 0.09)
                                       ELSE
                                  ((CI.FullPrice) - ((CI.FullPrice * CI.DiscountPercent) / 100))
                                   END
                                  )
                              ) OVER (PARTITION BY si.InvoiceID),
                           0
                       ),                                                                          --مجموع صورتحساب
        Setm = 1,
        Cap = CONVERT(
                         DECIMAL(18, 0),
                         SUM(   (CASE
                                     WHEN sili.IsPriceWithTax = 1 THEN
                                ((CI.FullPrice) - ((CI.FullPrice * CI.DiscountPercent) / 100))
                               -- + ((CI.FullPrice - ((CI.FullPrice * CI.DiscountPercent) / 100)) * 0.09)
                                     ELSE
                                ((CI.FullPrice) - ((CI.FullPrice * CI.DiscountPercent) / 100))
                                 END
                                )
                            ) OVER (PARTITION BY si.InvoiceID),
                         0
                     ),                                                                            -- مبلغ پرداخت نقدی

        Insp = CONVERT(DECIMAL, 0),
        Tvop = CONVERT(DECIMAL, 0),                                                                --مجموع مالیات و ارزش افزوده
        Tax17 = CONVERT(DECIMAL, 0),
        
        
        --Tonw = CONVERT(DECIMAL, 0),
        --Torv = CONVERT(DECIMAL, 0),
        --Tocv = CONVERT(DECIMAL, 0),
        GETDATE() [date]
    INTO #tmp
    FROM dbo.SaleInvoice AS si
        INNER JOIN dbo.SaleInvoiceLineItem AS sili
            ON si.InvoiceID = sili.InvoiceID
        INNER JOIN dbo.ItemForMobileView AS ifmv
            ON sili.ItemID = ifmv.ItemID
               AND ifmv.LanguageID = 314
        INNER JOIN #tmpCalcItems CI
            ON sili.InvoiceID = CI.InvoiceID
               AND sili.LineItemID = CI.LineItemID
        LEFT JOIN dbo.Calendar AS c
            ON c.BusinessDate = si.BusinessDate
               AND c.LanguageID = 314
        LEFT JOIN dbo.CustomerView AS cv
            ON cv.CustomerID = si.CustomerID
               AND cv.LanguageID = 314
 
    WHERE si.InvoiceTypeID IS NULL
          AND si.InvoiceID = @InvoiceId
          AND sili.TypeID = (CASE
                                 WHEN @IsReturn = 1 THEN
                                     303
                                 ELSE
                                     302
                             END
                            )
   
    ORDER BY si.InvoiceDate;

    --INSERT INTO TaxGovermentInoiceHeaderLog
    --SELECT *
    --FROM #tmp;
    SELECT *
    FROM #tmp;
    DROP TABLE #tmp;



END;',N'GenerateModel.sql'),
(12,N'UV_TissInfo',N'V',N'Legacy',NULL,N'CREATE view     [dbo].[UV_TissInfo]
 as         
         
 WITH InvoiceType        
  AS         
   (        
    SELECT         
      SI.InvoiceID        
       , SILI.TypeID                    
        
    FROM SaleInvoice SI         
     INNER JOIN SaleInvoiceLineItem SILI         
      ON SI.InvoiceID = SILI.InvoiceID        
    WHERE SI.InvoiceTypeID IS NULL         
 AND   SI.BusinessDate >= DATEADD (MONTH , -2  , GETDATE())          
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
   , CreateExpected = SUM (ut.NewPayAmount )
        
    FROM Uv_TissInvoice UT       
    GROUP BY InvoiceID         
        
    )        
        
  SELECT         
    
  /*---------------------------------------HeaderInfo ----------------------------------------------------*/        
  --   id = si.InvoiceID  
  SI.BookerStoreID  
     ,  SI.BookerWorkstationID  
  ,  SI.InvoiceID    
  ,  302 AS TypeID  
  ,  TI.ItemID  
     ,  cap    = CreateExpected     -- مبلغ قابل پرداخت نقد        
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
     ,  tbill  = CreateExpected  -- مجموع کل صورتحساب حتی اگر اقساط        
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
    , ins = CASE WHEN IT.TypeID  IN (302 )         
             THEN 1        
         WHEN IT.TypeID  IN (303 )         
            THEN 4         
         WHEN SI.InvoiceTypeID IN ( 360 )         
          THEN 3              
       END        
        
     , tins = __SELLER_SQL_LITERAL__--  شناسه ملی فروشنده      --NeedChange   
     , tinb = null--  شماره اقتصادی خریدار        
     , tob= CASE WHEN IsIndividual = 1         
         THEN 1         
       ELSE 2        
 END         
        
    , Tax17 = null         
    , Indati2m  = null        
        
 /*---------------------------------------DetailInfo ----------------------------------------------------*/        
        
     , sstid = ICF.CommodityID   --شناسه کالا و خدمات        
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
        
 FROM SaleInvoice SI   WITH (NOLOCK)    
 LEFT JOIN SaleInvoiceCustomField SCF 
	ON SCF.InvoiceID = SI.InvoiceID 
 INNER JOIN Uv_TissInvoice TI  
  ON  TI.InvoiceID = SI.InvoiceID        

 INNER JOIN Item I      WITH (NOLOCK)          
  ON I.ItemID = TI.ItemID        

 INNER JOIN ItemCustomField ICF   WITH (NOLOCK)      
  ON ICF.ItemID = I.ItemID       
        
 LEFT JOIN CustomerView CV         
	 ON CV.CustomerID = SI.CustomerID         
	AND CV.LanguageID = 314         
        
 LEFT JOIN HeaderSaleInfo HS         
	ON HS.InvoiceID = SI.InvoiceID         
        
 LEFT JOIN InvoiceType IT         
	  ON IT.InvoiceID = SI.InvoiceID        
      
            
      UNION           
	  
SELECT 
		BookerStoreID
		,BookerWorkstationID
		,DocumentID
		, TypeID
		,ItemID
		,cap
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
		,tprdis
		,tdis
		,tadis
		,tvam
		,todam
		,tbill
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
		
		FROM [UV_TaxInfo_BulkSale]',N'Script/UV_TissInfo_HaveBulk.sql');
DECLARE @BulkColumns TABLE(Name sysname);
INSERT @BulkColumns VALUES
(N'BookerStoreID'),
(N'BookerWorkstationID'),
(N'DocumentID'),
(N'TypeID'),
(N'ItemID'),
(N'bid'),
(N'bpc'),
(N'bbc'),
(N'bpn'),
(N'ft'),
(N'scln'),
(N'scc'),
(N'crn'),
(N'cdcn'),
(N'cdcd'),
(N'billid'),
(N'todam'),
(N'tonw'),
(N'torv'),
(N'tocv'),
(N'setm'),
(N'insp'),
(N'tvop'),
(N'taxid'),
(N'indatim'),
(N'inty'),
(N'inno'),
(N'irtaxid'),
(N'inp'),
(N'ins'),
(N'tins'),
(N'tinb'),
(N'tob'),
(N'Tax17'),
(N'Indati2m'),
(N'sstid'),
(N'sstt'),
(N'mu'),
(N'am'),
(N'nw'),
(N'fee'),
(N'cfee'),
(N'cut'),
(N'exr'),
(N'ssrv'),
(N'sscv'),
(N'prdis'),
(N'dis'),
(N'adis'),
(N'vra'),
(N'vam'),
(N'odt'),
(N'odr'),
(N'odam'),
(N'olt'),
(N'olr'),
(N'sbc'),
(N'olam'),
(N'consfee'),
(N'spro'),
(N'bros'),
(N'tcpbs'),
(N'cop'),
(N'vop'),
(N'bsrn'),
(N'tsstam'),
(N'iinn'),
(N'acn'),
(N'trmn'),
(N'pmt'),
(N'trn'),
(N'pcn'),
(N'pid'),
(N'pdt'),
(N'pv'),
(N'DocumentTypeID'),
(N'DocumentDate'),
(N'CustomerName'),
(N'BusinessDate'),
(N'DocumentCode'),
(N'tprdis'),
(N'tdis'),
(N'tadis'),
(N'tvam'),
(N'tbill'),
(N'cap');
DECLARE @Log TABLE(Sequence int IDENTITY,Stage nvarchar(100),ObjectName sysname,Action nvarchar(100));
DECLARE @Stage nvarchar(100)=N'Preflight',@Name sysname,@Sql nvarchar(max),@Scope nvarchar(20),
 @Message nvarchar(2048),@LockResult int,@ObjectId int,@RowCount bigint;
DECLARE @Column sysname,@SqlType nvarchar(128),@BaseType sysname,@MaxBytes int,
 @Precision int,@Scale int,@Nullable bit,@Identity bit,@PrimaryKey bit,@Default nvarchar(300),
 @Collation sysname,@ActualType sysname,@ActualBytes int,@ActualNullable bit,@ActualIdentity bit,
 @ActualPrecision int,@ActualScale int,@ActualDefault nvarchar(max),@ActualCollation sysname,
 @ConstraintName sysname,@NeedsAlter bit,@Invalid bit,@ColumnDefinition nvarchar(1000);

BEGIN TRY
    BEGIN TRANSACTION;
    EXEC @LockResult=sys.sp_getapplock @Resource=N'TaxWebAppCore8.UnifiedDatabaseInstaller',
        @LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=15000;
    IF @LockResult < 0 THROW 51000,N'قفل نصب دریافت نشد؛ نصب هم‌زمان دیگری را بررسی کنید.',1;

    IF @InstallMode <> N'Configuration'
    BEGIN
        IF EXISTS(SELECT 1 FROM @External e WHERE OBJECT_ID(N'dbo.'+e.Name) IS NULL
             OR NOT EXISTS(SELECT 1 FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.'+e.Name) AND c.name=e.ColumnName))
        BEGIN
            SELECT e.Name AS MissingSalesObject,e.ColumnName AS MissingColumn
            FROM @External e WHERE OBJECT_ID(N'dbo.'+e.Name) IS NULL
             OR NOT EXISTS(SELECT 1 FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.'+e.Name) AND c.name=e.ColumnName);
            THROW 51000,N'منابع فروش باران ناقص یا برای حساب نصب نامرئی هستند؛ جدول خالی مشابه ساخته نمی‌شود.',1;
        END;
        IF OBJECT_ID(N'dbo.UV_TaxInfo_BulkSale',N'V') IS NULL OR @UpdateExistingBulkView=1
        BEGIN
            DECLARE @BulkSources TABLE(Name sysname);
            INSERT @BulkSources VALUES(N'StockDocument'),(N'StockDocumentLineItem'),(N'ThirdPartyView'),
             (N'CustomerView'),(N'SupplierView'),(N'EmployeeView'),(N'ItemDepartmentAssignmentView'),
             (N'Item'),(N'ItemCustomField'),(N'SaleInvoiceTaxReference');
            IF EXISTS(SELECT 1 FROM @BulkSources WHERE OBJECT_ID(N'dbo.'+Name) IS NULL)
            BEGIN
                SELECT Name AS MissingBulkSource FROM @BulkSources WHERE OBJECT_ID(N'dbo.'+Name) IS NULL;
                THROW 51000,N'وابستگی ویوی فروش عمده وجود ندارد یا نامرئی است.',1;
            END;
        END;
        IF @InstallLegacyObjects=1 AND
           (OBJECT_ID(N'dbo.ItemForMobileView') IS NULL OR OBJECT_ID(N'dbo.Calendar') IS NULL
            OR OBJECT_ID(N'dbo.Uv_TissInvoice') IS NULL)
            THROW 51000,N'نصب مسیر قدیمی به ItemForMobileView، Calendar و Uv_TissInvoice معتبر نیاز دارد.',1;
    END;

    -- مرحله ۱: ساخت جدول‌های مفقود. جدول موجود هرگز DROP یا TRUNCATE نمی‌شود.
    SET @Stage=N'Tables';
    DECLARE TablePlan CURSOR LOCAL FAST_FORWARD FOR
      SELECT Name,Scope,Sql FROM @Tables
      WHERE (Scope=N'Configuration' AND @InstallMode IN(N'All',N'Configuration'))
       OR (@InstallMode IN(N'All',N'Application') AND
        (Scope=N'Application' OR (Scope=N'Omid' AND @InstallOmid=1) OR (Scope=N'Legacy' AND @InstallLegacyObjects=1)))
      ORDER BY InstallOrder;
    OPEN TablePlan; FETCH NEXT FROM TablePlan INTO @Name,@Scope,@Sql;
    WHILE @@FETCH_STATUS=0
    BEGIN
        IF OBJECT_ID(N'dbo.'+@Name) IS NOT NULL AND OBJECT_ID(N'dbo.'+@Name,N'U') IS NULL
        BEGIN
            SET @Message=N'شیء dbo.'+@Name+N' وجود دارد ولی جدول نیست.';
            THROW 51000,@Message,1;
        END;
        IF OBJECT_ID(N'dbo.'+@Name,N'U') IS NULL
        BEGIN
            EXEC sys.sp_executesql @Sql;
            INSERT @Log VALUES(@Stage,@Name,N'Created');
        END
        ELSE INSERT @Log VALUES(@Stage,@Name,N'Already exists');

        -- مرحله ۲: افزودن ستون‌های مفقود و ارتقای بدون حذف داده.
        DECLARE ColumnPlan CURSOR LOCAL FAST_FORWARD FOR
          SELECT Name,SqlType,BaseType,MaxBytes,PrecisionValue,ScaleValue,IsNullable,
           IsIdentity,IsPrimaryKey,DefaultExpression,CollationName FROM @Columns WHERE TableName=@Name;
        OPEN ColumnPlan;
        FETCH NEXT FROM ColumnPlan INTO @Column,@SqlType,@BaseType,@MaxBytes,@Precision,@Scale,
            @Nullable,@Identity,@PrimaryKey,@Default,@Collation;
        WHILE @@FETCH_STATUS=0
        BEGIN
            SET @ObjectId=OBJECT_ID(N'dbo.'+@Name,N'U');
            SET @ColumnDefinition=@SqlType+CASE WHEN @Collation IS NULL THEN N'' ELSE N' COLLATE '+@Collation END
                +CASE WHEN @Nullable=1 THEN N' NULL' ELSE N' NOT NULL' END;
            IF NOT EXISTS(SELECT 1 FROM sys.columns WHERE object_id=@ObjectId AND name=@Column)
            BEGIN
                IF @Identity=1
                BEGIN
                    SET @Message=N'ستون Identity مورد انتظار وجود ندارد: dbo.'+@Name+N'.'+@Column+N'؛ نیازمند مهاجرت اختصاصی است.';
                    THROW 51000,@Message,1;
                END;
                SET @Sql=N'ALTER TABLE dbo.'+QUOTENAME(@Name)+N' ADD '+QUOTENAME(@Column)+N' '+@ColumnDefinition;
                IF @Default IS NOT NULL
                    SET @Sql+=N' CONSTRAINT '+QUOTENAME(N'DF_'+@Name+N'_'+@Column)+N' DEFAULT ('+@Default+N') WITH VALUES';
                EXEC sys.sp_executesql @Sql;
                INSERT @Log VALUES(N'Columns',@Name+N'.'+@Column,N'Added');
            END;
            SELECT @ActualType=TYPE_NAME(c.system_type_id),@ActualBytes=c.max_length,
                @ActualNullable=c.is_nullable,@ActualIdentity=c.is_identity,@ActualPrecision=c.precision,
                @ActualScale=c.scale,@ActualCollation=c.collation_name,@ActualDefault=d.definition
            FROM sys.columns c LEFT JOIN sys.default_constraints d ON d.object_id=c.default_object_id
            WHERE c.object_id=@ObjectId AND c.name=@Column;
            SET @NeedsAlter=0;

            IF @BaseType=N'uniqueidentifier' AND @ActualType IN(N'nvarchar',N'varchar',N'nchar',N'char')
            BEGIN
                IF @ConvertLegacyInvoiceIds=0
                    THROW 51000,N'ستون شناسه متنی است؛ تبدیل GUID را در تنظیمات نصب فعال یا جداگانه مهاجرت کنید.',1;
                SET @Invalid=0;
                -- TRY_CONVERT alone can truncate a long string: require canonical round-trip too.
                SET @Sql=N'SELECT @bad=CASE WHEN EXISTS(SELECT 1 FROM dbo.'+QUOTENAME(@Name)
                  +N' WHERE '+QUOTENAME(@Column)+N' IS NOT NULL AND (TRY_CONVERT(uniqueidentifier,'+QUOTENAME(@Column)+N') IS NULL'
                  +N' OR LOWER(LTRIM(RTRIM('+QUOTENAME(@Column)+N'))) COLLATE Latin1_General_100_BIN2 NOT IN '
                  +N'(CONVERT(nvarchar(36),TRY_CONVERT(uniqueidentifier,'+QUOTENAME(@Column)+N')),'
                  +N'N''{''+CONVERT(nvarchar(36),TRY_CONVERT(uniqueidentifier,'+QUOTENAME(@Column)+N'))+N''}''))) THEN 1 ELSE 0 END;';
                EXEC sys.sp_executesql @Sql,N'@bad bit OUTPUT',@bad=@Invalid OUTPUT;
                IF @Invalid=1
                BEGIN
                    SET @Message=N'GUID نامعتبر یا دارای متن اضافی: dbo.'+@Name+N'.'+@Column+N'؛ هیچ ردیفی حذف یا NULL نشده است.';
                    THROW 51000,@Message,1;
                END;
                SET @NeedsAlter=1;
            END
            ELSE IF @ActualType<>@BaseType
            BEGIN
                SET @Message=N'نوع ناسازگار در dbo.'+@Name+N'.'+@Column+N': '+@ActualType+N' به جای '+@BaseType;
                THROW 51000,@Message,1;
            END;
            IF @Identity<>@ActualIdentity
                THROW 51000,N'ویژگی Identity با ساختار مورد انتظار یکسان نیست؛ مهاجرت اختصاصی لازم است.',1;
            IF @Collation IS NOT NULL AND @ActualCollation<>@Collation
                THROW 51000,N'Collation کلید تنظیمات ناسازگار است؛ بدون تغییر کلید موجود نصب متوقف شد.',1;
            IF @BaseType IN(N'decimal',N'numeric') AND (@ActualPrecision<>@Precision OR @ActualScale<>@Scale)
                THROW 51000,N'دقت یا مقیاس ستون عددی ناسازگار است؛ تبدیل خودکار انجام نشد.',1;
            IF @BaseType=N'datetime2' AND @Scale<>@ActualScale
                THROW 51000,N'مقیاس datetime2 ناسازگار است؛ مهاجرت اختصاصی لازم است.',1;
            IF @MaxBytes IS NOT NULL AND @ActualType=@BaseType AND @ActualBytes<>-1
              AND (@MaxBytes=-1 OR @ActualBytes<@MaxBytes) SET @NeedsAlter=1;
            IF @Nullable<>@ActualNullable SET @NeedsAlter=1;
            IF @NeedsAlter=1
            BEGIN
                -- Never shrink a wider existing text column while tightening nullability.
                IF @MaxBytes IS NOT NULL AND @ActualType=@BaseType AND
                   (@ActualBytes=-1 OR (@MaxBytes<>-1 AND @ActualBytes>@MaxBytes))
                    SET @ColumnDefinition=@BaseType+N'('+CASE WHEN @ActualBytes=-1 THEN N'max'
                      ELSE CONVERT(nvarchar(10),@ActualBytes/CASE WHEN @BaseType IN(N'nvarchar',N'nchar') THEN 2 ELSE 1 END) END+N')'
                      +CASE WHEN @Collation IS NULL THEN N'' ELSE N' COLLATE '+@Collation END
                      +CASE WHEN @Nullable=1 THEN N' NULL' ELSE N' NOT NULL' END;
                SET @Sql=N'ALTER TABLE dbo.'+QUOTENAME(@Name)+N' ALTER COLUMN '+QUOTENAME(@Column)+N' '+@ColumnDefinition+N';';
                EXEC sys.sp_executesql @Sql;
                INSERT @Log VALUES(N'Columns',@Name+N'.'+@Column,N'Upgraded');
            END;
            IF @Default IS NOT NULL
            BEGIN
                IF @ActualDefault IS NULL
                BEGIN
                    SET @Sql=N'ALTER TABLE dbo.'+QUOTENAME(@Name)+N' ADD CONSTRAINT '+QUOTENAME(N'DF_'+@Name+N'_'+@Column)
                      +N' DEFAULT ('+@Default+N') FOR '+QUOTENAME(@Column)+N';';
                    EXEC sys.sp_executesql @Sql;
                    INSERT @Log VALUES(N'Defaults',@Name+N'.'+@Column,N'Added');
                END
                ELSE IF LOWER(REPLACE(REPLACE(REPLACE(@ActualDefault,N'(',N''),N')',N''),N' ',N''))
                      <>LOWER(REPLACE(REPLACE(REPLACE(@Default,N'(',N''),N')',N''),N' ',N''))
                BEGIN
                    SET @Message=N'DEFAULT موجود با مرجع یکسان نیست: dbo.'+@Name+N'.'+@Column;
                    THROW 51000,@Message,1;
                END;
            END;
            IF @PrimaryKey=1
            BEGIN
                IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=@ObjectId AND is_primary_key=1)
                BEGIN
                    SET @Sql=N'ALTER TABLE dbo.'+QUOTENAME(@Name)+N' ADD CONSTRAINT '+QUOTENAME(N'PK_'+@Name)
                      +N' PRIMARY KEY ('+QUOTENAME(@Column)+N');';
                    EXEC sys.sp_executesql @Sql;
                END
                ELSE IF NOT EXISTS(SELECT 1 FROM sys.indexes i JOIN sys.index_columns ic
                  ON ic.object_id=i.object_id AND ic.index_id=i.index_id JOIN sys.columns c
                  ON c.object_id=ic.object_id AND c.column_id=ic.column_id
                  WHERE i.object_id=@ObjectId AND i.is_primary_key=1 AND c.name=@Column AND ic.key_ordinal=1
                   AND NOT EXISTS(SELECT 1 FROM sys.index_columns k WHERE k.object_id=i.object_id AND k.index_id=i.index_id AND k.key_ordinal>1))
                    THROW 51000,N'کلید اصلی موجود با کلید مورد انتظار یکسان نیست.',1;
            END;
            FETCH NEXT FROM ColumnPlan INTO @Column,@SqlType,@BaseType,@MaxBytes,@Precision,@Scale,
                @Nullable,@Identity,@PrimaryKey,@Default,@Collation;
        END;
        CLOSE ColumnPlan; DEALLOCATE ColumnPlan;
        FETCH NEXT FROM TablePlan INTO @Name,@Scope,@Sql;
    END;
    CLOSE TablePlan; DEALLOCATE TablePlan;

    IF @InstallMode IN(N'All',N'Configuration')
    BEGIN
        -- Preserve SettingValue and the active ServiceType. Only category metadata changes.
        SET @Sql=N'UPDATE dbo.TaxConfiguration SET SettingType=CASE
          WHEN SettingKey IN(N''StoreId'',N''License'',N''CertificateName'',N''PASSWORD'',N''FILE_KEY_PRIVATE'',
            N''TokenType'',N''FILE_CERTIFICATE'',N''LIBRARY_PATH'',N''NEWTAX_API_URL'',N''NEWTAX_PRIVATE_KEY_PATH'') THEN N''Direct''
          WHEN SettingKey IN(N''SBC'',N''RIMA_V0_API_KEY'') THEN N''RimaCalculate''
          WHEN SettingKey IN(N''OMID_API_URL'',N''OMID_API_KEY'',N''OMID_API_SECRET'',N''OMID_AES_KEY_BASE64'',
            N''OMID_AES_IV_BASE64'',N''OMID_USERNAME'',N''OMID_PASSWORD'') THEN N''Omid''
          ELSE N''Public'' END;';
        EXEC sys.sp_executesql @Sql;
        INSERT @Log VALUES(N'Configuration',N'TaxConfiguration',N'Categories synchronized; values preserved');
    END;

    IF @InstallMode<>N'Configuration'
    BEGIN
        SET @Stage=N'Indexes';
        IF @InstallOmid=1
        BEGIN
            IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.OmidApiAttemptLog')
              AND name=N'IX_OmidApiAttemptLog_InvoiceId_CreatedUtc')
                EXEC sys.sp_executesql N'CREATE INDEX IX_OmidApiAttemptLog_InvoiceId_CreatedUtc ON dbo.OmidApiAttemptLog(InvoiceId,CreatedUtc DESC);';
            ELSE IF NOT EXISTS(SELECT 1 FROM sys.indexes i WHERE i.object_id=OBJECT_ID(N'dbo.OmidApiAttemptLog')
              AND i.name=N'IX_OmidApiAttemptLog_InvoiceId_CreatedUtc' AND i.is_disabled=0 AND i.has_filter=0
              AND (SELECT COUNT(*) FROM sys.index_columns c WHERE c.object_id=i.object_id AND c.index_id=i.index_id AND c.key_ordinal>0)=2
              AND EXISTS(SELECT 1 FROM sys.index_columns c WHERE c.object_id=i.object_id AND c.index_id=i.index_id AND c.key_ordinal=1 AND COL_NAME(c.object_id,c.column_id)=N'InvoiceId' AND c.is_descending_key=0)
              AND EXISTS(SELECT 1 FROM sys.index_columns c WHERE c.object_id=i.object_id AND c.index_id=i.index_id AND c.key_ordinal=2 AND COL_NAME(c.object_id,c.column_id)=N'CreatedUtc' AND c.is_descending_key=1))
                THROW 51000,N'ایندکس لاگ امید با تعریف مورد انتظار یکسان نیست.',1;
        END;

        -- مرحله ۳: ویوها، سپس رویه‌های جزئیات و ثبت نتیجه؛ هر ماژول batch مستقل دارد.
        SET @Stage=N'Modules';
        DECLARE @Kind char(1),@Arguments int,@Exists bit,@ShouldUpdate bit;
        DECLARE ModulePlan CURSOR LOCAL FAST_FORWARD FOR
          SELECT Name,Kind,ArgumentCount,Sql FROM @Modules
          WHERE Scope=N'Application' OR (Scope=N'Legacy' AND @InstallLegacyObjects=1)
          ORDER BY CASE WHEN Kind=N'V' THEN 0 ELSE 1 END,InstallOrder;
        OPEN ModulePlan; FETCH NEXT FROM ModulePlan INTO @Name,@Kind,@Arguments,@Sql;
        WHILE @@FETCH_STATUS=0
        BEGIN
            IF OBJECT_ID(N'dbo.'+@Name) IS NOT NULL AND OBJECT_ID(N'dbo.'+@Name,@Kind) IS NULL
                THROW 51000,N'شیء هم‌نام با نوع متفاوت وجود دارد؛ حذف خودکار انجام نمی‌شود.',1;
            SET @Exists=CASE WHEN OBJECT_ID(N'dbo.'+@Name,@Kind) IS NULL THEN 0 ELSE 1 END;
            SET @ShouldUpdate=CASE WHEN @Kind=N'P' THEN @UpdateExistingProcedures
                WHEN @Name=N'UV_TaxInfo_BulkSale' THEN @UpdateExistingBulkView ELSE @UpdateExistingViews END;
            IF @Exists=0 OR @ShouldUpdate=1
            BEGIN
                IF @Exists=1 SET @Sql=STUFF(@Sql,1,6,N'ALTER');
                SET @Sql=REPLACE(@Sql,N'__SELLER_SQL_LITERAL__',N'N'''+REPLACE(@SellerEconomicCode,N'''',N'''''')+N'''');
                EXEC sys.sp_executesql @Sql;
                INSERT @Log VALUES(@Stage,@Name,CASE WHEN @Exists=1 THEN N'Updated' ELSE N'Created' END);
            END
            ELSE INSERT @Log VALUES(@Stage,@Name,N'Existing definition preserved');
            IF @Kind=N'V'
            BEGIN
                SET @Sql=N'SELECT TOP (0) * FROM dbo.'+QUOTENAME(@Name)+N';';
                EXEC sys.sp_executesql @Sql;
            END;
            IF @Kind=N'P' AND (SELECT COUNT(*) FROM sys.parameters WHERE object_id=OBJECT_ID(N'dbo.'+@Name) AND parameter_id>0)<>@Arguments
            BEGIN
                SET @Message=N'تعداد پارامترهای SP موجود ناسازگار است: dbo.'+@Name+N'؛ تعریف معتبر را مقایسه یا UpdateExistingProcedures را فعال کنید.';
                THROW 51000,@Message,1;
            END;
            FETCH NEXT FROM ModulePlan INTO @Name,@Kind,@Arguments,@Sql;
        END;
        CLOSE ModulePlan; DEALLOCATE ModulePlan;

        SET @Stage=N'Validation';
        IF EXISTS(SELECT 1 FROM @BulkColumns b WHERE NOT EXISTS(SELECT 1 FROM sys.columns c
          WHERE c.object_id=OBJECT_ID(N'dbo.UV_TaxInfo_BulkSale') AND c.name=b.Name))
        BEGIN
            SELECT b.Name AS MissingBulkColumn FROM @BulkColumns b WHERE NOT EXISTS(SELECT 1 FROM sys.columns c
              WHERE c.object_id=OBJECT_ID(N'dbo.UV_TaxInfo_BulkSale') AND c.name=b.Name);
            THROW 51000,N'ستون لازم در ویوی عمده وجود ندارد؛ تعریف معتبر را تهیه یا UpdateExistingBulkView را فعال کنید.',1;
        END;
        EXEC sys.sp_executesql N'SELECT TOP(0) InvoiceDate,fTaxID FROM dbo.vw_TaxGovermentInvoiceHeaderForShow;
          SELECT TOP(0) fTaxID FROM dbo.vwTaxHistory; SELECT TOP(0) fTaxID FROM dbo.vwTaxSendHistory;';
    END;
    COMMIT TRANSACTION;
    SELECT N'SUCCESS' AS Result,DB_NAME() AS DatabaseName,@InstallMode AS InstallMode;
    SELECT Stage,ObjectName,Action FROM @Log ORDER BY Sequence;
    IF @InstallMode<>N'Configuration'
    BEGIN
        -- Source definitions do not exist for these legacy UI/group routes.
        SELECT v.Name AS LegacyObject,v.Note AS Note,
          CASE WHEN OBJECT_ID(N'dbo.'+v.Name,N'P') IS NULL THEN N'MISSING_LEGACY_DEFINITION' ELSE N'EXISTING_NOT_REPLACED' END AS State
        FROM (VALUES
          (N'TaxGovermentGetListInvoiceHeaderForShow',N'تعریف در سورس نیست؛ مسیر GetInvoice نیز اشکال تعداد آرگومان قالب دارد.'),
          (N'TaxGovermentGetInvoiceDetailForShow',N'برای صفحه جزئیات قدیمی باید از نصب معتبر تأمین شود.'),
          (N'TaxGovermentGetInvoiceGroupHeaderForSend',N'برای مسیر ارسال گروهی قدیمی باید از نصب معتبر تأمین شود.'),
          (N'TaxGovermentGetInvoiceGroupingDetailForSend',N'فقط قرارداد قدیمی در سورس موجود است.')) v(Name,Note);
        PRINT N'ساختار اصلی نصب شد. ورود تنظیمات مشتری و تغذیه TaxHistory از داده فروش باید جداگانه انجام شود.';
        IF @InstallLegacyObjects=1 PRINT N'رویه‌های قدیمی GenerateModel دو پارامتر دارند؛ قرارداد سه‌آرگومانی مسیر قدیمی برنامه نیاز به اصلاح جداگانه دارد.';
    END;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF CURSOR_STATUS('local','ColumnPlan')>=0 CLOSE ColumnPlan;
    IF CURSOR_STATUS('local','ColumnPlan')>=-1 DEALLOCATE ColumnPlan;
    IF CURSOR_STATUS('local','TablePlan')>=0 CLOSE TablePlan;
    IF CURSOR_STATUS('local','TablePlan')>=-1 DEALLOCATE TablePlan;
    IF CURSOR_STATUS('local','ModulePlan')>=0 CLOSE ModulePlan;
    IF CURSOR_STATUS('local','ModulePlan')>=-1 DEALLOCATE ModulePlan;
    SELECT N'FAILED_ROLLED_BACK' AS Result,@Stage AS Stage,@Name AS ObjectName,
      @Column AS ColumnName,ERROR_NUMBER() AS ErrorNumber,ERROR_MESSAGE() AS ErrorMessage;
    THROW;
END CATCH;
