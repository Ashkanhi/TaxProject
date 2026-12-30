using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;

namespace TaxWebAppCore8.BI.Omid;

// صف مخصوص همین اجرای برنامه است؛ نتایج واقعی جداگانه در دیتابیس ذخیره می‌شوند.
public sealed class OmidInquiryQueue
{
    private readonly object _gate = new();
    private readonly Dictionary<Guid, string> _active = new();
    private readonly Channel<Dictionary<Guid, string>> _jobs =
        Channel.CreateBounded<Dictionary<Guid, string>>(new BoundedChannelOptions(100)
        { SingleReader = true, FullMode = BoundedChannelFullMode.Wait });

    public int Enqueue(IReadOnlyDictionary<Guid, string> invoices)
    {
        lock (_gate)
        {
            var fresh = invoices.Where(x => !_active.ContainsKey(x.Key))
                .ToDictionary(x => x.Key, x => x.Value);
            if (fresh.Count == 0) return 0;
            if (_active.Count + fresh.Count > 1000 || !_jobs.Writer.TryWrite(fresh))
                throw new InvalidOperationException("صف استعلام پر است؛ پس از تکمیل کارهای جاری دوباره تلاش کنید.");
            foreach (var id in fresh.Keys) _active[id] = "Queued";
            return fresh.Count;
        }
    }

    public string? GetPhase(Guid id)
    {
        lock (_gate) return _active.TryGetValue(id, out var value) ? value : null;
    }
    public bool HasPending { get { lock (_gate) return _active.Count > 0; } }
    public void SetPhase(Guid id, string phase)
    {
        lock (_gate) { if (_active.ContainsKey(id)) _active[id] = phase; }
    }
    public void Complete(IEnumerable<Guid> ids)
    {
        lock (_gate) { foreach (var id in ids) _active.Remove(id); }
    }
    public IAsyncEnumerable<Dictionary<Guid, string>> ReadAllAsync(CancellationToken token) =>
        _jobs.Reader.ReadAllAsync(token);
}
