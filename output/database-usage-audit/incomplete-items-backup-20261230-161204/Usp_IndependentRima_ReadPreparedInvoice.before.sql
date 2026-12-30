CREATE   PROCEDURE dbo.Usp_IndependentRima_ReadPreparedInvoice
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
 SELECT H.[StoreId] AS [BookerStoreID],
        H.[WorkstationId] AS [BookerWorkstationID],
        H.[InvoiceId] AS [InvoiceID],
        D.[SourceDocumentTypeId] AS [BaranTypeId],
        D.[SourceItemId] AS [ItemID],
        H.[BuyerIdentityCode] AS [bid],
        H.[BuyerPostalCode] AS [bpc],
        H.[BuyerBranchCode] AS [bbc],
        H.[BuyerPassportNumber] AS [bpn],
        H.[FlightType] AS [ft],
        H.[SellerCustomsLicenseNumber] AS [scln],
        H.[SellerCustomsCode] AS [scc],
        H.[ContractRegistrationNumber] AS [crn],
        H.[CustomsDeclarationNumber] AS [cdcn],
        H.[CustomsDeclarationDate] AS [cdcd],
        H.[BillIdentifier] AS [billid],
        H.[TotalOtherDutyAmount] AS [todam],
        H.[TotalNetWeight] AS [tonw],
        H.[TotalRialValue] AS [torv],
        H.[TotalCurrencyValue] AS [tocv],
        H.[SettlementMethod] AS [setm],
        H.[CreditPaymentAmount] AS [insp],
        H.[TotalVatPaymentAmount] AS [tvop],
        H.[SourceTaxIdentifier] AS [taxid],
        CAST(NULL AS bigint) AS [indatim],
        H.[InvoiceType] AS [inty],
        H.[TaxInvoiceSerial] AS [inno],
        H.[ReferencedTaxIdentifier] AS [irtaxid],
        H.[InvoicePattern] AS [inp],
        H.[InvoiceSubject] AS [ins],
        H.[SourceSellerTaxNumber] AS [tins],
        H.[BuyerTaxNumber] AS [tinb],
        H.[BuyerType] AS [tob],
        H.[LegalArticle17Tax] AS [Tax17],
        CAST(NULL AS bigint) AS [Indati2m],
        D.[CommodityCode] AS [sstid],
        D.[ItemName] AS [sstt],
        D.[TaxUnitCode] AS [mu],
        D.[Quantity] AS [am],
        D.[NetWeight] AS [nw],
        D.[UnitPrice] AS [fee],
        D.[ForeignUnitPrice] AS [cfee],
        D.[CurrencyCode] AS [cut],
        D.[ExchangeRate] AS [exr],
        D.[RialSalesValue] AS [ssrv],
        D.[ForeignSalesValue] AS [sscv],
        D.[LineBeforeDiscount] AS [prdis],
        D.[LineDiscount] AS [dis],
        D.[LineAfterDiscount] AS [adis],
        D.[VatRate] AS [vra],
        D.[VatAmount] AS [vam],
        D.[OtherDutyTitle] AS [odt],
        D.[OtherDutyRate] AS [odr],
        D.[OtherDutyAmount] AS [odam],
        D.[OtherLegalTitle] AS [olt],
        D.[OtherLegalRate] AS [olr],
        H.[SellerBranchCode] AS [sbc],
        D.[OtherLegalAmount] AS [olam],
        D.[ConstructionFee] AS [consfee],
        D.[SellerProfit] AS [spro],
        D.[BrokerFee] AS [bros],
        D.[TotalConstructionProfitBrokerage] AS [tcpbs],
        D.[ContractorPayment] AS [cop],
        D.[VatPayment] AS [vop],
        D.[SalesContractRegistration] AS [bsrn],
        D.[LinePayableAmount] AS [tsstam],
        H.[PaymentSwitchNumber] AS [iinn],
        H.[PaymentAcceptorNumber] AS [acn],
        H.[PaymentTerminalNumber] AS [trmn],
        H.[PaymentMethod] AS [pmt],
        H.[PaymentTrackingNumber] AS [trn],
        H.[PaymentCardNumber] AS [pcn],
        H.[PaymentPayerIdentifier] AS [pid],
        H.[PaymentDate] AS [pdt],
        H.[PaymentAmount] AS [pv],
        H.[SourceInvoiceTypeId] AS [InvoiceTypeID],
        H.[InvoiceDate] AS [InvoiceDate],
        H.[CustomerName] AS [CustomerName],
        H.[BusinessDate] AS [BusinessDate],
        H.[InvoiceNumber] AS [InvoiceNumber],
        H.[TotalBeforeDiscount] AS [tprdis],
        H.[TotalDiscount] AS [tdis],
        H.[TotalAfterDiscount] AS [tadis],
        H.[TotalTax] AS [tvam],
        H.[PayableAmount] AS [tbill],
        H.[CashPaymentAmount] AS [cap],
        H.[CalculationVersion] AS [Ver] FROM dbo.TaxpayerInvoiceHeader H JOIN dbo.TaxpayerInvoiceDetail D ON D.InvoiceId=H.InvoiceId
 WHERE H.InvoiceId=@InvoiceID ORDER BY D.LineNumber;
 IF @OwnTransaction=1 COMMIT TRANSACTION;
 END TRY
 BEGIN CATCH
  IF @OwnTransaction=1 AND XACT_STATE()<>0 ROLLBACK TRANSACTION;
  ELSE IF @OwnTransaction=0 AND XACT_STATE()=1 ROLLBACK TRANSACTION IndependentPreparedRead;
  THROW;
 END CATCH
END;
