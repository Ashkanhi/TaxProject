using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI;

public sealed class CustomerServiceRuntime(IConfiguration configuration, DatabaseReadiness readiness)
{
    public DTOServerInfo Prepare(DTOServerInfo candidate)
    {
        IndependentRimaDatabase.ConfigureSelectedService(candidate, configuration);
        IndependentRimaDatabase.ValidateLayout(candidate); // Read-only; no installation, job, send or inquiry.
        return candidate;
    }

    // Called while the settings POST owns the exclusive runtime lease.
    public void Apply(DTOServerInfo candidate)
    {
        _ = new BMain(candidate);
        readiness.Message = null;
    }
}
