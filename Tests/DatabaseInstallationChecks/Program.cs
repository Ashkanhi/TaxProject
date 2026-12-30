using System.Data.SqlClient;
using System.Text.Json;
using Microsoft.Extensions.Configuration;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;

if (args is not ["--configuration", var path]) throw new ArgumentException("Pass --configuration APPSETTINGS_PATH; only disposable databases are changed.");
using var configFile = JsonDocument.Parse(File.ReadAllText(path));
var template = new SqlConnectionStringBuilder(configFile.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
var original = template.InitialCatalog;
var suffix = Guid.NewGuid().ToString("N");
var salesA = "Codex_Installation_A_" + suffix;
var salesB = "Codex_Installation_B_']_" + suffix;
var target = "Codex_Installation_Tax_" + suffix;
var rollbackTarget = "Codex_Installation_Rollback_" + suffix;
var created = new List<string>();
int checks = 0;
string Q(string name) => DatabaseInstallationCatalog.Identifier(name);
string Connection(string database) => new SqlConnectionStringBuilder(template.ConnectionString) { InitialCatalog = database, Pooling = false, ConnectTimeout = 10 }.ConnectionString;
object? Sql(string database, string sql)
{
    using var connection = new SqlConnection(Connection(database)); connection.Open();
    using var command = new SqlCommand(sql, connection) { CommandTimeout = 120 };
    return command.ExecuteScalar();
}
void Check(bool valid, string message)
{
    if (!valid) throw new InvalidOperationException(message);
    checks++; Console.WriteLine("PASS: " + message);
}
bool Rejects(Action action) { try { action(); return false; } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException) { return true; } }
void ExecuteScript(string database,string sql)
{
    using var connection=new SqlConnection(Connection(database));connection.Open();
    using var command=new SqlCommand(sql,connection){CommandTimeout=120};command.ExecuteNonQuery();
}
async Task<bool> RejectsInstall(Func<Task> action) { try { await action(); return false; } catch (Exception ex) when (ex is InvalidOperationException or ArgumentException or SqlException) { return true; } }
string Snapshot() => (string)Sql(original, "SELECT (SELECT SCHEMA_NAME(o.schema_id) AS [Schema],o.name,o.type,m.definition FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH) AS Snapshot;")!;
var before = Snapshot();
var values = new Dictionary<string, string> { ["ServiceType"] = ServiceTypes.IndependentRimaCalculate, ["SalesDatabaseName"] = salesA, ["CustomerName"] = "fixture", ["DataBaseType"] = "baran", ["StoreId"] = "-1", ["API_URL"] = "https://fixture.invalid" };
var settings = new CustomerSettingsStore(() => new(values), (v, changes) => {
    if (v != CustomerSettingsStore.GetVersion(values)) return false;
    foreach (var change in changes) values[change.Key] = change.Value;
    return true;
}, () => new(values), Connection(target));
var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> { ["ConnectionStrings:TaxConfiguration"] = Connection(target) }).Build();
var service = new DatabaseInstallationService(settings, configuration);
try
{
    Check(DatabaseInstallationCatalog.Objects.Any(x => x.Name == "Uv_CalcTaxpayer_Detail") && DatabaseInstallationCatalog.Objects.Any(x => x.Name == "Uv_CalcTaxpayer_Header"), "both renamed calculation views have embedded install definitions");
    Check(!DatabaseInstallationCatalog.Objects.Any(x => x.Name is "UV_TaxInfo" or "Uv_TaxInvoice" or "UV_TaxInfoOld" or "Uv_TaxInvoiceOld" or "UV_TissInfo" or "Uv_TissInvoice"), "removed and renamed old views are not recreated");
    Check(DatabaseInstallationCatalog.Objects.All(x => x.External || !string.IsNullOrWhiteSpace(x.Sql)), "every local checklist entity has a construction script");
    Check(CustomerSettingsStore.IsValidSalesDatabaseName(salesB) && !CustomerSettingsStore.IsValidSalesDatabaseName("master") && !CustomerSettingsStore.IsValidSalesDatabaseName("bad\nname"), "database identifier validation supports quoted names and rejects system/control names");
    Check(Rejects(() => DatabaseInstallationCatalog.BuildScript(target, target)), "installer rejects identical source and target");
    Check(Rejects(() => service.Script(null, "stale")), "script generation rejects stale settings snapshots");
    foreach (var database in new[] { salesA, salesB, target, rollbackTarget })
    {
        if (!database.StartsWith("Codex_Installation_", StringComparison.Ordinal)) throw new InvalidOperationException("Unsafe disposable name.");
        Sql("master", "CREATE DATABASE " + Q(database)); created.Add(database);
    }
    foreach (var database in new[] { salesA, salesB })
        foreach (var item in DatabaseInstallationCatalog.Objects.Where(x => x.External))
            Sql(database, $"CREATE SYNONYM dbo.{Q(item.Name[6..])} FOR {Q(original)}.dbo.{Q(item.Name[6..])};");

    var pending = await service.CheckAsync(default);
    Check(pending.SafeTarget && pending.Items.Any(x => !x.External && !x.Exists), "fresh taxpayers database exposes a missing-object checklist");
    Check(pending.Items.Where(x => x.External).All(x => x.Ready), "all sales dependencies are inspected without copying them");
    Check(pending.Items.Where(x => x.Kind is "U" or "V").All(x => x.ExpectedColumnCount > 0), "all tables and views, including sales dependencies, have expected column counts");
    var version = pending.Version;
    Check(await RejectsInstall(() => service.InstallAsync("TaxHistory", "stale", default)), "automatic install rejects stale settings");
    Check(await RejectsInstall(() => service.InstallAsync("sales:SaleInvoice", version, default)), "automatic install refuses every sales-side entity");
    var first = await service.InstallAsync("TaxHistory", version, default);
    Check(!first.AlreadyExists && first.Item.Ready && first.CreatedObjects.SequenceEqual(new[] { "TaxHistory" }), "a missing table is created and verified by its install action");
    var idBefore = Sql(target, "SELECT OBJECT_ID(N'dbo.TaxHistory');");
    var preserved = Guid.NewGuid();
    Sql(target, $"INSERT dbo.TaxHistory(InvoiceId,CustomerName) VALUES('{preserved}',N'preserve-auto');");
    var existing = await service.InstallAsync("TaxHistory", version, default);
    Check(existing.AlreadyExists && existing.CreatedObjects.Length == 0 && Equals(idBefore, Sql(target, "SELECT OBJECT_ID(N'dbo.TaxHistory');")), "existing object returns AlreadyExists without replacement");
    Sql(target, "ALTER TABLE dbo.TaxHistory ADD FixtureExtra int NULL;");
    Sql(target, "UPDATE dbo.TaxHistory SET FixtureExtra=123;");
    var mismatch = (await service.CheckAsync(default)).Items.Single(x => x.Name == "TaxHistory");
    Check(mismatch.ColumnMismatch && mismatch.ActualColumnCount == mismatch.ExpectedColumnCount + 1 && !mismatch.Ready, "an additional column is a red mismatch with actual and expected counts");
    var extra = await service.InstallAsync("TaxHistory", version, default);
    Check(extra.AlreadyExists && extra.Item.ColumnMismatch && Convert.ToInt32(Sql(target, "SELECT FixtureExtra FROM dbo.TaxHistory;")) == 123, "install preserves extra columns and their existing data");
    Sql(target, "ALTER TABLE dbo.TaxHistory DROP COLUMN FixtureExtra; ALTER TABLE dbo.TaxHistory ALTER COLUMN CustomerName nvarchar(200) NULL;");
    var wrongType = await service.InstallAsync("TaxHistory", version, default);
    Check(wrongType.AlreadyExists && wrongType.Item.ColumnMismatch && wrongType.Item.ActualColumnCount == wrongType.Item.ExpectedColumnCount, "same-count column type mismatches are reported without repair");
    Sql(target, "ALTER TABLE dbo.TaxHistory ALTER COLUMN CustomerName nvarchar(152) NULL;");
    await service.InstallAsync("TaxpayerInvoiceHeader",version,default);
    Check(await RejectsInstall(()=>service.InstallAsync("vw_TaxGovermentInvoiceHeaderForShow",version,default)), "cache-only live list refuses activation while legacy history is unprepared");
    Check(Sql(target,"SELECT OBJECT_ID(N'dbo.vw_TaxGovermentInvoiceHeaderForShow');") is null or DBNull && Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM dbo.TaxHistory;"))==1,"legacy protection leaves history and the missing live view unchanged");
    Sql(target,$"INSERT dbo.TaxpayerInvoiceHeader(InvoiceId,PreparedAt,PreparationVersion,PreparationStatus) VALUES('{preserved}',SYSUTCDATETIME(),1,N'Ready');");
    var localList=await service.InstallAsync("vw_TaxGovermentInvoiceHeaderForShow",version,default);
    Check(localList.Item.Ready && Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM sys.sql_expression_dependencies WHERE referencing_id=OBJECT_ID(N'dbo.vw_TaxGovermentInvoiceHeaderForShow') AND referenced_database_name IS NOT NULL;"))==0,"prepared live list installs with only local table dependencies after legacy preparation");
    var concurrent = await Task.WhenAll(service.InstallAsync("tErrorsOfLog", version, default), service.InstallAsync("tErrorsOfLog", version, default));
    Check(concurrent.Count(x => x.AlreadyExists) == 1 && concurrent.Sum(x => x.CreatedObjects.Length) == 1, "concurrent clicks serialize and create a table only once");
    var header = await service.InstallAsync("Uv_CalcTaxpayer_Header", version, default);
    Check(header.Item.Ready && header.Item.ActualColumnCount == 87 && header.CreatedObjects.Contains("Uv_CalcTaxpayer_Detail"), "header action creates missing dependencies and verifies its 87 columns");
    Check(header.Item.SqlVersionStatus == "Current" && header.Item.InstalledSqlVersion == header.Item.ExpectedSqlVersion,
        "new module installation records the expected SQL version");
    Sql(target,"EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'0.9.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'Uv_CalcTaxpayer_Header';");
    var olderVersion=(await service.CheckAsync(default)).Items.Single(x=>x.Name=="Uv_CalcTaxpayer_Header");
    Check(olderVersion.SqlVersionStatus=="Older" && !olderVersion.Ready,"older SQL versions are reported as needing an update");
    var preserveVersion=await service.InstallAsync("Uv_CalcTaxpayer_Header",version,default);
    Check(preserveVersion.AlreadyExists && preserveVersion.Item.InstalledSqlVersion=="0.9.0","install does not relabel an existing old module as current");
    Sql(target,"EXEC sys.sp_updateextendedproperty @name=N'Taxpayer.SqlVersion',@value=N'99.0.0',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'Uv_CalcTaxpayer_Header';");
    Check((await service.CheckAsync(default)).Items.Single(x=>x.Name=="Uv_CalcTaxpayer_Header").SqlVersionStatus=="Newer","newer installed versions are distinguished from old versions");
    Sql(target,"EXEC sys.sp_dropextendedproperty @name=N'Taxpayer.SqlVersion',@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'VIEW',@level1name=N'Uv_CalcTaxpayer_Header';");
    Check((await service.CheckAsync(default)).Items.Single(x=>x.Name=="Uv_CalcTaxpayer_Header").SqlVersionStatus=="Unversioned","modules without version metadata are explicitly marked unversioned");
    Sql(target,DatabaseInstallationCatalog.VersionStampSql(DatabaseInstallationCatalog.Objects.Single(x=>x.Name=="Uv_CalcTaxpayer_Header")));
    var changedDetail = DatabaseInstallationCatalog.Objects.Single(x => x.Name == "Uv_CalcTaxpayer_Detail").Sql!
        .Replace("{{SalesDatabase}}", Q(salesA)).Replace("1.0.0.2", "9.9.9.9");
    Sql(target, changedDetail);
    var detailDefinition = Sql(target, "SELECT definition FROM sys.sql_modules WHERE object_id=OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Detail');");
    var keptView = await service.InstallAsync("Uv_CalcTaxpayer_Detail", version, default);
    Check(keptView.AlreadyExists && Equals(detailDefinition, Sql(target, "SELECT definition FROM sys.sql_modules WHERE object_id=OBJECT_ID(N'dbo.Uv_CalcTaxpayer_Detail');")), "existing views are never altered even when their definition differs");
    Sql(target, "CREATE PROCEDURE dbo.TaxGovermentLastRefrenceId AS UPDATE dbo.TaxHistory SET CustomerName=N'not-preserved';");
    var keptProc = await service.InstallAsync("TaxGovermentLastRefrenceId", version, default);
    Check(keptProc.AlreadyExists && (string?)Sql(target, $"SELECT CustomerName FROM dbo.TaxHistory WHERE InvoiceId='{preserved}';") == "preserve-auto", "an existing procedure is neither altered nor executed");
    var rollbackStore = new CustomerSettingsStore(() => new(values), (_, _) => false, () => new(values), Connection(rollbackTarget));
    var rollbackService = new DatabaseInstallationService(rollbackStore, configuration);
    Sql(rollbackTarget, "CREATE TRIGGER FixtureBlockHeader ON DATABASE FOR CREATE_VIEW AS IF EVENTDATA().value('(/EVENT_INSTANCE/ObjectName)[1]','nvarchar(128)')=N'Uv_CalcTaxpayer_Header' THROW 51000,N'Fixture failure',1;");
    Check(await RejectsInstall(() => rollbackService.InstallAsync("Uv_CalcTaxpayer_Header", version, default)), "a failed creation returns an error");
    Check(Convert.ToInt32(Sql(rollbackTarget, "SELECT COUNT(*) FROM sys.objects WHERE type IN('U','V') AND is_ms_shipped=0;")) == 0, "failure rolls back all newly created dependencies");
    var sequence = await rollbackService.InstallAsync("RimaCancellationSerial", version, default);
    Check(sequence.CreatedObjects.SequenceEqual(new[] { "RimaCancellationSerial" }) && Convert.ToInt32(Sql(rollbackTarget, "SELECT COUNT(*) FROM sys.tables;")) == 0, "a sequence install creates no unrelated tables");
    var events = await rollbackService.InstallAsync("RimaCancellationEvent", version, default);
    Check(events.Item.Ready && events.Item.ActualColumnCount == 8 && events.CreatedObjects.Contains("RimaInvoiceCancellation"), "cancellation event install verifies separate table dependencies and counts");
    var serial = Sql(rollbackTarget, "SELECT NEXT VALUE FOR dbo.RimaCancellationSerial;");
    await rollbackService.InstallAsync("RimaCancellationSerial", version, default);
    Check(Equals(serial, Sql(rollbackTarget, "SELECT CONVERT(bigint,current_value) FROM sys.sequences WHERE name=N'RimaCancellationSerial';")), "existing sequence counters are not reset");
    var script = service.Script(null, pending.Version);
    Check(!script.Contains("RWP_Sale_DB_Bakhshi", StringComparison.OrdinalIgnoreCase) && script.Contains(Q(salesA), StringComparison.Ordinal), "all sales references use the saved source name");
    ExecuteScript(target, script);
    var installed = await service.CheckAsync(default);
    foreach (var item in installed.Items.Where(x => !x.Ready)) Console.WriteLine("NOT READY: " + item.Name + ": " + string.Join("; ", item.Errors));
    Check(installed.Items.All(x => x.Ready), "the complete embedded catalog installs and compiles in a fresh database");
    Check(installed.Items.Single(x => x.Name == "TaxUnitMapping").Warnings.Count == 1, "empty unit mappings are reported separately from successful schema installation");
    Check(Convert.ToInt32(Sql(target, "SELECT COUNT(*) FROM sys.tables WHERE name IN(N'SaleInvoice',N'StockDocument',N'Item',N'Store');")) == 0, "installation never creates sales tables in taxpayers database");
    var invoice = Guid.NewGuid();
    Sql(target, $"INSERT dbo.TaxHistory(InvoiceId,CustomerName) VALUES('{invoice}',N'preserve');");
    Check(await RejectsInstall(()=>Task.Run(()=>ExecuteScript(target,script))) && Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceId='{invoice}';"))==1,"repeated upgrade refuses to hide newly unprepared historical rows and preserves their data");
    Sql(target,$"INSERT dbo.TaxpayerInvoiceHeader(InvoiceId,PreparedAt,PreparationVersion,PreparationStatus) VALUES('{invoice}',SYSUTCDATETIME(),1,N'Ready');");
    ExecuteScript(target, script);
    Check(Convert.ToInt32(Sql(target, $"SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceId='{invoice}' AND CustomerName=N'preserve';")) == 1, "repeated installation preserves existing customer data");
    values["SalesDatabaseName"] = salesB;
    var changed = await service.CheckAsync(default);
    Check(changed.Items.Any(x => x.Errors.Any(e => e.Contains("باران دیگری"))), "checklist detects modules still bound to the previous sales database");
    var oldBinding = await service.InstallAsync("Uv_CalcTaxpayer_Header", changed.Version, default);
    Check(oldBinding.AlreadyExists && !oldBinding.Item.Ready && oldBinding.CreatedObjects.Length == 0, "install reports an existing wrong source binding without rebinding it");
    var changedScript = service.Script(null, changed.Version);
    Check(changedScript.Contains(Q(salesB).Replace("'", "''"), StringComparison.Ordinal), "quotes and closing brackets in source names are escaped in executable SQL");
    Sql(target, changedScript);
    var rebound = await service.CheckAsync(default);
    Check(rebound.Items.All(x => x.Ready), "same schema installs against a differently named sales database");
    Check(Convert.ToInt32(Sql(target, $"SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceId='{invoice}';")) == 1, "rebinding preserves taxpayers rows");
    var customer = settings.LoadServerInfo();
    IndependentRimaDatabase.Configure(customer, configuration);
    Check(new SqlConnectionStringBuilder(customer.SalesDBConn).InitialCatalog == salesB, "independent runtime uses the database name saved on the settings page");
    IndependentRimaDatabase.ValidateLayout(customer);
    checks++; Console.WriteLine("PASS: runtime layout validation accepts the configured, rebuilt source binding");
    Check(Rejects(() => service.Script("sales:SaleInvoice", rebound.Version)), "sales objects have no construction action");
    var blocked = false;
    Sql(target, "CREATE TABLE dbo.SaleInvoice(Id int);");
    try { Sql(target, changedScript); } catch (SqlException) { blocked = true; }
    Check(blocked, "installer refuses a target containing a sales schema before changing objects");
    Check(await RejectsInstall(() => service.InstallAsync("TaxIDImport", rebound.Version, default)), "automatic install also refuses a target containing sales tables");
    var originalStore = new CustomerSettingsStore(() => new(values), (_, _) => false, () => new(values), Connection(original));
    Check(await RejectsInstall(() => new DatabaseInstallationService(originalStore, configuration).InstallAsync("TaxConfiguration", rebound.Version, default)), "pointing the installer at the original Baran database performs no creation");
    Check(Snapshot() == before, "original Baran object definitions remain unchanged");
    Console.WriteLine($"PASS: {checks} installation checks; only disposable databases changed.");
}
finally
{
    SqlConnection.ClearAllPools();
    foreach (var database in created.AsEnumerable().Reverse())
    {
        if (!database.StartsWith("Codex_Installation_", StringComparison.Ordinal)) throw new InvalidOperationException("Unsafe cleanup target.");
        Sql("master", $"ALTER DATABASE {Q(database)} SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE {Q(database)};");
    }
}
