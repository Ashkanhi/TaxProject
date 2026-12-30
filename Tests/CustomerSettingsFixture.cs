using TaxWebAppCore8.BI;

internal sealed class CustomerSettingsFixture
{
    public const string DatabaseConnection = "Server=fixture.invalid;Database=FixtureDatabase;User ID=fixture-user;Password=fixture-password;Connection Timeout=30;TrustServerCertificate=True;";
    public Dictionary<string, string> Values { get; } = CustomerSettingsStore.Fields
        .ToDictionary(field => field.Key, field => field.Secret ? "fixture-secret" : "fixture");

    public CustomerSettingsFixture()
    {
        // Existing installations can retain these rows, but they must never control runtime SQL.
        Values["DataBaseServer"] = "obsolete.invalid";
        Values["DbName"] = "ObsoleteDatabase";
        Values["UserId"] = "obsolete-user";
        Values["UserPass"] = "fixture-secret";
        Values["ConnectionTimeOut"] = "invalid-obsolete-timeout";
    }

    public CustomerSettingsStore CreateStore() => new(() => new(Values), (version, changes) =>
    {
        if (version != CustomerSettingsStore.GetVersion(Values)) return false;
        foreach (var change in changes) Values[change.Key] = change.Value;
        return true;
    }, () =>
    {
        var type = CustomerSettingsStore.GetSettingTypeForService(Values.GetValueOrDefault("ServiceType"));
        return Values.Where(entry =>
            {
                var entryType = CustomerSettingsStore.GetSettingType(entry.Key);
                return entryType == "Public" || entryType == type;
            })
            .ToDictionary(entry => entry.Key, entry => entry.Value);
    }, DatabaseConnection);
}
