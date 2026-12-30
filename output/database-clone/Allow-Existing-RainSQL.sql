/* Run only after approval: trust the exact assembly already installed in the source.
   This adds one server allowlist entry. It does not enable TRUSTWORTHY, disable CLR
   strict security, change the existing database, or change any application setting. */
USE [master];
GO
SET NOCOUNT ON;
DECLARE @ExpectedHash varbinary(64) =
    0x5FAA34CEEEEDFF740CAED108C7146D5753DB19D0D2B5D72F09994C0CAA77CA0144ECF51128944EA7AD8B9643CEA38D9B6E0E0D91506C8FB5EFF00C5EE2213A52;
DECLARE @ActualHash varbinary(64);
SELECT @ActualHash = HASHBYTES('SHA2_512', af.content)
FROM [RWP_Sale_DB_Bakhshi].sys.assemblies a
JOIN [RWP_Sale_DB_Bakhshi].sys.assembly_files af ON af.assembly_id=a.assembly_id
WHERE a.name=N'Rain.SQL' AND a.is_user_defined=1 AND af.file_id=1;
IF @ActualHash IS NULL OR @ActualHash <> @ExpectedHash
    THROW 51000, 'The source assembly differs from the reviewed copy. No trust entry was added.', 1;
IF NOT EXISTS (SELECT 1 FROM sys.trusted_assemblies WHERE hash=@ExpectedHash)
    EXEC sys.sp_add_trusted_assembly @hash=@ExpectedHash,
        @description=N'Rain.SQL: exact existing RWP_Sale_DB_Bakhshi assembly for schema-only Rima database';
SELECT description, CONVERT(varchar(128), hash, 2) AS AssemblyHash
FROM sys.trusted_assemblies WHERE hash=@ExpectedHash;
GO
