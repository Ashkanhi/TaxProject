using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace TaxWebAppCore8.BI;

public sealed record InstallationColumn(string Name, int Ordinal, string TypeName, int MaxLength,
    byte Precision, byte Scale, bool Nullable, bool IsIdentity);

public sealed class InstallationObject
{
    public string Name { get; set; } = "";
    public string Kind { get; set; } = "";
    public string Description { get; set; } = "";
    public bool Required { get; set; }
    public bool External { get; set; }
    public string[] Dependencies { get; set; } = [];
    public InstallationColumn[] Columns { get; set; } = [];
    public string? Sql { get; set; }
    public string? SqlVersion { get; set; }
}

public static class DatabaseInstallationCatalog
{
    private sealed class Document { public InstallationObject[] Items { get; set; } = []; }
    public static IReadOnlyList<InstallationObject> Objects { get; } = Load();
    private static InstallationObject[] Load()
    {
        using var stream = typeof(DatabaseInstallationCatalog).Assembly.GetManifestResourceStream("TaxpayersSetup.Catalog.json")
            ?? throw new InvalidOperationException("تعریف‌های نصب دیتابیس در بسته برنامه موجود نیست.");
        var items = JsonSerializer.Deserialize<Document>(stream)?.Items ?? throw new InvalidDataException("Invalid installation catalog.");
        if (items.Select(x => x.Name).Distinct(StringComparer.OrdinalIgnoreCase).Count() != items.Length)
            throw new InvalidDataException("Duplicate installation object.");
        return items;
    }

    public static string Identifier(string name) => "[" + name.Replace("]", "]]") + "]";
    private static string Literal(string value) => "N'" + value.Replace("'", "''") + "'";
    public const string SqlVersionProperty = "Taxpayer.SqlVersion";

    public static string ReadinessGuardSql(InstallationObject item) => item.Name == "vw_TaxGovermentInvoiceHeaderForShow" ? """
        IF OBJECT_ID(N'dbo.TaxHistory',N'U') IS NOT NULL
         EXEC sys.sp_executesql N'IF EXISTS(SELECT 1 FROM dbo.TaxHistory H WHERE NOT EXISTS(SELECT 1 FROM dbo.TaxpayerInvoiceHeader P WHERE P.InvoiceId=H.InvoiceId))
          THROW 51000,N''پیش از فعال‌سازی فهرست آماده، سوابق قبلی کارتابل باید به جدول آماده منتقل شوند؛ نصب بدون تغییر متوقف شد.'',1;';
        """ : "";

    public static string VersionStampSql(InstallationObject item)
    {
        if (item.External || item.Kind is not ("V" or "P") || item.SqlVersion == null) return "";
        if (!Version.TryParse(item.SqlVersion, out _) || item.SqlVersion.Length > 32)
            throw new InvalidDataException("Invalid SQL object version.");
        var objectName = Literal("dbo." + item.Name);
        var args = $"@name={Literal(SqlVersionProperty)},@value={Literal(item.SqlVersion)},@level0type=N'SCHEMA',@level0name=N'dbo',@level1type=N'{(item.Kind == "V" ? "VIEW" : "PROCEDURE")}',@level1name={Literal(item.Name)}";
        return $"IF EXISTS(SELECT 1 FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID({objectName}) AND minor_id=0 AND name={Literal(SqlVersionProperty)})\n EXEC sys.sp_updateextendedproperty {args};\nELSE\n EXEC sys.sp_addextendedproperty {args};";
    }

    public static string CreateOnlySql(InstallationObject item, string salesDatabase)
    {
        if (item.External || string.IsNullOrWhiteSpace(item.Sql))
            throw new InvalidOperationException("موجودیت فروش فقط بررسی می‌شود و در این بخش نصب ندارد.");
        if (!CustomerSettingsStore.IsValidSalesDatabaseName(salesDatabase))
            throw new ArgumentException("نام دیتابیس باران معتبر نیست.");
        var sql = item.Sql.Replace("{{SalesDatabase}}", Identifier(salesDatabase), StringComparison.Ordinal);
        if (sql.Contains("{{", StringComparison.Ordinal)) throw new InvalidDataException("Unresolved installation parameter.");
        // A non-cooperating concurrent CREATE must fail, never ALTER its object.
        if (item.Kind is "V" or "P")
        {
            var trivia = Regex.Match(sql, @"\A(?:\s+|--[^\r\n]*(?:\r?\n|\z)|/\*.*?\*/)*", RegexOptions.Singleline);
            var header = Regex.Match(sql[trivia.Length..], @"\A(?:CREATE\s+OR\s+ALTER|ALTER|CREATE)\s+(VIEW|PROC(?:EDURE)?)\b", RegexOptions.IgnoreCase);
            if (!header.Success || item.Kind == "V" && header.Groups[1].Value.ToUpperInvariant() != "VIEW" ||
                item.Kind == "P" && !header.Groups[1].Value.StartsWith("PROC", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid create-only module header.");
            sql = sql[..trivia.Length] + "CREATE " + header.Groups[1].Value + sql[(trivia.Length + header.Length)..];
        }
        return sql;
    }

    public static IReadOnlyList<InstallationObject> Ordered(string? name = null, bool requiredOnly = false)
    {
        var map = Objects.ToDictionary(x => x.Name, StringComparer.OrdinalIgnoreCase);
        IEnumerable<InstallationObject> roots = name is null
            ? Objects.Where(x => !requiredOnly || x.Required)
            : [map.GetValueOrDefault(name) ?? throw new ArgumentException("موجودیت نصب معتبر نیست.")];
        var result = new List<InstallationObject>();
        var visiting = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var done = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        void Visit(InstallationObject item)
        {
            if (done.Contains(item.Name)) return;
            if (!visiting.Add(item.Name)) throw new InvalidDataException("Installation dependency cycle.");
            foreach (var dependency in item.Dependencies)
                Visit(map.GetValueOrDefault(dependency) ?? throw new InvalidDataException("Missing installation dependency."));
            visiting.Remove(item.Name); done.Add(item.Name); result.Add(item);
        }
        foreach (var item in roots) Visit(item);
        return result;
    }

    public static string BuildScript(string targetDatabase, string salesDatabase, string? name = null, bool requiredOnly = false)
    {
        if (!CustomerSettingsStore.IsValidSalesDatabaseName(salesDatabase) ||
            !CustomerSettingsStore.IsValidSalesDatabaseName(targetDatabase))
            throw new ArgumentException("نام دیتابیس معتبر نیست.");
        if (string.Equals(targetDatabase, salesDatabase, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("دیتابیس مودیان و باران باید جدا باشند.");
        if (name != null && Objects.SingleOrDefault(x => x.Name == name)?.External == true)
            throw new InvalidOperationException("موجودیت فروش در باران است؛ این بخش آن را ایجاد یا تغییر نمی‌دهد.");
        var plan = Ordered(name, requiredOnly);
        var sql = new StringBuilder();
        sql.AppendLine("-- نصب ساختار مودیان؛ جدول‌های موجود و داده‌های آن‌ها حفظ می‌شوند.");
        sql.AppendLine("-- ویوها و SPها با تعریف این نسخه به‌روز می‌شوند. داده‌ای از فروش کپی نمی‌شود.");
        sql.AppendLine($"USE {Identifier(targetDatabase)};");
        sql.AppendLine("SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;");
        sql.AppendLine("IF @@TRANCOUNT<>0 THROW 51000,N'اسکریپت را خارج از تراکنش دیگری اجرا کنید.',1;");
        sql.AppendLine($"IF DB_NAME()<>{Literal(targetDatabase)} OR DB_NAME()={Literal(salesDatabase)} THROW 51000,N'دیتابیس مقصد نادرست است.',1;");
        sql.AppendLine("IF EXISTS(SELECT 1 FROM sys.objects WHERE type IN(N'U',N'V',N'SN') AND name IN(N'SaleInvoice',N'StockDocument',N'Item',N'Store')) THROW 51000,N'این مقصد دیتابیس فروش است؛ نصب مستقل متوقف شد.',1;");
        sql.AppendLine($"IF DB_ID({Literal(salesDatabase)}) IS NULL OR HAS_DBACCESS({Literal(salesDatabase)})<>1 THROW 51000,N'دیتابیس باران در این SQL Server در دسترس نیست.',1;");
        foreach (var source in plan.Where(x => x.External))
        {
            var objectName = source.Name[6..];
            if (source.Kind is "U" or "V")
                sql.AppendLine($"SELECT TOP(0) * FROM {Identifier(salesDatabase)}.[dbo].{Identifier(objectName)};");
            else
                sql.AppendLine($"IF NOT EXISTS(SELECT 1 FROM {Identifier(salesDatabase)}.sys.objects WHERE schema_id=SCHEMA_ID(N'dbo') AND name={Literal(objectName)}) THROW 51000,N'تابع مورد نیاز در باران موجود نیست.',1;");
        }
        sql.AppendLine("BEGIN TRY\n BEGIN TRANSACTION;\n DECLARE @lock int;\n EXEC @lock=sys.sp_getapplock @Resource=N'Taxpayers.Setup',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=15000;\n IF @lock<0 THROW 51000,N'قفل نصب دریافت نشد.',1;");
        foreach (var item in plan.Where(x => !x.External))
        {
            if (string.IsNullOrWhiteSpace(item.Sql)) throw new InvalidDataException("Installation script missing.");
            var rendered = item.Sql.Replace("{{SalesDatabase}}", Identifier(salesDatabase), StringComparison.Ordinal);
            if (rendered.Contains("{{", StringComparison.Ordinal)) throw new InvalidDataException("Unresolved installation parameter.");
            sql.AppendLine($" -- dbo.{item.Name}");
            var readinessGuard = ReadinessGuardSql(item);
            if (readinessGuard.Length > 0) sql.AppendLine(readinessGuard);
            sql.AppendLine($" EXEC sys.sp_executesql {Literal(rendered)};");
            var stamp = VersionStampSql(item);
            if (stamp.Length > 0) sql.AppendLine(stamp);
        }
        sql.AppendLine(" COMMIT TRANSACTION;\nEND TRY\nBEGIN CATCH\n IF @@TRANCOUNT>0 ROLLBACK TRANSACTION;\n THROW;\nEND CATCH;");
        return sql.ToString();
    }
}
