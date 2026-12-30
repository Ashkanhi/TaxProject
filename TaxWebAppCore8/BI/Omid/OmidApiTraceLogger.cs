using System;
using System.Globalization;
using System.IO;
using System.Collections.Generic;
using System.Text;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using ClsTools.Logger;

namespace TaxWebAppCore8.BI.Omid
{
    /// <summary>
    /// درخواست و پاسخ هر فراخوانی API امید را در فایل لاگ جداگانه ثبت می‌کند.
    /// فایل‌های این کلاس در صفحهٔ «لاگ‌های سیستم» قابل مشاهده‌اند.
    /// </summary>
    internal static class OmidApiTraceLogger
    {
        // اگر چند درخواست هم‌زمان تمام شوند، متن رخدادهایشان
        // هنگام نوشتن در فایل با یکدیگر مخلوط نشود.
        private static readonly object FileLock = new();

        /// <summary>
        /// یک رخداد شامل نام تابع، درخواست و پاسخ همان فراخوانی ثبت می‌کند.
        /// خطا در نوشتن لاگ نباید نتیجهٔ ارسال فاکتور را تغییر دهد.
        /// </summary>
        public static void TryWrite(
            string servicePath,
            string? payloadJson,
            string? wireJson,
            int? httpStatusCode,
            string? responseJson,
            Exception? error)
        {
            try
            {
                var level = GetLevel(httpStatusCode, responseJson, error);
                if (NPSLogger.RegistrationMode == LogRegistrationMode.ErrorsOnly && level != "ERROR") return;
                DateTime now = DateTime.Now;

                // همان پوشه‌ای که صفحهٔ «لاگ‌های سیستم» از آن فایل‌ها را می‌خواند.
                string directory = Path.Combine(
                    Environment.GetFolderPath(
                        Environment.SpecialFolder.CommonApplicationData),
                    "ArghamFinanceCompany",
                    "Logs");

                Directory.CreateDirectory(directory);

                // لاگ امید از لاگ عمومی سیستم جداست.
                // برای جلوگیری از بزرگ‌شدن یک فایل، هر روز فایل خودش را دارد.
                string filePath = Path.Combine(
                    directory,
                    $"OmidApiTrace_{now:yyyyMMdd}.txt");

                // نام تابعی که این مسیر API را فراخوانی می‌کند.
                string functionName = servicePath switch
                {
                    "/api/Auth/login" => nameof(OmidApiClient.LoginAsync),

                    OmidApiClient.SendEndpoint =>
                        nameof(OmidApiClient.SendGroupInvoiceAsync),

                    "/api/Invoice/Invoiceinquiry" =>
                        nameof(OmidApiClient.InquiryAsync),

                    _ => servicePath
                };

                var entry = new StringBuilder();

                // قالب تاریخ با قالب مورد انتظار صفحهٔ لاگ یکسان است.
                // درخواست و پاسخ همین فراخوانی در یک رخداد قرار می‌گیرند.
                entry.Append(now.ToString(
                        "yyyy-MM-dd HH:mm:ss,fff",
                        CultureInfo.InvariantCulture))
                    .Append(' ').Append(level).Append(" | تابع: ")
                    .Append(functionName)
                    .Append(" | POST ")
                    .AppendLine(servicePath);

                entry.Append("کد HTTP: ")
                    .AppendLine(
                        httpStatusCode?.ToString(
                            CultureInfo.InvariantCulture)
                        ?? "پاسخ HTTP دریافت نشد");

                // این JSON خواناست و برای پیدا کردن خطاهای فیلدهایی
                // مثل header.todam استفاده می‌شود.
                entry.AppendLine(
                        "JSON درخواست پیش از رمزنگاری:")
                    .AppendLine(SanitizeJson(payloadJson));

                // بدنه‌ای که واقعاً با HTTP ارسال شده است.
                // مقدار data در این بدنه رمزنگاری‌شده خواهد بود.
                entry.AppendLine(
                        "JSON ارسالی روی HTTP (رمزنگاری‌شده):")
                    .AppendLine(SanitizeJson(wireJson));

                // پاسخ خام JSON همان فراخوانی، چه موفق و چه ناموفق.
                // توکن احتمالی پاسخ login قبل از ثبت پوشانده می‌شود.
                entry.AppendLine("JSON پاسخ امید:")
                    .AppendLine(SanitizeJson(responseJson));

                if (error != null)
                {
                    // متن کامل Exception را اینجا نمی‌نویسیم؛ ممکن است
                    // پاسخ سرور یا اطلاعات محرمانه را دوباره شامل شود.
                    // جزئیات پاسخ HTTP در بخش JSON پاسخ بالا آمده است.
                    entry.Append("نوع خطا: ")
                        .AppendLine(error.GetType().Name);
                }

                entry.AppendLine();

                lock (FileLock)
                {
                    File.AppendAllText(
                        filePath,
                        entry.ToString(),
                        Encoding.UTF8);
                }
            }
            catch (Exception ex)
            {
                // لاگ قابلیت کمکی است؛ خرابی دیسک یا نداشتن مجوز
                // نباید باعث شود ارسال فاکتور وضعیت دیگری پیدا کند.
                // فقط نام نوع خطا را ثبت می‌کنیم، نه دادهٔ درخواست را.
                System.Diagnostics.Trace.TraceWarning(
                    "Omid API trace could not be written: {0}",
                    ex.GetType().Name);
            }
        }

        /// <summary>
        /// نتیجهٔ نهایی یک چرخهٔ retry را در همان فایل لاگ امید ثبت می‌کند.
        /// درخواست و پاسخ خام هر تلاش نیز جداگانه در همین فایل ثبت شده‌اند.
        /// </summary>
        public static void TryWriteInquirySummary(
            IReadOnlyCollection<Guid> invoiceIds,
            int attempts,
            string? state,
            string? message,
            string? lastResponse)
        {
            try
            {
                var level = GetLevel(200, lastResponse, null, state);
                if (NPSLogger.RegistrationMode == LogRegistrationMode.ErrorsOnly && level != "ERROR") return;
                DateTime now = DateTime.Now;
                string directory = Path.Combine(
                    Environment.GetFolderPath(
                        Environment.SpecialFolder.CommonApplicationData),
                    "ArghamFinanceCompany",
                    "Logs");
                Directory.CreateDirectory(directory);

                string filePath = Path.Combine(
                    directory,
                    $"OmidApiTrace_{now:yyyyMMdd}.txt");

                var entry = new StringBuilder()
                    .Append(now.ToString(
                        "yyyy-MM-dd HH:mm:ss,fff",
                        CultureInfo.InvariantCulture))
                    .Append(' ').Append(level).AppendLine(" | تابع: InquiryWithRetryAsync | نتیجهٔ چرخهٔ استعلام")
                    .Append("تعداد تلاش‌ها: ")
                    .AppendLine(attempts.ToString(CultureInfo.InvariantCulture))
                    .Append("تعداد فاکتورها: ")
                    .AppendLine(invoiceIds.Count.ToString(CultureInfo.InvariantCulture))
                    .Append("شناسهٔ فاکتورها: ")
                    .AppendLine(string.Join(", ", invoiceIds))
                    .Append("وضعیت ذخیره‌شده: ")
                    .AppendLine(state ?? "نتیجهٔ هر صورتحساب جداگانه ثبت شده است")
                    .AppendLine("شرح نتیجه:")
                    .AppendLine(string.IsNullOrWhiteSpace(message) ? "(ندارد)" : message)
                    .AppendLine("آخرین پاسخ امید:")
                    .AppendLine(SanitizeJson(lastResponse))
                    .AppendLine()
                    .ToString();

                lock (FileLock)
                {
                    File.AppendAllText(filePath, entry, Encoding.UTF8);
                }
            }
            catch (Exception ex)
            {
                System.Diagnostics.Trace.TraceWarning(
                    "Omid inquiry summary could not be written: {0}",
                    ex.GetType().Name);
            }
        }

        internal static string GetLevel(int? httpStatusCode, string? responseJson, Exception? error, string? state = null)
        {
            if (error != null || httpStatusCode is null or >= 400 || IsFailureState(state)) return "ERROR";
            if (string.IsNullOrWhiteSpace(responseJson)) return "ERROR";
            try { return HasFailure(JToken.Parse(responseJson)) ? "ERROR" : "INFO"; }
            catch (JsonReaderException) { return "ERROR"; }
        }

        private static bool IsFailureState(string? state) => state?.Trim().ToUpperInvariant() is
            "FAILED" or "ERROR" or "REJECTED" or "TIMEDOUT" or "UNKNOWN";

        private static bool HasFailure(JToken token)
        {
            if (token is JObject obj)
                foreach (var property in obj.Properties())
                {
                    if ((property.Name.Equals("error", StringComparison.OrdinalIgnoreCase) || property.Name.Equals("errors", StringComparison.OrdinalIgnoreCase)) &&
                        (property.Value is JContainer container && container.HasValues ||
                         property.Value.Type == JTokenType.String && !string.IsNullOrWhiteSpace(property.Value.Value<string>()) ||
                         property.Value.Type == JTokenType.Boolean && property.Value.Value<bool>())) return true;
                    if ((property.Name.Equals("success", StringComparison.OrdinalIgnoreCase) || property.Name.Equals("isSuccess", StringComparison.OrdinalIgnoreCase)) &&
                        property.Value.Type == JTokenType.Boolean && !property.Value.Value<bool>()) return true;
                    if ((property.Name.Equals("state", StringComparison.OrdinalIgnoreCase) || property.Name.Equals("status", StringComparison.OrdinalIgnoreCase) || property.Name.Equals("invoiceStatus", StringComparison.OrdinalIgnoreCase)) &&
                        property.Value.Type == JTokenType.String && IsFailureState(property.Value.Value<string>())) return true;
                    if (HasFailure(property.Value)) return true;
                }
            if (token is JArray array) foreach (var item in array) if (HasFailure(item)) return true;
            return false;
        }

        /// <summary>
        /// JSON را برای نمایش آماده می‌کند و مقدار فیلدهای محرمانه
        /// را قبل از ذخیره در فایل می‌پوشاند.
        /// </summary>
        private static string SanitizeJson(string? json)
        {
            if (string.IsNullOrWhiteSpace(json))
                return "(دریافت نشد)";

            try
            {
                JToken token = JToken.Parse(json);

                Redact(token);

                // قالب تورفته خواندن درخواست و پاسخ را در صفحهٔ لاگ آسان می‌کند.
                return token.ToString(Formatting.Indented);
            }
            catch (JsonReaderException)
            {
                // متن غیر JSON را خام ثبت نمی‌کنیم؛ ممکن است اطلاعات حساس داشته باشد.
                return "(متن دریافتی JSON معتبر نبود؛ متن خام در لاگ ذخیره نشد)";
            }
        }

        /// <summary>
        /// همهٔ سطح‌های JSON، از جمله data.token، را بررسی می‌کند.
        /// </summary>
        private static void Redact(JToken token)
        {
            if (token is JObject obj)
            {
                foreach (JProperty property in obj.Properties())
                {
                    if (IsSecret(property.Name))
                    {
                        property.Value = "***";
                    }
                    else
                    {
                        Redact(property.Value);
                    }
                }
            }
            else if (token is JArray array)
            {
                foreach (JToken item in array)
                {
                    Redact(item);
                }
            }
        }

        /// <summary>
        /// نام فیلدهایی که مقدارشان نباید در فایل لاگ دیده شود.
        /// </summary>
        private static bool IsSecret(string name)
        {
            return name.Equals(
                    "password",
                    StringComparison.OrdinalIgnoreCase)
                || name.Equals(
                    "token",
                    StringComparison.OrdinalIgnoreCase)
                || name.Equals(
                    "accessToken",
                    StringComparison.OrdinalIgnoreCase)
                || name.Equals(
                    "refreshToken",
                    StringComparison.OrdinalIgnoreCase)
                || name.Equals(
                    "apiKey",
                    StringComparison.OrdinalIgnoreCase)
                || name.Equals(
                    "apiSecret",
                    StringComparison.OrdinalIgnoreCase)
                || name.Equals(
                    "signature",
                    StringComparison.OrdinalIgnoreCase)
                || name.Equals(
                    "authorization",
                    StringComparison.OrdinalIgnoreCase);
        }
    }
}
