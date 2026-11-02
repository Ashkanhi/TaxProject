using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using Newtonsoft.Json.Linq;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.Models.SharedDTO;

namespace TaxWebAppCore8.BI.Omid
{
    public sealed class OmidTaxService
    {
        private readonly IContext _context;

        // تنظیمات همین مشتری؛ MEMORY_ID و TINS از اینجا خوانده می‌شوند.
        private readonly DTOServerInfo _serverInfo;

        public OmidTaxService(IContext context, DTOServerInfo serverInfo)
        {
            _context = context
                ?? throw new ArgumentNullException(nameof(context));

            _serverInfo = serverInfo
                ?? throw new ArgumentNullException(nameof(serverInfo));
        }

        /// <summary>
        /// یک فاکتور را از دیتابیس می‌خواند و درخواست امید را می‌سازد.
        /// این متد هیچ درخواست HTTP ارسال نمی‌کند.
        /// </summary>
        public OmidSendInvoiceRequest BuildRequest(
            DTOInvoiceLimitParameter invoice)
        {
            if (invoice == null ||
                !Guid.TryParse(invoice.InvoiceID, out _) ||
                !invoice.StoreID.HasValue)
            {
                throw new InvalidOperationException(
                    "InvoiceID معتبر و StoreID برای ارسال به امید لازم است.");
            }

            // همان شاخهٔ خواندن دیتابیس که RimaCalculate استفاده می‌کند.
            var source = _context.GetLastInvoiceForSend(
                invoicetype: 1,
                invoice: invoice,
                isForTis: 2);

            if (source?.Header == null)
                throw new InvalidOperationException(
                    "سربرگ فاکتور از دیتابیس برنگشت.");

            if (source.Rows == null || source.Rows.Count == 0)
                throw new InvalidOperationException(
                    "ردیف‌های فاکتور از دیتابیس برنگشتند.");

            // MEMORY_ID همین مشتری، FiscalId امید است.
            string fiscalId = _serverInfo.MEMORY_ID?.Trim();

            if (string.IsNullOrWhiteSpace(fiscalId))
                throw new InvalidOperationException(
                    "MEMORY_ID در CustomerInformation.xml خالی است.");

            return OmidInvoiceMapper.Map(
                source,
                fiscalId,
                _serverInfo.TINS);
        }

        /// <summary>
        /// چند فاکتور را از دیتابیس می‌خواند و در یک درخواست امید قرار می‌دهد.
        /// این متد نه HTTP ارسال می‌کند و نه رکوردی در جدول وضعیت ثبت می‌کند.
        /// </summary>
        public OmidSendInvoiceRequest BuildBatchRequest(
            IReadOnlyCollection<DTOInvoiceLimitParameter> selectedInvoices)
        {
            if (selectedInvoices == null || selectedInvoices.Count == 0)
                throw new InvalidOperationException(
                    "حداقل یک فاکتور برای ارسال انتخاب کنید.");

            var batch = new OmidSendInvoiceRequest();
            var invoiceIds = new HashSet<Guid>();
            var invoiceNumbers = new HashSet<long>();

            int index = 0;

            foreach (var selected in selectedInvoices)
            {
                index++;

                if (selected == null ||
                    !Guid.TryParse(selected.InvoiceID, out Guid invoiceId) ||
                    invoiceId == Guid.Empty)
                {
                    throw new InvalidOperationException(
                        $"InvoiceID فاکتور شمارهٔ {index} معتبر نیست.");
                }

                if (!invoiceIds.Add(invoiceId))
                    throw new InvalidOperationException(
                        $"فاکتور با InvoiceID برابر {invoiceId} دوبار انتخاب شده است.");

                // هر فاکتور با همان روش ارسال تکی از دیتابیس خوانده می‌شود.
                OmidSendInvoiceRequest single = BuildRequest(selected);

                if (single.Invoices == null || single.Invoices.Count != 1)
                    throw new InvalidOperationException(
                        $"برای فاکتور شمارهٔ {index} دقیقاً یک صورتحساب ساخته نشد.");

                // تمام اعضای یک درخواست باید fiscalId یکسان داشته باشند.
                if (index == 1)
                {
                    batch.FiscalId = single.FiscalId;
                }
                else if (!string.Equals(
                    batch.FiscalId,
                    single.FiscalId,
                    StringComparison.Ordinal))
                {
                    throw new InvalidOperationException(
                        "فاکتورهای انتخاب‌شده fiscalId یکسان ندارند.");
                }

                OmidInvoice omidInvoice = single.Invoices[0];

                if (omidInvoice.Header?.Inno is not long inno)
                    throw new InvalidOperationException(
                        $"inno فاکتور شمارهٔ {index} معتبر نیست.");

                // رسید امید InvoiceID محلی ندارد و با inno تطبیق داده می‌شود.
                if (!invoiceNumbers.Add(inno))
                    throw new InvalidOperationException(
                        $"شمارهٔ فاکتور {inno} در دسته تکراری است.");

                batch.Invoices.Add(omidInvoice);
            }

            ValidateForSend(batch);
            return batch;
        }

        /// <summary>
        /// یک فاکتور را به امید ارسال می‌کند و رسید آن را جداگانه ثبت می‌کند.
        /// Pending یعنی امید درخواست را پذیرفته؛ تأیید نهایی هنوز معلوم نیست.
        /// </summary>
        public async Task<(string LocalInvoiceId, OmidSendReceipt Receipt)>
            SubmitSingleInvoiceAsync(
                DTOInvoiceLimitParameter invoice,
                OmidApiClient client,
                CancellationToken cancellationToken = default)
        {
            if (client == null)
                throw new ArgumentNullException(nameof(client));

            var payload = BuildRequest(invoice);
            ValidateForSend(payload);

            if (!Guid.TryParse(invoice.InvoiceID, out Guid localInvoiceId))
                throw new InvalidOperationException(
                    "InvoiceID فاکتور معتبر نیست.");

            var store = new OmidSubmissionStore(_serverInfo);

            // ابتدا Login می‌کنیم؛ اگر شبکه یا سرویس ورود مشکل داشته باشد،
            // هنوز هیچ رکوردی Sending نمی‌شود و فاکتور قفل نخواهد شد.
            string token;
            try
            {
                token = await client.LoginAsync(cancellationToken);
            }
            catch (Exception loginError)
            {
                await TryLogAttemptErrorAsync(
                    store,
                    localInvoiceId,
                    "Login",
                    "/api/Auth/login",
                    loginError,
                    "LoginFailed");

                // خطای ورود پیش از ارسال رخ می‌دهد؛ درخواست صورتحساب به امید
                // نرسیده و کاربر می‌تواند پس از رفع ارتباط دوباره تلاش کند.
                throw new InvalidOperationException(
                    "ورود به امید ناموفق بود؛ درخواست ارسال صورتحساب هنوز به امید ارسال نشده است. " +
                    "وضعیت قبلی فاکتور تغییر نکرده و پس از رفع مشکل ارتباط می‌توانید دوباره ارسال کنید.",
                    loginError);
            }

            bool saved = await store.TrySaveOmidInvoiceSubmissionAsync(
                localInvoiceId,
                cancellationToken);

            if (!saved)
                throw new InvalidOperationException(
                    "این فاکتور قبلاً برای ارسال به امید ثبت شده است؛ " +
                    "قبل از هر اقدام، وضعیت آن را در OmidInvoiceSubmission بررسی کنید.");

            await store.MarkSendingAsync(
                localInvoiceId,
                cancellationToken);

            try
            {
                OmidSendResponse response = await client.SendInvoiceAsync(
                    payload,
                    token,
                    cancellationToken);

                OmidSendReceipt receipt =
                    OmidSendResponseParser.RequireSingleAccepted(response);

                // حتی اگر مرورگر درخواست را لغو کند، رسید باید ذخیره شود.
                await store.MarkPendingAsync(
                    localInvoiceId,
                    receipt,
                    CancellationToken.None);

                return (
                    LocalInvoiceId: invoice.InvoiceID,
                    Receipt: receipt);
            }
            catch (Exception sendError)
            {
                if (TryGetDefinitiveRejection(sendError, out string rejection))
                {
                    await TryLogAttemptErrorAsync(
                        store,
                        localInvoiceId,
                        "SendInvoice",
                        "/api/Invoice/SendInvoice",
                        sendError,
                        "Rejected",
                        rejection);

                    try
                    {
                        await store.MarkFailedAsync(
                            localInvoiceId,
                            rejection,
                            CancellationToken.None);
                    }
                    catch (Exception stateError)
                    {
                        throw new AggregateException(
                            "امید صورتحساب را رد کرد، اما ثبت وضعیت ردشده در دیتابیس ناموفق بود.",
                            sendError,
                            stateError);
                    }

                    throw new InvalidOperationException(
                        $"درخواست به امید رسید، اما صورتحساب پذیرفته نشد. علت: {rejection} " +
                        "پس از اصلاح اطلاعات، امکان ارسال دوباره وجود دارد.",
                        sendError);
                }

                await TryLogAttemptErrorAsync(
                    store,
                    localInvoiceId,
                    "SendInvoice",
                    "/api/Invoice/SendInvoice",
                    sendError,
                    "Unknown");

                // قطع ارتباط پس از شروع ارسال ثابت نمی‌کند که امید
                // فاکتور را دریافت نکرده است؛ ارسال خودکار مجدد ممنوع است.
                try
                {
                    await store.MarkUnknownAsync(
                        localInvoiceId,
                        sendError.Message,
                        CancellationToken.None);
                }
                catch (Exception stateError)
                {
                    throw new AggregateException(
                        "نتیجهٔ ارسال و ثبت وضعیت آن نامشخص است. " +
                        "پیش از ارسال دوباره، رکورد فاکتور را بررسی کنید.",
                        sendError,
                        stateError);
                }

                throw new InvalidOperationException(
                    "نتیجهٔ ارسال به امید نامشخص است و وضعیت Unknown ثبت شد. " +
                    "این فاکتور را خودکار دوباره ارسال نکنید.",
                    sendError);
            }
        }

        /// <summary>
        /// انتخاب چندتایی کاربر را به درخواست‌های تکی و پشت‌سرهم تبدیل می‌کند.
        /// هر رسید پیش از شروع فاکتور بعدی ذخیره می‌شود؛ استعلام در این مرحله انجام نمی‌شود.
        /// </summary>
        public async Task<OmidBatchSendResult> SubmitBatchInvoicesAsync(
            IReadOnlyCollection<DTOInvoiceLimitParameter> selectedInvoices,
            OmidApiClient client,
            CancellationToken cancellationToken = default)
        {
            if (client == null)
                throw new ArgumentNullException(nameof(client));
            if (selectedInvoices == null)
                throw new ArgumentNullException(nameof(selectedInvoices));

            var selected = new List<DTOInvoiceLimitParameter>(selectedInvoices);
            if (selected.Count < 2 || selected.Count > 100)
                throw new InvalidOperationException(
                    "تعداد فاکتورهای این درخواست باید بین ۲ تا ۱۰۰ باشد.");

            // فقط برای بررسی اولیهٔ داده‌ها و جلوگیری از شناسهٔ تکراری است.
            // این مجموعه هرگز به صورت یک درخواست به امید فرستاده نمی‌شود.
            var validated = BuildBatchRequest(selected);
            var result = new OmidBatchSendResult();
            for (int i = 0; i < selected.Count; i++)
            {
                result.Items.Add(new OmidBatchSendItemResult
                {
                    InvoiceId = Guid.Parse(selected[i].InvoiceID),
                    Inno = validated.Invoices[i].Header.Inno!.Value,
                    State = "NotSent",
                    Message = "هنوز ارسال نشده است."
                });
            }

            for (int i = 0; i < selected.Count; i++)
            {
                var item = result.Items[i];
                if (cancellationToken.IsCancellationRequested)
                {
                    item.Message = "عملیات لغو شد؛ این فاکتور و موارد بعدی ارسال نشدند.";
                    break;
                }

                try
                {
                    // همان مسیر آزموده‌شدهٔ تکی: ورود، کنترل ارسال تکراری، ارسال و ذخیرهٔ رسید.
                    // await باعث می‌شود دو درخواست ارسال هم‌زمان اجرا نشوند.
                    var sent = await SubmitSingleInvoiceAsync(
                        selected[i], client, cancellationToken);
                    item.State = "Pending";
                    item.RequestId = sent.Receipt.RequestId;
                    item.TrackingId = sent.Receipt.TrackingId;
                    item.Message = "امید درخواست را پذیرفت؛ نتیجهٔ نهایی باید استعلام شود.";
                }
                catch (Exception error)
                {
                    // Error فقط نتیجهٔ این تلاش در خروجی است، نه وضعیت جدید دیتابیس.
                    // مسیر تکی مسئول ثبت Failed یا Unknown متناسب با خطای واقعی است.
                    item.State = "Error";
                    item.Message = error.Message;
                    // با توقف، خطای ورود یا دیتابیس برای تمام انتخاب‌ها تکرار نمی‌شود.
                    // رسیدهای قبلی حفظ می‌شوند و اعضای بعدی هیچ رکورد ارسالی تازه‌ای ندارند.
                    break;
                }
            }

            return result;
        }

        /// <summary>
        /// پاسخ HTTP منفیِ ساختاریافتهٔ امید را از قطع ارتباط تشخیص می‌دهد.
        /// فقط وقتی پاسخ واقعی با success=false و errors دریافت شده باشد،
        /// نتیجه را رد قطعی در نظر می‌گیریم؛ سایر خطاها Unknown می‌مانند.
        /// </summary>
        private static bool TryGetDefinitiveRejection(Exception exception, out string rejection)
            => OmidSendFailureClassifier.TryGetDefinitiveRejection(exception, out rejection);

        /// <summary>
        /// لاگ ثانویه نباید باعث تغییر نتیجهٔ اصلی ارسال شود.
        /// </summary>
        private static async Task TryLogAttemptErrorAsync(
            OmidSubmissionStore store,
            Guid? invoiceId,
            string operation,
            string endpoint,
            Exception error,
            string outcome,
            string? message = null)
        {
            try
            {
                int? statusCode = error is HttpRequestException httpError &&
                                  httpError.StatusCode.HasValue
                    ? (int)httpError.StatusCode.Value
                    : null;

                await store.LogAttemptErrorAsync(
                    invoiceId,
                    operation,
                    endpoint,
                    statusCode,
                    outcome,
                    message ?? error.Message,
                    CancellationToken.None);
            }
            catch (Exception logError)
            {
                System.Diagnostics.Trace.TraceWarning(
                    "Omid attempt log could not be written: {0}",
                    logError.GetType().Name);
            }
        }

        /// <summary>
        /// درخواست ساخته‌شده را پیش از ارسال واقعی بررسی می‌کند.
        /// این متد اطلاعات را تغییر نمی‌دهد و HTTP ارسال نمی‌کند.
        /// </summary>
        public static void ValidateForSend(
            OmidSendInvoiceRequest request)
        {
            if (request == null)
                throw new InvalidOperationException(
                    "درخواست ارسال به امید ساخته نشده است.");

            // FiscalId از MEMORY_ID مشتری گرفته می‌شود.
            if (string.IsNullOrWhiteSpace(request.FiscalId) ||
                request.FiscalId.Trim().Length != 6)
            {
                throw new InvalidOperationException(
                    "FiscalId امید باید شناسهٔ معتبر ۶ کاراکتری حافظهٔ مالیاتی باشد.");
            }

            if (request.Invoices == null ||
                request.Invoices.Count == 0)
            {
                throw new InvalidOperationException(
                    "درخواست امید هیچ فاکتوری ندارد.");
            }

            for (int i = 0; i < request.Invoices.Count; i++)
            {
                var invoice = request.Invoices[i];

                if (invoice?.Header == null)
                    throw new InvalidOperationException(
                        $"سربرگ فاکتور شمارهٔ {i + 1} وجود ندارد.");

                // طبق نتیجهٔ تست قبلی، taxId باید رشتهٔ خالی باشد.
                if (invoice.Header.TaxId != string.Empty)
                    throw new InvalidOperationException(
                        $"taxId فاکتور شمارهٔ {i + 1} باید رشتهٔ خالی باشد.");

                if (!invoice.Header.Inno.HasValue || invoice.Header.Inno.Value <= 0)
                    throw new InvalidOperationException(
                        $"inno فاکتور شمارهٔ {i + 1} خالی یا نامعتبر است.");

                if (string.IsNullOrWhiteSpace(invoice.Header.Indatim))
                    throw new InvalidOperationException(
                        $"indatim فاکتور شمارهٔ {i + 1} خالی است.");

                if (invoice.Body == null || invoice.Body.Count == 0)
                    throw new InvalidOperationException(
                        $"فاکتور شمارهٔ {i + 1} ردیف ندارد.");
            }
        }
    }

    public sealed class OmidBatchSendResult
    {
        public List<OmidBatchSendItemResult> Items { get; set; } = new();

        // تعداد رسیدهایی که به هیچ inno ارسالی وصل نشدند.
        public int UnmatchedReceiptCount { get; set; }
    }

    public sealed class OmidBatchSendItemResult
    {
        public Guid InvoiceId { get; set; }
        public long Inno { get; set; }
        public string State { get; set; } = string.Empty;
        public string? RequestId { get; set; }
        public string? TrackingId { get; set; }
        public string? Message { get; set; }
    }
}
