using System;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Extensions.Options;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace TaxWebAppCore8.BI.Omid
{
    public sealed class OmidInquiryRetryResult
    {
        public OmidInquiryRetryResult(
            string responseJson,
            int attempts,
            bool hasFinalResult,
            bool? finalSuccess = null,
            string? finalMessage = null,
            IReadOnlyDictionary<string, OmidInquiryItemResult>? items = null)
        {
            ResponseJson = responseJson;
            Attempts = attempts;
            HasFinalResult = hasFinalResult;
            FinalSuccess = finalSuccess;
            FinalMessage = finalMessage;
            Items = items ?? new Dictionary<string, OmidInquiryItemResult>();
        }

        public string ResponseJson { get; }
        public int Attempts { get; }
        public bool HasFinalResult { get; }
        public bool? FinalSuccess { get; }
        public string? FinalMessage { get; }
        public IReadOnlyDictionary<string, OmidInquiryItemResult> Items { get; }
    }

    /// <summary>
    /// مسئول ارتباط HTTP با امید است.
    /// دریافت فاکتور از دیتابیس و ذخیره نتیجه، بعداً در سرویس امید انجام می‌شود.
    /// </summary>
    public sealed class OmidApiClient
    {
        private readonly HttpClient _httpClient;
        private readonly OmidConfig _config;

        public OmidApiClient(
            HttpClient httpClient,
            IOptions<OmidConfig> options)
        {
            // این دو وابستگی را برنامه هنگام ساخت کلاینت در اختیار ما می‌گذارد.
            _httpClient = httpClient;
            _config = options.Value;

            // آدرس همه درخواست‌ها از CustomerInformation همان مشتری گرفته می‌شود.
            if (!Uri.TryCreate(_config.BaseUrl, UriKind.Absolute, out var baseUri) ||
                (baseUri.Scheme != Uri.UriSchemeHttps && baseUri.Scheme != Uri.UriSchemeHttp))
                throw new InvalidOperationException("آدرس سرویس امید در تنظیمات ارسال معتبر نیست.");
            _httpClient.BaseAddress = baseUri;
        }

        /// <summary>
        /// با نام کاربری و رمز تنظیمات وارد امید می‌شود
        /// و توکن دریافت‌شده را برمی‌گرداند.
        /// </summary>
        public async Task<string> LoginAsync(
            CancellationToken cancellationToken = default)
        {
            // قبل از درخواست، وجود اطلاعات ورود را بررسی می‌کنیم.
            if (string.IsNullOrWhiteSpace(_config.UserName) ||
                string.IsNullOrWhiteSpace(_config.Password))
            {
                throw new InvalidOperationException(
                    "نام کاربری یا رمز عبور امید تنظیم نشده است.");
            }

            // نام فیلد username مطابق نمونه کد ارسالی امید است.
            var payload = new
            {
                username = _config.UserName,
                password = _config.Password
            };

            // ورود هم مانند سایر درخواست‌ها رمزنگاری و امضا می‌شود،
            // اما هنوز توکنی نداریم که همراه آن ارسال کنیم.
            string responseJson = await PostEncryptedAsync(
                "/api/Auth/login",
                payload,
                token: null,
                cancellationToken: cancellationToken);

            // طبق نمونه، توکن در مسیر data.token پاسخ قرار دارد.
            JObject response = JObject.Parse(responseJson);
            string? token = response["data"]?["token"]?.Value<string>();

            if (string.IsNullOrWhiteSpace(token))
            {
                throw new InvalidOperationException(
                    "پاسخ ورود امید دریافت شد، اما data.token خالی است.");
            }

            // توکن را برمی‌گردانیم تا برای درخواست‌های بعدی استفاده شود.
            // آن را در کنسول یا لاگ چاپ نمی‌کنیم.
            return token;
        }

        
        /// <summary>
        /// درخواست معتبر فاکتور را به امید می‌فرستد
        /// و پاسخ خام را به مدل قابل‌بررسی تبدیل می‌کند.
        /// </summary>
        public async Task<OmidSendResponse> SendInvoiceAsync(
            OmidSendInvoiceRequest payload,
            CancellationToken cancellationToken = default)
        {
            // توکن لازم برای ارسال را از سرویس امید می‌گیریم.
            string token = await LoginAsync(cancellationToken);

            return await SendInvoiceAsync(
                payload,
                token,
                cancellationToken);
        }

        /// <summary>
        /// فاکتور را با توکنی که قبلاً گرفته شده ارسال می‌کند.
        /// سرویس ارسال از این overload استفاده می‌کند تا خطای Login
        /// قبل از ثبت وضعیت Sending رخ دهد.
        /// </summary>
        public async Task<OmidSendResponse> SendInvoiceAsync(
            OmidSendInvoiceRequest payload,
            string token,
            CancellationToken cancellationToken = default)
        {
            // اعتبارسنجی قبل از درخواست شبکه‌ای ارسال فاکتور.
            OmidTaxService.ValidateForSend(payload);

            // امید در هر فراخوانی ارسال فقط یک صورتحساب می‌پذیرد.
            // انتخاب چندتایی باید در لایهٔ سرویس به درخواست‌های تکی تقسیم شود.
            if (payload.Invoices.Count != 1)
                throw new InvalidOperationException(
                    "هر درخواست ارسال به امید باید دقیقاً یک صورتحساب داشته باشد.");

            if (string.IsNullOrWhiteSpace(token))
                throw new InvalidOperationException(
                    "توکن امید برای ارسال صورتحساب خالی است.");

            // درخواست را رمزنگاری و امضا کرده، به امید می‌فرستیم.
            string responseJson = await PostEncryptedAsync(
                "/api/Invoice/SendInvoice",
                payload,
                token,
                cancellationToken);

            // HTTP موفق به‌تنهایی به معنی پذیرش فاکتور نیست.
            // Parser نتیجهٔ کسب‌وکار و شناسه‌های پیگیری را جدا می‌کند.
            return OmidSendResponseParser.Parse(responseJson);
        }

        /// <summary>
        /// سازگاری با فراخوانی تکی فعلی؛ همان مسیر مشترک استعلام را اجرا می‌کند.
        /// </summary>
        public Task<string> InquiryAsync(
            string requestId,
            CancellationToken cancellationToken = default)
        {
            return InquiryAsync(
                new[] { requestId },
                cancellationToken);
        }

        /// <summary>
        /// انتخاب چندتایی را با درخواست‌های تکی و پشت‌سرهم استعلام می‌زند.
        /// پاسخ تکی خام و پاسخ چندتایی جمع‌بندی محلی نتایج است.
        /// </summary>
        public async Task<string> InquiryAsync(
            IReadOnlyCollection<string> requestIds,
            CancellationToken cancellationToken = default)
        {
            // عدد ۱۰۰ محدودیت داخلی برنامهٔ ما برای اندازهٔ هر دسته است؛
            // در مستند، سقف رسمی تعداد requestIds مشخص نشده است.
            if (requestIds == null ||
                requestIds.Count == 0 ||
                requestIds.Count > 100)
            {
                throw new InvalidOperationException(
                    "در هر درخواست استعلام، بین ۱ تا ۱۰۰ requestId لازم است.");
            }

            var ids = new List<string>();
            var uniqueIds = new HashSet<string>(
                StringComparer.OrdinalIgnoreCase);

            foreach (string requestId in requestIds)
            {
                if (string.IsNullOrWhiteSpace(requestId))
                    throw new InvalidOperationException(
                        "یکی از requestIdهای استعلام خالی است.");

                string id = requestId.Trim();

                if (!uniqueIds.Add(id))
                    throw new InvalidOperationException(
                        $"requestId {id} در انتخاب‌ها تکراری است.");

                ids.Add(id);
            }

            // برای کل دسته یک‌بار وارد امید می‌شویم.
            string token = await LoginAsync(cancellationToken);

            var rows = new JArray();
            foreach (string id in ids)
            {
                cancellationToken.ThrowIfCancellationRequested();
                string response = await PostEncryptedAsync(
                    "/api/Invoice/Invoiceinquiry", new { requestIds = new[] { id } },
                    token, cancellationToken);
                if (ids.Count == 1) return response;
                foreach (var item in OmidInquiryResponseParser.Parse(response, new[] { id }).Values)
                    if (item.Row != null) rows.Add(item.Row.DeepClone());
            }
            return new JObject
            {
                ["success"] = true, ["aggregated"] = true,
                ["message"] = "نتایج تجمیع‌شدهٔ استعلام‌های تکی",
                ["data"] = rows, ["statusCode"] = 200
            }.ToString(Formatting.None);
        }

        /// <summary>
        /// برای آزمون، استعلام را حداکثر ۲۰ بار و با فاصلهٔ ۳۰ ثانیه تکرار می‌کند.
        /// Login فقط یک‌بار انجام می‌شود و فاکتور دوباره ارسال نمی‌شود.
        /// </summary>
        public async Task<OmidInquiryRetryResult> InquiryWithRetryAsync(
            IReadOnlyCollection<string> requestIds,
            CancellationToken cancellationToken = default,
            Func<IReadOnlyDictionary<string, OmidInquiryItemResult>, int, Task>? onAttemptCompleted = null)
        {
            const int maxAttempts = 20;
            TimeSpan retryInterval = TimeSpan.FromSeconds(30);

            if (requestIds == null || requestIds.Count == 0 ||
                requestIds.Count > 100)
            {
                throw new InvalidOperationException(
                    "در هر درخواست استعلام، بین ۱ تا ۱۰۰ requestId لازم است.");
            }

            var ids = new List<string>();
            var uniqueIds = new HashSet<string>(
                StringComparer.OrdinalIgnoreCase);

            foreach (string requestId in requestIds)
            {
                if (string.IsNullOrWhiteSpace(requestId))
                    throw new InvalidOperationException(
                        "یکی از requestIdهای استعلام خالی است.");

                string id = requestId.Trim();
                if (!uniqueIds.Add(id))
                    throw new InvalidOperationException(
                        $"requestId {id} در انتخاب‌ها تکراری است.");

                ids.Add(id);
            }

            // هر شناسه باید واقعی باشد؛ trackingId جایگزین requestId نمی‌شود.
            ids = ids.Select(id => Guid.TryParse(id, out Guid value) && value != Guid.Empty
                ? value.ToString() : throw new InvalidOperationException("requestId استعلام معتبر نیست.")).ToList();
            if (ids.Distinct(StringComparer.OrdinalIgnoreCase).Count() != ids.Count)
                throw new InvalidOperationException("requestId تکراری است.");

            string token = await LoginAsync(cancellationToken);
            var collected = new Dictionary<string, OmidInquiryItemResult>(StringComparer.OrdinalIgnoreCase);
            int attempts = 0;
            for (int attempt = 1; attempt <= maxAttempts; attempt++)
            {
                // فاکتورهای تعیین‌تکلیف‌شده دوباره در حلقه استعلام نمی‌شوند.
                var remaining = ids.Where(id => !collected.TryGetValue(id, out var item) || !item.IsFinal).ToArray();
                foreach (string id in remaining)
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    // هر HTTP فقط یک requestId دارد؛ همهٔ انتخاب‌ها در همین نوبت بررسی می‌شوند.
                    // منتظر پایان ۲۰ تلاش فاکتور اول نمی‌مانیم تا به فاکتور دوم برسیم.
                    string response = await PostEncryptedAsync(
                        "/api/Invoice/Invoiceinquiry", new { requestIds = new[] { id } }, token, cancellationToken);
                    var current = OmidInquiryResponseParser.Parse(response, new[] { id });
                    foreach (var pair in current) collected[pair.Key] = pair.Value;
                    attempts = attempt;

                    // پیش از درخواست فاکتور بعدی ذخیره می‌کنیم تا خطای بعدی نتیجهٔ قبلی را از بین نبرد.
                    if (onAttemptCompleted != null) await onAttemptCompleted(current, attempt);
                }
                if (ids.All(id => collected[id].IsFinal)) break;
                if (attempt < maxAttempts) await Task.Delay(retryInterval, cancellationToken);
            }

            bool complete = ids.All(id => collected[id].IsFinal);
            bool? finalSuccess = complete && collected.Values.All(item => item.State == "Accepted") ? true
                : complete && collected.Values.All(item => item.State == "Failed") ? false : null;
            // این JSON جمع‌بندی محلی است؛ پاسخ خام تک‌تک تلاش‌ها جداگانه در لاگ می‌ماند.
            string summary = new JObject
            {
                ["success"] = true,
                ["message"] = "نتایج تجمیع‌شدهٔ تلاش‌های استعلام",
                ["aggregated"] = true,
                ["data"] = new JArray(ids.Where(id => collected[id].Row != null)
                    .Select(id => collected[id].Row!.DeepClone())),
                ["statusCode"] = 200
            }.ToString(Formatting.None);
            return new OmidInquiryRetryResult(summary, attempts, complete, finalSuccess,
                items: collected);
        }

        /// <summary>
        /// داده را رمزنگاری و امضا می‌کند و با POST به امید می‌فرستد.
        /// خروجی، متن پاسخ سرور است.
        /// </summary>
        public async Task<string> PostEncryptedAsync(
            string path,
            object payload,
            string? token = null,
            CancellationToken cancellationToken = default)
        {
            // بررسی وجود کلیدهای موردنیاز قبل از رمزنگاری.
            ValidateSecuritySettings();

            // تبدیل اطلاعات ورودی به JSON فشرده.
            string plainJson = JsonConvert.SerializeObject(
                payload,
                Formatting.None);

            // رمزنگاری اطلاعات با کلید و IV دریافت‌شده از امید.
            string encryptedData = OmidCryptoHelper.EncryptAes(
                plainJson,
                _config.AesKeyBase64,
                _config.AesIvBase64);

            // ساخت بدنه نهایی درخواست.
            // همین رشته بدون تغییر امضا و ارسال می‌شود.
            string bodyJson = JsonConvert.SerializeObject(
                new { data = encryptedData },
                Formatting.None);

            // تولید زمان یونیکس بر حسب ثانیه.
            string timestamp = DateTimeOffset.UtcNow
                .ToUnixTimeSeconds()
                .ToString(System.Globalization.CultureInfo.InvariantCulture);

            // تولید شناسه یکتا برای این درخواست.
            string nonce = Guid.NewGuid().ToString();

            // تولید امضا از بدنه نهایی + زمان + شناسه یکتا.
            string signature = OmidCryptoHelper.GenerateSignature(
                _config.ApiSecret,
                bodyJson,
                timestamp,
                nonce);

            // ساخت درخواست POST.
            using var request = new HttpRequestMessage(HttpMethod.Post, path);

            // قرار دادن JSON رمزنگاری‌شده در بدنه درخواست.
            request.Content = new StringContent(
                bodyJson,
                Encoding.UTF8,
                "application/json");

            // افزودن هدرهای امنیتی الزامی.
            request.Headers.Add("X-Api-Key", _config.ApiKey);
            request.Headers.Add("X-Timestamp", timestamp);
            request.Headers.Add("X-Nonce", nonce);
            request.Headers.Add("X-Signature", signature);

            // برای درخواست‌های بعد از ورود، توکن هم ارسال می‌شود.
            if (!string.IsNullOrWhiteSpace(token))
            {
                request.Headers.Authorization =
                    new AuthenticationHeaderValue("Bearer", token);
            }

            string? responseText = null;
            int? httpStatusCode = null;
            Exception? callError = null;

            try
            {
                // هر دو سرویس login و SendInvoice از همین مسیر عبور می‌کنند.
                using HttpResponseMessage response = await _httpClient.SendAsync(
                    request,
                    cancellationToken);

                httpStatusCode = (int)response.StatusCode;
                responseText = await response.Content.ReadAsStringAsync(
                    cancellationToken);

                if (!response.IsSuccessStatusCode)
                {
                    throw new OmidApiException(response.StatusCode, responseText);
                }

                return responseText;
            }
            catch (Exception ex)
            {
                callError = ex;
                throw;
            }
            finally
            {
                // درخواست خوانا، بدنهٔ رمزنگاری‌شده و پاسخ همان فراخوانی
                // در یک رخداد لاگ ثبت می‌شوند؛ اطلاعات محرمانه پوشانده می‌شوند.
                OmidApiTraceLogger.TryWrite(
                    path,
                    plainJson,
                    bodyJson,
                    httpStatusCode,
                    responseText,
                    callError);
            }
        }

        /// <summary>
        /// وجود تنظیمات امنیتی را قبل از ارسال بررسی می‌کند.
        /// </summary>
        private void ValidateSecuritySettings()
        {
            if (string.IsNullOrWhiteSpace(_config.ApiKey) ||
                string.IsNullOrWhiteSpace(_config.ApiSecret) ||
                string.IsNullOrWhiteSpace(_config.AesKeyBase64) ||
                string.IsNullOrWhiteSpace(_config.AesIvBase64))
            {
                throw new InvalidOperationException(
                    "کلیدهای دسترسی یا تنظیمات رمزنگاری امید کامل نیست.");
            }
        }
    }
}
