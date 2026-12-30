using ClsTools.Logger;

namespace TaxWebAppCore8.BI;

public sealed record SystemLogPreferences(string Mode, string Version);

public sealed class SystemLogSettingsStore(CustomerSettingsStore settings)
{
    private readonly object sync = new();
    public SystemLogPreferences Read()
    {
        lock (sync)
        {
            var saved = settings.ReadSystemLogPreferences();
            var mode = saved.Mode == "ErrorsOnly" ? "ErrorsOnly" : "All";
            Apply(mode);
            return new(mode, saved.Version);
        }
    }

    public bool TrySave(string version, string mode)
    {
        if (mode is not ("All" or "ErrorsOnly")) throw new ArgumentException("Invalid log registration mode.", nameof(mode));
        lock (sync)
        {
            if (!settings.TrySaveSystemLogMode(version, mode)) return false;
            Apply(mode);
            return true;
        }
    }

    private static void Apply(string mode) => NPSLogger.RegistrationMode = mode == "ErrorsOnly"
        ? LogRegistrationMode.ErrorsOnly : LogRegistrationMode.All;
}
