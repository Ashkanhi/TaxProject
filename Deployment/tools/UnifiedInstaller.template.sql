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
-- {{TABLE_ROWS}}
DECLARE @Columns TABLE
(TableName sysname,Name sysname,SqlType nvarchar(128),BaseType sysname,MaxBytes int NULL,
 PrecisionValue int NULL,ScaleValue int NULL,IsNullable bit,IsIdentity bit,IsPrimaryKey bit,
 DefaultExpression nvarchar(300) NULL,CollationName sysname NULL);
INSERT @Columns VALUES
-- {{COLUMN_ROWS}}
DECLARE @External TABLE(Name sysname,ColumnName sysname);
INSERT @External VALUES
-- {{EXTERNAL_ROWS}}
DECLARE @Modules TABLE(InstallOrder int,Name sysname PRIMARY KEY,Kind char(1),Scope nvarchar(20),
 ArgumentCount int NULL,Sql nvarchar(max),Source nvarchar(300));
INSERT @Modules VALUES
-- {{MODULE_ROWS}}
DECLARE @BulkColumns TABLE(Name sysname);
INSERT @BulkColumns VALUES
-- {{BULK_COLUMNS}}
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
