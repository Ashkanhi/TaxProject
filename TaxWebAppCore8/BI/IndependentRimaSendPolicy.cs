using System.Data;
using System.Data.SqlClient;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;

namespace TaxWebAppCore8.BI;

public static class IndependentRimaSendPolicy
{
    public static async Task<List<GeneralInvoiceHeaderViewModel>> ForPanelAsync(
        List<GeneralInvoiceHeaderViewModel> rows, DTOServerInfo customer, CancellationToken ct = default)
    {
        RequireIndependent(customer);
        using var connection = new SqlConnection(customer.DBConn);
        await connection.OpenAsync(ct);
        var historical = await BlockedIdsAsync(connection, ct);
        return rows.Where(row => (row.fSendState ?? 1) is 1 or 3 &&
            Guid.TryParse(row.InvoiceId, out var id) && !historical.Contains(id)).ToList();
    }

    public static async Task<SendLease?> TryAcquireAsync(DTOServerInfo customer, Guid invoiceId, CancellationToken ct = default, SendScope? scope = null)
    {
        RequireIndependent(customer);
        var connection = scope?.Connection ?? new SqlConnection(customer.DBConn);
        SendLease? lease = null;
        try
        {
            if (connection.State != ConnectionState.Open) await connection.OpenAsync(ct);
            var resource = "IndependentRima.Send." + invoiceId.ToString("N");
            using var command = new SqlCommand("""
                DECLARE @result int;
                EXEC @result=sys.sp_getapplock @Resource=@resource,@LockMode=N'Exclusive',@LockOwner=N'Session',@LockTimeout=0;
                SELECT @result;
                """, connection);
            command.Parameters.Add("@resource", SqlDbType.NVarChar, 255).Value = resource;
            if (Convert.ToInt32(await command.ExecuteScalarAsync(ct)) < 0) { if (scope == null) connection.Dispose(); return null; }
            lease = new SendLease(connection, resource, ownsConnection: scope == null);
            command.Parameters.Clear();
            command.Parameters.Add("@id", SqlDbType.UniqueIdentifier).Value = invoiceId;
            command.CommandText = """
                SELECT CASE WHEN
                  NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId=@id AND PreparationStatus=N'Ready')
                  OR EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id AND fSendState=4)
                  OR COALESCE((SELECT TOP(1) fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id ORDER BY fID DESC),1) NOT IN(1,3)
                  OR (EXISTS(SELECT 1 FROM dbo.TaxGovermentInvoiceInfo WHERE InvoiceId=@id AND NULLIF(ReferenceNumber,N'') IS NOT NULL)
                      AND COALESCE((SELECT TOP(1) fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id ORDER BY fID DESC),1)<>3)
                  OR EXISTS(SELECT 1 FROM dbo.tSendInvoiceTaxTissLog WHERE fInvoiceID=@id AND fStatus=4)
                  OR (COALESCE((SELECT TOP(1) fStatus FROM dbo.tSendInvoiceTaxTissLog WHERE fInvoiceID=@id ORDER BY fID DESC),1)=2
                      AND COALESCE((SELECT TOP(1) fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID=@id ORDER BY fID DESC),1)<>3)
                THEN 1 ELSE 0 END;
                """;
            var blocked = Convert.ToInt32(await command.ExecuteScalarAsync(ct)) != 0;
            if (!blocked) blocked = (await BlockedIdsAsync(connection, ct)).Contains(invoiceId);
            if (blocked) { lease.Dispose(); return null; }
            return lease;
        }
        catch { if (lease != null) lease.Dispose(); else if (scope == null) connection.Dispose(); throw; }
    }

    private static async Task<HashSet<Guid>> BlockedIdsAsync(SqlConnection connection, CancellationToken ct)
    {
        using var command = new SqlCommand("SELECT OBJECT_ID(N'dbo.OmidInvoiceSubmission',N'U');", connection);
        var table = await command.ExecuteScalarAsync(ct);
        var ids = new HashSet<Guid>();
        if (table is not null and not DBNull)
        {
            command.CommandText = "SELECT InvoiceId FROM dbo.OmidInvoiceSubmission WHERE State<>N'Failed';";
            using var historical = await command.ExecuteReaderAsync(ct);
            while (await historical.ReadAsync(ct)) ids.Add(historical.GetGuid(0));
        }
        command.CommandText = """
            WITH States AS (SELECT fInvoiceID,fSendState,ROW_NUMBER() OVER(PARTITION BY fInvoiceID ORDER BY fID DESC) AS RowNo FROM dbo.tTaxHistoryStateParallel),
            Logs AS (SELECT fInvoiceID,fStatus,ROW_NUMBER() OVER(PARTITION BY fInvoiceID ORDER BY fID DESC) AS RowNo FROM dbo.tSendInvoiceTaxTissLog)
            SELECT fInvoiceID FROM States WHERE fSendState=4 OR (RowNo=1 AND fSendState=2)
            UNION SELECT L.fInvoiceID FROM Logs L LEFT JOIN States S ON S.fInvoiceID=L.fInvoiceID AND S.RowNo=1
              WHERE L.fStatus=4 OR (L.RowNo=1 AND L.fStatus=2 AND COALESCE(S.fSendState,1)<>3)
            UNION SELECT I.InvoiceId FROM dbo.TaxGovermentInvoiceInfo I LEFT JOIN States S ON S.fInvoiceID=I.InvoiceId AND S.RowNo=1
              WHERE NULLIF(I.ReferenceNumber,N'') IS NOT NULL AND COALESCE(S.fSendState,1)<>3;
            """;
        using var reader = await command.ExecuteReaderAsync(ct);
        while (await reader.ReadAsync(ct)) ids.Add(reader.GetGuid(0));
        return ids;
    }

    private static void RequireIndependent(DTOServerInfo customer)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType))
            throw new InvalidOperationException("Independent send policy cannot be used for another service.");
    }

    public sealed class SendLease : IDisposable
    {
        private readonly SqlConnection connection;
        private readonly string resource;
        private readonly bool ownsConnection;
        private bool disposed;
        internal SendLease(SqlConnection connection, string resource, bool ownsConnection) { this.connection = connection; this.resource = resource; this.ownsConnection = ownsConnection; }
        public void Dispose()
        {
            if (disposed) return; disposed = true;
            try
            {
                using var command = new SqlCommand("EXEC sys.sp_releaseapplock @Resource=@resource,@LockOwner=N'Session';", connection);
                command.Parameters.Add("@resource", SqlDbType.NVarChar, 255).Value = resource;
                command.ExecuteNonQuery();
            }
            finally { if (ownsConnection) connection.Dispose(); }
        }
    }

    // One session holds all invoice locks for a batch; a 100-invoice batch must not consume 100 pooled connections.
    public sealed class SendScope : IDisposable
    {
        internal SqlConnection Connection { get; }
        public SendScope(DTOServerInfo customer) { RequireIndependent(customer); Connection = new SqlConnection(customer.DBConn); }
        public void Dispose() => Connection.Dispose();
    }
}
