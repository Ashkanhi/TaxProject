using System.Data;
using System.Data.SqlClient;

namespace TaxWebAppCore8.BI;

public sealed class InstallationCheck
{
    public string Name { get; init; } = "";
    public string Kind { get; init; } = "";
    public string Description { get; init; } = "";
    public bool Required { get; init; }
    public bool External { get; init; }
    public bool Exists { get; set; }
    public bool HasScript { get; init; }
    public int? ExpectedColumnCount { get; init; }
    public int? ActualColumnCount { get; set; }
    public bool ColumnMismatch { get; set; }
    public string? ExpectedSqlVersion { get; init; }
    public string? InstalledSqlVersion { get; set; }
    public string SqlVersionStatus => ExpectedSqlVersion == null ? "NotManaged" : !Exists ? "Missing"
        : string.IsNullOrWhiteSpace(InstalledSqlVersion) ? "Unversioned"
        : InstalledSqlVersion == ExpectedSqlVersion ? "Current"
        : Version.TryParse(InstalledSqlVersion, out var actual) && Version.TryParse(ExpectedSqlVersion, out var expected)
            ? actual < expected ? "Older" : actual > expected ? "Newer" : "Current" : "Unknown";
    public List<string> Errors { get; } = [];
    public List<string> Warnings { get; } = [];
    public string[] Dependencies { get; init; } = [];
    public bool Ready => Exists && Errors.Count == 0 && (ExpectedSqlVersion == null || SqlVersionStatus == "Current");
    public bool CanInstall => !External && HasScript;
}

public sealed record InstallationPlan(string Version, string SalesDatabaseName, string SavedSalesDatabaseName,
    string TargetDatabaseName, bool SafeTarget, List<InstallationCheck> Items);

public sealed record InstallationResult(string Message, bool AlreadyExists, InstallationCheck Item, string[] CreatedObjects);

public sealed class DatabaseInstallationService(CustomerSettingsStore settings, IConfiguration configuration)
{
    private (CustomerSettingsForm Settings, string SourceName, SqlConnectionStringBuilder Target, SqlConnectionStringBuilder Source) Context()
    {
        var saved = settings.Read();
        var independent = ServiceTypes.IsIndependentRimaCalculate(saved.Values.GetValueOrDefault("ServiceType"));
        var targetConnection = independent
            ? IndependentRimaDatabase.SelectedConnection(settings.DatabaseConnectionString, configuration, saved.Values.GetValueOrDefault("SalesDatabaseName"))
            : settings.DatabaseConnectionString;
        var target = new SqlConnectionStringBuilder(targetConnection);
        var configured = configuration.GetConnectionString("Sales");
        var source = new SqlConnectionStringBuilder(string.IsNullOrWhiteSpace(configured) ? settings.DatabaseConnectionString : configured);
        var sourceName = saved.Values.GetValueOrDefault("SalesDatabaseName", "");
        if (sourceName.Length == 0 && (independent || !string.IsNullOrWhiteSpace(configured))) sourceName = source.InitialCatalog;
        if (!CustomerSettingsStore.IsValidSalesDatabaseName(sourceName))
            throw new InvalidOperationException("ابتدا نام دیتابیس باران را در تنظیمات وارد و ذخیره کنید.");
        if (string.Equals(target.InitialCatalog, sourceName, StringComparison.OrdinalIgnoreCase) &&
            string.Equals(target.DataSource, source.DataSource, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("اتصال مودیان فعلی به دیتابیس باران اشاره دارد؛ برای نصب مستقل، ConnectionStrings:TaxConfiguration باید دیتابیس مودیان باشد.");
        source.InitialCatalog = sourceName;
        return (saved, sourceName, target, source);
    }

    public string Script(string? name, string expectedVersion, bool requiredOnly = false)
    {
        var context = Context();
        CheckVersion(expectedVersion, context.Settings.Version);
        return DatabaseInstallationCatalog.BuildScript(context.Target.InitialCatalog, context.SourceName, name, requiredOnly);
    }

    private static void CheckVersion(string expected, string actual)
    {
        if (string.IsNullOrEmpty(expected) || expected != actual)
            throw new InvalidOperationException("تنظیمات تغییر کرده است؛ چک‌لیست را دوباره بررسی کنید.");
    }

    private static SqlCommand Command(SqlConnection connection, SqlTransaction? transaction, string sql) =>
        new(sql, connection, transaction) { CommandTimeout = 30 };

    private static async Task<bool> IsSourceReadyAsync(SqlConnection target, SqlConnection source, SqlTransaction? transaction, CancellationToken ct)
    {
        try
        {
            await source.OpenAsync(ct);
            using var a = Command(target, transaction, "SELECT CONVERT(nvarchar(128),SERVERPROPERTY('ServerName'));");
            using var b = Command(source, null, "SELECT CONVERT(nvarchar(128),SERVERPROPERTY('ServerName'));");
            return string.Equals((string)(await a.ExecuteScalarAsync(ct))!, (string)(await b.ExecuteScalarAsync(ct))!, StringComparison.OrdinalIgnoreCase);
        }
        catch (SqlException) { return false; }
    }

    private static async Task<InstallationCheck> CheckObjectAsync(SqlConnection target, SqlTransaction? transaction,
        InstallationObject item, string sourceName, string targetName, bool sourceReady, CancellationToken ct)
    {
        var result = new InstallationCheck { Name = item.Name, Kind = item.Kind, Description = item.Description,
            Required = item.Required, External = item.External, HasScript = !item.External && item.Sql != null,
            Dependencies = item.Dependencies, ExpectedColumnCount = item.Kind is "U" or "V" ? item.Columns.Length : null,
            ExpectedSqlVersion = !item.External && (item.Kind is "V" or "P") ? item.SqlVersion : null };
        if (item.External && !sourceReady)
        { result.Errors.Add("اتصال باران در همین SQL Server در دسترس نیست."); return result; }
        var objectName = item.External ? item.Name[6..] : item.Name;
        var database = item.External ? DatabaseInstallationCatalog.Identifier(sourceName) + "." : "";
        try
        {
            using var exists = Command(target, transaction, $"SELECT RTRIM(type) FROM {database}sys.objects WHERE schema_id=1 AND name=@name;");
            exists.Parameters.Add("@name", SqlDbType.NVarChar, 128).Value = objectName;
            var type = (await exists.ExecuteScalarAsync(ct)) as string;
            result.Exists = type != null;
            if (!result.Exists) { result.Errors.Add("موجود نیست یا مجوز مشاهدهٔ آن وجود ندارد."); return result; }
            if (result.ExpectedSqlVersion != null)
            {
                using var version = Command(target, transaction, "SELECT CONVERT(nvarchar(32),value) FROM sys.extended_properties WHERE class=1 AND major_id=OBJECT_ID(@name) AND minor_id=0 AND name=@property;");
                version.Parameters.Add("@name", SqlDbType.NVarChar, 256).Value = "dbo." + objectName;
                version.Parameters.Add("@property", SqlDbType.NVarChar, 128).Value = DatabaseInstallationCatalog.SqlVersionProperty;
                result.InstalledSqlVersion = (await version.ExecuteScalarAsync(ct)) as string;
                if (result.SqlVersionStatus != "Current") result.Warnings.Add(result.SqlVersionStatus switch {
                    "Older" => "نسخهٔ نصب‌شده قدیمی‌تر از نسخهٔ برنامه است.",
                    "Newer" => "نسخهٔ نصب‌شده جدیدتر از نسخهٔ این برنامه است؛ نیازمند بررسی سازگاری.",
                    "Unversioned" => "شمارهٔ نسخهٔ SQL ثبت نشده است.",
                    _ => "شمارهٔ نسخهٔ SQL قابل مقایسه نیست." });
            }
            if (type != item.Kind && !(item.External && type == "SN"))
            { result.Errors.Add("نوع موجودیت با تعریف نصب یکسان نیست."); return result; }
            if (!item.External && (item.Kind is "U" or "V"))
            {
                using var shape = Command(target, transaction, "SELECT c.name,TYPE_NAME(c.system_type_id),c.max_length,c.precision,c.scale,c.is_nullable,c.is_identity,c.column_id FROM sys.columns c WHERE object_id=OBJECT_ID(@name);");
                shape.Parameters.Add("@name", SqlDbType.NVarChar, 256).Value = "dbo." + objectName;
                using var reader = await shape.ExecuteReaderAsync(ct);
                var actual = new Dictionary<string, InstallationColumn>(StringComparer.OrdinalIgnoreCase);
                while (await reader.ReadAsync(ct)) actual.Add(reader.GetString(0), new(reader.GetString(0), reader.GetInt32(7), reader.GetString(1), reader.GetInt16(2), reader.GetByte(3), reader.GetByte(4), reader.GetBoolean(5), reader.GetBoolean(6)));
                CompareColumns(item, result, actual);
            }
            if (item.Kind is "U" or "V")
            {
                var qualified = database + "dbo." + DatabaseInstallationCatalog.Identifier(objectName);
                using var probe = Command(target, transaction, "SELECT TOP(0) * FROM " + qualified);
                using var reader = await probe.ExecuteReaderAsync(ct);
                if (item.External)
                {
                    result.ActualColumnCount = reader.FieldCount;
                    CompareCount(result);
                    var names = Enumerable.Range(0, reader.FieldCount).Select(reader.GetName).ToHashSet(StringComparer.OrdinalIgnoreCase);
                    foreach (var column in item.Columns)
                        if (!names.Contains(column.Name)) { result.ColumnMismatch = true; result.Errors.Add("ستون موجود نیست: " + column.Name); }
                }
            }
            if (!item.External && (item.Kind is "V" or "P"))
            {
                using var binding = Command(target, transaction, "SELECT DISTINCT referenced_database_name FROM sys.sql_expression_dependencies WHERE referencing_id=OBJECT_ID(@name) AND referenced_database_name IS NOT NULL;");
                binding.Parameters.AddWithValue("@name", "dbo." + objectName);
                using var reader = await binding.ExecuteReaderAsync(ct);
                while (await reader.ReadAsync(ct))
                    if (!string.Equals(reader.GetString(0), sourceName, StringComparison.OrdinalIgnoreCase) && !string.Equals(reader.GetString(0), targetName, StringComparison.OrdinalIgnoreCase))
                        result.Errors.Add("ارجاع به دیتابیس باران دیگری وجود دارد؛ نصب خودکار آبجکت موجود را تغییر نمی‌دهد.");
            }
            if (item.Name == "TaxUnitMapping")
            {
                using var data = Command(target, transaction, "SELECT TOP(1) 1 FROM dbo.TaxUnitMapping;");
                if (await data.ExecuteScalarAsync(ct) == null) result.Warnings.Add("ساختار نصب شده ولی نگاشت واحد کالا خالی است؛ برای خواندن فاکتور خرده‌فروشی باید نگاشت معتبر وارد شود.");
            }
        }
        catch (SqlException ex) { result.Errors.Add($"خطای SQL {ex.Number}؛ دسترسی، ستون‌ها و وابستگی‌های این موجودیت را بررسی کنید."); }
        return result;
    }

    private static void CompareCount(InstallationCheck result)
    {
        if (result.ActualColumnCount != result.ExpectedColumnCount)
        {
            result.ColumnMismatch = true;
            result.Errors.Add($"تعداد ستون‌ها متفاوت است؛ مورد انتظار: {result.ExpectedColumnCount}، موجود: {result.ActualColumnCount}.");
        }
    }

    private static void CompareColumns(InstallationObject item, InstallationCheck result, Dictionary<string, InstallationColumn> actual)
    {
        result.ActualColumnCount = actual.Count;
        CompareCount(result);
        foreach (var expected in item.Columns)
        {
            if (!actual.TryGetValue(expected.Name, out var found))
            { result.ColumnMismatch = true; result.Errors.Add("ستون موجود نیست: " + expected.Name); continue; }
            if (found.TypeName != expected.TypeName || found.MaxLength != expected.MaxLength || found.Precision != expected.Precision || found.Scale != expected.Scale || found.Nullable != expected.Nullable || found.IsIdentity != expected.IsIdentity || item.Kind == "V" && found.Ordinal != expected.Ordinal)
            { result.ColumnMismatch = true; result.Errors.Add("ساختار ستون با اسکریپت این نسخه متفاوت است: " + expected.Name); }
        }
        foreach (var extra in actual.Keys.Except(item.Columns.Select(x => x.Name), StringComparer.OrdinalIgnoreCase))
        { result.ColumnMismatch = true; result.Errors.Add("ستون اضافه وجود دارد: " + extra); }
    }

    public async Task<InstallationPlan> CheckAsync(CancellationToken ct)
    {
        var context = Context();
        using var target = new SqlConnection(context.Target.ConnectionString);
        using var source = new SqlConnection(context.Source.ConnectionString);
        await target.OpenAsync(ct);
        using var guard = Command(target, null, "SELECT COUNT(*) FROM sys.objects WHERE type IN(N'U',N'V',N'SN') AND name IN(N'SaleInvoice',N'StockDocument',N'Item',N'Store');");
        var safeTarget = Convert.ToInt32(await guard.ExecuteScalarAsync(ct)) == 0;
        var sourceReady = await IsSourceReadyAsync(target, source, null, ct);
        var results = new List<InstallationCheck>();
        foreach (var item in DatabaseInstallationCatalog.Objects)
            results.Add(await CheckObjectAsync(target, null, item, context.SourceName, context.Target.InitialCatalog, sourceReady, ct));
        foreach (var item in DatabaseInstallationCatalog.Ordered())
        {
            var check = results.Single(x => x.Name == item.Name);
            foreach (var dependency in item.Dependencies)
                if (!results.Single(x => x.Name == dependency).Ready) check.Errors.Add("وابستگی آماده نیست: " + dependency);
        }
        return new(context.Settings.Version, context.SourceName, context.Settings.Values.GetValueOrDefault("SalesDatabaseName", ""),
            context.Target.InitialCatalog, safeTarget, results);
    }

    public async Task<InstallationResult> InstallAsync(string name, string expectedVersion, CancellationToken ct)
    {
        var item = DatabaseInstallationCatalog.Objects.SingleOrDefault(x => x.Name == name)
            ?? throw new ArgumentException("موجودیت نصب معتبر نیست.");
        if (item.External || item.Sql == null) throw new InvalidOperationException("دیتابیس باران فقط خوانده و بررسی می‌شود؛ نصب در باران مجاز نیست.");
        var context = Context();
        CheckVersion(expectedVersion, context.Settings.Version);
        using var target = new SqlConnection(context.Target.ConnectionString);
        await target.OpenAsync(ct);
        using var transaction = target.BeginTransaction();
        try
        {
            using (var guard = Command(target, transaction, """
                SET XACT_ABORT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON;
                IF DB_NAME() IN(N'master',N'model',N'msdb',N'tempdb') OR DB_NAME()=@source
                    THROW 51000,N'دیتابیس مقصد برای نصب مستقل معتبر نیست.',1;
                IF EXISTS(SELECT 1 FROM sys.objects WHERE type IN(N'U',N'V',N'SN') AND name IN(N'SaleInvoice',N'StockDocument',N'Item',N'Store'))
                    THROW 51000,N'مقصد شامل جداول فروش است؛ نصب متوقف شد.',1;
                DECLARE @lock int;
                EXEC @lock=sys.sp_getapplock @Resource=N'Taxpayers.Setup',@LockMode=N'Exclusive',@LockOwner=N'Transaction',@LockTimeout=15000;
                IF @lock<0 THROW 51000,N'قفل نصب دریافت نشد؛ دوباره تلاش کنید.',1;
                IF OBJECT_ID(N'dbo.TaxConfiguration',N'U') IS NOT NULL
                    EXEC sys.sp_executesql N'SELECT COUNT_BIG(*) FROM dbo.TaxConfiguration WITH(TABLOCK,HOLDLOCK);';
                """))
            {
                guard.Parameters.Add("@source", SqlDbType.NVarChar, 128).Value = context.SourceName;
                await guard.ExecuteScalarAsync(ct);
            }
            CheckVersion(expectedVersion, settings.Read().Version);
            var current = await CheckObjectAsync(target, transaction, item, context.SourceName, context.Target.InitialCatalog, false, ct);
            if (current.Exists)
            {
                transaction.Commit();
                return new(current.ColumnMismatch ? "از قبل وجود دارد؛ اختلاف ستون‌ها بدون تغییر آبجکت گزارش شد." : "از قبل وجود دارد؛ هیچ تغییری انجام نشد.", true, current, []);
            }
            var ordered = DatabaseInstallationCatalog.Ordered(name);
            var sourceReady = true;
            if (ordered.Any(x => x.External))
            {
                using var source = new SqlConnection(context.Source.ConnectionString);
                sourceReady = await IsSourceReadyAsync(target, source, transaction, ct);
            }
            var created = new List<string>();
            foreach (var dependency in ordered)
            {
                var check = await CheckObjectAsync(target, transaction, dependency, context.SourceName, context.Target.InitialCatalog, sourceReady, ct);
                if (check.Exists || dependency.External)
                {
                    if (!check.Ready) throw new InvalidOperationException("نصب متوقف شد؛ موجودیت یا وابستگی آماده نیست و تغییر نکرد: " + dependency.Name + " — " + string.Join("؛ ", check.Errors));
                    continue;
                }
                var readinessGuard = DatabaseInstallationCatalog.ReadinessGuardSql(dependency);
                if (readinessGuard.Length > 0)
                {
                    using var readiness = Command(target, transaction, readinessGuard);
                    await readiness.ExecuteNonQueryAsync(ct);
                }
                using (var create = Command(target, transaction, DatabaseInstallationCatalog.CreateOnlySql(dependency, context.SourceName)))
                    await create.ExecuteNonQueryAsync(ct);
                var stampSql = DatabaseInstallationCatalog.VersionStampSql(dependency);
                if (stampSql.Length > 0)
                {
                    using var stamp = Command(target, transaction, stampSql);
                    await stamp.ExecuteNonQueryAsync(ct);
                }
                var after = await CheckObjectAsync(target, transaction, dependency, context.SourceName, context.Target.InitialCatalog, sourceReady, ct);
                if (!after.Ready) throw new InvalidOperationException("ساخت تأیید نشد و تراکنش برگشت خورد: " + dependency.Name + " — " + string.Join("؛ ", after.Errors));
                created.Add(dependency.Name);
            }
            var result = await CheckObjectAsync(target, transaction, item, context.SourceName, context.Target.InitialCatalog, sourceReady, ct);
            ct.ThrowIfCancellationRequested();
            transaction.Commit();
            return new("نصب و بررسی انجام شد؛ موجودیت‌های قبلی و داده‌های آن‌ها حفظ شدند.", false, result, created.ToArray());
        }
        catch
        {
            try { transaction.Rollback(); } catch (Exception ex) when (ex is InvalidOperationException or SqlException) { }
            throw;
        }
    }
}
