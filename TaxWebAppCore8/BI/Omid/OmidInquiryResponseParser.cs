using System;
using System.Collections.Generic;
using System.Linq;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace TaxWebAppCore8.BI.Omid
{
    public sealed class OmidInquiryItemResult
    {
        public string RequestId { get; init; } = string.Empty;
        public string State { get; init; } = "Pending";
        public string? Message { get; init; }
        public JObject? Row { get; init; }
        // پاسخ خام همان تلاشی که این نتیجه را برگردانده است.
        public string ResponseJson { get; init; } = string.Empty;
        // نسخهٔ مخصوص همین فاکتور؛ پاسخ خام گروهی همچنان در لاگ HTTP نگهداری می‌شود.
        public string InvoiceResponseJson { get; init; } = string.Empty;
        public bool IsFinal => State == "Accepted" || State == "Failed";
    }

    public static class OmidInquiryResponseParser
    {
        public static Dictionary<string, OmidInquiryItemResult> Parse(
            string responseJson, IReadOnlyCollection<string> requestedIds)
        {
            JObject root = JObject.Parse(responseJson);
            if (root["success"]?.Value<bool>() != true)
                throw new InvalidOperationException("استعلام امید ناموفق بود: " + root["message"]);

            JToken? data = root["data"];
            if (data is JObject envelope && envelope["success"]?.Type == JTokenType.Boolean)
            {
                if (envelope["success"]!.Value<bool>() != true)
                    throw new InvalidOperationException("استعلام امید ناموفق بود: " + envelope["message"]);
                data = envelope["data"];
            }

            var result = new Dictionary<string, OmidInquiryItemResult>(StringComparer.OrdinalIgnoreCase);
            foreach (string id in requestedIds)
            {
                if (!Guid.TryParse(id, out Guid guid) || guid == Guid.Empty)
                    throw new InvalidOperationException("requestId استعلام معتبر نیست.");
                result.Add(guid.ToString(), new OmidInquiryItemResult
                {
                    RequestId = guid.ToString(), ResponseJson = responseJson,
                    InvoiceResponseJson = ForInvoice(root, null),
                    Message = "نتیجهٔ قطعی این صورتحساب هنوز دریافت نشده است."
                });
            }

            IEnumerable<JObject> rows = data is JArray array ? array.OfType<JObject>()
                : data is JObject single ? new[] { single } : Array.Empty<JObject>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (JObject row in rows)
            {
                // پاسخ بی‌شناسه یا متعلق به درخواست دیگر، نتیجهٔ فاکتور انتخاب‌شده نیست.
                if (!Guid.TryParse(row["requestId"]?.Value<string>(), out Guid guid) ||
                    !result.ContainsKey(guid.ToString())) continue;
                string id = guid.ToString();
                if (!seen.Add(id))
                    throw new InvalidOperationException("امید برای یک requestId چند نتیجه برگرداند؛ وضعیت تغییر نکرد.");

                string status = row["invoiceStatus"]?.Value<string>()?.Trim().ToUpperInvariant() ?? "";
                JToken? details = row["inquiryResultModel"]?["data"] ?? row["data"];
                bool? success = details?["success"]?.Type == JTokenType.Boolean
                    ? details["success"]!.Value<bool>() : null;
                JToken? errors = HasContent(row["errors"]) ? row["errors"] : details?["error"];
                bool hasErrors = HasContent(errors);
                string state = "Pending";
                // success=false به تنهایی دلیل رد قطعی نیست؛ نمونهٔ امید پاسخ موقت هم دارد.
                // امید رد نهایی در مرحلهٔ سامانهٔ مالیاتی را با FAILED نیز برمی‌گرداند.
                // این پاسخ نباید Pending بماند و دوباره استعلام شود.
                if (status == "REJECTED" || status == "FAILED" || (status.Length == 0 && hasErrors && success != true))
                    state = "Failed";
                // نمونهٔ کلاینت امید و پاسخ موفق واقعی، وضعیت نهایی را SUCCESS اعلام می‌کنند.
                else if ((status is "SUCCESS" or "ACCEPTED" || (status.Length == 0 && success == true)) && success != false && !hasErrors)
                    state = "Accepted";

                result[id] = new OmidInquiryItemResult
                {
                    RequestId = id, State = state, Row = (JObject)row.DeepClone(),
                    ResponseJson = responseJson,
                    InvoiceResponseJson = ForInvoice(root, row),
                    Message = state == "Accepted" ? null : hasErrors ? errors!.ToString(Formatting.None)
                        : state == "Failed" ? "امید صورتحساب را رد کرده است."
                        : "نتیجهٔ قطعی این صورتحساب هنوز دریافت نشده است."
                };
            }
            return result;
        }

        private static string ForInvoice(JObject root, JObject? row)
        {
            // ردیف‌های کل گروه را برای هر فاکتور دوباره کپی نمی‌کنیم.
            JObject CopyEnvelope(JObject source) => new(source.Properties()
                .Where(property => property.Name != "data")
                .Select(property => new JProperty(property.Name, property.Value.DeepClone())));
            var response = CopyEnvelope(root);
            var data = row == null ? new JArray() : new JArray(row.DeepClone());
            if (root["data"] is JObject sourceEnvelope && sourceEnvelope["success"]?.Type == JTokenType.Boolean)
            {
                var envelope = CopyEnvelope(sourceEnvelope);
                envelope["data"] = data;
                response["data"] = envelope;
            }
            else response["data"] = data;
            return response.ToString(Formatting.None);
        }

        private static bool HasContent(JToken? value) => value != null &&
            value.Type != JTokenType.Null && value.Type != JTokenType.Undefined &&
            !(value.Type == JTokenType.Boolean && !value.Value<bool>()) &&
            (value is JContainer container ? container.HasValues : !string.IsNullOrWhiteSpace(value.ToString()));
    }
}
