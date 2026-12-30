using System.Data.SqlClient;
using System.Text.Json;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using TaxCollectData.Library.Algorithms;
using TaxCollectData.Library.Providers;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxWebAppCore8.BI;
using TaxWebAppCore8.Controllers;
using TaxWebAppCore8.Models.DBContextMedels;

internal static class RimaCancellationChecks
{
    public static async Task RunAsync(string connectionString, InvoiceFixture fixture, RimaServiceCalculateMethod service,
        Action<string> mode, Dictionary<Guid, string> statuses, Func<int> requestCount,
        Func<long, JsonElement> sentPayload, string address, Action<bool, string> check)
    {
        object? Sql(string sql)
        {
            using var connection = new SqlConnection(connectionString);
            connection.Open();
            using var command = new SqlCommand(sql, connection);
            return command.ExecuteScalar();
        }
        JsonElement Json(IActionResult action)
        {
            var result = (JsonResult)action;
            return JsonSerializer.SerializeToElement(result.Value, (JsonSerializerOptions?)result.SerializerSettings);
        }
        var id = Guid.NewGuid();
        var originalTracking = Guid.NewGuid();
        var taxId = new TaxIdProvider(new VerhoeffAlgorithm()).GenerateTaxId("A1119R", 12345, DateTime.Today);
        fixture.Numbers[id] = 12345;
        fixture.ConfigureHeader = null;
        Sql($"""
            CREATE TABLE dbo.CancellationSaleFixture (State int NOT NULL);
            INSERT dbo.CancellationSaleFixture VALUES(4);
            INSERT dbo.tTaxHistoryStateParallel(fInvoiceID,fLastSendDate,fSendState,fTaxID,ReferenceNumber,fListOfErrorCaption,fListOfErrorCode)
            VALUES('{id:D}',GETDATE(),4,N'{taxId}',N'{originalTracking:D}',N'original accepted',N'SUCCESS');
            """);
        Sql($"""
            ALTER VIEW dbo.vw_TaxGovermentInvoiceHeaderForShow AS
            SELECT CAST(N'Fixture store' AS nvarchar(50)) AS StoreName,
                CAST(N'Fixture buyer' AS nvarchar(152)) AS CustomerName,
                CAST(N'12345' AS nvarchar(50)) AS InvoiceNumberSt,
                CAST(1000 AS decimal(18,2)) AS TotalPrice,CAST(0 AS decimal(18,2)) AS TotalDiscount,
                CAST(100 AS decimal(18,2)) AS TotalTax,CAST(1100 AS decimal(18,2)) AS NetPrice,
                GETDATE() AS CreateDate,CAST(N'Fixture' AS nvarchar(100)) AS InvoiceDescription,
                CAST(1 AS int) AS StoreID,State AS fSendState,
                CAST(N'' AS nvarchar(max)) AS fListOfErrorCode,CAST(N'' AS nvarchar(max)) AS fListOfErrorCaption,
                CAST(N'{originalTracking:D}' AS nvarchar(100)) AS fTaxHistoryReferenceNumber,
                GETDATE() AS fLastSendDate,CAST(999999 AS bigint) AS fID,CAST(1 AS int) AS BookerWorkstationID,
                CAST(N'{taxId}' AS nvarchar(100)) AS fTaxID,GETDATE() AS InvoiceDate,
                CAST('{id:D}' AS uniqueidentifier) AS InvoiceId FROM dbo.CancellationSaleFixture;
            """);
        DatabaseStartupInitializer.EnsureRequiredObjects(connectionString, "RimaCalculate");
        DatabaseStartupInitializer.EnsureRequiredObjects(connectionString, "RimaCalculate");
        var store = new RimaCancellationStore(connectionString, "A1119R");
        var reservations = await Task.WhenAll(Enumerable.Range(0, 6).Select(_ => store.ReserveAsync(id, taxId)));
        check(reservations.Count(row => row != null) == 1, "SQL reservation blocks concurrent cancellation attempts across callers");
        var reserved = reservations.Single(row => row != null)!;
        check(await new RimaCancellationStore(connectionString, "OTHER").GetAsync(reserved.Id) == null,
            "Cancellation history is scoped to the active memory ID");
        await store.RecordAsync(reserved.Id, "Send", "PreparationFailed", "fixture failed before HTTP");
        var controller = new RimaCancellationController(NullLogger<RimaCancellationController>.Instance);
        var request = new RimaCancellationController.CancelRequest(id, taxId);
        using var browser = new HttpClient(new HttpClientHandler { UseCookies = true }) { BaseAddress = new Uri(address) };
        var page = await browser.GetAsync("/RimaCancellation/Index");
        var html = await page.Content.ReadAsStringAsync();
        check(page.IsSuccessStatusCode && html.Contains("rimaCancellationPage") && html.Contains("menu-rima-cancellation"),
            "Real MVC renders the cancellation page and sidebar menu");
        var missingToken = await browser.PostAsJsonAsync("/RimaCancellation/Send", request);
        check(missingToken.StatusCode == System.Net.HttpStatusCode.BadRequest,
            "Real HTTP cancellation POST rejects a missing antiforgery token");
        var token = System.Text.RegularExpressions.Regex.Match(html,
            "name=\"__RequestVerificationToken\"[^>]*value=\"([^\"]+)\"").Groups[1].Value;
        check(!string.IsNullOrEmpty(token), "Rendered page includes the antiforgery token");
        browser.DefaultRequestHeaders.Add("RequestVerificationToken", System.Net.WebUtility.HtmlDecode(token));
        var emptyPost = await browser.PostAsJsonAsync("/RimaCancellation/Send", request with { InvoiceId = Guid.Empty });
        check(emptyPost.StatusCode == System.Net.HttpStatusCode.BadRequest,
            "Real HTTP cancellation POST validates the invoice after accepting the token");
        var forgedPost = await browser.PostAsJsonAsync("/RimaCancellation/Send", request with { OriginalTaxId = new string('A', 22) });
        check(forgedPost.StatusCode == System.Net.HttpStatusCode.Conflict,
            "Valid antiforgery token reaches the server's authoritative reference check");
        check(await controller.Send(request with { InvoiceId = Guid.Empty }) is BadRequestObjectResult,
            "Cancellation rejects invalid invoice identifiers");
        check(await controller.Send(request with { OriginalTaxId = new string('A', 22) }) is ConflictObjectResult,
            "Cancellation rejects a forged original tax reference");
        Sql("UPDATE dbo.CancellationSaleFixture SET State=2");
        check(await controller.Send(request) is ConflictObjectResult, "Pending original invoices cannot be cancelled");
        Sql("UPDATE dbo.CancellationSaleFixture SET State=4");
        var date = new MD.PersianDateTime.PersianDateTime(DateTime.Today).ToShortDateString();
        check(Json(await controller.Candidates(date, date, -1, null)).GetProperty("data").GetArrayLength() == 1,
            "Cancellation page lists approved invoices from the shared sales view");
        check(Json(await controller.Candidates(date, date, 999, null)).GetProperty("data").GetArrayLength() == 0,
            "Cancellation candidate store filter applies on the server");
        var before = requestCount();
        var originalWrites = fixture.Writes.Count;
        mode("success");
        var sent = await Task.WhenAll(Enumerable.Range(0, 4).Select(_ => controller.Send(request)));
        check(sent.Count(result => result is JsonResult) == 1 && requestCount() == before + 1,
            "Only one HTTP send occurs for concurrent single-invoice cancellations");
        var attempt = (await store.ListAsync(id)).First();
        check(attempt.State == "Pending" && attempt.TrackingId.HasValue,
            "Accepted cancellation receipt remains pending until final inquiry");
        var payload = sentPayload(attempt.Serial);
        var header = payload.GetProperty("header");
        check(header.GetProperty("ins").GetInt32() == 3 && header.GetProperty("irtaxid").GetString() == taxId
            && header.GetProperty("taxid").GetString() != taxId
            && header.GetProperty("inno").GetString() == attempt.Serial.ToString(),
            "Actual cancellation payload uses subject 3, original tax ID, and a distinct durable serial/tax ID");
        check(header.GetProperty("sbc").GetString() == "0042" && !header.TryGetProperty("tins", out _)
            && payload.GetProperty("body")[0].GetProperty("prdis").GetInt64() == 1000,
            "Cancellation keeps the existing V0 branch and pattern/body mapping");
        var events = await store.EventsAsync(attempt.Id);
        check(events.Count == 2 && events.Last().ResponseJson != null,
            "Reservation and upstream send response are durably recorded as separate events");
        check(Json(await controller.Candidates(date, date, -1, null)).GetProperty("data")[0].GetProperty("canCancel").GetBoolean() == false,
            "Candidate list disables cancellation while an attempt is pending");
        statuses[attempt.TrackingId!.Value] = "RIMA_IN_QUEUE";
        await controller.Inquire(attempt.Id);
        check((await store.GetAsync(attempt.Id))!.State == "Pending", "Queue status is not treated as final cancellation approval");
        mode("badjson");
        await controller.Inquire(attempt.Id);
        check((await store.GetAsync(attempt.Id)) is { State: "Unknown", TrackingId: not null },
            "Malformed inquiry preserves the receipt and allows inquiry again");
        mode("omitted"); statuses.Clear();
        await controller.Inquire(attempt.Id);
        check((await store.GetAsync(attempt.Id))!.State == "Unknown", "Missing inquiry reference cannot approve cancellation");
        mode("success"); statuses[attempt.TrackingId.Value] = "ORG_FAILED";
        await controller.Inquire(attempt.Id);
        check((await store.GetAsync(attempt.Id))!.State == "Rejected", "Final rejection is recorded separately from original invoice approval");
        await controller.Send(request);
        var retry = (await store.ListAsync(id)).First();
        check(retry.Id != attempt.Id && retry.Serial != attempt.Serial && retry.TrackingId != attempt.TrackingId,
            "Retry after explicit rejection creates a new attempt/serial without erasing previous history");
        statuses[retry.TrackingId!.Value] = "SUCCESS";
        await controller.Inquire(retry.Id);
        before = requestCount();
        check((await store.GetAsync(retry.Id))!.State == "Accepted"
            && await controller.Send(request) is ConflictObjectResult
            && await controller.Inquire(retry.Id) is ConflictObjectResult && requestCount() == before,
            "Final cancellation approval blocks repeat sends and repeat final inquiries");
        await store.RecordAsync(retry.Id, "Inquiry", "Pending", "stale pending response");
        check((await store.GetAsync(retry.Id))!.State == "Accepted", "Late pending response cannot regress a final cancellation state");
        check(fixture.Writes.Count == originalWrites
            && Convert.ToInt32(Sql($"SELECT fSendState FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{id:D}'")) == 4
            && (string?)Sql($"SELECT ReferenceNumber FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{id:D}'") == originalTracking.ToString(),
            "Cancellation send/inquiry never modifies the original invoice status, receipt or ordinary history");
        check(Json(await controller.History(id)).GetProperty("data").GetArrayLength() == 3,
            "History includes preparation failures and all successful/rejected attempts");
        BMain.SrvInfo.ServiceType = "Omid";
        check(controller.Index() is NotFoundResult && await controller.Send(request) is NotFoundResult
            && await controller.History(id) is NotFoundResult && await controller.Inquire(retry.Id) is NotFoundResult,
            "All cancellation routes are unavailable outside RimaCalculate");
        BMain.SrvInfo.ServiceType = "RimaCalculate";
        // Exercise ambiguous sends and explicit API rejections with additional references, using the same view fixture.
        Sql("UPDATE dbo.RimaInvoiceCancellation SET BlocksDuplicate=0 WHERE State='Accepted'");
        mode("badjson");
        await controller.Send(request);
        var ambiguous = (await store.ListAsync(id)).First();
        before = requestCount();
        check(ambiguous.State == "Unknown" && ambiguous.TrackingId == null
            && await controller.Send(request) is ConflictObjectResult && requestCount() == before,
            "Ambiguous send response blocks retry instead of sending a duplicate cancellation");
        // Only fixture cleanup releases the ambiguity; production has no automatic unlock endpoint.
        Sql($"UPDATE dbo.RimaInvoiceCancellation SET BlocksDuplicate=0 WHERE Id='{ambiguous.Id:D}'");
        mode("rejectall");
        await controller.Send(request);
        check((await store.ListAsync(id)).First().State == "Rejected", "Explicit API rejection is persisted and permits a corrected future attempt");
        mode("success");
    }
}
