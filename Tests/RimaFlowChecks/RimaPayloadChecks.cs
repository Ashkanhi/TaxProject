using System.Reflection;
using System.Text.Json;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.Models.SharedDTO;

internal static class RimaPayloadChecks
{
    public static async Task RunAsync()
    {
        FixtureLogging.Install();
        BMain.SrvInfo = new DTOServerInfo
        {
            ServiceType = "RimaCalculate", MEMORY_ID = "A1119R", TINS = "12345678901",
            SBC = "0042", RIMA_V0_API_KEY = "fake-payload-key", API_URL = "https://fixture.invalid/v0/"
        };
        BMain._hubContext = new CapturedHub();
        var context = DispatchProxy.Create<IContext, InvoiceFixture>();
        var fixture = (InvoiceFixture)context;
        var service = new RimaServiceCalculateMethod(context);
        var serialize = typeof(RimaServiceCalculateMethod).GetMethod("GetSerializedInvoiceAsync", BindingFlags.NonPublic | BindingFlags.Instance)!;
        var buyerFields = new[] { "tob", "bid", "tinb", "bpc", "bbc", "bpn" };
        var checks = 0;
        void Check(bool valid, string description)
        {
            if (!valid) throw new Exception(description);
            checks++;
            Console.WriteLine("PASS: " + description);
        }
        async Task<JsonElement> Payload(int type, int pattern, bool populatedBuyer = true, int settlement = 1)
        {
            var id = Guid.NewGuid();
            fixture.Numbers[id] = 12345;
            fixture.ConfigureHeader = header =>
            {
                header.Inty = type;
                header.Inp = pattern;
                header.Setm = settlement;
                header.Tob = 1;
                header.Bid = populatedBuyer ? "1111111111" : "";
                header.Tinb = populatedBuyer ? "22222222222" : "";
                header.Bpc = populatedBuyer ? "3333333333" : "";
                header.Bbc = populatedBuyer ? "0042" : "";
                header.Bpn = populatedBuyer ? "4444444444" : "";
            };
            var request = new DTOInvoiceLimitParameter { InvoiceID = id.ToString(), StoreID = 1, BookerWorkstationID = 1, Status = 1 };
            var json = await (Task<string>)serialize.Invoke(service, [request, false, null, "payload-check"])!;
            Check(!string.IsNullOrEmpty(json), "Production invoice builder creates the test payload");
            using var document = JsonDocument.Parse(json);
            return document.RootElement.Clone();
        }

        var retail = await Payload(2, 1);
        var retailHeader = retail.GetProperty("header");
        Check(buyerFields.All(field => !retailHeader.TryGetProperty(field, out _)),
            "V0 type-2 standard sales omit all six buyer fields even when the source contains values");
        Check(retailHeader.GetProperty("inty").GetInt32() == 2 && retailHeader.GetProperty("inp").GetInt32() == 1,
            "Omitting buyer data does not reclassify the invoice type or pattern");
        Check(retailHeader.GetProperty("cap").GetInt64() == 1000 &&
            retail.GetProperty("payments")[0].GetProperty("pv").GetInt64() == 1100 &&
            retailHeader.GetProperty("sbc").GetString() == "0042",
            "Buyer omission preserves V0 cash amounts and seller branch code");
        var blankBuyer = await Payload(2, 1, populatedBuyer: false);
        Check(buyerFields.All(field => !blankBuyer.GetProperty("header").TryGetProperty(field, out _)),
            "A default buyer type and empty buyer strings are omitted as well");
        var nonCash = await Payload(2, 1, settlement: 2);
        Check(buyerFields.All(field => !nonCash.GetProperty("header").TryGetProperty(field, out _)),
            "Buyer omission is based on invoice type and pattern, not the cash-payment branch");
        var business = (await Payload(1, 1)).GetProperty("header");
        Check(business.GetProperty("tob").GetInt32() == 1 &&
            business.GetProperty("bid").GetString() == "1111111111" &&
            business.GetProperty("tinb").GetString() == "22222222222" &&
            business.GetProperty("bpc").GetString() == "3333333333" &&
            business.GetProperty("bbc").GetString() == "0042" &&
            business.GetProperty("bpn").GetString() == "4444444444",
            "V0 type-1 sales preserve buyer identifiers, postal code and buyer branch separately");
        var otherPattern = (await Payload(2, 8)).GetProperty("header");
        Check(buyerFields.All(field => otherPattern.TryGetProperty(field, out _)),
            "The standard-sales fix does not change payloads for other patterns");
        BMain.SrvInfo.RIMA_V0_API_KEY = "";
        var legacy = (await Payload(2, 1)).GetProperty("header");
        Check(buyerFields.All(field => legacy.TryGetProperty(field, out _)) &&
            legacy.GetProperty("tins").GetString() == "12345678901" &&
            legacy.GetProperty("bpc").GetString() == "0042",
            "Legacy Rima payloads preserve their existing field mappings");
        Console.WriteLine($"All {checks} Rima payload checks passed. No database or API requests.");
    }
}
