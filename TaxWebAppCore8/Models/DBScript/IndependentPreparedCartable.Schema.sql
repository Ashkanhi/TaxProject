-- IndependentRimaCalculate only. Existing tables and records are preserved.
IF EXISTS(SELECT 1 FROM sys.tables WHERE name IN(N'SaleInvoice',N'Item',N'Store'))
 THROW 51000,N'این اسکریپت برای دیتابیس فروش نیست.',1;
IF OBJECT_ID(N'dbo.TaxpayerInvoiceHeader',N'U') IS NULL
BEGIN
 CREATE TABLE dbo.TaxpayerInvoiceHeader(
  PreparedId bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_TaxpayerInvoiceHeader PRIMARY KEY,
  [StoreId] int NULL,
  [WorkstationId] int NULL,
  [InvoiceId] uniqueidentifier NOT NULL,
  [BuyerIdentityCode] nvarchar(200) NULL,
  [BuyerPostalCode] nvarchar(200) NULL,
  [BuyerBranchCode] nvarchar(200) NULL,
  [BuyerPassportNumber] nvarchar(200) NULL,
  [FlightType] int NULL,
  [SellerCustomsLicenseNumber] nvarchar(200) NULL,
  [SellerCustomsCode] nvarchar(200) NULL,
  [ContractRegistrationNumber] nvarchar(200) NULL,
  [CustomsDeclarationNumber] nvarchar(200) NULL,
  [CustomsDeclarationDate] int NULL,
  [BillIdentifier] nvarchar(200) NULL,
  [TotalOtherDutyAmount] int NULL,
  [TotalNetWeight] int NULL,
  [TotalRialValue] int NULL,
  [TotalCurrencyValue] int NULL,
  [SettlementMethod] int NULL,
  [CreditPaymentAmount] int NULL,
  [TotalVatPaymentAmount] int NULL,
  [SourceTaxIdentifier] nvarchar(200) NULL,
  [SourceIssuedAtText] nvarchar(4000) NULL,
  [InvoiceType] int NULL,
  [TaxInvoiceSerial] nvarchar(200) NULL,
  [ReferencedTaxIdentifier] nvarchar(200) NULL,
  [InvoicePattern] int NULL,
  [InvoiceSubject] int NULL,
  [SourceSellerTaxNumber] nvarchar(200) NULL,
  [BuyerTaxNumber] nvarchar(200) NULL,
  [BuyerType] int NULL,
  [LegalArticle17Tax] int NULL,
  [SourceSecondaryIssuedAt] int NULL,
  [SellerBranchCode] nvarchar(200) NULL,
  [PaymentSwitchNumber] nvarchar(200) NULL,
  [PaymentAcceptorNumber] nvarchar(200) NULL,
  [PaymentTerminalNumber] nvarchar(200) NULL,
  [PaymentMethod] int NULL,
  [PaymentTrackingNumber] nvarchar(200) NULL,
  [PaymentCardNumber] nvarchar(200) NULL,
  [PaymentPayerIdentifier] nvarchar(200) NULL,
  [PaymentDate] int NULL,
  [PaymentAmount] int NULL,
  [SourceInvoiceTypeId] int NULL,
  [InvoiceDate] datetime NULL,
  [CustomerName] nvarchar(302) NULL,
  [BusinessDate] date NULL,
  [InvoiceNumber] nvarchar(50) NULL,
  [TotalBeforeDiscount] decimal(38,6) NULL,
  [TotalDiscount] decimal(38,0) NULL,
  [TotalAfterDiscount] decimal(38,0) NULL,
  [TotalTax] decimal(38,0) NULL,
  [PayableAmount] decimal(38,0) NULL,
  [CashPaymentAmount] decimal(38,0) NULL,
  [CalculationVersion] varchar(7) NULL,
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
  [SourceDocumentTypeId] int NULL,
  [SourceItemId] uniqueidentifier NULL,
  [CommodityCode] nvarchar(100) NULL,
  [ItemName] nvarchar(255) NULL,
  [TaxUnitCode] int NULL,
  [Quantity] decimal(38,6) NULL,
  [NetWeight] int NULL,
  [UnitPrice] decimal(38,9) NULL,
  [ForeignUnitPrice] int NULL,
  [CurrencyCode] nvarchar(200) NULL,
  [ExchangeRate] int NULL,
  [RialSalesValue] int NULL,
  [ForeignSalesValue] int NULL,
  [LineBeforeDiscount] decimal(38,6) NULL,
  [LineDiscount] decimal(38,0) NULL,
  [LineAfterDiscount] decimal(38,0) NULL,
  [VatRate] decimal(19,3) NULL,
  [VatAmount] decimal(38,0) NULL,
  [OtherDutyTitle] nvarchar(200) NULL,
  [OtherDutyRate] int NULL,
  [OtherDutyAmount] int NULL,
  [OtherLegalTitle] nvarchar(200) NULL,
  [OtherLegalRate] int NULL,
  [OtherLegalAmount] int NULL,
  [ConstructionFee] int NULL,
  [SellerProfit] int NULL,
  [BrokerFee] int NULL,
  [TotalConstructionProfitBrokerage] int NULL,
  [ContractorPayment] int NULL,
  [VatPayment] int NULL,
  [SalesContractRegistration] nvarchar(200) NULL,
  [LinePayableAmount] decimal(38,0) NULL,
  CONSTRAINT PK_TaxpayerInvoiceDetail PRIMARY KEY(InvoiceId,LineNumber),
  CONSTRAINT FK_TaxpayerInvoiceDetail_Header FOREIGN KEY(InvoiceId) REFERENCES dbo.TaxpayerInvoiceHeader(InvoiceId)
 );
END;

-- Independent database only: support current-state and send-receipt lookups.
IF OBJECT_ID(N'dbo.tTaxHistoryStateParallel',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.tTaxHistoryStateParallel') AND name=N'IX_IndependentRima_StateInvoice')
 CREATE INDEX IX_IndependentRima_StateInvoice ON dbo.tTaxHistoryStateParallel(fInvoiceID) INCLUDE(fSendState);
IF OBJECT_ID(N'dbo.tSendInvoiceTaxTissLog',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.tSendInvoiceTaxTissLog') AND name=N'IX_IndependentRima_SendInvoice')
 CREATE INDEX IX_IndependentRima_SendInvoice ON dbo.tSendInvoiceTaxTissLog(fInvoiceID,fStatus);
IF OBJECT_ID(N'dbo.TaxGovermentInvoiceInfo',N'U') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM sys.indexes WHERE object_id=OBJECT_ID(N'dbo.TaxGovermentInvoiceInfo') AND name=N'IX_IndependentRima_ReceiptInvoice')
 CREATE INDEX IX_IndependentRima_ReceiptInvoice ON dbo.TaxGovermentInvoiceInfo(InvoiceId) INCLUDE(ReferenceNumber);
