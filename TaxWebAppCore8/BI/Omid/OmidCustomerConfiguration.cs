using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI.Omid;

public static class OmidCustomerConfiguration
{
    public static IServiceCollection AddCustomerOmidConfiguration(this IServiceCollection services, DTOServerInfo customer,
        Func<DTOServerInfo>? currentCustomer = null)
    {
        // The application follows the active runtime after a settings switch. Fixtures may use a fixed snapshot.
        services.AddSingleton<IOptions<OmidConfig>>(currentCustomer == null
            ? Options.Create(OmidConfig.FromCustomer(customer)) : new CurrentOptions(currentCustomer));
        return services;
    }

    private sealed class CurrentOptions(Func<DTOServerInfo> customer) : IOptions<OmidConfig>
    {
        public OmidConfig Value => OmidConfig.FromCustomer(customer());
    }
}
