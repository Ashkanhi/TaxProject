SET XACT_ABORT ON;
BEGIN TRANSACTION;
DECLARE @LockResult int;
EXEC @LockResult = sys.sp_getapplock @Resource=N'RimaCancellation.Schema',
    @LockMode=N'Exclusive', @LockOwner=N'Transaction', @LockTimeout=15000;
IF @LockResult < 0 THROW 51000, 'Cannot lock Rima cancellation schema.', 1;

IF OBJECT_ID(N'dbo.RimaCancellationSerial', N'SO') IS NULL
    EXEC(N'CREATE SEQUENCE dbo.RimaCancellationSerial AS bigint START WITH 1000000000000
        INCREMENT BY 1 MINVALUE 1000000000000 MAXVALUE 1099511627775 NO CYCLE');

IF OBJECT_ID(N'dbo.RimaInvoiceCancellation', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.RimaInvoiceCancellation (
        Id uniqueidentifier NOT NULL CONSTRAINT PK_RimaInvoiceCancellation PRIMARY KEY,
        InvoiceId uniqueidentifier NOT NULL,
        MemoryId nvarchar(20) NOT NULL,
        OriginalTaxId nvarchar(22) NOT NULL,
        Serial bigint NOT NULL,
        State varchar(20) NOT NULL,
        BlocksDuplicate bit NOT NULL,
        TrackingId uniqueidentifier NULL,
        Payload nvarchar(max) NULL,
        Message nvarchar(2000) NOT NULL,
        CreatedUtc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME(),
        UpdatedUtc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
    CREATE UNIQUE INDEX UX_RimaCancellation_Active
        ON dbo.RimaInvoiceCancellation(MemoryId, OriginalTaxId) WHERE BlocksDuplicate=1;
    CREATE UNIQUE INDEX UX_RimaCancellation_Serial ON dbo.RimaInvoiceCancellation(Serial);
    CREATE INDEX IX_RimaCancellation_Invoice ON dbo.RimaInvoiceCancellation(InvoiceId, CreatedUtc DESC);
END;
IF OBJECT_ID(N'dbo.RimaCancellationEvent', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.RimaCancellationEvent (
        Id bigint IDENTITY NOT NULL CONSTRAINT PK_RimaCancellationEvent PRIMARY KEY,
        CancellationId uniqueidentifier NOT NULL REFERENCES dbo.RimaInvoiceCancellation(Id),
        Operation varchar(20) NOT NULL,
        State varchar(20) NOT NULL,
        HttpStatus int NULL,
        Message nvarchar(2000) NOT NULL,
        ResponseJson nvarchar(max) NULL,
        CreatedUtc datetime2(3) NOT NULL DEFAULT SYSUTCDATETIME()
    );
    CREATE INDEX IX_RimaCancellationEvent_Request ON dbo.RimaCancellationEvent(CancellationId, Id);
END;
COMMIT;
