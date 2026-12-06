using System;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging;
using TaxServiceAndApp.BI;
using System.Collections.Generic;
using System.Linq;
using Microsoft.Extensions.DependencyInjection;
using TaxWebAppCore8.BI.Omid;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;
using Newtonsoft.Json.Linq;

namespace TaxWebAppCore8.Controllers
{
    public class OmidInquiryController : Controller
    {
        private readonly ILogger<OmidInquiryController> _logger;

        public OmidInquiryController(
            ILogger<OmidInquiryController> logger)
        {
            _logger = logger;
        }

        /// <summary>
        /// صفحهٔ مستقل استعلام فاکتورهای امید را باز می‌کند.
        /// بارگذاری فهرست و اجرای استعلام با دکمهٔ صفحه انجام می‌شود.
        /// </summary>
        [HttpGet]
        public IActionResult Index()
        {
            if (!string.Equals(
                BMain.SrvInfo?.ServiceType?.Trim(),
                "Omid",
                StringComparison.OrdinalIgnoreCase))
            {
                return NotFound();
            }

            return View();
        }

        /// <summary>فروشگاه‌های همان دیتابیس فاکتورها را برای فیلتر صفحه می‌خواند.</summary>
        [HttpGet]
        public IActionResult GetStores()
        {
            if (!string.Equals(BMain.SrvInfo?.ServiceType?.Trim(),
                    "Omid", StringComparison.OrdinalIgnoreCase))
                return NotFound();

            try
            {
                return Json(new { success = true, data = BMain.GetStore() });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "خطا در خواندن فروشگاه‌های استعلام امید");
                return StatusCode(500, new
                {
                    success = false,
                    message = "خواندن فروشگاه‌ها ناموفق بود."
                });
            }
        }

        /// <summary>اتصال امید را با ورود آزمایش می‌کند؛ توکن را برنمی‌گرداند.</summary>
        [HttpGet]
        public async Task<IActionResult> CheckConnection(
            CancellationToken cancellationToken)
        {
            if (!string.Equals(BMain.SrvInfo?.ServiceType?.Trim(),
                    "Omid", StringComparison.OrdinalIgnoreCase))
                return NotFound();

            try
            {
                var client = HttpContext.RequestServices
                    .GetRequiredService<OmidApiClient>();
                string token = await client.LoginAsync(cancellationToken);
                return Json(new
                {
                    success = !string.IsNullOrWhiteSpace(token),
                    message = !string.IsNullOrWhiteSpace(token)
                        ? "ارتباط و ورود به امید موفق بود."
                        : "امید توکن ورود برنگرداند."
                });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "تست ارتباط استعلام امید ناموفق بود");
                return StatusCode(502, new
                {
                    success = false,
                    message = "ارتباط با امید ناموفق بود؛ جزئیات در لاگ امید ثبت شد."
                });
            }
        }


        /// <summary>ثبت سریع کار در صف؛ استعلام در سرویس پس‌زمینه اجرا می‌شود.</summary>
        [HttpPost]
        public async Task<IActionResult> InquirySelected(
            [FromBody] List<Guid> invoiceIds, CancellationToken cancellationToken)
        {
            if (!string.Equals(BMain.SrvInfo?.ServiceType?.Trim(), "Omid", StringComparison.OrdinalIgnoreCase))
                return NotFound();
            if (invoiceIds == null || invoiceIds.Count < 1 || invoiceIds.Count > 100 ||
                invoiceIds.Any(id => id == Guid.Empty) || invoiceIds.Distinct().Count() != invoiceIds.Count)
                return BadRequest(new { success = false, message = "بین ۱ تا ۱۰۰ فاکتور بدون شناسهٔ تکراری انتخاب کنید." });
            try
            {
                var store = new OmidSubmissionStore(BMain.SrvInfo);
                var job = new Dictionary<Guid, string>();
                foreach (Guid id in invoiceIds)
                {
                    var row = await store.GetAsync(id, cancellationToken);
                    if (row == null || row.State == "Prepared" || row.State == "Sending" ||
                        !Guid.TryParse(row.RequestId, out Guid requestId) || requestId == Guid.Empty)
                        return BadRequest(new { success = false, message = $"فاکتور {id} رسید معتبر استعلام ندارد." });
                    job.Add(id, requestId.ToString());
                }
                if (job.Values.Distinct(StringComparer.OrdinalIgnoreCase).Count() != job.Count)
                    return BadRequest(new { success = false, message = "شناسهٔ پیگیری استعلام برای چند فاکتور تکراری است." });
                int queued = HttpContext.RequestServices.GetRequiredService<OmidInquiryQueue>().Enqueue(job);
                return StatusCode(202, new { success = true, queuedCount = queued,
                    message = "استعلام در پس‌زمینه انجام می‌شود؛ نتیجه در جدول نمایش داده خواهد شد." });
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "ثبت کار استعلام در صف ناموفق بود");
                return StatusCode(503, new { success = false,
                    message = "ثبت استعلام در صف ناموفق بود؛ لاگ سیستم را بررسی کنید." });
            }
        }

        /// <summary>فقط وضعیت محلی را می‌خواند؛ هیچ درخواست تازه‌ای به امید نمی‌فرستد.</summary>
        [HttpPost]
        public async Task<IActionResult> InquiryStatuses([FromBody] List<Guid> invoiceIds,
            CancellationToken cancellationToken)
        {
            if (!string.Equals(BMain.SrvInfo?.ServiceType?.Trim(), "Omid", StringComparison.OrdinalIgnoreCase))
                return NotFound();
            if (invoiceIds == null || invoiceIds.Count < 1 || invoiceIds.Count > 100)
                return BadRequest(new { success = false });
            var store = new OmidSubmissionStore(BMain.SrvInfo);
            var queue = HttpContext.RequestServices.GetRequiredService<OmidInquiryQueue>();
            var data = new List<object>();
            foreach (var id in invoiceIds.Distinct().Where(id => id != Guid.Empty))
            {
                var row = await store.GetAsync(id, cancellationToken);
                if (row == null) continue;
                data.Add(new { row.InvoiceId, row.RequestId, row.State, row.LastError, row.LastInquiryUtc,
                    row.LastInquiryResponseJson, InquiryPhase = queue.GetPhase(id) });
            }
            return Json(new { success = true, data });
        }

        /// <summary>
        /// فاکتورهای دارای شناسهٔ پیگیری امید را می‌خواند. اگر بازهٔ شمسی
        /// داده شود، تاریخ فاکتور را با همان فهرست دیتابیس اصلی فیلتر می‌کند.
        /// این متد درخواستی به سرویس امید نمی‌فرستد.
        /// </summary>
        [HttpGet]
        public async Task<IActionResult> GetTrackable(
            string? fromDate,
            string? toDate,
            CancellationToken cancellationToken)
        {
            // این مسیر فقط برای مشتریِ تنظیم‌شده روی سرویس امید فعال است.
            if (!string.Equals(
                BMain.SrvInfo?.ServiceType?.Trim(),
                "Omid",
                StringComparison.OrdinalIgnoreCase))
            {
                return NotFound();
            }

            bool hasFrom = !string.IsNullOrWhiteSpace(fromDate);
            bool hasTo = !string.IsNullOrWhiteSpace(toDate);

            if (hasFrom != hasTo)
            {
                return BadRequest(new
                {
                    success = false,
                    message = "هر دو تاریخ شروع و پایان را وارد کنید."
                });
            }

            try
            {
                var store = new OmidSubmissionStore(BMain.SrvInfo);
                var invoices = await store.GetTrackableAsync(
                    cancellationToken);

                // تاریخ و اطلاعات نمایشی از همان فهرست دیتابیس اصلی خوانده
                // می‌شوند. CreatedUtc جدول امید، تاریخ ارسال است، نه تاریخ فاکتور.
                var headersById = new Dictionary<Guid,
                    GeneralInvoiceHeaderViewModel>();

                DateTime? start = null;
                DateTime? end = null;

                if (hasFrom)
                {
                    try
                    {
                        start = MD.PersianDateTime.PersianDateTime
                            .Parse(fromDate!.Trim()).ToDateTime().Date;
                        end = MD.PersianDateTime.PersianDateTime
                            .Parse(toDate!.Trim()).ToDateTime().Date;
                    }
                    catch (Exception)
                    {
                        return BadRequest(new
                        {
                            success = false,
                            message = "قالب تاریخ شروع یا پایان معتبر نیست."
                        });
                    }

                    if (start!.Value > end!.Value)
                    {
                        return BadRequest(new
                        {
                            success = false,
                            message = "تاریخ شروع نباید بعد از تاریخ پایان باشد."
                        });
                    }

                }

                // بدون بازه نیز فهرست اصلی را برای ستون‌های مشابه فرم قبلی
                // می‌خوانیم؛ فقط رکوردهای دارای رسید امید در خروجی می‌مانند.
                var headers = await BMain.GetAllInvoiceAsync(
                    new SearchParameters { DateFrom = start, DateTo = end });

                foreach (var header in headers)
                {
                    if (Guid.TryParse(header.InvoiceId, out Guid id))
                        headersById[id] = header;
                }

                var result = new List<object>();

                foreach (var invoice in invoices)
                {
                    bool found = headersById.TryGetValue(
                        invoice.InvoiceId,
                        out GeneralInvoiceHeaderViewModel? header);

                    if (hasFrom && !found)
                        continue;

                    result.Add(new
                    {
                        invoice.InvoiceId,
                        invoice.State,
                        invoice.RequestId,
                        invoice.TrackingId,
                        invoice.InvoiceNumber,
                        InvoiceDate = header?.PersianCreateDate,
                        StoreId = header?.StoreID,
                        StoreName = header?.StoreName,
                        CustomerName = header?.CustomerName,
                        InvoiceDescription = header?.InvoiceDescription,
                        NetPrice = header?.NetPrice,
                        TotalTax = header?.TotalTax,
                        invoice.Fingerprint,
                        invoice.LastError,
                        invoice.LastErrorStage,
                        invoice.LastInquiryResponseJson,
                        invoice.LastInquiryUtc,
                        invoice.CreatedUtc,
                        invoice.UpdatedUtc
                    });
                }

                return Json(new
                {
                    success = true,
                    count = result.Count,
                    data = result
                });
            }
            catch (Exception ex)
            {
                _logger.LogError(
                    ex,
                    "خطا در خواندن فاکتورهای قابل‌استعلام امید");

                return StatusCode(500, new
                {
                    success = false,
                    message = "خواندن فاکتورهای قابل‌استعلام ناموفق بود."
                });
            }
        }
    }
}
