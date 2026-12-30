using System.Data;
using System.Data.SqlClient;
using System.Xml;
using System.Xml.Linq;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI;

internal sealed class TaxConfigurationStore(string connectionString)
{
    public static CustomerSettingsStore Open(string? connectionString, string resourcesPath)
    {
        var directory = Path.Combine(resourcesPath, "CustomerID");
        var legacyPath = Path.Combine(directory, "CustomerInformation.local.xml");
        if (!File.Exists(legacyPath)) legacyPath = Path.Combine(directory, "CustomerInformation.xml");

        if (string.IsNullOrWhiteSpace(connectionString))
            throw new InvalidOperationException(
                "Configure ConnectionStrings:TaxConfiguration in appsettings.json. This single SQL connection is used for settings, invoices and logs; database connection values in SQL/XML are ignored.");

        SqlConnectionStringBuilder configuredConnection;
        try { configuredConnection = new SqlConnectionStringBuilder(connectionString); }
        catch (ArgumentException)
        {
            throw new InvalidOperationException("ConnectionStrings:TaxConfiguration in appsettings.json is not a valid SQL Server connection string.");
        }
        if (string.IsNullOrWhiteSpace(configuredConnection.DataSource) ||
            string.IsNullOrWhiteSpace(configuredConnection.InitialCatalog) || configuredConnection.ConnectTimeout == 0)
            throw new InvalidOperationException(
                "ConnectionStrings:TaxConfiguration must specify Server, Database and a finite Connection Timeout (for example 30 seconds).");

        var store = new TaxConfigurationStore(connectionString);
        store.Initialize(() => ReadLegacy(legacyPath));
        return new CustomerSettingsStore(store.ReadAll, store.TrySave, store.ReadForActiveService, connectionString);
    }

    private static Dictionary<string, string> ReadLegacy(string path)
    {
        if (!File.Exists(path))
            throw new InvalidOperationException(
                "dbo.TaxConfiguration is empty. Populate its service/customer settings or provide CustomerInformation.xml for the initial import. The SQL connection must be configured in appsettings.json.");

        using var reader = XmlReader.Create(path, new XmlReaderSettings
        {
            DtdProcessing = DtdProcessing.Prohibit,
            XmlResolver = null
        });
        var root = XDocument.Load(reader).Root;
        if (root?.Name != nameof(DTOServerInfo)) throw new InvalidDataException("Invalid CustomerInformation root.");

        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var element in root.Elements().Where(element => element.Name.Namespace == XNamespace.None))
            values.TryAdd(element.Name.LocalName, element.Value);
        return values;
    }

    private void Initialize(Func<Dictionary<string, string>> readLegacy)
    {
        using var connection = new SqlConnection(connectionString);
        connection.Open();
        using var transaction = connection.BeginTransaction();
        using var ensureTable = new SqlCommand("""
            DECLARE @LockResult INT;
            EXEC @LockResult = sys.sp_getapplock
                @Resource = N'TaxWebAppCore8.TaxConfiguration',
                @LockMode = N'Exclusive',
                @LockOwner = N'Transaction',
                @LockTimeout = 15000;
            IF @LockResult < 0
                THROW 51000, 'Could not acquire the TaxConfiguration initialization lock.', 1;

            IF OBJECT_ID(N'dbo.TaxConfiguration', N'U') IS NULL
                CREATE TABLE dbo.TaxConfiguration
                (
                    [SettingKey] NVARCHAR(128) COLLATE Latin1_General_100_BIN2 NOT NULL
                        CONSTRAINT PK_TaxConfiguration PRIMARY KEY,
                    [SettingValue] NVARCHAR(MAX) NOT NULL,
                    [SettingType] NVARCHAR(16) NOT NULL
                        CONSTRAINT DF_TaxConfiguration_SettingType DEFAULT N'Public'
                );
            """, connection, transaction);
        ensureTable.ExecuteNonQuery();

        using var ensureSettingType = new SqlCommand("""
            IF COL_LENGTH(N'dbo.TaxConfiguration', N'SettingType') IS NULL
                ALTER TABLE dbo.TaxConfiguration ADD
                    [SettingType] NVARCHAR(16) NOT NULL
                        CONSTRAINT DF_TaxConfiguration_SettingType DEFAULT N'Public' WITH VALUES;
            IF COL_LENGTH(N'dbo.TaxConfiguration', N'SettingType') < 32
                ALTER TABLE dbo.TaxConfiguration ALTER COLUMN [SettingType] NVARCHAR(16) NOT NULL;
            """, connection, transaction);
        ensureSettingType.ExecuteNonQuery();

        var keys = ReadKeys(connection, transaction);
        if (keys.Count == 0)
        {
            var values = readLegacy().Where(entry => !CustomerSettingsStore.IsDatabaseConnectionSetting(entry.Key))
                .ToDictionary(entry => entry.Key, entry => entry.Value);
            var settings = CustomerSettingsStore.ToServerInfo(values);
            if (!CustomerSettingsStore.Services.Keys.Contains(settings.ServiceType?.Trim(), StringComparer.OrdinalIgnoreCase))
                throw new InvalidDataException("CustomerInformation must include a valid ServiceType to initialize dbo.TaxConfiguration.");
            Write(connection, transaction, values);
        }
        else
        {
            UpdateSettingTypes(connection, transaction, keys);
        }
        transaction.Commit();
    }

    private static void UpdateSettingTypes(SqlConnection connection, SqlTransaction transaction, IEnumerable<string> keys)
    {
        using var command = new SqlCommand("""
            UPDATE dbo.TaxConfiguration SET [SettingType] = @Type
            WHERE [SettingKey] = @Key AND [SettingType] <> @Type;
            """, connection, transaction);
        var key = command.Parameters.Add("@Key", SqlDbType.NVarChar, 128);
        var type = command.Parameters.Add("@Type", SqlDbType.NVarChar, 16);
        foreach (var settingKey in keys)
        {
            key.Value = settingKey;
            type.Value = CustomerSettingsStore.GetSettingType(settingKey);
            command.ExecuteNonQuery();
        }
    }

    private static List<string> ReadKeys(SqlConnection connection, SqlTransaction transaction)
    {
        using var command = new SqlCommand(
            "SELECT [SettingKey] FROM dbo.TaxConfiguration WITH (TABLOCKX, HOLDLOCK);", connection, transaction);
        using var reader = command.ExecuteReader();
        var keys = new List<string>();
        while (reader.Read()) keys.Add(reader.GetString(0));
        return keys;
    }

    private Dictionary<string, string> ReadForActiveService()
    {
        using var connection = new SqlConnection(connectionString);
        connection.Open();
        using var transaction = connection.BeginTransaction();
        var values = ReadForActiveService(connection, transaction);
        transaction.Commit();
        return values;
    }

    private static Dictionary<string, string> ReadForActiveService(SqlConnection connection, SqlTransaction transaction)
    {
        // Keep ServiceType and its settings consistent if another request switches the active service.
        using var serviceCommand = new SqlCommand("""
            SELECT [SettingValue] FROM dbo.TaxConfiguration WITH (TABLOCK, HOLDLOCK)
            WHERE [SettingKey] = N'ServiceType' AND [SettingType] = N'Public';
            """, connection, transaction);
        var service = serviceCommand.ExecuteScalar() as string;
        var settingType = CustomerSettingsStore.GetSettingTypeForService(service);

        using var command = new SqlCommand("""
            SELECT [SettingKey], [SettingValue] FROM dbo.TaxConfiguration WITH (TABLOCK, HOLDLOCK)
            WHERE [SettingType] = N'Public' OR [SettingType] = @SettingType;
            """, connection, transaction);
        command.Parameters.Add("@SettingType", SqlDbType.NVarChar, 16).Value = settingType;
        using var reader = command.ExecuteReader();
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        while (reader.Read()) values.Add(reader.GetString(0), reader.GetString(1));
        return values;
    }

    private Dictionary<string, string> ReadAll()
    {
        using var connection = new SqlConnection(connectionString);
        connection.Open();
        return ReadAll(connection);
    }

    private static Dictionary<string, string> ReadAll(SqlConnection connection, SqlTransaction? transaction = null)
    {
        // Hold a shared lock for a consistent read, or an exclusive lock through an update.
        var sql = transaction is null
            ? "SELECT [SettingKey], [SettingValue] FROM dbo.TaxConfiguration WITH (TABLOCK, HOLDLOCK);"
            : "SELECT [SettingKey], [SettingValue] FROM dbo.TaxConfiguration WITH (TABLOCKX, HOLDLOCK);";
        using var command = new SqlCommand(sql, connection, transaction);
        using var reader = command.ExecuteReader();
        var values = new Dictionary<string, string>(StringComparer.Ordinal);
        while (reader.Read()) values.Add(reader.GetString(0), reader.GetString(1));
        return values;
    }

    private bool TrySave(string expectedVersion, IReadOnlyDictionary<string, string> changes)
    {
        using var connection = new SqlConnection(connectionString);
        connection.Open();
        using var transaction = connection.BeginTransaction();
        var current = ReadAll(connection, transaction);
        if (CustomerSettingsStore.GetVersion(current) != expectedVersion) return false;

        Write(connection, transaction, changes);
        transaction.Commit();
        return true;
    }

    private static void Write(SqlConnection connection, SqlTransaction transaction, IReadOnlyDictionary<string, string> values)
    {
        using var command = new SqlCommand("""
            UPDATE dbo.TaxConfiguration SET [SettingValue] = @Value, [SettingType] = @Type WHERE [SettingKey] = @Key;
            IF @@ROWCOUNT = 0
                INSERT dbo.TaxConfiguration ([SettingKey], [SettingValue], [SettingType]) VALUES (@Key, @Value, @Type);
            """, connection, transaction);
        var key = command.Parameters.Add("@Key", SqlDbType.NVarChar, 128);
        var value = command.Parameters.Add("@Value", SqlDbType.NVarChar, -1);
        var type = command.Parameters.Add("@Type", SqlDbType.NVarChar, 16);
        foreach (var entry in values)
        {
            if (entry.Key.Length > key.Size) throw new InvalidDataException("A TaxConfiguration key exceeds 128 characters.");
            key.Value = entry.Key;
            value.Value = entry.Value;
            type.Value = CustomerSettingsStore.GetSettingType(entry.Key);
            command.ExecuteNonQuery();
        }
    }
}
