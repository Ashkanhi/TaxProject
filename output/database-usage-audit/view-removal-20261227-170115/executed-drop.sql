SET XACT_ABORT ON;
IF DB_NAME() <> N'Taxpayers_ِDB' THROW 51000, N'Unexpected database; stopped.', 1;
DROP VIEW IF EXISTS [dbo].[UV_TaxInfo];
DROP VIEW IF EXISTS [dbo].[UV_TaxInfoOld];
DROP VIEW IF EXISTS [dbo].[Uv_TaxInvoice];
DROP VIEW IF EXISTS [dbo].[Uv_TaxInvoiceOld];
