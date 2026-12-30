 
 
  

CREATE PROCEDURE [dbo].[TaxGovermentGetListInvoiceHeaderForShow]
    @InvoiceType SMALLINT = 0,
    @InvoiceNumberFrom NVARCHAR(50) = '',
	@InvoiceNumberTo NVARCHAR(50) = '',
	@DateFrom NVARCHAR(50) = '',
	@DateTo NVARCHAR(50) = '',
	@Status smallint='',
	@JustLast bit=0,
	@CompanyID NVARCHAR(50)='',
	@StorID int=0
AS
BEGIN

  DECLARE @fromDate date =NULL,@toDate Date =NULL

	IF(@DateFrom<>'')
			BEGIN
				SET  @fromDate=dbo.ConvertToGregorianDate(@DateFrom)
											 
			END 
	   ELSE 
			BEGIN 
				SET @fromDate=DATEADD(DAY,-2, GETDATE())		
			END 

	IF(@DateTo<>'')
			BEGIN
				SET  @toDate=dbo.ConvertToGregorianDate(@DateTo)
											 
			END 
	   ELSE 
			BEGIN 
				SET @toDate=  GETDATE()		
			END
 
 --select NEWID()


 
		UPDATE TH SET SendStat =  3 
			FROM TaxHistory TH 
				INNER JOIN  TaxGovermentInvoiceFinal TF 
					ON TH.ReferenceNumber = TF.InvoiceId
			WHERE Done = 0 

		UPDATE TH SET SendStat =  4 
		FROM TaxHistory TH 
			INNER JOIN  TaxGovermentInvoiceFinal TF 
				ON TH.ReferenceNumber = TF.InvoiceId
		WHERE Done = 1 

	
	 UPDATE TH SET SendStat =  2 
		FROM TaxHistory TH 
			INNER JOIN  TaxGovermentInvoiceFinal TF 
				ON TH.ReferenceNumber = TF.InvoiceId
		WHERE Done = 2 



	IF @Status<>  2   
	BEGIN 

	SELECT ( isnull( case when @Status=2 then ReferenceNumber else TH.[InvoiceId] end , 'F056798A-1BA9-42CC-B6A5-6E68E95D5414')  )InvoiceId
		  ,[StorName]
		  ,[CustomerName]
		  ,[InvoiceNumberSt]
		  ,[TotalPrice]
		  ,[TotalDiscount]
		  ,[TotalTax]
		  ,[NetPrice]
		  ,CreateDate  = BusinessDate
		  ,TH.SendStat 
		  ,  InvoiceDescription =  SF.TaxInnoNumber
		  --, @fromDate  fromDate 
		  --, @toDate toDate
	  FROM TaxHistory TH
	  	LEFT JOIN SaleInvoiceCustomField SF 
				ON SF.InvoiceID = TH.InvoiceId 
		WHERE TH.BusinessDate BETWEEN @fromDate AND @toDate
		AND TH.SendStat = @Status 
	END 
ELSE 
	
	BEGIN 	SELECT ( isnull( case when @Status=2 then TH.ReferenceNumber else TH.[InvoiceId] end , 'F056798A-1BA9-42CC-B6A5-6E68E95D5414')  )InvoiceId
		  ,[StorName]
		  ,[CustomerName]
		  ,[InvoiceNumberSt]
		  ,[TotalPrice]
		  ,[TotalDiscount]
		  ,[TotalTax]
		  ,[NetPrice]
		  ,CreateDate  = BusinessDate
		  ,TH.SendStat  
		  ,  InvoiceDescription =  SF.TaxInnoNumber
		  --, @fromDate  fromDate 
		  --, @toDate toDate
	  FROM TaxHistory TH		
			INNER JOIN TaxGovermentInvoiceInfo TG 
				ON TH.InvoiceId = TG.InvoiceId 
			LEFT JOIN SaleInvoiceCustomField SF 
				ON SF.InvoiceID = TH.InvoiceId 
			INNER JOIN TaxGovermentInvoiceFinal TF 
				ON TG.ReferenceNumber = TF.LastRefrenceId  
		WHERE TH.BusinessDate BETWEEN @fromDate AND @toDate
		AND TH.SendStat = @Status 
		AND TF.Done IS NULL 


	END 


 END



