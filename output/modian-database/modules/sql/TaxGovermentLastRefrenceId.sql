CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentLastRefrenceId]
AS
BEGIN
    DECLARE @time INT;
    SELECT @time = ISNULL(ResponseCheckerTimeInSec, 180)
    FROM [dbo].[TaxGovermentSettingInfo];

    SELECT TOP 1
           LastRefrenceId
    FROM [dbo].[TaxGovermentInvoiceFinal]
    WHERE LOWER(LastStatus) IN ( 'pending', 'sent' )
          AND
          (
              DATEADD(SECOND, @time, LastResponseCheckTime) < GETDATE()
              OR LastResponseCheckTime IS NULL
          ) 
END;
