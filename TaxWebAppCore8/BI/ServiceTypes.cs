namespace TaxWebAppCore8.BI;

public static class ServiceTypes
{
    public const string IndependentRimaCalculate = "IndependentRimaCalculate";

    public static bool IsIndependentRimaCalculate(string? service) =>
        string.Equals(service?.Trim(), IndependentRimaCalculate, StringComparison.OrdinalIgnoreCase);

    public static bool IsRimaCalculate(string? service) =>
        IsIndependentRimaCalculate(service) ||
        string.Equals(service?.Trim(), "RimaCalculate", StringComparison.OrdinalIgnoreCase);

    public static string SettingsFamily(string service) =>
        IsIndependentRimaCalculate(service) ? "RimaCalculate" : service;
}
