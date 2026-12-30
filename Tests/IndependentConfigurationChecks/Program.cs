using System.Data.SqlClient;
using System.Reflection;
using System.Text.Json;
using TaxWebAppCore8.BI;

if (args is not ["--configuration", var configPath, "--scope", var scopePath, "--report", var reportPath])
    throw new ArgumentException("Supply --configuration APPSETTINGS --scope SCOPE_JSON --report OUTPUT_JSON. Reads existing databases only.");
using var configJson = JsonDocument.Parse(File.ReadAllText(configPath));
using var scopeJson = JsonDocument.Parse(File.ReadAllText(scopePath));
var sourceName = scopeJson.RootElement.GetProperty("OriginalDatabase").GetString()!;
var targetName = scopeJson.RootElement.GetProperty("NewDatabase").GetString()!;
var configured = new SqlConnectionStringBuilder(configJson.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
if (configured.InitialCatalog != sourceName || sourceName == targetName) throw new InvalidOperationException("Unexpected reviewed database scope.");
string Connection(string name) => new SqlConnectionStringBuilder(configured.ConnectionString) { InitialCatalog = name, ConnectTimeout = 10, ApplicationName = "Read-only independent configuration check" }.ConnectionString;
string Snapshot(string name)
{
    using var connection = new SqlConnection(Connection(name)); connection.Open();
    using var command = new SqlCommand("""
        SELECT CONVERT(varchar(64),HASHBYTES('SHA2_256',CONCAT(
          (SELECT SettingKey,SettingValue,SettingType FROM dbo.TaxConfiguration ORDER BY SettingKey FOR JSON PATH),
          (SELECT t.name,p.index_id,p.partition_number,p.rows FROM sys.tables t JOIN sys.partitions p ON t.object_id=p.object_id WHERE t.is_ms_shipped=0 ORDER BY t.name,p.index_id,p.partition_number FOR JSON PATH),
          (SELECT o.object_id,o.name,o.type,m.definition FROM sys.objects o LEFT JOIN sys.sql_modules m ON m.object_id=o.object_id WHERE o.is_ms_shipped=0 ORDER BY o.object_id FOR JSON PATH)
        )),2);
        """, connection) { CommandTimeout = 30 };
    return (string)command.ExecuteScalar()!;
}
var beforeSource = Snapshot(sourceName);
var beforeTarget = Snapshot(targetName);
// Invoke the production SQL read methods directly, without Open/Initialize (which can write).
var persistence = new TaxConfigurationStore(Connection(targetName));
Dictionary<string, string> Read(string method) => (Dictionary<string, string>)typeof(TaxConfigurationStore)
    .GetMethod(method, BindingFlags.NonPublic | BindingFlags.Instance, Type.EmptyTypes)!.Invoke(persistence, null)!;
var store = new CustomerSettingsStore(() => Read("ReadAll"), (_, _) => throw new InvalidOperationException("This verifier cannot save settings."),
    () => Read("ReadForActiveService"), Connection(targetName));
var customer = store.LoadServerInfo();
var configuration = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> {
    ["ConnectionStrings:TaxConfiguration"] = Connection(targetName), ["ConnectionStrings:Sales"] = Connection(sourceName)
}).Build();
var checks = new List<object>();
void Record(string name, bool pass, string detail) { checks.Add(new { Name = name, Passed = pass, Detail = detail }); Console.WriteLine($"{(pass ? "PASS" : "FAIL")}: {name}: {detail}"); }
Record("Persisted settings", customer.ServiceType == ServiceTypes.IndependentRimaCalculate && customer.SalesDatabaseName == sourceName,
    "Read from the independent dbo.TaxConfiguration through the production SQL readers; no fixture settings.");
IndependentRimaDatabase.Configure(customer, configuration);
Record("Connection routing", new SqlConnectionStringBuilder(customer.DBConn).InitialCatalog == targetName && new SqlConnectionStringBuilder(customer.SalesDBConn).InitialCatalog == sourceName,
    "Taxpayers and sales resolve to separate configured databases.");
try { IndependentRimaDatabase.ValidateLayout(customer); Record("Startup layout", true, "Real connections and core dependencies are readable."); }
catch (Exception ex) when (ex is SqlException or InvalidOperationException) { Record("Startup layout", false, ex is SqlException sql ? "SQL error " + sql.Number : ex.Message); }
using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(3));
var plan = await new DatabaseInstallationService(store, configuration).CheckAsync(deadline.Token);
Record("Safe target", plan.SafeTarget, "Target contains no sales tables, views or synonyms with core sales names.");
var requiredFailures = plan.Items.Where(x => x.Required && !x.Ready).ToArray();
Record("Required structure", requiredFailures.Length == 0, $"{plan.Items.Count(x => x.Required && x.Ready)}/{plan.Items.Count(x => x.Required)} required objects ready; {requiredFailures.Length} require review.");
var unitMapping = plan.Items.Single(x => x.Name == "TaxUnitMapping");
Record("Retail unit mappings", unitMapping.Ready && unitMapping.Warnings.Count == 0,
    unitMapping.Warnings.Count == 0 ? "Unit mapping data is present." : "Unit mapping table is empty; retail invoice reads use an INNER JOIN to this table and require valid mappings before live sending.");
foreach (var failure in plan.Items.Where(x => !x.Ready)) Console.WriteLine("REVIEW: " + failure.Name + ": " + string.Join("; ", failure.Errors));
var values = store.Read(true).Values;
var apiKey = values.GetValueOrDefault("RIMA_V0_API_KEY", "");
Record("Rima authentication settings", apiKey.Length > 0 && !apiKey.Any(char.IsWhiteSpace) && !apiKey.Any(char.IsControl), "API key presence/format only; secret values are not printed.");
Record("Branch code", customer.SBC?.Length == 4 && customer.SBC.All(char.IsAsciiDigit), "Four-digit SBC from persisted settings.");
var apiValid = Uri.TryCreate(customer.API_URL, UriKind.Absolute, out var api) && api.Scheme == Uri.UriSchemeHttps && string.IsNullOrEmpty(api.UserInfo);
Record("Rima API URL", apiValid, "HTTPS endpoint required for the configured API key; no credentials or invoices sent by this verifier.");
var sourceUnchanged = Snapshot(sourceName) == beforeSource;
var targetUnchanged = Snapshot(targetName) == beforeTarget;
Record("Source preserved", sourceUnchanged, "Settings, object definitions and table row counts match the pre-check snapshot.");
Record("Target preserved", targetUnchanged, "Settings, object definitions and table row counts match the pre-check snapshot.");
var report = new { CheckedAtUtc = DateTime.UtcNow, SourceDatabase = sourceName, TargetDatabase = targetName,
    customer.ServiceType, SettingsFromActualDatabase = true, Checks = checks,
    RequiredReady = plan.Items.Count(x => x.Required && x.Ready), RequiredTotal = plan.Items.Count(x => x.Required),
    TotalReady = plan.Items.Count(x => x.Ready), Total = plan.Items.Count, Items = plan.Items,
    SourceUnchanged = sourceUnchanged, TargetUnchanged = targetUnchanged, ExternalApiCalled = false, InvoiceSent = false };
File.WriteAllText(reportPath, JsonSerializer.Serialize(report, new JsonSerializerOptions { WriteIndented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }));
if (!sourceUnchanged || !targetUnchanged) throw new InvalidOperationException("Database state changed during read-only checks.");
