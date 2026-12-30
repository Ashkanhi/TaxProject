using System.Collections.Concurrent;
using System.Reflection;
using System.Text.Json;
using Microsoft.AspNetCore.SignalR;
using TaxCollectData.Library.Dto;
using TaxWebAppCore8.BI.MessagingService;
using TaxServiceAndApp.Models;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;
using TaxWebAppCore8.Models.SharedDTO;

public class InvoiceFixture : DispatchProxy
{
    public ConcurrentDictionary<Guid, int> Numbers { get; } = new();
    public ConcurrentBag<(string Method, object?[] Arguments)> Writes { get; } = new();
    public HashSet<Guid> InvalidItems { get; } = new();
    public Action<object?[]>? SaveInquiryLog { get; set; }
    public IContext? OperationalStore { get; set; }
    public IContext? ReadStore { get; set; }
    public Action<TaxInvoiceHeaderSysDTO>? ConfigureHeader { get; set; }

    protected override object? Invoke(MethodInfo? method, object?[]? args)
    {
        if (method!.Name == "GetAllInvoice" && ReadStore != null)
            return ReadStore.GetAllInvoice((SearchParameters)args![0]!);
        if (method.Name == "GetStore")
            return new List<DTOStore> { new() { StoreID = 1, Name = "Fixture store" } };
        if (method.Name == "GetAllTissInfoItemsFromDetailInfo")
            return new List<TaxServiceAndApp.Models.TISSDTO.DTO_UV_TissInfoForShow>();
        if (method!.Name == "GetLastInvoiceForSend")
        {
            var request = (DTOInvoiceLimitParameter)args![1]!;
            var invoice = new Invoice
            {
                Header = new TaxInvoiceHeaderSysDTO
                {
                    InvoiceId = request.InvoiceGuidID, Inno = Numbers[request.InvoiceGuidID].ToString(),
                    InvoiceDate = DateTime.UtcNow.Date.AddHours(8), Inty = 2, Inp = 1, Ins = 1,
                    Setm = 1, Tprdis = 1000, Tdis = 0, Tadis = 1000, Tvam = 100, Tbill = 1100, Cap = 1100
                },
                Rows = new List<BodyItemDto> { new() { sstid = InvalidItems.Contains(request.InvoiceGuidID) ? "" : "1234567890123",
                    sstt = "کالای آزمایشی", am = 1, fee = 1000, prdis = 1000, dis = 0, adis = 1000, vra = 10, vam = 100, tsstam = 1100 } }
            };
            ConfigureHeader?.Invoke(invoice.Header);
            return invoice;
        }
        if (method.Name is "CreateSaveInvoiceResult" or "TaxGovermentInvoiceFinalInsertUpdate" or "SaveInvoiceInquiryLog")
        {
            Writes.Add((method.Name, args!.ToArray()));
            if (method.Name == "SaveInvoiceInquiryLog") SaveInquiryLog?.Invoke(args!);
            else if (OperationalStore != null) method.Invoke(OperationalStore, args);
            return null;
        }
        if (method.Name == "LogErrorsAsync") return Task.CompletedTask;
        throw new InvalidOperationException("Unexpected context call: " + method.Name);
    }
}

public sealed class CapturedHub : IHubContext<RequestsHub>
{
    public ConcurrentBag<(string Group, string Event, JsonElement Data)> Events { get; } = new();
    public IHubClients Clients { get; }
    public IGroupManager Groups => throw new NotSupportedException();
    public CapturedHub()
    {
        Clients = DispatchProxy.Create<IHubClients, CapturedClients>();
        ((CapturedClients)Clients).Events = Events;
    }
}

public class CapturedClients : DispatchProxy
{
    public ConcurrentBag<(string Group, string Event, JsonElement Data)> Events { get; set; } = null!;
    protected override object Invoke(MethodInfo? method, object?[]? args)
    {
        if (method!.Name != "Group") throw new InvalidOperationException("Progress must target an operation group, never all clients.");
        return new CapturedClient((string)args![0]!, Events);
    }
}

public sealed class CapturedClient(string group, ConcurrentBag<(string Group, string Event, JsonElement Data)> events) : IClientProxy
{
    public Task SendCoreAsync(string method, object?[] args, CancellationToken cancellationToken = default)
    {
        events.Add((group, method, JsonSerializer.SerializeToElement(args[0])));
        return Task.CompletedTask;
    }
}

public sealed class FixtureSession : ISession
{
    private readonly Dictionary<string, byte[]> values = new();
    public bool IsAvailable => true;
    public string Id => "fixture-session";
    public IEnumerable<string> Keys => values.Keys;
    public void Clear() => values.Clear();
    public Task CommitAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;
    public Task LoadAsync(CancellationToken cancellationToken = default) => Task.CompletedTask;
    public void Remove(string key) => values.Remove(key);
    public void Set(string key, byte[] value) => values[key] = value;
    public bool TryGetValue(string key, out byte[] value) => values.TryGetValue(key, out value!);
}

internal static class FixtureLogging
{
    public static log4net.Appender.MemoryAppender Install()
    {
        // Avoid writing fixture invoices into the user's shared ProgramData logs.
        var repository = log4net.LogManager.CreateRepository("RimaFlowFixture");
        var memory = new log4net.Appender.MemoryAppender();
        log4net.Config.BasicConfigurator.Configure(repository, memory);
        var log = log4net.LogManager.GetLogger(repository.Name, "fixture");
        var loggerField = typeof(ClsTools.Logger.Log4NetLogger).GetField("_log", BindingFlags.NonPublic | BindingFlags.Instance)!;
        var loggers = (Dictionary<ClsTools.Logger.ModuleName, ClsTools.Logger.Log4NetLogger>)typeof(ClsTools.Logger.NPSLogger)
            .GetField("_loggers", BindingFlags.NonPublic | BindingFlags.Static)!.GetValue(null)!;
        foreach (var module in Enum.GetValues<ClsTools.Logger.ModuleName>())
        {
            var logger = (ClsTools.Logger.Log4NetLogger)System.Runtime.CompilerServices.RuntimeHelpers.GetUninitializedObject(typeof(ClsTools.Logger.Log4NetLogger));
            loggerField.SetValue(logger, log);
            loggers[module] = logger;
        }
        return memory;
    }
}
