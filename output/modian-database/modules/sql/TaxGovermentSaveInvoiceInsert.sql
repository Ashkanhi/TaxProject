CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentSaveInvoiceInsert]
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
END
