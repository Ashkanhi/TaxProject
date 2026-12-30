/*
ارتقای مستقل موجودیت‌های جدید امید، بدون تغییر اشیای مشترک قدیمی.
مبنای مقایسه: نسخه اولیه امید، پیش از مهاجرت‌های commit 4a69d70 (Version 2.0.0.5).
تغییرات: چهار ستون OmidInvoiceSubmission، جدول OmidApiAttemptLog و ایندکس آن.
فایل مستقل است و به SQLCMD یا اسکریپت نصب عمومی وابسته نیست.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;

DECLARE @ExpectedDatabase sysname = N'REPLACE_DATABASE_NAME';
DECLARE @CreateInitialSubmissionTable bit = 0;
-- پیش‌فرض ۰: ارتقای امید موجود. فقط برای نصب فاقد جدول وضعیت امید مقدار ۱ بگذارید.

IF DB_NAME()<>@ExpectedDatabase OR @ExpectedDatabase=N'REPLACE_DATABASE_NAME'
    THROW 51000,N'ExpectedDatabase را با نام دیتابیس انتخاب‌شده یکسان کنید.',1;
IF DB_NAME() IN(N'master',N'model',N'msdb',N'tempdb')
    THROW 51000,N'نصب روی دیتابیس سیستمی مجاز نیست.',1;
IF @@TRANCOUNT<>0
    THROW 51000,N'اسکریپت را خارج از تراکنش باز اجرا کنید.',1;

DECLARE @Log TABLE(Sequence int IDENTITY,ObjectName nvarchar(256),Action nvarchar(100));
DECLARE @LockResult int,@Sql nvarchar(max),@Name sysname,@Column sysname,@Message nvarchar(2048);
DECLARE @Columns TABLE(TableName sysname,Name sysname,TypeName sysname,MaxBytes int NULL,
    ScaleValue int NULL,IsNullable bit,IsIdentity bit);
INSERT @Columns VALUES
 (N'OmidInvoiceSubmission',N'InvoiceId',N'uniqueidentifier',NULL,NULL,0,0),
 (N'OmidInvoiceSubmission',N'State',N'nvarchar',40,NULL,0,0),
 (N'OmidInvoiceSubmission',N'TrackingId',N'nvarchar',200,NULL,1,0),
 (N'OmidInvoiceSubmission',N'InvoiceNumber',N'nvarchar',200,NULL,1,0),
 (N'OmidInvoiceSubmission',N'Fingerprint',N'nvarchar',200,NULL,1,0),
 (N'OmidInvoiceSubmission',N'LastError',N'nvarchar',2000,NULL,1,0),
 (N'OmidInvoiceSubmission',N'CreatedUtc',N'datetime2',NULL,3,0,0),
 (N'OmidInvoiceSubmission',N'UpdatedUtc',N'datetime2',NULL,3,0,0),
 (N'OmidInvoiceSubmission',N'RequestId',N'nvarchar',200,NULL,1,0),
 (N'OmidInvoiceSubmission',N'LastErrorStage',N'nvarchar',80,NULL,1,0),
 (N'OmidInvoiceSubmission',N'LastInquiryResponseJson',N'nvarchar',-1,NULL,1,0),
 (N'OmidInvoiceSubmission',N'LastInquiryUtc',N'datetime2',NULL,3,1,0),
 (N'OmidApiAttemptLog',N'Id',N'bigint',NULL,NULL,0,1),
 (N'OmidApiAttemptLog',N'InvoiceId',N'uniqueidentifier',NULL,NULL,1,0),
 (N'OmidApiAttemptLog',N'Operation',N'nvarchar',80,NULL,0,0),
 (N'OmidApiAttemptLog',N'Endpoint',N'nvarchar',400,NULL,0,0),
 (N'OmidApiAttemptLog',N'HttpStatusCode',N'int',NULL,NULL,1,0),
 (N'OmidApiAttemptLog',N'Outcome',N'nvarchar',60,NULL,0,0),
 (N'OmidApiAttemptLog',N'ErrorMessage',N'nvarchar',4000,NULL,0,0),
 (N'OmidApiAttemptLog',N'CreatedUtc',N'datetime2',NULL,3,0,0);

BEGIN TRY
    BEGIN TRANSACTION;
    EXEC @LockResult=sys.sp_getapplock @Resource=N'OmidSetup',@LockMode=N'Exclusive',
        @LockOwner=N'Transaction',@LockTimeout=15000;
    IF @LockResult<0 THROW 51000,N'قفل ارتقای امید دریافت نشد.',1;

    IF OBJECT_ID(N'dbo.OmidInvoiceSubmission') IS NOT NULL AND OBJECT_ID(N'dbo.OmidInvoiceSubmission',N'U') IS NULL
        THROW 51000,N'شیء هم‌نام OmidInvoiceSubmission وجود دارد ولی جدول نیست.',1;
    IF OBJECT_ID(N'dbo.OmidInvoiceSubmission',N'U') IS NULL
    BEGIN
        IF @CreateInitialSubmissionTable=0
            THROW 51000,N'جدول وضعیت اولیه امید وجود ندارد؛ برای نصب اولیه گزینه CreateInitialSubmissionTable را ۱ کنید.',1;
        CREATE TABLE dbo.OmidInvoiceSubmission
        (
            InvoiceId uniqueidentifier NOT NULL CONSTRAINT PK_OmidInvoiceSubmission PRIMARY KEY,
            State nvarchar(20) NOT NULL,
            RequestId nvarchar(100) NULL,
            TrackingId nvarchar(100) NULL,
            InvoiceNumber nvarchar(100) NULL,3
            Fingerprint nvarchar(100) NULL,
            LastError nvarchar(1000) NULL,
            LastErrorStage nvarchar(40) NULL,
            LastInquiryResponseJson nvarchar(max) NULL,
            LastInquiryUtc datetime2(3) NULL,
            CreatedUtc datetime2(3) NOT NULL CONSTRAINT DF_OmidInvoiceSubmission_CreatedUtc DEFAULT SYSUTCDATETIME(),
            UpdatedUtc datetime2(3) NOT NULL CONSTRAINT DF_OmidInvoiceSubmission_UpdatedUtc DEFAULT SYSUTCDATETIME()
        );
        INSERT @Log VALUES(N'OmidInvoiceSubmission',N'Initial table created');
    END;

    -- چهار افزوده واقعی نسبت به جدول هشت‌ستونی نسخه اولیه امید.
    -- اجرا به صورت batch مستقل، مشکل کامپایل ستون جدید در همان batch را رفع می‌کند.
    IF COL_LENGTH(N'dbo.OmidInvoiceSubmission',N'RequestId') IS NULL
    BEGIN
        EXEC sys.sp_executesql N'ALTER TABLE dbo.OmidInvoiceSubmission ADD RequestId nvarchar(100) NULL;';
        INSERT @Log VALUES(N'OmidInvoiceSubmission.RequestId',N'Added');
    END;
    IF COL_LENGTH(N'dbo.OmidInvoiceSubmission',N'LastErrorStage') IS NULL
    BEGIN
        EXEC sys.sp_executesql N'ALTER TABLE dbo.OmidInvoiceSubmission ADD LastErrorStage nvarchar(40) NULL;';
        INSERT @Log VALUES(N'OmidInvoiceSubmission.LastErrorStage',N'Added');
    END;
    IF COL_LENGTH(N'dbo.OmidInvoiceSubmission',N'LastInquiryResponseJson') IS NULL
    BEGIN
        EXEC sys.sp_executesql N'ALTER TABLE dbo.OmidInvoiceSubmission ADD LastInquiryResponseJson nvarchar(max) NULL;';
        INSERT @Log VALUES(N'OmidInvoiceSubmission.LastInquiryResponseJson',N'Added');
    END;
    IF COL_LENGTH(N'dbo.OmidInvoiceSubmission',N'LastInquiryUtc') IS NULL
    BEGIN
        EXEC sys.sp_executesql N'ALTER TABLE dbo.OmidInvoiceSubmission ADD LastInquiryUtc datetime2(3) NULL;';
        INSERT @Log VALUES(N'OmidInvoiceSubmission.LastInquiryUtc',N'Added');
    END;

    IF OBJECT_ID(N'dbo.OmidApiAttemptLog') IS NOT NULL AND OBJECT_ID(N'dbo.OmidApiAttemptLog',N'U') IS NULL
        THROW 51000,N'شیء هم‌نام OmidApiAttemptLog وجود دارد ولی جدول نیست.',1;
    IF OBJECT_ID(N'dbo.OmidApiAttemptLog',N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.OmidApiAttemptLog
        (
            Id bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_OmidApiAttemptLog PRIMARY KEY,
            InvoiceId uniqueidentifier NULL,
            Operation nvarchar(40) NOT NULL,
            Endpoint nvarchar(200) NOT NULL,
            HttpStatusCode int NULL,
            Outcome nvarchar(30) NOT NULL,
            ErrorMessage nvarchar(2000) NOT NULL,
            CreatedUtc datetime2(3) NOT NULL CONSTRAINT DF_OmidApiAttemptLog_CreatedUtc DEFAULT SYSUTCDATETIME()
        );
        INSERT @Log VALUES(N'OmidApiAttemptLog',N'Created');
    END;

    -- جدول موجودِ ناسازگار به‌عنوان ارتقای موفق گزارش نمی‌شود.
    IF EXISTS(SELECT 1 FROM @Columns e LEFT JOIN sys.columns c
        ON c.object_id=OBJECT_ID(N'dbo.'+e.TableName) AND c.name=e.Name
        WHERE c.column_id IS NULL OR TYPE_NAME(c.system_type_id)<>e.TypeName
        OR (e.MaxBytes IS NOT NULL AND c.max_length<>e.MaxBytes)
        OR (e.ScaleValue IS NOT NULL AND c.scale<>e.ScaleValue)
        OR c.is_nullable<>e.IsNullable OR c.is_identity<>e.IsIdentity)
    BEGIN
        SELECT e.TableName,e.Name AS ColumnName,e.TypeName AS ExpectedType,
            TYPE_NAME(c.system_type_id) AS ActualType,e.MaxBytes AS ExpectedBytes,c.max_length AS ActualBytes,
            e.IsNullable AS ExpectedNullable,c.is_nullable AS ActualNullable
        FROM @Columns e LEFT JOIN sys.columns c ON c.object_id=OBJECT_ID(N'dbo.'+e.TableName) AND c.name=e.Name
        WHERE c.column_id IS NULL OR TYPE_NAME(c.system_type_id)<>e.TypeName
          OR (e.MaxBytes IS NOT NULL AND c.max_length<>e.MaxBytes)
          OR (e.ScaleValue IS NOT NULL AND c.scale<>e.ScaleValue)
          OR c.is_nullable<>e.IsNullable OR c.is_identity<>e.IsIdentity;
        THROW 51000,N'ساختار جدول امید ناسازگار است؛ جزئیات نمایش داده شد و ارتقا برمی‌گردد.',1;
    END;
    IF NOT EXISTS(SELECT 1 FROM sys.indexes i JOIN sys.index_columns ic
        ON ic.object_id=i.object_id AND ic.index_id=i.index_id
        WHERE i.object_id=OBJECT_ID(N'dbo.OmidInvoiceSubmission') AND i.is_primary_key=1 AND i.is_disabled=0
          AND COL_NAME(ic.object_id,ic.column_id)=N'InvoiceId' AND ic.key_ordinal=1
          AND NOT EXISTS(SELECT 1 FROM sys.index_columns k WHERE k.object_id=i.object_id AND k.index_id=i.index_id AND k.key_ordinal>1))
        THROW 51000,N'کلید اصلی InvoiceId در جدول وضعیت امید باید موجود و فعال باشد.',1;
    IF NOT EXISTS(SELECT 1 FROM sys.indexes i JOIN sys.index_columns ic
        ON ic.object_id=i.object_id AND ic.index_id=i.index_id
        WHERE i.object_id=OBJECT_ID(N'dbo.OmidApiAttemptLog') AND i.is_primary_key=1 AND i.is_disabled=0
          AND COL_NAME(ic.object_id,ic.column_id)=N'Id' AND ic.key_ordinal=1
          AND NOT EXISTS(SELECT 1 FROM sys.index_columns k WHERE k.object_id=i.object_id AND k.index_id=i.index_id AND k.key_ordinal>1))
        THROW 51000,N'کلید اصلی Id در جدول لاگ امید باید موجود و فعال باشد.',1;

    IF NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.OmidApiAttemptLog')
        AND name=N'IX_OmidApiAttemptLog_InvoiceId_CreatedUtc')
    BEGIN
        EXEC sys.sp_executesql N'CREATE INDEX IX_OmidApiAttemptLog_InvoiceId_CreatedUtc ON dbo.OmidApiAttemptLog(InvoiceId,CreatedUtc DESC);';
        INSERT @Log VALUES(N'IX_OmidApiAttemptLog_InvoiceId_CreatedUtc',N'Created');
    END;
    IF NOT EXISTS(SELECT 1 FROM sys.indexes i WHERE i.object_id=OBJECT_ID(N'dbo.OmidApiAttemptLog')
        AND i.name=N'IX_OmidApiAttemptLog_InvoiceId_CreatedUtc' AND i.is_disabled=0 AND i.has_filter=0
        AND (SELECT COUNT(*) FROM sys.index_columns k WHERE k.object_id=i.object_id AND k.index_id=i.index_id AND k.key_ordinal>0)=2
        AND EXISTS(SELECT 1 FROM sys.index_columns k WHERE k.object_id=i.object_id AND k.index_id=i.index_id
            AND k.key_ordinal=1 AND COL_NAME(k.object_id,k.column_id)=N'InvoiceId' AND k.is_descending_key=0)
        AND EXISTS(SELECT 1 FROM sys.index_columns k WHERE k.object_id=i.object_id AND k.index_id=i.index_id
            AND k.key_ordinal=2 AND COL_NAME(k.object_id,k.column_id)=N'CreatedUtc' AND k.is_descending_key=1))
        THROW 51000,N'ایندکس موجود لاگ امید با تعریف مرجع ناسازگار است.',1;

    COMMIT TRANSACTION;
    SELECT N'SUCCESS' AS Result,DB_NAME() AS DatabaseName;
    SELECT ObjectName,Action FROM @Log ORDER BY Sequence;
    PRINT N'ارتقای اختصاصی امید کامل شد؛ جدول، ویو، SP یا تنظیمات مشترک برنامه تغییر نکرد.';
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    SELECT N'FAILED_ROLLED_BACK' AS Result,ERROR_NUMBER() AS ErrorNumber,ERROR_MESSAGE() AS ErrorMessage;
    THROW;
END CATCH;
