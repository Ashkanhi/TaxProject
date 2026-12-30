using System.Data.SqlClient;
using System.Text.Json;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging.Abstractions;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI.Omid;
using TaxWebAppCore8.Controllers;
using TaxWebAppCore8.Models.DBContextMedels;
using TaxWebAppCore8.Models.SharedDTO;

internal static class RimaIsolationChecks
{
    public static async Task RunAsync(string connectionString, DBBridge bridge, InvoiceFixture fixture,
        IWebHostEnvironment environment, Action<bool, string> check)
    {
        void Sql(string sql)
        {
            using var connection = new SqlConnection(connectionString);
            connection.Open();
            using var command = new SqlCommand(sql, connection);
            command.ExecuteNonQuery();
        }
        JsonElement Json(IActionResult result) => JsonSerializer.SerializeToElement(((JsonResult)result).Value);

        var rimaServices = new ServiceCollection();
        rimaServices.AddOmidInquiryProcessing(new DTOServerInfo { ServiceType = " RIMACALCULATE " });
        check(!rimaServices.Any(descriptor => descriptor.ServiceType == typeof(OmidInquiryQueue)
            || descriptor.ImplementationType == typeof(OmidInquiryWorker)),
            "Rima does not register Omid's background worker or queue");
        var omidServices = new ServiceCollection();
        omidServices.AddOmidInquiryProcessing(new DTOServerInfo { ServiceType = " oMiD " });
        check(omidServices.Any(descriptor => descriptor.ServiceType == typeof(OmidInquiryQueue)) &&
            omidServices.Any(descriptor => descriptor.ServiceType == typeof(IHostedService)
                && descriptor.ImplementationType == typeof(OmidInquiryWorker)),
            "Omid keeps its background inquiry processing");

        // A shared sales-view fixture; no Omid schema or credentials are installed.
        var invoiceId = Guid.NewGuid();
        var reference = Guid.NewGuid();
        Sql($"""
            CREATE VIEW dbo.vw_TaxGovermentInvoiceHeaderForShow AS
            SELECT CAST(N'Fixture store' AS nvarchar(50)) AS StoreName,
                   CAST(N'Fixture customer' AS nvarchar(152)) AS CustomerName,
                   CAST(N'1-1-12345' AS nvarchar(50)) AS InvoiceNumberSt,
                   CAST(1000 AS decimal(18,2)) AS TotalPrice,
                   CAST(0 AS decimal(18,2)) AS TotalDiscount,
                   CAST(100 AS decimal(18,2)) AS TotalTax,
                   CAST(1100 AS decimal(18,2)) AS NetPrice,
                   CAST(GETDATE() AS date) AS CreateDate,
                   CAST(N'Fixture invoice' AS nvarchar(100)) AS InvoiceDescription,
                   CAST(1 AS int) AS StoreID, CAST(2 AS int) AS fSendState,
                   CAST(N'' AS nvarchar(max)) AS fListOfErrorCode,
                   CAST(N'' AS nvarchar(max)) AS fListOfErrorCaption,
                   CAST(N'{reference:D}' AS nvarchar(100)) AS fTaxHistoryReferenceNumber,
                   GETDATE() AS fLastSendDate, CAST(1 AS bigint) AS fID,
                   CAST(1 AS int) AS BookerWorkstationID,
                   CAST(N'FIXTURE-TAX-ID' AS nvarchar(100)) AS fTaxID,
                   GETDATE() AS InvoiceDate,
                   CAST('{invoiceId:D}' AS uniqueidentifier) AS InvoiceId;
            """);
        fixture.ReadStore = bridge;
        var oldWebRoot = environment.WebRootPath;
        var temporaryWebRoot = Path.Combine(Path.GetTempPath(), "Codex_RimaReports_" + Guid.NewGuid().ToString("N"));
        environment.WebRootPath = temporaryWebRoot;
        try
        {
            DatabaseStartupInitializer.EnsureRequiredObjects(connectionString, " RIMACALCULATE ");
            var controller = new SendInvoiceController(environment)
                { ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() } };
            var filter = new SearchParameters { DateFrom = DateTime.Today, DateTo = DateTime.Today, StorID = -1 };
            var list = Json(await controller.GetAllInvoice(filter));
            check(list.GetProperty("success").GetBoolean() && list.GetProperty("Data").GetArrayLength() == 1,
                "Today's invoice list reads the shared SQL view without OmidInvoiceSubmission");
            check(Json(controller.GetStore()).GetProperty("success").GetBoolean(),
                "Rima store selection does not read Omid tables");
            var connection = Json(await controller.CheckConnection());
            check(connection.GetProperty("success").GetBoolean() && connection.GetProperty("Data").GetBoolean(),
                "Rima connection check uses the fake Rima API without Omid tables");
            var rima = new RimaCalculateController(NullLogger<RimaCalculateController>.Instance);
            check(Json(await rima.Summary(default)).GetProperty("Total").GetInt32() == 1,
                "Rima dashboard counts read shared invoice states");
            check(Json(await rima.StatusInvoices(2)).GetProperty("Rows").GetArrayLength() == 1,
                "Rima dashboard details read shared invoice states");
            var date = new MD.PersianDateTime.PersianDateTime(DateTime.Today).ToShortDateString();
            check(Json(await rima.GetTrackable(date, date, default)).GetProperty("data").GetArrayLength() == 1,
                "Rima trackable invoices read the shared SQL view directly");
            var inquiry = Json(await rima.InquirySelected([invoiceId], default));
            check(inquiry.GetProperty("success").GetBoolean() &&
                inquiry.GetProperty("data")[0].GetProperty("State").GetString() == "Accepted",
                "Rima portal inquiry persists results without any Omid table");
            foreach (var report in new Func<Task<ActionResult>>[] {
                () => controller.GetAllInvoiceInExcel(filter, "isolation-excel"),
                () => controller.GetAllInvoiceInExcelSummary(filter, "isolation-summary"),
                () => controller.GetAllInvoiceWithInqFromServerInExcel(filter, "isolation-inquiry-excel") })
            {
                var result = Json(await report());
                check(result.GetProperty("success").GetBoolean() &&
                    Directory.EnumerateFiles(Path.Combine(temporaryWebRoot, "Resources", "FilesData"), "*.xlsx").Any(),
                    "Rima Excel report completes without Omid tables");
            }
            var omidInquiry = new OmidInquiryController(NullLogger<OmidInquiryController>.Instance);
            check(await omidInquiry.GetTrackable(date, date, default) is NotFoundResult &&
                await omidInquiry.InquirySelected([invoiceId], default) is NotFoundResult &&
                await omidInquiry.InquiryStatuses([invoiceId], default) is NotFoundResult,
                "Omid inquiry routes reject Rima before accessing their stores or queue");
            check(await new OmidDashboardController(NullLogger<OmidDashboardController>.Instance).SummaryAsync(default) is NotFoundResult,
                "Omid dashboard cannot query private tables while Rima is active");
            var setup = new OmidSetupController(NullLogger<OmidSetupController>.Instance);
            check(await setup.CheckAsync(default) is NotFoundResult &&
                await setup.CreateAsync("OmidInvoiceSubmission", default) is NotFoundResult,
                "Omid setup cannot inspect or create private tables while Rima is active");
            var omidSend = new OmidSendInvoiceController(NullLogger<OmidSendInvoiceController>.Instance);
            check(await omidSend.SendSelectedInvoices([], default) is NotFoundResult &&
                await omidSend.SendInvoice(new DTOInvoiceLimitParameter(), default) is NotFoundResult &&
                await omidSend.GetStatus(invoiceId.ToString(), default) is NotFoundResult &&
                await omidSend.Inquiry(invoiceId.ToString(), default) is NotFoundResult,
                "Omid send, status and single-invoice inquiry routes reject Rima before database access");
        }
        finally
        {
            fixture.ReadStore = null;
            environment.WebRootPath = oldWebRoot;
            // Only remove this fixture's independently generated report directory.
            var resolved = Path.GetFullPath(temporaryWebRoot);
            if (Path.GetDirectoryName(resolved) != Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar)
                || !Path.GetFileName(resolved).StartsWith("Codex_RimaReports_", StringComparison.Ordinal))
                throw new InvalidOperationException("Unexpected report cleanup target");
            if (Directory.Exists(resolved)) Directory.Delete(resolved, recursive: true);
        }
    }
}
