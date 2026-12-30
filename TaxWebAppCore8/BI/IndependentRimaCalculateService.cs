using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI;

public sealed class IndependentRimaCalculateService : RimaServiceCalculateMethod
{
    public IndependentRimaCalculateService(IContext context, DTOServerInfo customer) : base(context)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType))
            throw new ArgumentException("IndependentRimaCalculateService requires the independent service type.", nameof(customer));
        IndependentRimaDatabase.ValidateConnections(customer.DBConn, customer.SalesDBConn);
    }
}
