 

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
    IF (@LastStatus = 'Sent' AND @Done IS NULL)
    BEGIN
        SET @Done = 1;
    END

    -- 1. سناریوی ابطال (Cancel)
    IF @Cancel = 1 
    BEGIN
        SET @LastStatus = 'Cancel';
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

