-- READ ONLY. This script returns database definitions, not invoice data.
-- Save the results in a restricted location: customer modules may contain literals.
SET NOCOUNT ON;
SELECT SCHEMA_NAME(o.schema_id) AS SchemaName,o.name,o.type_desc,m.definition
FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id=o.object_id
WHERE o.is_ms_shipped=0 AND (o.name LIKE N'TaxGoverment%' OR o.name LIKE N'%TaxHistory%'
 OR o.name LIKE N'UV%Tax%' OR o.name LIKE N'UV%Tiss%' OR o.name=N'Usp_TaxCartable_DetailInfo')
ORDER BY o.type_desc,o.name;
SELECT OBJECT_SCHEMA_NAME(d.referencing_id) AS ReferencingSchema,
 OBJECT_NAME(d.referencing_id) AS ReferencingObject,d.referenced_server_name,
 d.referenced_database_name,d.referenced_schema_name,d.referenced_entity_name
FROM sys.sql_expression_dependencies d
WHERE OBJECT_NAME(d.referencing_id) LIKE N'%Tax%'
 OR OBJECT_NAME(d.referencing_id) LIKE N'%Tiss%'
 OR d.referenced_entity_name=N'TaxHistory';
SELECT tr.name,OBJECT_SCHEMA_NAME(tr.parent_id) AS ParentSchema,
 OBJECT_NAME(tr.parent_id) AS ParentName,tr.is_disabled,m.definition
FROM sys.triggers tr LEFT JOIN sys.sql_modules m ON m.object_id=tr.object_id
WHERE tr.is_ms_shipped=0;
-- SQL Agent jobs are separate in msdb. DBA may run the following query there:
-- SELECT j.name,s.step_id,s.step_name,s.database_name,s.command
-- FROM msdb.dbo.sysjobs j JOIN msdb.dbo.sysjobsteps s ON s.job_id=j.job_id
-- WHERE s.command LIKE N'%TaxHistory%';
-- Dynamic SQL, synonyms, cross-server modules and encrypted definitions need manual review.
