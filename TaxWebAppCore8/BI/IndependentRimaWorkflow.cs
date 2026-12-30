using System.Data;
using System.Data.SqlClient;
using System.Text.Json;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI;

public sealed class IndependentRimaWorkflow(DTOServerInfo customer)
{
    public async Task<int> LoadInvoicesAsync(SearchParameters search, CancellationToken ct)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType))
            throw new InvalidOperationException("بارگذاری مستقل برای این سرویس فعال نیست.");
        if (search.DateFrom is not DateTime start || search.DateTo is not DateTime end || start > end)
            throw new InvalidOperationException("تاریخ شروع و پایان معتبر وارد کنید.");
        var exclusiveEnd = search.DateToIncludesTime || end.TimeOfDay != TimeSpan.Zero ? end.AddTicks(1) : end.Date.AddDays(1);
        var stores = search.StorIDs?.Where(x => x >= 0).Distinct().ToArray();
        if (stores is not { Length: > 0 } && search.StorID is >= 0) stores = [search.StorID.Value];
        using var connection = new SqlConnection(customer.DBConn);
        await connection.OpenAsync(ct);
        using var command = new SqlCommand("dbo.Usp_IndependentRima_LoadInvoices", connection) { CommandType = CommandType.StoredProcedure, CommandTimeout = 250 };
        command.Parameters.Add("@FromDate", SqlDbType.DateTime2).Value = start;
        command.Parameters.Add("@ToDateExclusive", SqlDbType.DateTime2).Value = exclusiveEnd;
        command.Parameters.Add("@StoreIds", SqlDbType.NVarChar, -1).Value = stores is { Length: > 0 } ? JsonSerializer.Serialize(stores) : DBNull.Value;
        return Convert.ToInt32(await command.ExecuteScalarAsync(ct));
    }
}
