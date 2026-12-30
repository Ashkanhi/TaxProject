-- Compatibility entry point; all calculation lives in the independent Usp_UpdateTaxCartable.
CREATE OR ALTER PROCEDURE dbo.Usp_IndependentRima_LoadInvoices
 @FromDate datetime2,@ToDateExclusive datetime2,@StoreIds nvarchar(max)=NULL
AS
BEGIN
 SET NOCOUNT ON;
 EXEC dbo.Usp_UpdateTaxCartable @FromDate=@FromDate,@ToDateExclusive=@ToDateExclusive,@StoreIds=@StoreIds;
END;
