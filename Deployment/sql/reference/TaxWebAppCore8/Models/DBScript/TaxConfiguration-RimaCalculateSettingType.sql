-- Run inside a transaction. Preserve every SettingValue and the active ServiceType.
IF OBJECT_ID(N'dbo.TaxConfiguration', N'U') IS NULL
    THROW 51000, 'dbo.TaxConfiguration does not exist.', 1;
IF COL_LENGTH(N'dbo.TaxConfiguration', N'SettingType') IS NULL
    THROW 51000, 'dbo.TaxConfiguration.SettingType does not exist.', 1;

IF COL_LENGTH(N'dbo.TaxConfiguration', N'SettingType') < 32
    ALTER TABLE dbo.TaxConfiguration ALTER COLUMN SettingType NVARCHAR(16) NOT NULL;

UPDATE dbo.TaxConfiguration
SET SettingType = N'RimaCalculate'
WHERE SettingKey IN (N'SBC', N'RIMA_V0_API_KEY')
  AND SettingType <> N'RimaCalculate';
