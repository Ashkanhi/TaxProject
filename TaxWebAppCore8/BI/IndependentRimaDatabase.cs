using System.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.BI;

public static class IndependentRimaDatabase
{
    public const string DefaultDatabaseName = "Taxpayers_ِDB";

    // The normal application keeps its settings connection. Only this service's invoice connection changes.
    public static string SelectedConnection(string primaryConnection, IConfiguration configuration, string? salesDatabaseName = null)
    {
        var configured = configuration.GetConnectionString("IndependentTaxpayers");
        if (!string.IsNullOrWhiteSpace(configured)) return Parse(configured, "IndependentTaxpayers").ConnectionString;
        var target = Parse(primaryConnection, "TaxConfiguration");
        if (!string.IsNullOrWhiteSpace(salesDatabaseName) &&
            !string.Equals(target.InitialCatalog, salesDatabaseName, StringComparison.OrdinalIgnoreCase))
            return target.ConnectionString;
        // Preserve installations already configured with separate taxpayers and Sales connections.
        var sales = configuration.GetConnectionString("Sales");
        if (!string.IsNullOrWhiteSpace(sales))
        {
            var source = Parse(sales, "Sales");
            if (!string.Equals(target.InitialCatalog, source.InitialCatalog, StringComparison.OrdinalIgnoreCase) ||
                !string.Equals(target.DataSource, source.DataSource, StringComparison.OrdinalIgnoreCase))
                return target.ConnectionString;
        }
        target.InitialCatalog = DefaultDatabaseName;
        return target.ConnectionString;
    }

    public static void ConfigureSelectedService(DTOServerInfo customer, IConfiguration configuration)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType)) return;
        var primary = customer.DBConn;
        var target = SelectedConnection(primary, configuration, customer.SalesDatabaseName);
        var sales = configuration.GetConnectionString("Sales");
        var source = Parse(string.IsNullOrWhiteSpace(sales) ? primary : sales, "Sales");
        if (!string.IsNullOrWhiteSpace(customer.SalesDatabaseName))
        {
            if (!CustomerSettingsStore.IsValidSalesDatabaseName(customer.SalesDatabaseName))
                throw new InvalidOperationException("نام دیتابیس باران در تنظیمات معتبر نیست.");
            source.InitialCatalog = customer.SalesDatabaseName;
        }
        ValidateConnections(target, source.ConnectionString);
        customer.SetDatabaseConnection(target);
        customer.SetSalesDatabaseConnection(source.ConnectionString);
    }

    public static void Configure(DTOServerInfo customer, IConfiguration configuration)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType)) return;
        var sales = configuration.GetConnectionString("Sales");
        if (!string.IsNullOrWhiteSpace(customer.SalesDatabaseName))
        {
            if (!CustomerSettingsStore.IsValidSalesDatabaseName(customer.SalesDatabaseName))
                throw new InvalidOperationException("نام دیتابیس باران در تنظیمات معتبر نیست.");
            var source = Parse(string.IsNullOrWhiteSpace(sales) ? customer.DBConn : sales, "Sales");
            source.InitialCatalog = customer.SalesDatabaseName;
            sales = source.ConnectionString;
        }
        if (string.IsNullOrWhiteSpace(sales))
            throw new InvalidOperationException("IndependentRimaCalculate requires ConnectionStrings:Sales for the sales database and ConnectionStrings:TaxConfiguration for the separate taxpayers database.");
        ValidateConnections(customer.DBConn, sales);
        customer.SetSalesDatabaseConnection(sales);
    }

    public static void ValidateConnections(string taxpayers, string sales)
    {
        var target = Parse(taxpayers, "TaxConfiguration");
        var source = Parse(sales, "Sales");
        if (string.Equals(target.DataSource.Trim(), source.DataSource.Trim(), StringComparison.OrdinalIgnoreCase) &&
            string.Equals(target.InitialCatalog, source.InitialCatalog, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("IndependentRimaCalculate requires two different databases; the taxpayers connection cannot point to the sales database.");
    }

    private static SqlConnectionStringBuilder Parse(string connectionString, string name)
    {
        SqlConnectionStringBuilder builder;
        try { builder = new SqlConnectionStringBuilder(connectionString); }
        catch (ArgumentException) { throw new InvalidOperationException($"ConnectionStrings:{name} is not a valid SQL Server connection string."); }
        if (string.IsNullOrWhiteSpace(builder.DataSource) || string.IsNullOrWhiteSpace(builder.InitialCatalog) || builder.ConnectTimeout == 0)
            throw new InvalidOperationException($"ConnectionStrings:{name} must specify Server, Database and a finite connection timeout.");
        if (builder.InitialCatalog.Trim().ToLowerInvariant() is "master" or "model" or "msdb" or "tempdb")
            throw new InvalidOperationException($"ConnectionStrings:{name} cannot use a system database.");
        return builder;
    }

    // Read-only checks: never create sales objects or rewrite the existing views.
    public static void ValidateLayout(DTOServerInfo customer)
    {
        if (!ServiceTypes.IsIndependentRimaCalculate(customer.ServiceType)) return;
        ValidateConnections(customer.DBConn, customer.SalesDBConn);
        using var target = new SqlConnection(customer.DBConn);
        using var source = new SqlConnection(customer.SalesDBConn);
        target.Open();
        source.Open();
        static (string Server, string Database) Identity(SqlConnection connection)
        {
            using var command = new SqlCommand("SELECT CONVERT(nvarchar(128),SERVERPROPERTY('ServerName')),DB_NAME();", connection);
            using var reader = command.ExecuteReader();
            reader.Read();
            return (reader.GetString(0), reader.GetString(1));
        }
        var targetIdentity = Identity(target);
        var sourceIdentity = Identity(source);
        if (!string.Equals(targetIdentity.Server, sourceIdentity.Server, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("The prepared IndependentRimaCalculate SQL modules require the sales and taxpayers databases on the same SQL Server instance.");
        if (string.Equals(targetIdentity.Database, sourceIdentity.Database, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("The taxpayers and sales connections resolve to the same database.");
        using (var guard = new SqlCommand("""
            IF EXISTS (SELECT 1 FROM sys.tables WHERE name IN (N'SaleInvoice',N'StockDocument',N'Item',N'Store'))
                THROW 51000,'The taxpayers connection points to a sales database.',1;
            IF OBJECT_ID(N'dbo.TaxConfiguration',N'U') IS NULL
                OR OBJECT_ID(N'dbo.TaxHistory',N'U') IS NULL
                OR OBJECT_ID(N'dbo.TaxpayerInvoiceHeader',N'U') IS NULL
                OR OBJECT_ID(N'dbo.TaxpayerInvoiceDetail',N'U') IS NULL
                OR OBJECT_ID(N'dbo.tTaxHistoryStateParallel',N'U') IS NULL
                OR OBJECT_ID(N'dbo.tSendInvoiceTaxTissLog',N'U') IS NULL
                OR OBJECT_ID(N'dbo.tErrorsOfLog',N'U') IS NULL
                OR OBJECT_ID(N'dbo.vw_TaxGovermentInvoiceHeaderForShow',N'V') IS NULL
                OR OBJECT_ID(N'dbo.vwTaxHistory',N'V') IS NULL
                OR OBJECT_ID(N'dbo.Usp_IndependentRima_ReadPreparedInvoice',N'P') IS NULL
                OR OBJECT_ID(N'dbo.TaxGovermentSaveInvoiceInsert',N'P') IS NULL
                OR OBJECT_ID(N'dbo.TaxGovermentSaveInvoiceLogInsert',N'P') IS NULL
                OR OBJECT_ID(N'dbo.TaxGovermentInvoiceFinalInsertUpdate',N'P') IS NULL
                THROW 51000,'Install the IndependentRimaCalculate taxpayers tables, views and procedures before enabling the service.',1;
            SELECT TOP(0) * FROM dbo.vw_TaxGovermentInvoiceHeaderForShow;
            """, target)) guard.ExecuteNonQuery();
        using var dependencies = new SqlCommand("""
            SELECT DISTINCT referenced_database_name
            FROM sys.sql_expression_dependencies
            WHERE referenced_database_name IS NOT NULL;
            """, target);
        using var references = dependencies.ExecuteReader();
        while (references.Read())
            if (!string.Equals(references.GetString(0), sourceIdentity.Database, StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(references.GetString(0), targetIdentity.Database, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("The taxpayers SQL modules reference a different sales database than ConnectionStrings:Sales. Install modules for the configured sales database.");
    }
}
