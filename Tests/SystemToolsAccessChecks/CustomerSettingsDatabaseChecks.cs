using System.Data.SqlClient;
using System.Xml.Linq;
using TaxWebAppCore8.BI;

// Exercises the production SQL store, not the in-memory fixture's persistence delegate.
// Every SQL command targets master or a newly created, randomly named test database.
internal static class CustomerSettingsDatabaseChecks
{
    public static void Run(string server)
    {
        const string prefix = "Codex_SettingsChecks_";
        var database = prefix + Guid.NewGuid().ToString("N");
        var resources = Path.Combine(Path.GetTempPath(), database);
        var created = false;
        var checks = 0;
        string Connection(string catalog) => new SqlConnectionStringBuilder
        {
            DataSource = server, InitialCatalog = catalog, IntegratedSecurity = true,
            TrustServerCertificate = true, Encrypt = false, ConnectTimeout = 10,
            Pooling = false, ApplicationName = "Codex.CustomerSettingsDatabaseChecks"
        }.ConnectionString;

        object? Sql(string text, string? catalog = null)
        {
            using var connection = new SqlConnection(Connection(catalog ?? database));
            connection.Open();
            using var command = new SqlCommand(text, connection) { CommandTimeout = 30 };
            return command.ExecuteScalar();
        }

        Dictionary<string, (string Value, string Type)> Rows()
        {
            using var connection = new SqlConnection(Connection(database));
            connection.Open();
            using var command = new SqlCommand("SELECT SettingKey,SettingValue,SettingType FROM dbo.TaxConfiguration", connection);
            using var reader = command.ExecuteReader();
            var result = new Dictionary<string, (string, string)>();
            while (reader.Read()) result.Add(reader.GetString(0), (reader.GetString(1), reader.GetString(2)));
            return result;
        }

        void Check(bool success, string message)
        {
            if (!success) throw new Exception(message);
            checks++;
            Console.WriteLine("PASS SQL: " + message);
        }

        void Save(CustomerSettingsStore target, CustomerSettingsForm form)
        {
            var errors = target.Save(form);
            Check(errors.Count == 0, "Valid form saves without validation errors");
        }

        try
        {
            Sql($"IF DB_ID(N'{database}') IS NOT NULL THROW 51000,'Test database already exists.',1; CREATE DATABASE [{database}];", "master");
            created = true;
            var initial = new CustomerSettingsFixture().Values;
            initial["ServiceType"] = "RimaCalculate";
            initial["CustomerName"] = "مشتری آزمایشی";
            initial["ConnectionTimeOut"] = "30";
            initial["StoreId"] = "-1";
            initial["DataBaseType"] = "baran";
            initial["DataBaseServer"] = "example.invalid";
            initial["DbName"] = "NoCustomerDatabaseUsed";
            initial["API_URL"] = "https://example.invalid/v0/";
            initial["OMID_API_URL"] = "https://example.invalid/omid/";
            initial["MEMORY_ID"] = "ABC123";
            initial["SBC"] = "0001";
            initial["License"] = "preserve-unlisted-setting";
            initial.Remove("RIMA_V0_API_KEY"); // Verify INSERT as well as UPDATE from a form.
            var customerDirectory = Path.Combine(resources, "CustomerID");
            Directory.CreateDirectory(customerDirectory);
            var xmlPath = Path.Combine(customerDirectory, "CustomerInformation.local.xml");
            new XDocument(new XElement("DTOServerInfo", initial.Select(entry => new XElement(entry.Key, entry.Value)))).Save(xmlPath);

            var store = TaxConfigurationStore.Open(Connection(database), resources);
            Check(Rows().Count == initial.Count(entry => !CustomerSettingsStore.IsDatabaseConnectionSetting(entry.Key)) &&
                  Rows()["SBC"].Type == "RimaCalculate" && !Rows().ContainsKey("UserPass"),
                "First startup imports service/customer XML settings but excludes legacy SQL connection values");

            // Simulate an existing customer's stale connection rows without touching any customer database.
            using (var seedConnection = new SqlConnection(Connection(database)))
            {
                seedConnection.Open();
                foreach (var entry in initial.Where(entry => CustomerSettingsStore.IsDatabaseConnectionSetting(entry.Key)))
                {
                    using var command = new SqlCommand("INSERT dbo.TaxConfiguration (SettingKey,SettingValue,SettingType) VALUES (@key,@value,N'Public')", seedConnection);
                    command.Parameters.AddWithValue("@key", entry.Key);
                    command.Parameters.AddWithValue("@value", entry.Value);
                    command.ExecuteNonQuery();
                }
            }

            var form = store.Read(includeSecrets: true);
            var changes = new Dictionary<string, string>
            {
                ["CustomerName"] = "مشتری جدید & <نمونه> ' ; --",
                ["MEMORY_ID"] = "XYZ789", ["TINS"] = "12345678901", ["StoreId"] = "7",
                ["API_URL"] = "https://example.invalid/new-api/", ["SBC"] = "0042",
                ["RIMA_V0_API_KEY"] = "new-test-api-key", ["DataBaseType"] = "baran",
                ["CertificateName"] = "saved-legacy-username",
                ["PASSWORD"] = "saved-legacy-password", ["FILE_KEY_PRIVATE"] = "saved-legacy-token"
            };
            foreach (var entry in changes) form.Values[entry.Key] = entry.Value;
            Save(store, form);
            var saved = Rows();
            Check(changes.All(entry => saved[entry.Key].Value == entry.Value),
                "Every edited Rima/customer field is persisted exactly via a separate SQL connection");
            Check(saved["RIMA_V0_API_KEY"].Type == "RimaCalculate" && saved["SBC"].Type == "RimaCalculate" &&
                  saved["API_URL"].Type == "Public" && saved["UserPass"].Type == "Public",
                "New and existing settings retain the correct SettingType");
            Check(saved["License"].Value == initial["License"] && saved["OMID_API_KEY"].Value == initial["OMID_API_KEY"],
                "Unlisted settings and other services' credentials are preserved");

            File.Delete(xmlPath);
            var restarted = TaxConfigurationStore.Open(Connection(database), resources);
            var runtime = restarted.LoadServerInfo();
            Check(runtime.RIMA_V0_API_KEY == changes["RIMA_V0_API_KEY"] && runtime.SBC == "0042" &&
                  runtime.DBConn == Connection(database) && runtime.CustomerName == changes["CustomerName"],
                "Restart without XML uses saved service settings and the configured connection, ignoring stale SQL connection rows");
            var modelConnection = new SqlConnectionStringBuilder(runtime.DBConnForModel);
            Check(modelConnection.InitialCatalog == database && modelConnection.DataSource == server &&
                  modelConnection.IntegratedSecurity && modelConnection.ConnectTimeout == 10 && modelConnection.MultipleActiveResultSets,
                "EF and SQL runtime connections retain the configured database, Windows authentication and timeout");

            var blankSecrets = restarted.Read(includeSecrets: true);
            blankSecrets.Values["UserPass"] = "";
            blankSecrets.Values["DataBaseServer"] = "must-not-be-saved.invalid";
            blankSecrets.Values["DbName"] = "MustNotBeSaved";
            blankSecrets.Values["RIMA_V0_API_KEY"] = "";
            Save(restarted, blankSecrets);
            Check(Rows()["UserPass"].Value == initial["UserPass"] && Rows()["DbName"].Value == initial["DbName"] &&
                  Rows()["RIMA_V0_API_KEY"].Value == changes["RIMA_V0_API_KEY"] && restarted.LoadServerInfo().DBConn == Connection(database),
                "Blank API keys preserve saved values and submitted legacy database fields cannot redirect SQL");

            var logPreferences = restarted.ReadSystemLogPreferences();
            Check(logPreferences.Mode == "All" && restarted.TrySaveSystemLogMode(logPreferences.Version, "ErrorsOnly"),
                "Log registration mode defaults to All and can be saved independently");
            Check(Rows()["SystemLogMode"] == ("ErrorsOnly", "Public") &&
                  TaxConfigurationStore.Open(Connection(database), resources).ReadSystemLogPreferences().Mode == "ErrorsOnly",
                "Log mode is persisted as a Public setting and survives reopening the SQL store");
            Check(!restarted.TrySaveSystemLogMode(logPreferences.Version, "All") && Rows()["SystemLogMode"].Value == "ErrorsOnly",
                "A stale log-settings page cannot overwrite the saved mode");

            var stale = restarted.Read(includeSecrets: true);
            var otherEditor = restarted.Read(includeSecrets: true);
            otherEditor.Values["CustomerName"] = "نام ذخیره‌شده توسط ویرایش دوم";
            Save(restarted, otherEditor);
            stale.Values["CustomerName"] = "نام قدیمی نباید ذخیره شود";
            Check(restarted.Save(stale).Count > 0 && Rows()["CustomerName"].Value == otherEditor.Values["CustomerName"],
                "A stale form is rejected without overwriting the newer SQL values");

            foreach (var invalid in new[] { "branch", "api-key", "http", "missing-field" })
            {
                var invalidForm = restarted.Read(includeSecrets: true);
                invalidForm.Values["CustomerName"] = "این تغییر نباید ذخیره شود";
                if (invalid == "branch") invalidForm.Values["SBC"] = "۰۰۴۲";
                if (invalid == "api-key") invalidForm.Values["RIMA_V0_API_KEY"] = "key with whitespace";
                if (invalid == "http") invalidForm.Values["API_URL"] = "http://example.invalid/";
                if (invalid == "missing-field") invalidForm.Values.Remove("CustomerName");
                var before = restarted.Read().Version;
                Check(restarted.Save(invalidForm).Count > 0 && restarted.Read().Version == before,
                    "Invalid form leaves the SQL data unchanged: " + invalid);
            }

            Sql("ALTER TABLE dbo.TaxConfiguration ADD CONSTRAINT CK_SettingsChecks_Failure CHECK (SettingKey<>N'SBC' OR SettingValue<>N'9999');");
            var failingForm = restarted.Read(includeSecrets: true);
            failingForm.Values["CustomerName"] = "این تغییر باید rollback شود";
            failingForm.Values["SBC"] = "9999";
            var beforeFailure = restarted.Read().Version;
            var failed = false;
            try { restarted.Save(failingForm); }
            catch (SqlException ex) when (ex.Number == 547) { failed = true; }
            Check(failed && restarted.Read().Version == beforeFailure,
                "A SQL failure rolls back earlier field updates; no partial save occurs");
            Sql("ALTER TABLE dbo.TaxConfiguration DROP CONSTRAINT CK_SettingsChecks_Failure;");

            var switchService = restarted.Read(includeSecrets: true);
            switchService.Values["ServiceType"] = "Omid";
            switchService.Values["SBC"] = "8888";
            switchService.Values["RIMA_V0_API_KEY"] = "must-not-overwrite-rima";
            switchService.Values["OMID_API_KEY"] = "changed-omid-test-key";
            Save(restarted, switchService);
            Check(Rows()["ServiceType"].Value == "Omid" && Rows()["SBC"].Value == "0042" &&
                  Rows()["RIMA_V0_API_KEY"].Value == changes["RIMA_V0_API_KEY"] && Rows()["OMID_API_KEY"].Value == "changed-omid-test-key",
                "Changing service saves its own fields and preserves inactive service settings");
            Check(restarted.LoadServerInfo().OMID_API_KEY == "changed-omid-test-key" && restarted.LoadServerInfo().RIMA_V0_API_KEY == null,
                "Runtime loading selects the new service's credentials");

            var beforeUpgrade = restarted.Read().Version;
            Sql("UPDATE dbo.TaxConfiguration SET SettingType=N'Public'; ALTER TABLE dbo.TaxConfiguration ALTER COLUMN SettingType nvarchar(10) NOT NULL;");
            restarted = TaxConfigurationStore.Open(Connection(database), resources);
            Check(Convert.ToInt32(Sql("SELECT COL_LENGTH(N'dbo.TaxConfiguration',N'SettingType');")) == 32 &&
                  restarted.Read().Version == beforeUpgrade && Rows()["RIMA_V0_API_KEY"].Type == "RimaCalculate",
                "Startup upgrades a short legacy SettingType column without changing saved values");
            Console.WriteLine($"All {checks} SQL persistence checks passed on {server}.");
        }
        finally
        {
            if (created)
            {
                if (!System.Text.RegularExpressions.Regex.IsMatch(database, "^Codex_SettingsChecks_[a-f0-9]{32}$"))
                    throw new InvalidOperationException("Refusing to remove an unexpected database.");
                Sql($"ALTER DATABASE [{database}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [{database}];", "master");
                Console.WriteLine("Disposable settings test database removed.");
            }
            if (Directory.Exists(resources))
            {
                var resolved = Path.GetFullPath(resources);
                if (!string.Equals(Path.GetDirectoryName(resolved), Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.GetTempPath())), StringComparison.OrdinalIgnoreCase) ||
                    Path.GetFileName(resolved) != database)
                    throw new InvalidOperationException("Refusing to remove an unexpected temporary directory.");
                Directory.Delete(resolved, recursive: true);
            }
        }
    }
}
