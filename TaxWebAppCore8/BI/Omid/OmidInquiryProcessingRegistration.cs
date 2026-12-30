using Microsoft.Extensions.DependencyInjection;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI.Omid;

public static class OmidInquiryProcessingRegistration
{
    public static IServiceCollection AddOmidInquiryProcessing(
        this IServiceCollection services, DTOServerInfo customer)
    {
        services.AddSingleton<OmidInquiryQueue>();
        services.AddHostedService<OmidInquiryWorker>();
        return services;
    }
}
