using System.ComponentModel.DataAnnotations;
using TaxServiceAndApp.Models.SharedDTO;

namespace TaxWebAppCore8.Models;

// Optional filters for the independent endpoint; the shared legacy model is left unchanged.
public sealed class IndependentInvoicePageFilter
{
    [StringLength(30)] public string? DateFromStr { get; set; }
    [StringLength(30)] public string? DateToStr { get; set; }
    public Guid? InvoiceID { get; set; }
    [Range(-1, 4)] public int? Status { get; set; }
    public int? StorID { get; set; }
    public List<int>? StorIDs { get; set; }
    public int? ErrorTypeID { get; set; }

    public SearchParameters ToSearchParameters()
    {
        var result = new SearchParameters { InvoiceID = InvoiceID, Status = Status is null or -1 ? null : (byte)Status.Value, StorID = StorID, StorIDs = StorIDs, ErrorTypeID = ErrorTypeID };
        try
        {
            if (!string.IsNullOrWhiteSpace(DateFromStr)) result.DateFromStr = DateFromStr;
            if (!string.IsNullOrWhiteSpace(DateToStr)) result.DateToStr = DateToStr;
        }
        catch (Exception ex) when (ex is FormatException or ArgumentException)
        { throw new ArgumentException("تاریخ واردشده معتبر نیست."); }
        return result;
    }
}
