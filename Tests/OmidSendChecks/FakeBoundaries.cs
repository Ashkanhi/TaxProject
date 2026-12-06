using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.Models.SharedDTO;

namespace TaxServiceAndApp.Models
{
    public interface IContext
    {
        Invoice GetLastInvoiceForSend(short invoicetype, DTOInvoiceLimitParameter invoice, int isForTis);
    }
    public sealed class Invoice
    {
        public object Header { get; } = new();
        public List<object> Rows { get; } = new() { new object() };
        public long Number { get; set; }
    }
}
namespace TaxWebAppCore8.Models.SharedDTO
{
    public sealed class DTOInvoiceLimitParameter
    {
        public string InvoiceID { get; set; } = "";
        public int? StoreID { get; set; }
    }
}
namespace TaxWebAppCore8.BI.Omid
{
    public static class OmidInvoiceMapper
    {
        public static OmidSendInvoiceRequest Map(Invoice source, string fiscalId, string tins) => new()
        {
            FiscalId = fiscalId,
            Invoices = new() { new OmidInvoice
            {
                Header = new() { TaxId = "", Inno = source.Number, Indatim = "fixture" },
                Body = new() { new OmidInvoiceBodyItem() }
            } }
        };
    }
    internal static class OmidApiTraceLogger
    {
        public static void TryWrite(string path, string? plain, string? wire, int? status, string? response, Exception? error) { }
    }
    public sealed class OmidSubmissionStore(DTOServerInfo customer)
    {
        public static Dictionary<Guid, string> States { get; } = new();
        public static Dictionary<Guid, string> RequestIds { get; } = new();
        public static Guid? FailSaveId { get; set; }
        public static bool FailPrepare { get; set; }
        public static Action? OnSave { get; set; }
        public static void Reset()
        {
            States.Clear(); RequestIds.Clear(); FailSaveId = null; FailPrepare = false; OnSave = null;
        }
        public Task<bool> TrySaveOmidInvoiceSubmissionAsync(Guid id, CancellationToken ct) => Task.FromResult(States.TryAdd(id, "Prepared"));
        public Task<bool> TrySaveOmidInvoiceSubmissionBatchAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct)
        {
            if (ids.Any(id => States.ContainsKey(id))) return Task.FromResult(false);
            foreach (var id in ids) States.Add(id, "Prepared");
            return Task.FromResult(true);
        }
        public Task MarkBatchSendingAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct)
        {
            if (FailPrepare) throw new InvalidOperationException("fixture preparation failure");
            foreach (var id in ids) States[id] = "Sending";
            return Task.CompletedTask;
        }
        public Task<int> DeletePreparedOmidInvoiceSubmissionBatchAsync(IReadOnlyCollection<Guid> ids, CancellationToken ct)
        {
            var count = 0;
            foreach (var id in ids) if (States.GetValueOrDefault(id) == "Prepared" && States.Remove(id)) count++;
            return Task.FromResult(count);
        }
        public Task MarkSendingAsync(Guid id, CancellationToken ct) { States[id] = "Sending"; return Task.CompletedTask; }
        public Task MarkPendingAsync(Guid id, OmidSendReceipt receipt, CancellationToken ct)
        {
            if (ct.CanBeCanceled) throw new Exception("Receipt persistence must survive browser cancellation");
            OnSave?.Invoke();
            if (id == FailSaveId) throw new InvalidOperationException("fixture receipt persistence failure");
            States[id] = "Pending"; RequestIds[id] = receipt.RequestId;
            return Task.CompletedTask;
        }
        public Task MarkUnknownAsync(Guid id, string message, CancellationToken ct) { States[id] = "Unknown"; return Task.CompletedTask; }
        public Task MarkFailedAsync(Guid id, string message, CancellationToken ct) { States[id] = "Failed"; return Task.CompletedTask; }
        public Task LogAttemptErrorAsync(Guid? id, string operation, string endpoint, int? status, string outcome, string? message, CancellationToken ct) => Task.CompletedTask;
    }
}
