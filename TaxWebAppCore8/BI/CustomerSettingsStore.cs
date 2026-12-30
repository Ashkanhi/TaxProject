using System.Security.Cryptography;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using System.Xml.Serialization;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI;

public sealed record CustomerSettingField(string Key, string Label, string Group, bool Secret = false, string Services = "")
{
    public bool AppliesTo(string service) => Services.Length == 0 || Services.Split(' ').Contains(ServiceTypes.SettingsFamily(service));

    public string SettingType => CustomerSettingsStore.GetSettingType(Key, Services);
}

public sealed class CustomerSettingsForm
{
    public string Version { get; set; } = "";
    public Dictionary<string, string> Values { get; set; } = new();
    public HashSet<string> ConfiguredSecrets { get; set; } = new();
}

public sealed class CustomerSettingsStore(
    Func<Dictionary<string, string>> readValues,
    Func<string, IReadOnlyDictionary<string, string>, bool> trySaveValues,
    Func<Dictionary<string, string>> readServiceValues,
    string databaseConnectionString)
{
    internal string DatabaseConnectionString => databaseConnectionString;
    private const string StaleSettings = "تنظیمات در این فاصله تغییر کرده است؛ صفحه را دوباره باز کنید.";
    private static readonly XmlSerializer ServerInfoSerializer = new(typeof(DTOServerInfo));
    public static readonly Dictionary<string, string> Services = new()
    {
        ["Omid"] = "امید", ["Tax"] = "مستقیم", ["Rima"] = "ریما",
        ["RimaCalculate"] = "ریما با محاسبه", ["Tis"] = "تیس",
        [ServiceTypes.IndependentRimaCalculate] = "ریما با محاسبه و دیتابیس مستقل",
        ["NewTax"] = "مستقیم بدون گواهی (نسخه جدید)"
    };
    public static readonly CustomerSettingField[] Fields =
    [
        new("CustomerName", "نام مشتری", "اطلاعات مشتری"),
        new("MEMORY_ID", "شناسه یکتای حافظه مالیاتی", "اطلاعات مشتری"),
        new("TINS", "شماره اقتصادی", "اطلاعات مشتری"),
        new("StoreId", "شناسه فروشگاه", "اطلاعات مشتری"),
        new("ServiceType", "نوع ارسال", "سرویس ارسال"),
        new("SalesDatabaseName", "نام دیتابیس باران", "دیتابیس فروش و نصب"),
        new("API_URL", "آدرس سرویس", "سرویس ارسال", Services: "Tax Rima RimaCalculate Tis"),
        new("SBC", "کد شعبهٔ ریما V0 (SBC)", "سرویس ارسال", Services: "RimaCalculate"),
        new("RIMA_V0_API_KEY", "کلید API ریما V0", "احراز هویت و امضا", true, "RimaCalculate"),
        new("NEWTAX_API_URL", "آدرس سرویس NewTax", "تنظیمات NewTax", Services: "NewTax"),
        new("NEWTAX_PRIVATE_KEY_PATH", "مسیر فایل کلید خصوصی PEM روی سرور", "تنظیمات NewTax", Services: "NewTax"),
        new("OMID_API_URL", "آدرس سرویس امید", "تنظیمات امید", Services: "Omid"),
        new("OMID_USERNAME", "نام کاربری امید", "تنظیمات امید", Services: "Omid"),
        new("OMID_PASSWORD", "رمز عبور امید", "تنظیمات امید", true, "Omid"),
        new("OMID_API_KEY", "کلید API", "تنظیمات امید", true, "Omid"),
        new("OMID_API_SECRET", "رمز API", "تنظیمات امید", true, "Omid"),
        new("OMID_AES_KEY_BASE64", "کلید AES (Base64)", "تنظیمات امید", true, "Omid"),
        new("OMID_AES_IV_BASE64", "بردار AES (Base64)", "تنظیمات امید", true, "Omid"),
        new("DataBaseType", "نوع ساختار دیتابیس", "اطلاعات مشتری"),
        new("TokenType", "نوع گواهی / توکن", "احراز هویت و امضا", Services: "Tax"),
        new("FILE_KEY_PRIVATE", "کلید خصوصی / توکن سرویس", "احراز هویت و امضا", true, "Tax Rima RimaCalculate Tis"),
        new("FILE_CERTIFICATE", "مسیر فایل گواهی روی سرور", "احراز هویت و امضا", Services: "Tax"),
        new("CertificateName", "نام گواهی / نام کاربری", "احراز هویت و امضا", Services: "Tax Rima RimaCalculate"),
        new("PASSWORD", "رمز عبور گواهی / سرویس", "احراز هویت و امضا", true, "Tax Rima RimaCalculate"),
        new("LIBRARY_PATH", "مسیر کتابخانه توکن روی سرور", "احراز هویت و امضا", Services: "Tax")
    ];

    public static string GetSettingType(string key) =>
        GetSettingType(key, Fields.FirstOrDefault(field => field.Key == key)?.Services ?? "");

    internal static string GetSettingType(string key, string services)
    {
        // Explicit classification also covers License, which is preserved outside the editable fields.
        if (key is "StoreId" or "License" or "CertificateName" or "PASSWORD" or "FILE_KEY_PRIVATE")
            return "Direct";

        var types = services.Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Select(GetSettingTypeForService)
            .Distinct(StringComparer.Ordinal)
            .ToArray();
        return types.Length == 1 ? types[0] : "Public";
    }

    public static string GetSettingTypeForService(string? service) => service?.Trim().ToUpperInvariant() switch
    {
        "RIMA" => "Rima",
        "RIMACALCULATE" => "RimaCalculate",
        "INDEPENDENTRIMACALCULATE" => "RimaCalculate",
        "OMID" => "Omid",
        "TAX" or "NEWTAX" => "Direct",
        "TIS" => "Public",
        _ => throw new InvalidDataException("ServiceType is missing or invalid in dbo.TaxConfiguration.")
    };

    public static string GetVersion(IReadOnlyDictionary<string, string> values) =>
        Convert.ToHexString(SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(values.OrderBy(entry => entry.Key, StringComparer.Ordinal))));

    public DTOServerInfo LoadServerInfo()
    {
        var settings = ToServerInfo(readServiceValues());
        settings.SetDatabaseConnection(databaseConnectionString);
        return settings;
    }

    internal static bool IsDatabaseConnectionSetting(string key) =>
        key is "DataBaseServer" or "DbName" or "UserId" or "UserPass" or "ConnectionTimeOut";

    public static bool IsValidSalesDatabaseName(string name) =>
        name.Length is > 0 and <= 128 && name == name.Trim() && !name.Any(char.IsControl) &&
        name.ToLowerInvariant() is not ("master" or "model" or "msdb" or "tempdb");

    public (string Mode, string Version) ReadSystemLogPreferences()
    {
        var values = readValues();
        return (values.GetValueOrDefault("SystemLogMode", "All"), GetVersion(values));
    }

    public bool TrySaveSystemLogMode(string expectedVersion, string mode)
    {
        if (mode is not ("All" or "ErrorsOnly")) throw new ArgumentException("Invalid log registration mode.", nameof(mode));
        return trySaveValues(expectedVersion, new Dictionary<string, string> { ["SystemLogMode"] = mode });
    }

    internal static DTOServerInfo ToServerInfo(IReadOnlyDictionary<string, string> values)
    {
        var root = new XElement(nameof(DTOServerInfo), Fields
            .Where(field => values.ContainsKey(field.Key))
            .Select(field => new XElement(field.Key, values[field.Key])));
        using var reader = root.CreateReader();
        return (DTOServerInfo)ServerInfoSerializer.Deserialize(reader)!;
    }

    public CustomerSettingsForm Read(bool includeSecrets = false)
    {
        var values = readValues();
        var form = new CustomerSettingsForm { Version = GetVersion(values) };
        foreach (var field in Fields)
        {
            var value = values.GetValueOrDefault(field.Key, "");
            if (field.Secret)
            {
                if (value.Length > 0) form.ConfiguredSecrets.Add(field.Key);
                form.Values[field.Key] = includeSecrets ? value : "";
            }
            else form.Values[field.Key] = value;
        }
        var service = Services.Keys.FirstOrDefault(k => k.Equals(form.Values["ServiceType"].Trim(), StringComparison.OrdinalIgnoreCase));
        if (service != null) form.Values["ServiceType"] = service;
        return form;
    }

    public List<string> Save(CustomerSettingsForm form, Action<DTOServerInfo>? beforeSave = null)
    {
        var values = readValues();
        if (form.Version != GetVersion(values)) return [StaleSettings];

        var changes = new Dictionary<string, string>();
        var errors = new List<string>();
        var selectedService = form.Values.GetValueOrDefault("ServiceType", "");
        foreach (var field in Fields)
        {
            // Inactive service fields are preserved regardless of what the browser submits.
            if (!field.AppliesTo(selectedService)) continue;
            if (!form.Values.TryGetValue(field.Key, out var value))
            {
                errors.Add($"فیلد «{field.Label}» در درخواست موجود نیست.");
                continue;
            }
            value ??= "";
            if (field.Secret && value.Length == 0) continue;
            if (!field.Secret) value = value.Trim();
            if (value.Length > 4096) { errors.Add($"مقدار «{field.Label}» طولانی است."); continue; }
            try { XmlConvert.VerifyXmlChars(value); }
            catch (XmlException) { errors.Add($"مقدار «{field.Label}» معتبر نیست."); continue; }
            if (value != values.GetValueOrDefault(field.Key)) changes[field.Key] = value;
        }
        string Get(string key) => changes.GetValueOrDefault(key) ?? values.GetValueOrDefault(key, "");
        if (!Services.ContainsKey(Get("ServiceType"))) errors.Add("نوع ارسال معتبر را انتخاب کنید.");
        if (Get("SalesDatabaseName").Length > 0 && !IsValidSalesDatabaseName(Get("SalesDatabaseName")))
            errors.Add("نام دیتابیس باران باید حداکثر ۱۲۸ نویسه، بدون نویسهٔ کنترلی و نام یک دیتابیس کاربری باشد؛ فقط نام دیتابیس را وارد کنید.");
        foreach (var key in new[] { "CustomerName", "DataBaseType" })
            if (string.IsNullOrWhiteSpace(Get(key))) errors.Add($"«{Fields.Single(f => f.Key == key).Label}» الزامی است.");
        if (!int.TryParse(Get("StoreId"), out var store) || store < -1) errors.Add("شناسه فروشگاه باید عددی از منفی یک به بالا باشد.");
        var urlKey = Get("ServiceType") switch { "Omid" => "OMID_API_URL", "NewTax" => "NEWTAX_API_URL", _ => "API_URL" };
        if (!Uri.TryCreate(Get(urlKey), UriKind.Absolute, out var uri) || (uri.Scheme != "https" && uri.Scheme != "http"))
            errors.Add("آدرس سرویس انتخاب‌شده باید یک آدرس معتبر HTTP یا HTTPS باشد.");
        if (ServiceTypes.IsRimaCalculate(Get("ServiceType")) && Get("SBC").Length > 0 &&
            (Get("SBC").Length != 4 || Get("SBC").Any(character => !char.IsAsciiDigit(character))))
            errors.Add("کد شعبهٔ ریما باید دقیقاً چهار رقم لاتین باشد.");
        if (ServiceTypes.IsRimaCalculate(Get("ServiceType")) && Get("RIMA_V0_API_KEY").Length > 0)
        {
            var apiKey = Get("RIMA_V0_API_KEY").Trim();
            if (apiKey.Length == 0 || apiKey.Any(character => char.IsWhiteSpace(character) || char.IsControl(character)))
                errors.Add("کلید API ریما معتبر نیست.");
            if (uri?.Scheme != "https")
                errors.Add("برای استفاده از کلید API ریما، آدرس سرویس باید HTTPS باشد.");
        }
        if (Get("ServiceType") == "NewTax")
        {
            if (uri?.Scheme != "https" || !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
                errors.Add("آدرس NewTax باید HTTPS و بدون نام کاربری، پارامتر یا fragment باشد.");
            if (string.IsNullOrWhiteSpace(Get("NEWTAX_PRIVATE_KEY_PATH"))) errors.Add("مسیر کلید خصوصی NewTax الزامی است.");
            if (Get("MEMORY_ID").Length != 6 || Get("MEMORY_ID").Any(c => !(c is >= 'A' and <= 'Z' or >= '0' and <= '9')))
                errors.Add("شناسه حافظه NewTax باید ۶ حرف بزرگ لاتین یا رقم باشد.");
            if (string.IsNullOrWhiteSpace(Get("TINS"))) errors.Add("شماره اقتصادی فروشنده الزامی است.");
        }
        if (errors.Count > 0) return errors;

        if (beforeSave != null)
        {
            var effective = new Dictionary<string, string>(values);
            foreach (var change in changes) effective[change.Key] = change.Value;
            var type = GetSettingTypeForService(Get("ServiceType"));
            var active = effective.Where(entry => GetSettingType(entry.Key) is "Public" || GetSettingType(entry.Key) == type)
                .ToDictionary(entry => entry.Key, entry => entry.Value);
            var candidate = ToServerInfo(active);
            candidate.SetDatabaseConnection(databaseConnectionString);
            beforeSave(candidate);
        }

        return trySaveValues(form.Version, changes) ? [] : [StaleSettings];
    }
}
