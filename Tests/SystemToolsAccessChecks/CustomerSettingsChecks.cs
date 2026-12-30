using TaxWebAppCore8.BI;

internal static class CustomerSettingsChecks
{
    public static void Run()
    {
        foreach (var key in new[] { "SBC", "RIMA_V0_API_KEY" })
            Assert(CustomerSettingsStore.GetSettingType(key) == "RimaCalculate", $"RimaCalculate setting classification: {key}");
        foreach (var field in CustomerSettingsStore.Fields.Where(field => field.Key.StartsWith("OMID_")))
            Assert(field.SettingType == "Omid", $"Omid setting classification: {field.Key}");
        foreach (var key in new[] { "TokenType", "FILE_CERTIFICATE", "LIBRARY_PATH", "NEWTAX_API_URL", "NEWTAX_PRIVATE_KEY_PATH",
            "StoreId", "License", "CertificateName", "PASSWORD", "FILE_KEY_PRIVATE" })
            Assert(CustomerSettingsStore.GetSettingType(key) == "Direct", $"Direct setting classification: {key}");
        foreach (var key in new[] { "DataBaseServer", "DbName", "UserId", "UserPass", "ServiceType", "API_URL", "CustomerName", "TINS", "UnknownSetting" })
            Assert(CustomerSettingsStore.GetSettingType(key) == "Public", $"Shared setting classification: {key}");
        Assert(new CustomerSettingField("test", "test", "test", Services: "Rima RimaCalculate").SettingType == "Public",
            "Settings shared by both Rima modes remain public");
        Assert(new CustomerSettingField("test", "test", "test", Services: "Tax NewTax").SettingType == "Direct",
            "Both direct modes belong to one setting type");

        foreach (var (service, type) in new[]
        {
            ("Rima", "Rima"), (" RimaCalculate ", "RimaCalculate"), ("oMiD", "Omid"),
            (" independentRimaCalculate ", "RimaCalculate"),
            ("Tax", "Direct"), (" newtax ", "Direct"), ("Tis", "Public")
        })
            Assert(CustomerSettingsStore.GetSettingTypeForService(service) == type, $"Active service setting type: {service}");
        foreach (var service in new string?[] { null, "", "invalid" })
        {
            var rejected = false;
            try { CustomerSettingsStore.GetSettingTypeForService(service); }
            catch (InvalidDataException) { rejected = true; }
            Assert(rejected, "An invalid active service must not load all provider settings");
        }
        var runtimeStore = new CustomerSettingsStore(
            () => throw new Exception("Runtime initialization must not read all settings."),
            (_, _) => throw new Exception("Reading runtime settings must not save values."),
            () => new() { ["ServiceType"] = "RimaCalculate", ["SBC"] = "0000", ["ConnectionTimeOut"] = "invalid-old-value" },
            CustomerSettingsFixture.DatabaseConnection);
        Assert(runtimeStore.LoadServerInfo() is { ServiceType: "RimaCalculate", SBC: "0000" } &&
               runtimeStore.LoadServerInfo().DBConn == CustomerSettingsFixture.DatabaseConnection,
            "Runtime initialization uses the service-specific settings reader");

        var fixture = new CustomerSettingsFixture();
        var values = fixture.Values;
        void Set(string key, string value) => values[key] = value;
        Set("ServiceType", "Omid"); Set("ConnectionTimeOut", "30"); Set("StoreId", "-1");
        Set("OMID_API_URL", "https://example.invalid"); Set("API_URL", "https://example.invalid");
        Set("License", "fixture-license");
        var store = fixture.CreateStore();
        var first = store.Read();
        Assert(CustomerSettingsStore.Fields.All(field => !CustomerSettingsStore.IsDatabaseConnectionSetting(field.Key)) &&
               !first.Values.ContainsKey("UserPass"), "Database connection fields are not exposed in the editor");
        Assert(store.Read(includeSecrets: true).Values["OMID_API_SECRET"] == "fixture-secret", "Authorized editor can display saved secrets");
        first.Values["ServiceType"] = "Tax";
        first.Values["CustomerName"] = "مشتری آزمایشی & نمونه";
        Assert(store.Save(first).Count == 0, "Initial save");
        Assert(values["UserPass"] == "fixture-secret", "Blank secret preserved");
        Assert(values["License"] == "fixture-license", "Additional configuration retained");
        var dto = store.LoadServerInfo();
        Assert(dto.ServiceType == "Tax" && dto.DBConn == CustomerSettingsFixture.DatabaseConnection,
            "Startup uses the configured connection instead of obsolete SQL values");
        var modelConnection = new System.Data.SqlClient.SqlConnectionStringBuilder(dto.DBConnForModel);
        Assert(modelConnection.DataSource == "fixture.invalid" && modelConnection.InitialCatalog == "FixtureDatabase" &&
               modelConnection.Password == "fixture-password" && modelConnection.ConnectTimeout == 30 && modelConnection.MultipleActiveResultSets,
            "EF context uses the same configured database, credentials and timeout");
        Assert(dto.FILE_CERTIFICATE == values["FILE_CERTIFICATE"] && dto.OMID_API_KEY == null && dto.RIMA_V0_API_KEY == null,
            "Direct runtime settings exclude Omid and Rima credentials");
        Assert(store.Save(first).Count > 0, "Stale form rejected");
        var invalid = store.Read();
        invalid.Values["ServiceType"] = "invalid";
        invalid.Values["ConnectionTimeOut"] = "abc";
        var before = CustomerSettingsStore.GetVersion(values);
        Assert(store.Save(invalid).Count > 0 && CustomerSettingsStore.GetVersion(values) == before, "Invalid values do not modify settings");
        var next = store.Read();
        next.Values["UserPass"] = "replacement-secret";
        next.Values["DataBaseServer"] = "injected.invalid";
        next.Values["DbName"] = "InjectedDatabase";
        Assert(store.Save(next).Count == 0, "Obsolete database fields in a submitted form are ignored");
        Assert(values["UserPass"] == "fixture-secret" && values["DbName"] == "ObsoleteDatabase" &&
               store.LoadServerInfo().DBConn == CustomerSettingsFixture.DatabaseConnection,
            "A form cannot change SQL credentials or redirect the runtime database");
        var switching = store.Read(includeSecrets: true);
        switching.Values["ServiceType"] = "Omid";
        foreach (var field in CustomerSettingsStore.Fields.Where(f => !f.AppliesTo("Omid")))
            switching.Values.Remove(field.Key);
        Assert(store.Save(switching).Count == 0, "Inactive fields may be omitted");
        var omidSettings = store.LoadServerInfo();
        Assert(omidSettings.OMID_API_KEY == values["OMID_API_KEY"] && omidSettings.RIMA_V0_API_KEY == null && omidSettings.FILE_CERTIFICATE == null,
            "Omid runtime settings exclude Rima and Direct credentials");
        Assert(omidSettings.TINS == values["TINS"], "Omid loads the shared seller TINS");
        var omid = store.Read(includeSecrets: true);
        omid.Values["API_URL"] = "malicious-inactive-change";
        Assert(store.Save(omid).Count == 0 && values["API_URL"] == "https://example.invalid", "Inactive service values are preserved server-side");
        var missing = store.Read();
        missing.Values.Remove("OMID_API_URL");
        Assert(store.Save(missing).Count > 0, "Missing active fields rejected");
        foreach (var invalidConnection in new string?[] { null, "", "Password=test-secret;UnsupportedKey=value;",
                     "Server=example.invalid;", "Server=example.invalid;Database=Fixture;Connection Timeout=0;" })
        {
            var rejected = false;
            try { TaxConfigurationStore.Open(invalidConnection, Path.GetTempPath()); }
            catch (InvalidOperationException ex)
            {
                rejected = ex.Message.Contains("ConnectionStrings:TaxConfiguration") && !ex.Message.Contains("test-secret");
            }
            Assert(rejected, "Invalid or missing JSON connections fail before SQL/XML access without leaking secrets");
        }

        var rima = store.Read();
        rima.Values["ServiceType"] = "RimaCalculate";
        rima.Values["SBC"] = "0000";
        Assert(store.Save(rima).Count == 0, "Rima branch setting saves");
        Assert(store.LoadServerInfo().SBC == "0000", "Startup preserves branch leading zeros");
        var rimaSettings = store.LoadServerInfo();
        Assert(rimaSettings.RIMA_V0_API_KEY == values["RIMA_V0_API_KEY"] && rimaSettings.OMID_API_KEY == null && rimaSettings.FILE_CERTIFICATE == null,
            "Rima runtime settings exclude Omid and Direct credentials");
        Assert(rimaSettings.CustomerName == values["CustomerName"] && rimaSettings.TINS == values["TINS"] &&
            rimaSettings.CertificateName == null && rimaSettings.PASSWORD == null && rimaSettings.FILE_KEY_PRIVATE == null && rimaSettings.StoreId == 0,
            "Rima keeps public CustomerName and TINS and excludes the reclassified Direct settings");
        Assert(values["StoreId"] == "-1" && values["License"] == "fixture-license",
            "Reclassification preserves stored Direct values");
        Set("ServiceType", "Rima");
        var plainRimaSettings = store.LoadServerInfo();
        Assert(plainRimaSettings.RIMA_V0_API_KEY == null && plainRimaSettings.SBC == null &&
            plainRimaSettings.API_URL == values["API_URL"],
            "Plain Rima excludes RimaCalculate-only settings and retains the shared API URL");
        Set("ServiceType", "RimaCalculate");
        foreach (var branch in new[] { "000", "00000", "۰۰۰۰", "00a0" })
        {
            var invalidBranch = store.Read();
            invalidBranch.Values["SBC"] = branch;
            Assert(store.Save(invalidBranch).Count > 0, "Invalid Rima branch is rejected");
            Assert(values["SBC"] == "0000", "Invalid branch does not overwrite the saved value");
        }
        var inactiveBranch = store.Read();
        inactiveBranch.Values["ServiceType"] = "Omid";
        inactiveBranch.Values["SBC"] = "9999";
        Assert(store.Save(inactiveBranch).Count == 0 && values["SBC"] == "0000",
            "Another service preserves the Rima branch setting");
        var independent = store.Read();
        independent.Values["ServiceType"] = ServiceTypes.IndependentRimaCalculate;
        independent.Values["SBC"] = "0012";
        Assert(store.Save(independent).Count == 0, "Independent Rima service and branch save through the existing settings form");
        var independentSettings = store.LoadServerInfo();
        Assert(independentSettings.ServiceType == ServiceTypes.IndependentRimaCalculate &&
               independentSettings.SBC == "0012" && independentSettings.RIMA_V0_API_KEY == values["RIMA_V0_API_KEY"] &&
               independentSettings.OMID_API_KEY == null,
            "Independent startup reads the Rima settings family without another provider's credentials");
        var invalidIndependentBranch = store.Read();
        invalidIndependentBranch.Values["SBC"] = "bad";
        Assert(store.Save(invalidIndependentBranch).Count > 0 && values["SBC"] == "0012",
            "Independent Rima applies the same branch validation as classic RimaCalculate");
        Console.WriteLine("Customer settings checks passed.");
    }

    private static void Assert(bool result, string message)
    {
        if (!result) throw new Exception(message);
    }
}
