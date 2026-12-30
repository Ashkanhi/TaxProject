


CREATE VIEW [dbo].[UV_TaxSaleInvocie]
as 

SELECT -- UniqueID=   RIGHT(REPLICATE('9', 10 - LEN(ID) ) +  CAST(ID AS NVARCHAR(10)), 10)
		--, 
		UniqueID= ID , 
		* 
		
FROM (

SELECT
	   ID = ROW_NUMBER() OVER (  ORDER BY ( InvoiceDate ) ) + 1000000000
	  ,[BookerStoreID]
      ,[BookerWorkstationID]
      ,[InvoiceID]
      ,[InvoiceDate]
      ,[BusinessDate]
      ,[InvoiceNumber]
      ,[InvoiceTypeID]
      ,[CustomerID]
      ,[ExpectedAmount]
      ,[CreationUser]
      ,[CreationDate]
      ,[ModifyUser]
      ,[ModifyDate]
      ,[AuthorizeUser]
      ,[IsOnlineSale]
      ,[ScanCount]
      ,[InvoiceTime]
      ,[SaleChannelID]
      ,[StockID]
	 
  FROM [dbo].[SaleInvoice] TS 
  WHERE  TS.BusinessDate > '2024-03-20'	
  ) AS T 

