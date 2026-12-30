using Microsoft.AspNetCore.Mvc;

namespace TaxWebAppCore8.Controllers;

public sealed class TaxItemImportController : Controller
{
    [HttpGet]
    public IActionResult Index() => View();
}
