-- READ ONLY. Run on the database containing dbo.TaxConfiguration.
SET NOCOUNT ON;
SELECT DB_NAME() AS DatabaseName,SUSER_SNAME() AS LoginName;
IF OBJECT_ID(N'dbo.TaxConfiguration',N'U') IS NULL
BEGIN
 SELECT N'MISSING_OR_NOT_VISIBLE' AS Result;
 RETURN;
END;
SELECT c.name,TYPE_NAME(c.system_type_id) AS TypeName,c.max_length,c.is_nullable,c.collation_name
FROM sys.columns c WHERE c.object_id=OBJECT_ID(N'dbo.TaxConfiguration');
SELECT HAS_PERMS_BY_NAME(N'dbo.TaxConfiguration','OBJECT','SELECT') AS CanRead,
 HAS_PERMS_BY_NAME(N'dbo.TaxConfiguration','OBJECT','INSERT') AS CanInsert,
 HAS_PERMS_BY_NAME(N'dbo.TaxConfiguration','OBJECT','UPDATE') AS CanUpdate;
-- Dynamic SQL also works when an old table lacks SettingType.
EXEC sys.sp_executesql N'SELECT COUNT_BIG(*) AS SettingCount FROM dbo.TaxConfiguration;';
IF COL_LENGTH(N'dbo.TaxConfiguration',N'SettingType') IS NOT NULL
 EXEC sys.sp_executesql N'SELECT SettingType,COUNT_BIG(*) AS SettingCount
 FROM dbo.TaxConfiguration GROUP BY SettingType;';
-- Only ServiceType is returned. Passwords, keys and connection values are not printed.
EXEC sys.sp_executesql N'SELECT SettingValue AS ActiveService FROM dbo.TaxConfiguration
 WHERE SettingKey=N''ServiceType'';';
