using System.Data.SqlClient;
using System.Text;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using Newtonsoft.Json;

internal static class LiveInquiryCheck
{
    public static async Task RunAsync(string configurationXml)
    {
        // Never starts the production app, sends an invoice, or writes operational state.
        try
        {
            using var xml = XmlReader.Create(configurationXml, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
            var root = XDocument.Load(xml).Root ?? throw new InvalidDataException();
            string Value(string key) => root.Element(key)?.Value ?? "";
            var connectionString = new SqlConnectionStringBuilder
            {
                DataSource = Value("DataBaseServer"), InitialCatalog = Value("DbName"),
                UserID = Value("UserId"), Password = Value("UserPass"), TrustServerCertificate = true, ConnectTimeout = 5
            }.ConnectionString;
            using var connection = new SqlConnection(connectionString);
            await connection.OpenAsync();
            var settings = new Dictionary<string, string>();
            using (var command = new SqlCommand("SELECT SettingKey,SettingValue FROM dbo.TaxConfiguration WHERE SettingKey IN (N'ServiceType',N'API_URL',N'RIMA_V0_API_KEY',N'MEMORY_ID')", connection))
            using (var reader = await command.ExecuteReaderAsync())
                while (await reader.ReadAsync()) settings.Add(reader.GetString(0), reader.GetString(1));
            var uri = new Uri(settings["API_URL"].TrimEnd('/') + "/Invoice/Inquiry");
            if (uri.Scheme != "https" || uri.UserInfo.Length > 0 || uri.Query.Length > 0 || uri.Fragment.Length > 0) throw new InvalidDataException();
            var key = settings.GetValueOrDefault("RIMA_V0_API_KEY", "").Trim();
            if (key.Length == 0) throw new InvalidDataException();
            using var referenceCommand = new SqlCommand("IF OBJECT_ID(N'dbo.TaxGovermentSendLog',N'U') IS NOT NULL SELECT TOP(1) RefrenceId FROM dbo.TaxGovermentSendLog WHERE PacketType=N'a' AND TRY_CONVERT(uniqueidentifier,RefrenceId) IS NOT NULL ORDER BY LogId DESC", connection);
            var reference = await referenceCommand.ExecuteScalarAsync() as string;
            await connection.CloseAsync();
            using var handler = new HttpClientHandler { AllowAutoRedirect = false };
            using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(20) };
            client.DefaultRequestHeaders.Add("X-Api-Key", key);
            client.DefaultRequestHeaders.Add("X-OrgId", settings["MEMORY_ID"]);
            using var content = new StringContent(System.Text.Json.JsonSerializer.Serialize(new { ids = reference == null ? Array.Empty<string>() : new[] { reference } }), Encoding.UTF8, "application/json");
            using var response = await client.PostAsync(uri, content);
            var body = await response.Content.ReadAsStringAsync();
            var parsed = JsonConvert.DeserializeObject<InvoiceInquiryViewModelIListResult>(body);
            var rows = parsed?.data ?? new();
            Console.WriteLine(System.Text.Json.JsonSerializer.Serialize(new
            {
                ApiHost = uri.Host, ActiveService = settings["ServiceType"], HttpStatus = (int)response.StatusCode,
                ParsedWithProductionModel = parsed != null, EnvelopeSuccess = parsed?.isSuccess,
                ResultCount = rows.Count, UsedExistingReference = reference != null,
                MatchedReference = Guid.TryParse(reference, out var requestedId) && rows.Any(row => row.id == requestedId),
                ReturnedStatuses = rows.Select(row => row.status).Distinct(),
                ErrorCount = rows.Sum(row => row.data?.error?.Count ?? 0),
                SentInvoices = 0, DatabaseWrites = 0
            }));
        }
        catch (Exception error)
        {
            // Exception messages can echo credentials or response content; only print the type.
            Console.WriteLine(System.Text.Json.JsonSerializer.Serialize(new { CheckCompleted = false,
                ErrorType = error.GetBaseException().GetType().Name, SentInvoices = 0, DatabaseWrites = 0 }));
            Environment.ExitCode = 1;
        }
    }
}
