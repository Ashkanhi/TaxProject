using System.Data;
using System.Data.SqlClient;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;

namespace TaxWebAppCore8.BI;

// Only the independent send panel uses this reader. The other services and Excel paths keep their existing readers.
public static class IndependentRimaInvoicePanel
{
    public sealed record Page(long Total, long Filtered, List<GeneralInvoiceHeaderViewModel> Rows);

    public static async Task<Page> ReadPageAsync(DTOServerInfo customer, SearchParameters filter,
        int start, int length, string? searchText, CancellationToken ct = default)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType))
            throw new InvalidOperationException("صفحه‌بندی مستقل فقط برای ریما با دیتابیس مستقل است.");
        if (start < 0 || length is < 1 or > 100 || searchText?.Length > 200 || filter.StorIDs?.Count > 200)
            throw new ArgumentException("اندازهٔ صفحه یا عبارت جستجو معتبر نیست.");
        if (filter.DateFrom > filter.DateTo)
            throw new ArgumentException("تاریخ شروع باید قبل از تاریخ پایان باشد.");
        IndependentRimaDatabase.ValidateConnections(customer.DBConn, customer.SalesDBConn);
        using var connection = new SqlConnection(customer.DBConn);
        await connection.OpenAsync(ct);
        using var command = connection.CreateCommand();
        command.CommandTimeout = 60;
        void Parameter(string name, SqlDbType type, object value, int size = 0)
        {
            var parameter = command.Parameters.Add(name, type);
            if (size > 0) parameter.Size = size;
            parameter.Value = value;
        }

        // ۱. همان قوانین پنل قبلی، این بار داخل SQL و پیش از شمارش و صفحه‌بندی.
        // موفق‌ها و منتظر استعلام‌ها پنهان می‌مانند؛ رد قطعی با وضعیت ۳ امکان ارسال مجدد دارد.
        var conditions = new List<string>
        {
            "V.fID>0", "V.fSendState IN(1,3)",
            "NOT EXISTS(SELECT 1 FROM dbo.tTaxHistoryStateParallel S WHERE S.fInvoiceID=V.InvoiceId AND S.fSendState=4)",
            "NOT EXISTS(SELECT 1 FROM dbo.tSendInvoiceTaxTissLog L WHERE L.fInvoiceID=V.InvoiceId AND L.fStatus=4)",
            "(V.fSendState=3 OR COALESCE((SELECT TOP(1) L.fStatus FROM dbo.tSendInvoiceTaxTissLog L WHERE L.fInvoiceID=V.InvoiceId ORDER BY L.fID DESC),1)<>2)",
            "(V.fSendState=3 OR NOT EXISTS(SELECT 1 FROM dbo.TaxGovermentInvoiceInfo I WHERE I.InvoiceId=V.InvoiceId AND NULLIF(I.ReferenceNumber,N'') IS NOT NULL))"
        };
        command.CommandText = "SELECT OBJECT_ID(N'dbo.OmidInvoiceSubmission',N'U');";
        if (await command.ExecuteScalarAsync(ct) is not null and not DBNull)
            conditions.Add("NOT EXISTS(SELECT 1 FROM dbo.OmidInvoiceSubmission O WHERE O.InvoiceId=V.InvoiceId AND O.State<>N'Failed')");

        // ۲. فیلترهای کاربر فقط روی ویوی محلی جدول آماده اعمال می‌شوند؛ هیچ SP آماده‌سازی اجرا نمی‌شود.
        if (filter.DateFrom.HasValue)
        {
            conditions.Add("V.InvoiceDate>=@from");
            Parameter("@from", SqlDbType.DateTime2, filter.DateFrom.Value);
        }
        if (filter.DateTo.HasValue)
        {
            var to = filter.DateTo.Value;
            var wholeDay = !filter.DateToIncludesTime && to.TimeOfDay == TimeSpan.Zero && to.Date < DateTime.MaxValue.Date;
            conditions.Add(wholeDay ? "V.InvoiceDate<@to" : "V.InvoiceDate<=@to");
            Parameter("@to", SqlDbType.DateTime2, wholeDay ? to.Date.AddDays(1) : to);
        }
        if (filter.Status.HasValue)
        {
            conditions.Add("V.fSendState=@status");
            Parameter("@status", SqlDbType.Int, (int)filter.Status.Value);
        }
        if (filter.InvoiceID is { } id && id != Guid.Empty)
        {
            conditions.Add("V.InvoiceId=@id");
            Parameter("@id", SqlDbType.UniqueIdentifier, id);
        }
        var stores = filter.StorIDs?.Where(id => id != -1).Distinct().ToArray() ?? [];
        if (stores.Length == 0 && filter.StorID is { } store && store != -1) stores = [store];
        if (stores.Length > 0)
        {
            conditions.Add("V.StoreID IN(" + string.Join(",", stores.Select((_, i) => "@store" + i)) + ")");
            for (var i = 0; i < stores.Length; i++) Parameter("@store" + i, SqlDbType.Int, stores[i]);
        }
        if (filter.Status == 3 && filter.ErrorTypeID is { } error && error != -1)
        {
            conditions.Add("EXISTS(SELECT 1 FROM dbo.tTisTaxErrorType E WHERE E.fID=@error AND CHARINDEX(E.fCaption,V.fListOfErrorCaption)>0)");
            Parameter("@error", SqlDbType.Int, error);
        }
        var source = " FROM dbo.vw_TaxGovermentInvoiceHeaderForShow V";
        var where = " WHERE " + string.Join(" AND ", conditions);
        var from = source + where;
        var textCondition = "";
        var searched = from;
        if (!string.IsNullOrWhiteSpace(searchText))
        {
            // Header-only text fields allow SQL to find candidates before reading their state.
            // Error messages have their own status/error-type filters above.
            textCondition = " AND (V.InvoiceNumberSt LIKE @search ESCAPE N'~' OR V.CustomerName LIKE @search ESCAPE N'~' OR V.StoreName LIKE @search ESCAPE N'~' OR V.InvoiceDescription LIKE @search ESCAPE N'~')";
            searched += textCondition;
            var literal = searchText.Trim().Replace("~", "~~").Replace("%", "~%").Replace("_", "~_").Replace("[", "~[");
            Parameter("@search", SqlDbType.NVarChar, "%" + literal + "%", 402);
        }
        Parameter("@start", SqlDbType.Int, start);
        Parameter("@length", SqlDbType.Int, length);

        // ۳. فقط شمارش‌ها و ردیف‌های همین صفحه برمی‌گردند. ترتیب با شناسهٔ یکتا قطعی است.
        // در حالت بدون جستجوی متنی، شمارش دوم دوباره اجرا نمی‌شود.
        command.CommandText = "DECLARE @total bigint; SELECT @total=COUNT_BIG(*)" + from + "; SELECT @total; "
            + (searched == from ? "SELECT @total; " : "SELECT COUNT_BIG(*)" + searched + "; ")
            // Read validation metadata for this page only. Invalid invoices stay visible for diagnosis.
            + "SELECT V.*,P.PreparationStatus,P.PreparationError,CASE WHEN P.PreparationStatus=N'Ready' THEN NULL "
            // These display categories follow the messages produced by Usp_UpdateTaxCartable.
            // Selection itself depends on PreparationStatus, and the list never needs to load item rows.
            + "WHEN CHARINDEX(N'گروه مالیاتی',P.PreparationError)>0 THEN N'MissingTaxGroup' "
            + "WHEN CHARINDEX(N'شناسهٔ مالیاتی کالا',P.PreparationError)>0 THEN N'MissingCommodityId' ELSE N'Validation' END AS SelectionIssueCode" + source
            + " INNER JOIN dbo.TaxpayerInvoiceHeader P ON P.InvoiceId=V.InvoiceId" + where + textCondition
            + " ORDER BY V.InvoiceDate DESC,V.fID DESC,V.InvoiceId OFFSET @start ROWS FETCH NEXT @length ROWS ONLY;";
        using var reader = await command.ExecuteReaderAsync(ct);
        await reader.ReadAsync(ct); var total = reader.GetInt64(0);
        await reader.NextResultAsync(ct); await reader.ReadAsync(ct); var filtered = reader.GetInt64(0);
        await reader.NextResultAsync(ct);
        var rows = new List<GeneralInvoiceHeaderViewModel>(length);
        T? Value<T>(string name) where T : struct => reader[name] is DBNull ? null : (T)reader[name];
        string? Text(string name) => reader[name] as string;
        while (await reader.ReadAsync(ct)) rows.Add(new GeneralInvoiceHeaderViewModel
        {
            fID = (long)reader["fID"], InvoiceId = ((Guid)reader["InvoiceId"]).ToString(),
            InvoiceNumberSt = Text("InvoiceNumberSt"), StoreID = Value<int>("StoreID"),
            BookerWorkstationID = Value<int>("BookerWorkstationID"), StoreName = Text("StoreName"),
            CustomerName = Text("CustomerName"), InvoiceDate = Value<DateTime>("InvoiceDate"),
            CreateDate = Value<DateTime>("CreateDate") ?? default, InvoiceDescription = Text("InvoiceDescription"),
            TotalPrice = Value<decimal>("TotalPrice") ?? 0, TotalDiscount = Value<decimal>("TotalDiscount") ?? 0,
            TotalTax = Value<decimal>("TotalTax") ?? 0, NetPrice = Value<decimal>("NetPrice") ?? 0,
            fSendState = Value<int>("fSendState"), fListOfErrorCode = Text("fListOfErrorCode"),
            fListOfErrorCaption = Text("fListOfErrorCaption"), fTaxHistoryReferenceNumber = Text("fTaxHistoryReferenceNumber"),
            fLastSendDate = Value<DateTime>("fLastSendDate"), fTaxID = Text("fTaxID"),
            PreparationStatus = Text("PreparationStatus"),
            SelectionIssueCode = Text("SelectionIssueCode"),
            CanSelectForSend = string.Equals(Text("PreparationStatus"), "Ready", StringComparison.OrdinalIgnoreCase),
            SelectionBlockedReason = string.Equals(Text("PreparationStatus"), "Ready", StringComparison.OrdinalIgnoreCase)
                ? null : Text("PreparationError") ?? "صورتحساب آمادهٔ ارسال نیست."
        });
        return new Page(total, filtered, rows);
    }
}
