CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentSaveInvoiceLogInsert]
@ReferenceNumber NVARCHAR(100),@Status NVARCHAR(50),@UId NVARCHAR(100),@Data NVARCHAR(MAX),@PacketType NVARCHAR(50)
AS
BEGIN
	SET NOCOUNT ON;

	DECLARE @TaxGovermentInvoiceInfoId BIGINT;
	SELECT @TaxGovermentInvoiceInfoId = TaxGovermentInvoiceInfoId FROM [dbo].[TaxGovermentInvoiceInfo] WHERE ReferenceNumber = @ReferenceNumber;

	INSERT INTO [dbo].[TaxGovermentSendLog](TaxGovermentInvoiceInfoId,RefrenceId,[Status],[UId],[Date],Json,PacketType)
		SELECT @TaxGovermentInvoiceInfoId,@ReferenceNumber,@Status,@UId,GETDATE(),@Data,@PacketType
END

