namespace TaxWebAppCore8.BI;

public sealed class DatabaseReadiness
{
    public string? Message { get; set; }
    public bool Ready => Message == null;
}
