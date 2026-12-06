using System.Text.Json;

namespace TaxWebAppCore8.BI;

public sealed record RimaInvoiceSendResult(
    Guid InvoiceId, string InvoiceNumber, Guid? ReferenceNumber, bool Rejected, string Message)
{
    public bool Accepted => ReferenceNumber.HasValue && ReferenceNumber.Value != Guid.Empty;
}

public static class RimaBatchResponseParser
{
    private sealed record Request(Guid Id, string Number, string TaxId);
    private sealed record Response(string Number, string TaxId, Guid? Reference, bool? Success, string Message)
    {
        public bool Anonymous => Number.Length == 0 && TaxId.Length == 0;
        public bool Rejected => Success == false && !Reference.HasValue;
    }

    public static IReadOnlyList<RimaInvoiceSendResult> Parse(
        IReadOnlyDictionary<Guid, string> invoices, string responseBody, int httpStatus)
    {
        // Read only the header: deserializing SDK body fields can prevent an otherwise valid match.
        var requests = invoices.Select(pair =>
        {
            using var document = JsonDocument.Parse(pair.Value);
            var header = Property(document.RootElement, "header");
            return new Request(pair.Key, Text(Property(header, "inno")), Text(Property(header, "taxid")));
        }).ToList();

        RimaInvoiceSendResult Failure(Request request, string message, bool rejected = false) =>
            new(request.Id, request.Number, null, rejected, "خطای ریما: " + message);

        JsonDocument response;
        try { response = JsonDocument.Parse(responseBody); }
        catch (JsonException)
        {
            var detail = string.IsNullOrWhiteSpace(responseBody) ? "پاسخ خالی دریافت شد." : responseBody[..Math.Min(responseBody.Length, 4000)];
            return requests.Select(r => Failure(r, $"HTTP {httpStatus}؛ پاسخ قابل پردازش نبود. {detail}")).ToList();
        }

        using (response)
        {
            var root = response.RootElement;
            var rootMessage = Messages(root);
            var data = Property(root, "data");
            var rows = data.ValueKind == JsonValueKind.Array ? data.EnumerateArray().ToArray() : [];
            var items = rows.Select(row =>
            {
                var payload = Property(row, "data");
                var referenceText = Text(Property(payload, "id"));
                Guid? reference = Guid.TryParse(referenceText, out var id) && id != Guid.Empty ? id : null;
                return new Response(Text(Property(payload, "inno")), Text(Property(payload, "taxid")), reference,
                    Boolean(Property(row, "isSuccess")), Messages(row));
            }).ToList();

            if (httpStatus < 200 || httpStatus >= 300)
            {
                var message = Join(new[] { rootMessage }.Concat(items.Select(i => i.Message)));
                if (message.Length == 0) message = "سرویس پاسخ موفق نداد.";
                var rejected = httpStatus is >= 400 and < 500 && Boolean(Property(root, "isSuccess")) == false;
                return requests.Select(r => Failure(r, $"HTTP {httpStatus}؛ {message}", rejected)).ToList();
            }

            if (rows.Length == 0 && Boolean(Property(root, "isSuccess")) == false)
                return requests.Select(r => Failure(r, DefaultMessage(rootMessage), true)).ToList();

            var results = new Dictionary<Guid, RimaInvoiceSendResult>();
            var matches = requests.ToDictionary(r => r.Id, _ => new List<Response>());
            var unmatched = new List<Response>();
            foreach (var item in items)
            {
                var candidates = item.Anonymous ? [] : requests.Where(r =>
                    (item.Number.Length == 0 || NormalizeNumber(r.Number) == NormalizeNumber(item.Number)) &&
                    (item.TaxId.Length == 0 || string.Equals(r.TaxId, item.TaxId, StringComparison.OrdinalIgnoreCase))).ToArray();
                if (candidates.Length == 1) matches[candidates[0].Id].Add(item);
                else unmatched.Add(item);
            }

            RimaInvoiceSendResult Resolve(Request request, Response item)
            {
                var message = DefaultMessage(Join([item.Message, rootMessage]));
                if (item.Success == true && item.Reference.HasValue)
                    return new(request.Id, request.Number, item.Reference, false, message);
                if (item.Rejected) return Failure(request, message, true);
                return Failure(request, message + "؛ نتیجه پذیرش فاکتور مشخص نیست؛ پیش از ارسال مجدد وضعیت بررسی شود.");
            }

            foreach (var request in requests)
            {
                var matched = matches[request.Id];
                if (matched.Count == 1) results[request.Id] = Resolve(request, matched[0]);
                else if (matched.Count > 1)
                    results[request.Id] = Failure(request, DefaultMessage(Join(matched.Select(m => m.Message).Append(rootMessage))) +
                        "؛ چند پاسخ برای یک شماره فاکتور دریافت شد؛ پیش از ارسال مجدد وضعیت بررسی شود.");
            }

            var pending = requests.Where(r => !results.ContainsKey(r.Id)).ToList();
            // Never match successful batch receipts by array position. Only a sole remaining anonymous
            // result, or a complete group of explicit anonymous rejections, can be assigned safely.
            if (rows.Length == requests.Count && pending.Count == 1 && unmatched.Count == 1 && unmatched[0].Anonymous)
                results[pending[0].Id] = Resolve(pending[0], unmatched[0]);
            else if (rows.Length == requests.Count && pending.Count == unmatched.Count &&
                     unmatched.Count > 0 && unmatched.All(i => i.Anonymous && i.Rejected))
            {
                var message = DefaultMessage(Join(unmatched.Select(i => i.Message).Append(rootMessage)));
                foreach (var request in pending) results[request.Id] = Failure(request, message, true);
            }

            var unassignedMessage = Join(unmatched.Select(i => i.Message).Append(rootMessage));
            foreach (var request in requests.Where(r => !results.ContainsKey(r.Id)))
                results[request.Id] = Failure(request, Join([unassignedMessage,
                    "پاسخ قابل تطبیق با این فاکتور دریافت نشد؛ پیش از ارسال مجدد وضعیت بررسی شود."]));

            return requests.Select(r => results[r.Id]).ToList();
        }
    }

    private static string NormalizeNumber(string value) => value.Trim().TrimStart('0').ToUpperInvariant();
    private static string DefaultMessage(string value) => value.Length > 0 ? value : "سرویس توضیحی برای نتیجه ارسال برنگرداند.";
    private static string Join(IEnumerable<string> messages) => string.Join(" | ", messages.Where(m => !string.IsNullOrWhiteSpace(m)).Distinct());
    private static string Text(JsonElement element) => element.ValueKind is JsonValueKind.String ? element.GetString()?.Trim() ?? ""
        : element.ValueKind is JsonValueKind.Number ? element.GetRawText() : "";
    private static bool? Boolean(JsonElement element) => element.ValueKind == JsonValueKind.True ? true
        : element.ValueKind == JsonValueKind.False ? false : null;
    private static JsonElement Property(JsonElement element, string name) => element.ValueKind == JsonValueKind.Object
        ? element.EnumerateObject().FirstOrDefault(p => p.Name.Equals(name, StringComparison.OrdinalIgnoreCase)).Value : default;

    private static string Messages(JsonElement element)
    {
        var messages = new List<string>();
        void Read(JsonElement value)
        {
            if (value.ValueKind == JsonValueKind.String) messages.Add(value.GetString() ?? "");
            else if (value.ValueKind == JsonValueKind.Array)
                foreach (var item in value.EnumerateArray()) Read(item);
            else if (value.ValueKind == JsonValueKind.Object)
                foreach (var property in value.EnumerateObject())
                {
                    var text = Messages(property.Value);
                    if (text.Length > 0) messages.Add(text);
                    else if (property.Value.ValueKind == JsonValueKind.String)
                        messages.Add(property.Name + ": " + property.Value.GetString());
                    else Read(property.Value);
                }
        }
        foreach (var name in new[] { "messages", "message", "errors", "error", "detail" }) Read(Property(element, name));
        return Join(messages);
    }
}
