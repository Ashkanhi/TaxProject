CREATE OR ALTER VIEW [dbo].[Uv_CalcTaxpayer_Detail]
AS
SELECT
    SI.ExpectedAmount,
    SILI.InvoiceID,
    SILI.TypeID,
    SILI.LineItemID,
    SILI.ItemID,
    Base.vra,
    SILI.ManualDiscount,
    SILI.PriceAmount,
    Base.Quantity,
    Base.TotalDiscount,
    Discount.TotalDiscountPerLine,
    Calc.TotalDiscountPercent,
    vop = 0,
    Calc.fee,
    LineDiscount.dis,
    Net.adis,
    Tax.vam,
    NewPayAmount = Net.adis + Tax.vam,
    Ver = '1.0.0.2'
FROM [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoice] AS SI WITH (NOLOCK)
INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[SaleInvoiceLineItem] AS SILI WITH (NOLOCK)
    ON SILI.InvoiceID = SI.InvoiceID
-- The source view only joins ItemDepartmentAssignment to Department. Read
-- that pair directly so Department is joined once, preserving its original
-- committed read for the tax/toll rates.
INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[ItemDepartmentAssignment] AS IDA WITH (NOLOCK)
    ON IDA.ItemID = SILI.ItemID
    AND IDA.TypeID = 3
INNER JOIN [RWP_Sale_DB_Bakhshi].[dbo].[Department] AS D
    ON D.DepartmentID = IDA.DepartmentID
CROSS APPLY
(
    VALUES
    (
        D.TaxAmount + D.TollAmount,
        SILI.Quantity + SILI.BonusQuantity,
        ISNULL(SILI.DiscountAmount, 0)
            + ISNULL(SILI.InvoiceDiscount, 0)
            + ISNULL(SILI.ManualDiscount, 0)
    )
) AS Base(vra, Quantity, TotalDiscount)
CROSS APPLY
(
    VALUES
    (
        CASE WHEN Base.Quantity > 0
            THEN Base.TotalDiscount / Base.Quantity
            ELSE 0
        END
    )
) AS Discount(TotalDiscountPerLine)
CROSS APPLY
(
    VALUES
    (
        CASE WHEN SILI.PriceAmount > 0
            THEN (Discount.TotalDiscountPerLine / SILI.PriceAmount) * 100
            ELSE 0
        END,
        ROUND
        (
            CAST
            (
                CASE WHEN SILI.IsPriceWithTax = 1
                    THEN SILI.PriceAmount / ((Base.vra / 100) + 1)
                    ELSE SILI.PriceAmount
                END
                AS decimal(18, 8)
            ),
            0
        )
    )
) AS Calc(TotalDiscountPercent, fee)
CROSS APPLY
(
    VALUES (ROUND(Calc.fee * Base.Quantity, 0, 1))
) AS Gross(Amount)
CROSS APPLY
(
    VALUES (FLOOR((Gross.Amount * Calc.TotalDiscountPercent) / 100))
) AS LineDiscount(dis)
CROSS APPLY
(
    VALUES (FLOOR(Gross.Amount - LineDiscount.dis))
) AS Net(adis)
CROSS APPLY
(
    VALUES (FLOOR((Base.vra / 100) * Net.adis))
) AS Tax(vam)
WHERE SI.BusinessDate > CONVERT(date, '20240320', 112)
    AND SI.InvoiceTypeID IS NULL;

