-- Target database: [Taxpayers_ِDB]. Source database {{SalesDatabase}} is read-only here.
-- Preserve the 87-column contract, financial formulas and existing join multiplicities.
-- Correct only the 12-hour indatim formatting to 24-hour time in both branches.
-- Keep the existing Z suffix and NULL-date behavior; no timezone conversion is inferred.

CREATE OR ALTER VIEW [dbo].[Uv_CalcTaxpayer_Header]
AS
SELECT SI.BookerStoreID,
       SI.BookerWorkstationID,
       SI.InvoiceID,
       TI.TypeID AS BaranTypeId,
       TI.ItemID,
       NULL AS bid,
       NULL AS bpc,
       NULL AS bbc,
       NULL AS bpn,
       NULL AS ft,
       NULL AS scln,
       NULL AS scc,
       NULL AS crn,
       NULL AS cdcn,
       NULL AS cdcd,
       NULL AS billid,
       NULL AS todam,
       NULL AS tonw,
       NULL AS torv,
       NULL AS tocv,
       1 AS setm,
       NULL AS insp,
       NULL AS tvop,
       '' AS taxid,
       ISNULL(CONVERT (NVARCHAR (4000), CONCAT(CAST (SI.InvoiceDate AS DATE), 'T', CONVERT (CHAR (8), SI.InvoiceDate, 108), 'Z')), N'') AS indatim,
       2 AS inty,
       SCF.TaxInnoNumber AS inno,
       N'' AS irtaxid,
       1 AS inp,
       CASE WHEN SI.ExpectedAmount < 0 THEN 4 ELSE 1 END AS ins,
       '10100812474' AS tins,
       NULL AS tinb,
       CASE WHEN IsIndividual = 1 THEN 1 WHEN IsIndividual = 0 THEN 2 END AS tob,
       NULL AS Tax17,
       NULL AS Indati2m,
       ICF.CommodityID AS sstid,
       I.Name AS sstt,
       OTM.TaxUnitID AS mu,
       TI.Quantity AS [am],
       NULL AS nw,
       TI.fee AS fee,
       NULL AS [cfee],
       NULL AS [cut],
       NULL AS [exr],
       NULL AS [ssrv],
       NULL AS [sscv],
       Calc.prdis AS [prdis],
       TI.dis AS [dis],
       TI.adis AS [adis],
       TI.vra AS [vra],
       TI.vam AS [vam],
       NULL AS [odt],
       NULL AS [odr],
       NULL AS [odam],
       NULL AS [olt],
       NULL AS [olr],
       NULL AS [sbc],
       NULL AS [olam],
       NULL AS [consfee],
       NULL AS [spro],
       NULL AS [bros],
       NULL AS [tcpbs],
       NULL AS [cop],
       NULL AS [vop],
       NULL AS [bsrn],
       TI.NewPayAmount AS [tsstam],
       NULL AS [iinn],
       NULL AS [acn],
       NULL AS [trmn],
       NULL AS [pmt],
       NULL AS [trn],
       NULL AS [pcn],
       NULL AS [pid],
       NULL AS [pdt],
       NULL AS [pv],
       SI.InvoiceTypeID,
       SI.InvoiceDate,
       CV.CustomerName,
       SI.BusinessDate,
       SI.InvoiceNumber,
       SUM(Calc.prdis) OVER (PARTITION BY SI.InvoiceID) AS tprdis,
       SUM(TI.dis) OVER (PARTITION BY SI.InvoiceID) AS tdis,
       SUM(TI.adis) OVER (PARTITION BY SI.InvoiceID) AS tadis,
       SUM(TI.vam) OVER (PARTITION BY SI.InvoiceID) AS tvam,
       SUM(TI.NewPayAmount) OVER (PARTITION BY SI.InvoiceID) AS tbill,
       SUM(TI.NewPayAmount) OVER (PARTITION BY SI.InvoiceID) AS cap,
       '1.0.0.2' AS Ver
FROM   {{SalesDatabase}}.[dbo].[SaleInvoice] AS SI WITH (NOLOCK)
       INNER JOIN
       [dbo].[Uv_CalcTaxpayer_Detail] AS TI
       ON TI.InvoiceID = SI.InvoiceID
       INNER JOIN
       {{SalesDatabase}}.[dbo].[Item] AS I WITH (NOLOCK)
       ON I.ItemID = TI.ItemID
       LEFT JOIN
       [dbo].[TaxUnitMapping] AS OTM
       ON OTM.UnitOfMeasureID = I.UnitOfMeasureID
       LEFT JOIN
       {{SalesDatabase}}.[dbo].[ItemCustomField] AS ICF WITH (NOLOCK)
       ON ICF.ItemID = I.ItemID
       LEFT OUTER JOIN
       {{SalesDatabase}}.[dbo].[SaleInvoiceCustomField] AS SCF WITH (NOLOCK)
       ON SCF.InvoiceID = SI.InvoiceID
       LEFT OUTER JOIN
       {{SalesDatabase}}.[dbo].[SaleInvoiceLineItemReference] AS SILIR WITH (NOLOCK)
       ON SILIR.InvoiceID = TI.InvoiceID
          AND SILIR.LineItemID = TI.LineItemID
       LEFT OUTER JOIN
       {{SalesDatabase}}.[dbo].[SaleInvoiceCustomField] AS SCFR WITH (NOLOCK)
       ON SCFR.InvoiceID = SILIR.ReferInvoiceID
       LEFT OUTER JOIN
       {{SalesDatabase}}.[dbo].[CustomerView] AS CV
       ON CV.CustomerID = SI.CustomerID
          AND CV.LanguageID = 314 CROSS APPLY (VALUES (ROUND(TI.fee * TI.Quantity, 0, 1))) AS Calc(prdis)
UNION ALL
SELECT BookerStoreID,
       BookerWorkstationID,
       DocumentID,
       TypeID,
       ItemID,
       bid,
       bpc,
       bbc,
       bpn,
       ft,
       scln,
       scc,
       crn,
       cdcn,
       cdcd,
       billid,
       todam,
       tonw,
       torv,
       tocv,
       setm,
       insp,
       tvop,
       taxid,
       ISNULL(CONVERT (NVARCHAR (4000), CONCAT(CAST (B.DocumentDate AS DATE), 'T', CONVERT (CHAR (8), B.DocumentDate, 108), 'Z')), N'') AS indatim,
       inty,
       inno,
       irtaxid,
       inp,
       ins,
       tins,
       tinb,
       tob,
       Tax17,
       Indati2m,
       sstid,
       sstt,
       mu,
       am,
       nw,
       fee,
       cfee,
       cut,
       exr,
       ssrv,
       sscv,
       prdis,
       dis,
       adis,
       vra,
       vam,
       odt,
       odr,
       odam,
       olt,
       olr,
       sbc,
       olam,
       consfee,
       spro,
       bros,
       tcpbs,
       cop,
       vop,
       bsrn,
       tsstam,
       iinn,
       acn,
       trmn,
       pmt,
       trn,
       pcn,
       pid,
       pdt,
       pv,
       DocumentTypeID,
       DocumentDate,
       CustomerName,
       BusinessDate,
       DocumentCode,
       tprdis,
       tdis,
       tadis,
       tvam,
       tbill,
       cap,
       '1.0.0.1' AS Ver
FROM   [dbo].[UV_TaxInfo_BulkSale] AS B;


