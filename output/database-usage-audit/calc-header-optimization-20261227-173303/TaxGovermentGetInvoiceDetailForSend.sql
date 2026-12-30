 


CREATE OR ALTER PROCEDURE [dbo].[TaxGovermentGetInvoiceDetailForSend] --'E5034264-BFF6-4B15-A692-31E7C5861DEB',1,0
(
    @InvoiceID NVARCHAR(50) = '',
    @IsReturn BIT = 0,
	@IsForTis bit=0
)
AS
BEGIN
if(@IsForTis=0)
begin
		select 
				[Sstid]
			  ,[Sstt]
			  ,[Mu]= Mu
			  ,[Am]=convert(decimal(26,8),am)
			  ,[Fee]=convert(decimal(26,8),fee)
			  ,Cfee=NULL--CONVERT(nvarchar, cfee)
			  ,Cut=NULL--CONVERT(nvarchar, cut)
			  ,Exr=NULL--CONVERT(DECIMAL, cfee)
			  ,[Prdis]=cast(prdis as decimal(18,0))
			  ,[Dis]=convert(decimal(18,0),Dis)
			  ,[Adis]=convert(decimal(18,0),Adis)
			  ,[Vra]=convert(decimal(5,2),vra)
			  ,[Vam]=CONVERT(DECIMAL(18,0), ISNULL(Vam,0))
			  ,[Odt]=NULL--CONVERT(nvarchar, odt)
			  ,[Odr]=NULL--CONVERT(DECIMAL(5,2), odr)
			  ,[Odam]=NULL--CONVERT(DECIMAL(18,0), odam)
			 ,[Olt]=NULL
			  ,[Olr]=CONVERT(DECIMAL(18,0),isnull( Olr,0))
			  ,[Olam]=CONVERT(DECIMAL(18,0),isnull (olam,0))
			  ,[Consfee]=NULL--CONVERT(DECIMAL, Consfee)
			  ,[Spro]=NULL--CONVERT(DECIMAL, Spro)
			  ,[Bros]=NULL--CONVERT(DECIMAL, Bros)
			  ,[Tcpbs]=NULL--CONVERT(DECIMAL, Tcpbs)
			  ,[Cop]=CONVERT(DECIMAL(18,0), 0)
			  ,[Vop]=CONVERT(DECIMAL, Vop)
			  ,[Bsrn]=NULL--CONVERT(nvarchar, bsrn)
			  ,[Tsstam]=convert(decimal(18,0),floor((isnull(vam,0)+isnull(adis,0))))--+isnull(ada,0)+isnull(vam,0)
			  ,[Nw]=NULL--CONVERT(DECIMAL, Nw)
			  ,[Ssrv]=CONVERT(DECIMAL(18,0), ssrv)
			  ,[Sscv]=NULL--CONVERT(DECIMAL, Sscv)
			  ,[InvoiceId]
			  ,[Date]  = GETDATE() 

				into #tmp
		from [dbo].[Uv_CalcTaxpayer_Header]
		where InvoiceID =@InvoiceID--'87BF88F0-9E29-446A-B41A-780FDFC2341A'-- 

    INSERT INTO [dbo].[TaxGovermentInoiceDetailLog]
    SELECT [Sstid]
			  ,[Sstt]
			  ,[Mu]= Mu
			  ,[Am]
			  ,[Fee]
			  ,[Prdis]
			  ,[Dis]
			  ,[Adis]
			  ,[Vra]
			  ,[Vam]
			  ,[Odt]
			  ,[Odr]
			  ,[Odam]
			  ,[Olt]
			  ,[Olr]
			  ,[Olam]
			  ,[Consfee]=CONVERT(DECIMAL, Consfee)
			  ,[Spro]=CONVERT(DECIMAL, Spro)
			  ,[Bros]=CONVERT(DECIMAL, Bros)
			  ,[Tcpbs]=CONVERT(DECIMAL, Tcpbs)
			  ,[Cop]=CONVERT(DECIMAL, Cop)
			  ,[Vop]=CONVERT(DECIMAL, Vop)
			  ,[Bsrn]
			  ,[Tsstam]
			  ,[Nw]=CONVERT(DECIMAL, Nw)
			  ,[Ssrv]=CONVERT(DECIMAL, Ssrv)
			  ,[Sscv]=CONVERT(DECIMAL, Sscv)
			  ,[InvoiceId]
			  ,[Date]  = [Date]
    FROM #tmp;
    SELECT *
    FROM #tmp;
    DROP TABLE #tmp;
	end
	else
	begin
		select 
				*
			  ,[Date]  = GETDATE() 

				into #tmpTis
		from [dbo].[Uv_CalcTaxpayer_Header]
		where InvoiceID =@InvoiceID--'87BF88F0-9E29-446A-B41A-780FDFC2341A'-- 

    INSERT INTO [dbo].[TaxGovermentInoiceDetailLog]
    SELECT [Sstid]
			  ,[Sstt]
			  ,[Mu]
			  ,[Am]
			  ,[Fee]
			  ,[Prdis]
			  ,[Dis]
			  ,[Adis]
			  ,[Vra]
			  ,[Vam]
			  ,[Odt]
			  ,[Odr]
			  ,[Odam]
			  ,[Olt]
			  ,[Olr]
			  ,[Olam]
			  ,[Consfee]
			  ,[Spro]
			  ,[Bros]
			  ,[Tcpbs]
			  ,[Cop]
			  ,[Vop]
			  ,[Bsrn]
			  ,[Tsstam]
			  ,[Nw]
			  ,[Ssrv]
			  ,[Sscv]
			  ,[InvoiceId]
			  ,[Date]  =[Date]
    FROM #tmpTis;
    SELECT 
			   sstid
			  ,sstt
			  ,mu
			  ,cast(isnull(am,0) as money )am
			  ,cast(isnull(fee,0) as int)fee
			  ,cfee
			  ,cut
			  ,exr
			  ,cast(isnull(prdis,0) as int)prdis
			  ,cast(isnull(Dis,0) as int)dis
			  ,cast(isnull(Adis,0) as int)adis
			  ,cast(isnull(Vra,0) as int)vra
			  ,cast(isnull(Vam,0) as int)vam
			  ,odt
			  ,odr
			  ,odam
			 ,olt
			  ,olr
			  ,olam
			  ,consfee
			  ,spro
			  ,bros
			  ,tcpbs
			  ,cop
			  ,vop
			  ,Bsrn
			  ,cast(isnull(Tsstam,0) as int)tsstam
			  ,nw
			  ,ssrv
			  ,sscv
			  ,InvoiceID
			  ,[Date] 
    FROM #tmpTis;
    DROP TABLE #tmpTis;
	end
END;

