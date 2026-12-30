using System.Threading.RateLimiting;

namespace TaxWebAppCore8.BI;

// Reads remain concurrent. A settings switch waits until requests and background inquiries have finished.
public sealed class ServiceRuntimeGate
{
    public static ServiceRuntimeGate Shared { get; } = new();
    private const int Readers = 1024;
    private readonly ConcurrencyLimiter limiter = new(new ConcurrencyLimiterOptions
    { PermitLimit = Readers, QueueLimit = Readers * 16, QueueProcessingOrder = QueueProcessingOrder.OldestFirst });

    public async ValueTask<RateLimitLease> EnterAsync(bool changingService, CancellationToken ct)
    {
        var lease = await limiter.AcquireAsync(changingService ? Readers : 1, ct);
        if (!lease.IsAcquired) { lease.Dispose(); throw new InvalidOperationException("برنامه مشغول است؛ دوباره تلاش کنید."); }
        return lease;
    }
}
