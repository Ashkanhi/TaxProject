using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Newtonsoft.Json;
using TaxServiceAndApp.BI;

namespace TaxWebAppCore8.BI.Omid;

// به عمر درخواست مرورگر وابسته نیست؛ بستن صفحه استعلام را لغو نمی‌کند.
public sealed class OmidInquiryWorker : BackgroundService
{
    private readonly OmidInquiryQueue _queue;
    private readonly IServiceScopeFactory _scopes;
    private readonly ILogger<OmidInquiryWorker> _logger;
    public OmidInquiryWorker(OmidInquiryQueue queue, IServiceScopeFactory scopes,
        ILogger<OmidInquiryWorker> logger)
    { _queue = queue; _scopes = scopes; _logger = logger; }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await foreach (var job in _queue.ReadAllAsync(stoppingToken))
        {
            using var runtimeLease = await ServiceRuntimeGate.Shared.EnterAsync(false, stoppingToken);
            var store = new OmidSubmissionStore(BMain.SrvInfo);
            try
            {
                using var scope = _scopes.CreateScope();
                var client = scope.ServiceProvider.GetRequiredService<OmidApiClient>();
                var byRequest = job.ToDictionary(x => x.Value, x => x.Key, StringComparer.OrdinalIgnoreCase);
                foreach (var id in job.Keys) _queue.SetPhase(id, "Running");
                var result = await client.InquiryWithRetryAsync(job.Values.ToArray(), stoppingToken,
                    async (items, attempt) =>
                    {
                        foreach (var item in items.Values)
                        {
                            Guid id = byRequest[item.RequestId];
                            // فقط نتیجهٔ رسید فعلی ذخیره می‌شود؛ پاسخ قدیمی نمی‌تواند ارسال جدید را تغییر دهد.
                            await store.SaveInquiryResultAsync(id, item.RequestId, item.State,
                                item.Message, item.InvoiceResponseJson, CancellationToken.None);
                            if (item.IsFinal) _queue.SetPhase(id, "Finished");
                            _logger.LogInformation("استعلام پس‌زمینه امید: {InvoiceId}، تلاش {Attempt}، وضعیت {State}",
                                id, attempt, item.State);
                        }
                    });
                OmidApiTraceLogger.TryWriteInquirySummary(job.Keys.ToArray(), result.Attempts,
                    null, "استعلام پس‌زمینه تکمیل شد.", result.ResponseJson);
            }
            catch (Exception error)
            {
                _logger.LogError(error, "خطا در استعلام پس‌زمینه امید");
                // خطای ارتباط، وضعیت مالی فاکتور را به ردشده تبدیل نمی‌کند.
                foreach (var entry in job)
                {
                    if (_queue.GetPhase(entry.Key) == "Finished") continue;
                    try
                    {
                        string message = stoppingToken.IsCancellationRequested
                            ? "استعلام با توقف برنامه قطع شد؛ دوباره استعلام بگیرید."
                            : "استعلام ناموفق بود؛ جزئیات در لاگ سیستم ثبت شد. می‌توانید دوباره استعلام بگیرید.";
                        await store.SaveInquiryFailureAsync(entry.Key, entry.Value,
                            JsonConvert.SerializeObject(new { success = false, message }), CancellationToken.None);
                        await store.LogAttemptErrorAsync(entry.Key, "Inquiry", "/api/Invoice/Invoiceinquiry",
                            null, "Error", error.Message, CancellationToken.None);
                    }
                    catch (Exception logError) { _logger.LogError(logError, "ثبت خطای استعلام ناموفق بود"); }
                }
            }
            finally { _queue.Complete(job.Keys); }
        }
    }
}
