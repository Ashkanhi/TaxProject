using System.Data;
using System.Data.SqlClient;

namespace TaxWebAppCore8.BI;

public sealed record RimaCancellation(Guid Id, Guid InvoiceId, string MemoryId, string OriginalTaxId,
    long Serial, string State, Guid? TrackingId, string Message, DateTime CreatedUtc, DateTime UpdatedUtc)
{
    public bool CanInquire => TrackingId.HasValue && State is "Pending" or "Unknown";
}

public sealed record RimaCancellationEvent(long Id, string Operation, string State, int? HttpStatus,
    string Message, string? ResponseJson, DateTime CreatedUtc);

/// <summary>Separate durable workflow: never overwrites the original invoice's send/inquiry records.</summary>
public sealed class RimaCancellationStore(string connectionString, string memoryId)
{
    public static void EnsureSchema(SqlConnection connection)
    {
        using var stream = typeof(RimaCancellationStore).Assembly.GetManifestResourceStream("RimaCancellation.Schema.sql")!;
        using var reader = new StreamReader(stream);
        using var command = new SqlCommand(reader.ReadToEnd(), connection) { CommandTimeout = 30 };
        command.ExecuteNonQuery();
    }

    private SqlCommand Command(SqlConnection connection, string sql, params (string Name, object? Value)[] values)
    {
        var command = new SqlCommand(sql, connection);
        command.Parameters.Add("@MemoryId", SqlDbType.NVarChar, 20).Value = memoryId;
        foreach (var (name, value) in values) command.Parameters.AddWithValue(name, value ?? DBNull.Value);
        return command;
    }

    private static RimaCancellation Read(SqlDataReader reader) => new(
        reader.GetGuid(0), reader.GetGuid(1), reader.GetString(2), reader.GetString(3), reader.GetInt64(4),
        reader.GetString(5), reader.IsDBNull(6) ? null : reader.GetGuid(6), reader.GetString(7),
        DateTime.SpecifyKind(reader.GetDateTime(8), DateTimeKind.Utc),
        DateTime.SpecifyKind(reader.GetDateTime(9), DateTimeKind.Utc));

    private const string Columns = "Id,InvoiceId,MemoryId,OriginalTaxId,Serial,State,TrackingId,Message,CreatedUtc,UpdatedUtc";

    public async Task<List<RimaCancellation>> ListAsync(Guid? invoiceId = null)
    {
        using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync();
        using var command = Command(connection, $"SELECT {Columns} FROM dbo.RimaInvoiceCancellation WHERE MemoryId=@MemoryId"
            + (invoiceId.HasValue ? " AND InvoiceId=@InvoiceId" : "") + " ORDER BY CreatedUtc DESC;",
            ("@InvoiceId", invoiceId));
        using var reader = await command.ExecuteReaderAsync();
        var rows = new List<RimaCancellation>();
        while (await reader.ReadAsync()) rows.Add(Read(reader));
        return rows;
    }

    public async Task<RimaCancellation?> GetAsync(Guid id) => (await ReadOneAsync(id));

    private async Task<RimaCancellation?> ReadOneAsync(Guid id)
    {
        using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync();
        using var command = Command(connection, $"SELECT {Columns} FROM dbo.RimaInvoiceCancellation WHERE Id=@Id AND MemoryId=@MemoryId;", ("@Id", id));
        using var reader = await command.ExecuteReaderAsync();
        return await reader.ReadAsync() ? Read(reader) : null;
    }

    public async Task<RimaCancellation?> ReserveAsync(Guid invoiceId, string originalTaxId)
    {
        using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync();
        var id = Guid.NewGuid();
        using var command = Command(connection, """
            SET XACT_ABORT ON;
            BEGIN TRANSACTION;
            INSERT dbo.RimaInvoiceCancellation(Id,InvoiceId,MemoryId,OriginalTaxId,Serial,State,BlocksDuplicate,Message)
            VALUES(@Id,@InvoiceId,@MemoryId,@TaxId,NEXT VALUE FOR dbo.RimaCancellationSerial,'Sending',1,N'در حال آماده‌سازی و ارسال ابطال');
            INSERT dbo.RimaCancellationEvent(CancellationId,Operation,State,Message)
            VALUES(@Id,'Reserve','Sending',N'درخواست ابطال ثبت شد.');
            COMMIT;
            """, ("@Id", id), ("@InvoiceId", invoiceId), ("@TaxId", originalTaxId));
        try { await command.ExecuteNonQueryAsync(); }
        catch (SqlException ex) when (ex.Number is 2601 or 2627) { return null; }
        return await GetAsync(id);
    }

    public async Task SavePayloadAsync(Guid id, string payload)
    {
        using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync();
        using var command = Command(connection, """
            UPDATE dbo.RimaInvoiceCancellation SET Payload=@Payload,UpdatedUtc=SYSUTCDATETIME()
            WHERE Id=@Id AND MemoryId=@MemoryId AND State='Sending' AND Payload IS NULL;
            IF @@ROWCOUNT <> 1 THROW 51000, 'Cancellation is not ready to send.', 1;
            """, ("@Id", id), ("@Payload", payload));
        await command.ExecuteNonQueryAsync();
    }

    public async Task RecordAsync(Guid id, string operation, string state, string message,
        string? responseJson = null, int? httpStatus = null, Guid? trackingId = null)
    {
        using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync();
        using var command = Command(connection, """
            SET XACT_ABORT ON;
            BEGIN TRANSACTION;
            UPDATE dbo.RimaInvoiceCancellation WITH (UPDLOCK) SET
                State=@State,BlocksDuplicate=CASE WHEN @State IN ('Rejected','PreparationFailed') THEN 0 ELSE 1 END,
                TrackingId=COALESCE(@TrackingId,TrackingId),Message=@Message,UpdatedUtc=SYSUTCDATETIME()
            WHERE Id=@Id AND MemoryId=@MemoryId AND State NOT IN ('Accepted','Rejected','PreparationFailed');
            IF EXISTS (SELECT 1 FROM dbo.RimaInvoiceCancellation WHERE Id=@Id AND MemoryId=@MemoryId)
                INSERT dbo.RimaCancellationEvent(CancellationId,Operation,State,HttpStatus,Message,ResponseJson)
                VALUES(@Id,@Operation,@State,@HttpStatus,@Message,@Response);
            COMMIT;
            """, ("@Id", id), ("@Operation", operation), ("@State", state),
            ("@Message", message.Length > 2000 ? message[..2000] : message),
            ("@Response", responseJson), ("@HttpStatus", httpStatus), ("@TrackingId", trackingId));
        await command.ExecuteNonQueryAsync();
    }

    public async Task<List<RimaCancellationEvent>> EventsAsync(Guid id)
    {
        using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync();
        using var command = Command(connection, """
            SELECT e.Id,e.Operation,e.State,e.HttpStatus,e.Message,e.ResponseJson,e.CreatedUtc
            FROM dbo.RimaCancellationEvent e JOIN dbo.RimaInvoiceCancellation c ON c.Id=e.CancellationId
            WHERE c.Id=@Id AND c.MemoryId=@MemoryId ORDER BY e.Id;
            """, ("@Id", id));
        using var reader = await command.ExecuteReaderAsync();
        var events = new List<RimaCancellationEvent>();
        while (await reader.ReadAsync()) events.Add(new(reader.GetInt64(0), reader.GetString(1), reader.GetString(2),
            reader.IsDBNull(3) ? null : reader.GetInt32(3), reader.GetString(4), reader.IsDBNull(5) ? null : reader.GetString(5),
            DateTime.SpecifyKind(reader.GetDateTime(6), DateTimeKind.Utc)));
        return events;
    }
}
