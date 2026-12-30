using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using Newtonsoft.Json;
using OfficeOpenXml.FormulaParsing.Excel.Functions.Text;
//using Org.BouncyCastle.Ocsp;
using System;
using System.Collections.Generic;
using System.Data.Entity.Migrations;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.Json.Serialization.Metadata;
using System.Threading.Tasks;
using System.Web;
using TaxCollectData.Library.Dto;
using TaxCollectData.Library.Models;
using TaxServiceAndApp.BI;
using TaxServiceAndApp.Models.SharedDTO;
using TaxServiceAndApp.Models.TaxDTO;
using TaxWebAppCore8.Models.SharedDTO;
using TaxWebAppCore8.Models.SharedDTO.BaranDB;
using static ClsTools.NPSEnum;
using static NPSDTOModels.EnumsAndConsts.ClsEnums;
using static System.Runtime.InteropServices.JavaScript.JSType;
using JsonSerializer = System.Text.Json.JsonSerializer;
using System.Data;
using System.Data.Entity;
using System.Reflection;
using OfficeOpenXml.FormulaParsing.Excel.Functions.DateTime;
using TaxWebAppCore8.Models.Rima;
using TaxWebAppCore8.BI;
using TaxCollectData.Library.Algorithms;
using TaxCollectData.Library.Providers;
using Org.BouncyCastle.Crypto;
using OfficeOpenXml.FormulaParsing.Excel.Functions.Math;
using System.Threading;
using OfficeOpenXml.FormulaParsing.Excel.Functions.RefAndLookup;


namespace TaxServiceAndApp.Models
{
    public partial class RimaServiceCalculateMethod
    {
        private static bool NeedInit = true;
        private readonly IContext _context;
        private static ServerInformationModel ServerInformationModel;
        private static TokenModel TokenModel;
        #region singleTone
        private static RimaServiceCalculateMethod _tisServise = null;
        public static RimaServiceCalculateMethod getInstance(IContext context)
        {
            if (_tisServise == null)
                _tisServise = new RimaServiceCalculateMethod(context);
            return _tisServise;
        }

        public RimaServiceCalculateMethod(IContext context)
        {
            _context = context;
        }

        public async Task<bool> CheckConnectionAsync()
        {
            try
            {
                if (GetRimaApiKey() != null)
                {
                    using var client = CreateRimaHttpClient();
                    client.Timeout = TimeSpan.FromMinutes(5);
                    SetRimaAuthentication(client, null);
                    // An empty batch checks the existing send endpoint without creating an invoice.
                    using var content = new StringContent("[]", Encoding.UTF8, "application/json");
                    using var response = await client.PostAsync(BuildRimaApiUri("Invoice/Send"), content);
                    return response.IsSuccessStatusCode ||
                        response.StatusCode is HttpStatusCode.BadRequest or HttpStatusCode.UnprocessableEntity;
                }

                var result = await Login();
                if (result != null &&
                    result.status == ApplicantAuthenticationStatus.Success)
                    return true;
                else return false;
                //ServicePointManager.Expect100Continue = true;
                //ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls | SecurityProtocolType.Tls11
                //    | SecurityProtocolType.Tls12;
                //ServicePointManager.ServerCertificateValidationCallback += (sender, cert, chain, sslPolicyErrors) => true;

                //using (var client = new HttpClient())
                //{
                //    client.Timeout = new TimeSpan(0, 5, 0);
                //    client.BaseAddress = new Uri(BMain.SrvInfo.API_URL);

                //    client.DefaultRequestHeaders.Add("X-OrgId", BMain.SrvInfo.MEMORY_ID);  //New 

                //    client.DefaultRequestHeaders.Authorization = new System.Net.Http.Headers.
                //        AuthenticationHeaderValue("Bearer", BMain.SrvInfo.FILE_KEY_PRIVATE.Trim());

                //    List<string> refs = new List<string>();
                //    refs.Add("test");
                //    var jrefs = JsonSerializer.Serialize(refs);
                //    var content = new StringContent(jrefs.ToString(), Encoding.UTF8, "application/json");
                //    var res = await client.PostAsync(BMain.SrvInfo.API_URL + "/invoices/status",
                //        content);
                //    if (res != null)
                //    {
                //        var data = await res.Content.ReadAsStringAsync();

                //        List<InquiryByRef> retData = JsonConvert.DeserializeObject<List<InquiryByRef>>(data);

                //        return true;
                //    }
                //}
                //return false;

            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
                   LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
               + " ExecCommandToObject ::" + ex.Message + "::" + ex?.InnerException?.Message, ex);
                return false;
            }
        }
        public async Task<InvoiceInputModel> GetInvoice(DTOInvoiceLimitParameter invoice, bool isCancel = false)
        {
            try
            {

            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
   LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
+ "GetInvoice:InvoiceID" + invoice.InvoiceID);



            Invoice inv = _context.GetLastInvoiceForSend(
               (short)(isCancel == true ? 3 : 1), invoice, 2);

                try
                {
                    var options = new JsonSerializerOptions
                    {
                        WriteIndented = false,
                        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping
                    };

                    var data = JsonSerializer.Serialize(inv, options);

                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJson).
                              LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
                          + "Invoice inv :InvoiceID:" + invoice.InvoiceID + "::\r\n" + data);

                }
                catch
                {
                }
                if (inv == null)
                {
                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.JobSchedule).
                            LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
                        + "inv == null:InvoiceID:" + invoice.InvoiceID);

                    return null;
                }
            //invoiceId = inv.RimaHeader.InvoiceId.ToString();
            DateTime calcTissDocumentDate = inv.Header.InvoiceDate ?? DateTime.Now; // Replace with your actual date
            DateTime tissDocumentDate = calcTissDocumentDate.AddMinutes(-30);

            // Convert to Unix timestamp in milliseconds
            long unixTimestampMilliseconds = (long)(tissDocumentDate.Subtract(new DateTime(1970, 1, 1)).TotalSeconds * 1000);

            //Convert to string
            //Indatim = 1711196764000
            //1711150200000

            var date = inv.Header.InvoiceDate ?? DateTime.Now;
            var taxId = BTaxMain.CreateUniqeTaxID
                (long.Parse(inv.Header.Inno.Replace("-", "")),
                date);

            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
               .LogInfoMessage($"::TaxService::" +
                   $"CreateUniqeTaxID::taxId::" + taxId + "invoiceID::" + invoice.InvoiceID);
            TaxIdProvider taxIdProvider = new TaxIdProvider(new VerhoeffAlgorithm());
            string memoryId = BMain.SrvInfo.MEMORY_ID;
            DateTimeOffset now = new DateTimeOffset(inv.Header.InvoiceDate ?? DateTime.Now);
            taxId = taxIdProvider.GenerateTaxId(
            memoryId,
            long.Parse(inv.Header.Inno.Replace("-", "")),
            now.DateTime);


            long indatim = now.ToUnixTimeMilliseconds();

            invoice.TaxGuid = taxId;

            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
       .LogInfoMessage($"::TaxService::" +
           $"CreateUniqeTaxID::NewtaxId::" + taxId + "::indatim" + indatim + "::invoiceID::" + invoice.InvoiceID);

            var useV0 = GetRimaApiKey() != null;
            var header = new InvoiceHeaderInputModel()
            {
                taxid = taxId,
                indatim = indatim,// unixTimestampMilliseconds,//inv.RimaHeader.Indatim,
                indati2m = indatim,// unixTimestampMilliseconds,//inv.RimaHeader.Indatim,
                inty = inv.Header.Inty,
                inno = string.Format("{0:X}", inv.Header.Inno.Replace("-", "")).PadLeft(10, '0'),
                irtaxid =/* string.IsNullOrEmpty(inv.Header.Irtaxid) ? inv.Header.irtaxid :*/ inv.Header.Irtaxid,
                inp = inv.Header.Inp ?? 0,
                ins = inv.Header.Ins ?? 0,
                tins = BMain.SrvInfo.TINS,
                tob = inv.Header.Tob,
                bid = inv.Header.Bid,
                tinb = inv.Header.Tinb,
                 sbc = useV0 && !string.IsNullOrWhiteSpace(BMain.SrvInfo.SBC)
                     ? BMain.SrvInfo.SBC.Trim()
                     : inv.Header.Sbc,
                bpc = useV0 ? inv.Header.Bpc : inv.Header.Bbc,
                bbc = inv.Header.Bbc,
                ft = null,// inv.Header.Ft ?? 0,
                bpn = inv.Header.Bpn,
                scln = inv.Header.Scln,
                scc = inv.Header.Scc,
                crn = inv.Header.Crn,
                billid = inv.Header.Billid,
                tprdis = (long?)inv.Header.Tprdis ?? 0,
                tdis = (long?)inv.Header.Tdis ?? 0,
                tadis = (long?)inv.Header.Tadis ?? 0,
                tvam = (long?)inv.Header.Tvam ?? 0,
                todam = inv.Header.Todam == null ? 0 : (long?)inv.Header.Todam,
                tbill = (long?)inv.Header.Tbill ?? 0,
                setm = inv.Header.Setm ?? 0,
                cap = (long?)inv.Header.Cap ?? 0,
                insp = (long?)inv.Header.Insp ?? 0,
                tvop = (long?)inv.Header.Tvop ?? 0,
                tax17 = (long?)inv.Header.Tax17 ?? 0,
                cdcn = inv.Header.Cdcn,
                cdcd = null,// inv.Header.Cdcd??0,
                tonw = null,// inv.Header.Tonw??0,
                torv = null,//  (long?)inv.Header.Torv,
                tocv = null,//  inv.Header.Tocv,

            };
            if (useV0)
            {
                header.todam = (long?)inv.Header.Todam;
                header.insp = (long?)inv.Header.Insp;
                header.tvop = (long?)inv.Header.Tvop;
                header.tax17 = (long?)inv.Header.Tax17;
            }
            var isV0CashSale = useV0 && header.inp == 1 && header.inty == 2 && header.setm == 1;
            long? cashPayment = useV0 ? (long?)inv.Header.Cap : null;
            if (isV0CashSale)
            {
                // Type-2 cash sales report cap before VAT and payments at their VAT-inclusive amount.
                header.cap = header.tbill - header.tvam;
                cashPayment = (long?)inv.Header.Tbill;
            }
            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
         .LogInfoMessage($"::TaxService::" +
             $"header = new InvoiceHeaderInputModel()-Succes::NewtaxId::" + taxId + "::indatim" + indatim + "::invoiceID::" + invoice.InvoiceID);

                InvoicePaymentInputModel paymentDto = new InvoicePaymentInputModel()
            {
                 pmt = isV0CashSale ? 1 : 3,
                 pv = cashPayment,
                 // The source has no separate timestamp for the aggregate retail cash payment.
                 pdt = isV0CashSale && inv.Header.InvoiceDate.HasValue ? indatim : null
            };

            var invoiceDtoWrapper = new InvoiceInputModel()
            {
                header = header,
                payments = new List<InvoicePaymentInputModel> { paymentDto },
                body = inv.Rows
            };

            return invoiceDtoWrapper;

            }
            catch (Exception ex)
            {
                var logger = ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment);
                logger.LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}:: Error: {ex.Message}", ex);
                return null;
            }
        }
        private object GetGroupingInvoice(string invoiceId, bool isCancel)
        {
            List<TissInvoiceBodyDtoSysDTO> list = new List<TissInvoiceBodyDtoSysDTO>();
            try
            {

                var invs = _context.GetGroupOfInvoiceForSend((short)(isCancel == true ? 3 : 1),
                    invoiceId, true);

                if (invs == null)
                    return null;

                foreach (var inv in invs)
                {


                    inv.TissHeader.tins = BMain.SrvInfo.TINS;
                    var date = inv.TissHeader.TaxIdDate;


                    //PaymentDto pt = new PaymentDto() { Pmt = 3, Pv = 0 };
                    //var paymentDto = new
                    //    {
                    //    pmt = pt.Pmt,
                    //    acn = pt.Acn,
                    //    iinn = pt.Iinn,
                    //    pcn = pt.Pcn,
                    //    pdt = pt.Pdt,
                    //    pid = pt.Pid,
                    //    pv = pt.Pv,
                    //    trmn = pt.Trmn,
                    //    trn = pt.Trn


                    //    };

                    TissPaymentDto_H pt = new TissPaymentDto_H();
                    var paymentDto = new PaymentItemDto()
                    {
                        pmt = pt.Pmt,
                        acn = pt.Acn,
                        iinn = pt.Iinn,
                        pcn = pt.Pcn,
                        pdt = pt.Pdt,
                        pid = pt.Pid,
                        pv = pt.Pv,
                        trmn = pt.Trmn,
                        trn = pt.Trn

                    };
                    List<PaymentItemDto> payments = new List<PaymentItemDto>();
                    payments.Add(paymentDto);
                    var invoiceDto = new TissInvoiceBodyDtoSysDTO()
                    {
                        retry = true,
                        header = inv.TissHeader,
                        body = inv.TisRows,
                        payments = payments
                    };

                    list.Add(invoiceDto);
                }
            }
            catch (Exception ex)
            {

            }
            return list;
        }

        #endregion
        public async Task Init()
        {
            if (NeedInit)
            {

                NeedInit = false;
            }
        }

        private sealed class RimaConfigurationException : Exception
        {
            public RimaConfigurationException(string message) : base(message) { }
        }

        private static Uri BuildRimaApiUri(string relativePath = "")
        {
            var configuredUrl = BMain.SrvInfo?.API_URL?.Trim();
            if (string.IsNullOrWhiteSpace(configuredUrl))
                throw new RimaConfigurationException("آدرس سرویس ریما در تنظیمات وارد نشده است.");

            configuredUrl = configuredUrl.TrimEnd('/') + "/";
            if (!Uri.TryCreate(configuredUrl, UriKind.Absolute, out var baseUri) ||
                (baseUri.Scheme != Uri.UriSchemeHttp && baseUri.Scheme != Uri.UriSchemeHttps) ||
                string.IsNullOrWhiteSpace(baseUri.Host))
            {
                throw new RimaConfigurationException("آدرس سرویس ریما در تنظیمات معتبر نیست.");
            }

            if (string.IsNullOrWhiteSpace(relativePath))
                return baseUri;

            return new Uri(baseUri, relativePath.TrimStart('/'));
        }

        private static string? GetRimaApiKey()
        {
            var configuredKey = BMain.SrvInfo?.RIMA_V0_API_KEY;
            if (string.IsNullOrEmpty(configuredKey))
                return null;

            var apiKey = configuredKey.Trim();
            if (apiKey.Length == 0 || apiKey.Any(character => char.IsWhiteSpace(character) || char.IsControl(character)))
                throw new RimaConfigurationException("کلید API ریما در تنظیمات معتبر نیست.");

            return apiKey;
        }

        private static void SetRimaAuthentication(HttpClient client, string? bearerToken)
        {
            var apiKey = GetRimaApiKey();
            if (apiKey != null)
                client.DefaultRequestHeaders.Add("X-Api-Key", apiKey);
            else
                client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", bearerToken);
        }

        private static HttpClient CreateRimaHttpClient() =>
            new(new HttpClientHandler { AllowAutoRedirect = GetRimaApiKey() == null });

        private static string GetPersianRimaError(Exception exception, string operationTitle)
        {
            if (exception is RimaConfigurationException)
                return exception.Message;

            if (exception is UriFormatException ||
                exception.Message.Contains("Invalid URI", StringComparison.OrdinalIgnoreCase) ||
                exception.Message.Contains("hostname could not be parsed", StringComparison.OrdinalIgnoreCase))
            {
                return "آدرس سرویس ریما در تنظیمات معتبر نیست. لطفاً تنظیم API_URL بررسی شود.";
            }

            if (exception is TaskCanceledException)
                return $"زمان انتظار برای {operationTitle} در سرویس ریما به پایان رسید. لطفاً دوباره تلاش کنید.";

            if (exception is HttpRequestException)
                return $"ارتباط با سرویس ریما برای {operationTitle} برقرار نشد. لطفاً اتصال شبکه و دسترسی سرویس بررسی شود.";

            return $"در {operationTitle} خطای داخلی رخ داد. جزئیات فنی در گزارش سیستم ثبت شد.";
        }

        public async Task<bool> SignUp()
        {
            SignUpInputModel registerUserRequest = new SignUpInputModel()
            {

                password = BMain.SrvInfo.PASSWORD,
                username = BMain.SrvInfo.CertificateName,
                fiscalId = BMain.SrvInfo.MEMORY_ID,
                economicId = BMain.SrvInfo.TINS
            };

            var jregisterUserRequest = JsonSerializer.Serialize(registerUserRequest);


            ResultModel result = new ResultModel();
            try
            {
                // Combine the serialized invoice data into a JSON array string


                using (var client = new HttpClient())
                {
                    client.Timeout = new TimeSpan(0, 5, 0);
                    client.DefaultRequestHeaders.Add("X-orgid", BMain.SrvInfo.MEMORY_ID);

                    var content = new StringContent(jregisterUserRequest, Encoding.UTF8, "application/json");
                    var res = await client.PostAsync(BuildRimaApiUri("Auth/SignUp"),
                        content);
                    //HttpResponseMessage res = await client.SendAsync(request);
                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
                 LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
             + " StatusCode ::" + res.StatusCode);
                    if (res.StatusCode == HttpStatusCode.OK || res.StatusCode == HttpStatusCode.Accepted || res.IsSuccessStatusCode)
                    {
                        return true;
                    }
                    else
                    {
                        var resultOfSend = await res.Content.ReadAsStringAsync();
                        result.Success = false;
                        result.Message = "ارتباط با سامانه مودیان برقرار نشد";

                        return false;
                    }
                }
            }
            catch (Exception ex)
            {
                result.Success = false;
                result.Data = ex;
                result.Message = ex.Message;
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
              LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
          + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);

            }

            return false;

        }
        public async Task<ApplicantAccessTokenApplicantAuthenticationStatusResult> Login()
        {
            SignInInputModel loginUserRequest = new SignInInputModel()
            {
                password = BMain.SrvInfo.PASSWORD,
                username = BMain.SrvInfo.CertificateName
            };

            var jloginUserRequest = JsonSerializer.Serialize(loginUserRequest);


            ResultModel result = new ResultModel();
            try
            {
                // Combine the serialized invoice data into a JSON array string


                using (var client = new HttpClient())
                {
                    client.Timeout = new TimeSpan(0, 5, 0);
                    client.DefaultRequestHeaders.Add("X-orgid", BMain.SrvInfo.MEMORY_ID);
                    //var token = BMain.SrvInfo.FILE_KEY_PRIVATE.Trim().Replace("\r\n", "");


                    /// DefaultRequestHeaders.Authorization = Token Login from Login
                    /// /auth/login
                    //client.DefaultRequestHeaders.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", token);

                    var content = new StringContent(jloginUserRequest, Encoding.UTF8, "application/json");
                    var res = await client.PostAsync(BuildRimaApiUri("Auth/SignIn"),
                        content);
                    //HttpResponseMessage res = await client.SendAsync(request);
                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
                 LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
             + " StatusCode ::" + res.StatusCode);
                    if (res.StatusCode == HttpStatusCode.OK || res.StatusCode == HttpStatusCode.Accepted || res.IsSuccessStatusCode)
                    {
                        var resultofSend = await res.Content.ReadAsStringAsync();
                        var retData = JsonConvert.DeserializeObject<ApplicantAccessTokenApplicantAuthenticationStatusResult>(resultofSend);
                        if (retData != null && retData.isSuccess)
                        {
                            BMain.SrvInfo.FILE_KEY_PRIVATE = retData.data.token;
                            return retData;
                        }
                        else
                        {
                            //Send Error
                        }
                    }
                    else if (res.StatusCode == HttpStatusCode.NotFound
                        || res.StatusCode == HttpStatusCode.Unauthorized
                        || res.StatusCode == HttpStatusCode.BadRequest
                        )
                    {
                        var signup = await SignUp();
                        if (signup)
                        {
                            res = await client.PostAsync(BuildRimaApiUri("Auth/SignIn"),
                        content);
                            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
                         LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
                     + " StatusCode ::" + res.StatusCode);
                            if (res.StatusCode == HttpStatusCode.OK || res.StatusCode == HttpStatusCode.Accepted || res.IsSuccessStatusCode)
                            {
                                var resultofSend = await res.Content.ReadAsStringAsync();
                                var retData = JsonConvert.DeserializeObject<ApplicantAccessTokenApplicantAuthenticationStatusResult>(resultofSend);
                                if (retData != null)
                                {
                                    BMain.SrvInfo.FILE_KEY_PRIVATE = retData.data.token;
                                    return retData;
                                }
                            }

                        }
                    }
                    else
                    {
                        var resultOfSend = await res.Content.ReadAsStringAsync();
                        result.Success = false;
                        result.Message = "ارتباط با سامانه مودیان برقرار نشد";
                    }
                }
            }
            catch (Exception ex)
            {
                result.Success = false;
                result.Data = ex;
                result.Message = ex.Message;
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
              LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
          + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);

            }
            //Send Error
            return null;
        }

        public async Task<List<InquiryResultModel>> GetInvoiceStatusByDateRange(string fromdate, string todate)
        {
            throw new NotImplementedException();
        }

        /// <summary>
        /// Original 2
        /// </summary>
        /// <param name="refId"></param>
        /// <returns></returns>
        public async Task<ResultModel> GetInvoiceStatusByRefrenceAsync(string invoiceID)
        {
            ResultModel result = new ResultModel();
            try
            {

                await GetAllInvoiceByInqFromServer(new SearchParameters() { InvoiceID = Guid.Parse(invoiceID) });

            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
.LogError($"::TissService::" +
$"PostAsync:model " + ex.Message + ex.InnerException?.Message, ex);
                result.Success = false;
                result.Data = ex;
                result.Message = ex.Message;
                //_logger.LogError("TisService SendInvoiceAsync:" + ex.ToString());
            }
            return result;
            //            ResultModel result = new ResultModel();
            //            try
            //            {
            //                var currcttax = _context.GetTaxHistory(Guid.Parse(invoiceID));
            //                ServicePointManager.Expect100Continue = true;
            //                ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls | SecurityProtocolType.Tls11
            //                    | SecurityProtocolType.Tls12;
            //                ServicePointManager.ServerCertificateValidationCallback += (sender, cert, chain, sslPolicyErrors) => true;

            //                using (var client = new HttpClient())
            //                {
            //                    client.Timeout = new TimeSpan(0, 5, 0);
            //                    client.BaseAddress = new Uri(BMain.SrvInfo.API_URL);

            //                    client.DefaultRequestHeaders.Add("X-OrgId", BMain.SrvInfo.MEMORY_ID);  //New 

            //                    client.DefaultRequestHeaders.Authorization = new System.Net.Http.Headers.
            //                        AuthenticationHeaderValue("Bearer", BMain.SrvInfo.FILE_KEY_PRIVATE.Trim());
            //                    List<string> refs = new List<string>();
            //                    refs.Add(currcttax.ReferenceNumber);
            //                    var jrefs = JsonSerializer.Serialize(refs);


            //                    var content = new StringContent(jrefs.ToString(), Encoding.UTF8, "application/json");
            //                    var res = await client.PostAsync(BMain.SrvInfo.API_URL + "inquiry/byReferenceId",
            //                        content);
            //                    if (res != null)
            //                    {

            //                        result.Success = true;
            //                        // result.Data = packetres;

            //                        var data = await res.Content.ReadAsStringAsync();

            //                        List<InquiryByRef> retData = JsonConvert.DeserializeObject<List<InquiryByRef>>(data);
            //                        var inquiry = retData.FirstOrDefault();
            //                        result.Status = retData.FirstOrDefault().status.ToString();
            //                        //_context.SaveInvoiceInquiryLog(currcttax.ReferenceNumber,
            //                        //           retData.FirstOrDefault().status.ToString(),
            //                        //           retData.FirstOrDefault()?.taxId,
            //                        //            retData.FirstOrDefault()?.data.ToString(),
            //                        //            "a");

            //                        // await SaveInvoiceInquiryLog(invoiceID, retData.da.FirstOrDefault());

            //                        //switch (inquiry.status.ToString().ToLower())
            //                        //{
            //                        //    case "success":
            //                        //        await HandleSuccessAsync(model, inquiry);
            //                        //        break;

            //                        //    case "failed":
            //                        //        await HandleFailedAsync(model, inquiry);
            //                        //        break;

            //                        //    case "pending":
            //                        //        await HandlePendingAsync(model, inquiry);
            //                        //        break;

            //                        //    case "gatewaytimeout":
            //                        //        result.Message = $"Gateway Timeout: {inquiry.data.error.FirstOrDefault()?.message}";
            //                        //        result.Success = false;
            //                        //        break;

            //                        //    default:
            //                        //        using (var npsContext = new NPSGeneralContext())
            //                        //        {
            //                        //            var errror = new errorDetail()
            //                        //            {
            //                        //                code = "0000",
            //                        //                details = "فاکتور پیدا نشد!",
            //                        //                message = "فاکتور پیدا نشد!"
            //                        //            };
            //                        //            await _context.LogErrorsAsync(npsContext, new List<errorDetail> { errror });
            //                        //            var taxhistory = await
            //                        //            npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID.ToLower() == model.InvoiceId.ToLower());
            //                        //            if (taxhistory == null)
            //                        //            {
            //                        //                taxhistory = new tTaxHistoryStateParallel();
            //                        //                taxhistory.ReferenceNumber = model.fTaxHistoryReferenceNumber;
            //                        //                taxhistory.fInvoiceID = model.InvoiceId;
            //                        //            }
            //                        //            {
            //                        //                taxhistory.fListOfErrorCaption =
            //                        //                    string.Join('-', "فاکتور پیدا نشد!");
            //                        //                taxhistory.fSendState = 3;

            //                        //                taxhistory.fListOfErrorCode =
            //                        //                    string.Join('-', "فاکتور پیدا نشد!");
            //                        //                npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

            //                        //            }
            //                        //            await npsContext.SaveChangesAsync();
            //                        //        }
            //                        //        result.Message = $"Unknown Status: {inquiry.status}";
            //                        //        model.InqMessage = "فاکتور پیدا نشد!";

            //                        //        _context.TaxGovermentInvoiceFinalInsertUpdate(model.InvoiceId, "Unknown Error", 0, "", model.fTaxHistoryReferenceNumber);
            //                        //        result.Success = false;
            //                        //        break;
            //                        switch (retData.FirstOrDefault().status.ToString().ToLower())
            //                        {
            //                            case "success":

            //                                _context.TaxGovermentInvoiceFinalInsertUpdate(invoiceID, "SUCCESS", 1,
            //                                    retData.FirstOrDefault().uid.ToString(), currcttax.ReferenceNumber);

            //                                using (var npsContext = new NPSGeneralContext())
            //                                {
            //                                    var maxLastOrder = await npsContext.
            //                                        tSendInvoiceTaxTissLogs.Where(a => a.fInvoiceID.ToString().ToLower()
            //                                        == invoiceID.ToLower()).
            //                                        OrderByDescending(a => a.fID).FirstOrDefaultAsync();

            //                                    tSendInvoiceTaxTissLog tSendInvoice = new tSendInvoiceTaxTissLog()
            //                                    {
            //                                        fInvoiceID = Guid.Parse(invoiceID),
            //                                        fLastSendDate = DateTime.Now,
            //                                        fLogUID = ClsTools.ClsTools.CreateUniqueID(),
            //                                        fReferencedID = currcttax.ReferenceNumber,
            //                                        fStatus = 4,
            //                                        fOrder = ((short)((maxLastOrder == null ? 0 : maxLastOrder.fOrder) + 1))
            //                                    };
            //                                    var taxhistory = await
            //                                      npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
            //                                      .ToString().ToLower() == invoiceID.ToLower());
            //                                    if (taxhistory == null)
            //                                    {
            //                                        taxhistory = new tTaxHistoryStateParallel();
            //                                        taxhistory.ReferenceNumber = tSendInvoice.fReferencedID;
            //                                        taxhistory.fInvoiceID = Guid.Parse(invoiceID);
            //                                    }
            //                                    if (taxhistory != null)
            //                                    {
            //                                        taxhistory.fListOfErrorCaption = "ثبت موفق";
            //                                        taxhistory.fListOfErrorCode = "ثبت موفق";
            //                                        taxhistory.fSendState = 4;
            //                                        npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

            //                                    }
            //                                    await npsContext.SaveChangesAsync();
            //                                    npsContext.tSendInvoiceTaxTissLogs.Add(tSendInvoice);
            //                                    await npsContext.SaveChangesAsync();
            //                                }


            //                                //void TaxGovermentInvoiceFinalInsertUpdate(string invoiceId, string lastStatus, string TaxId, string lastRefId, bool IsCancel);
            //                                result.Message = "فاکتور با موفقیت ثبت شده است";
            //                                {
            //                                    var message = @"صورتحساب فاقد خطا بود و با موفقیت در کارپوشه ثبت شد.";
            //                                    await BMain._hubContext.Clients.All.SendAsync("SendToTaxEvents", message);
            //                                }
            //                                break;
            //                            case "failed":

            //                                //_context.TaxGovermentInvoiceFinalInsertUpdate(refId, "فاکتور با موفقیت ثبت شده است", 1, retData.FirstOrDefault().taxId.ToString(), refId);
            //                                _context.TaxGovermentInvoiceFinalInsertUpdate(invoiceID,
            //                                    "FAILED", 0,
            //                                    retData.FirstOrDefault().uid.ToString(), currcttax.ReferenceNumber);

            //                                using (var npsContext = new NPSGeneralContext())
            //                                {
            //                                    try
            //                                    {

            //                                        await _context.LogErrorsAsync(npsContext, inquiry.data.error);
            //                                        var maxLastOrder = await
            //                                                npsContext.tSendInvoiceTaxTissLogs.Where(a => a.fInvoiceID.ToString().ToLower() == invoiceID.ToLower()).
            //                                                OrderByDescending(a => a.fID).FirstOrDefaultAsync();

            //                                        tSendInvoiceTaxTissLog tSendInvoice = new tSendInvoiceTaxTissLog()
            //                                        {
            //                                            fInvoiceID = Guid.Parse(invoiceID),
            //                                            fLastSendDate = DateTime.Now,
            //                                            fLogUID = ClsTools.ClsTools.CreateUniqueID(),
            //                                            fReferencedID = currcttax.ReferenceNumber,
            //                                            fStatus = 3,
            //                                            fOrder = ((short)((maxLastOrder == null ? 0 : maxLastOrder.fOrder) + 1))
            //                                        };
            //                                        npsContext.tSendInvoiceTaxTissLogs.AddOrUpdate(e => e.fID, tSendInvoice);
            //                                        await npsContext.SaveChangesAsync();
            //                                        foreach (var error in inquiry.data.error)
            //                                        {
            //                                            try
            //                                            {
            //                                                var existingError = await npsContext.tTisTaxErrorTypes
            //                                                    .FirstOrDefaultAsync(e => e.fType == 1 && e.fCode.ToLower().Trim() == error.code.ToLower().Trim());

            //                                                if (existingError == null)
            //                                                {
            //                                                    var newError = new tTisTaxErrorType
            //                                                    {
            //                                                        fCaption = error.message,
            //                                                        fDescription = error.message,
            //                                                        fCode = error.code,
            //                                                        fType = 1,
            //                                                    };
            //                                                    npsContext.tTisTaxErrorTypes.AddOrUpdate(e => e.fID, newError);
            //                                                    await npsContext.SaveChangesAsync();
            //                                                    existingError = await npsContext.tTisTaxErrorTypes
            //                                                    .FirstOrDefaultAsync(e => e.fType == 1 && e.fCode.ToLower().Trim() == error.code.ToLower().Trim());
            //                                                }

            //                                                var tErrorslog = new tErrorsOfLog()
            //                                                {
            //                                                    fCaption = error.message,
            //                                                    fErrorCode = error.code,
            //                                                    fErrorType = existingError.fID,
            //                                                    fLogUID = ClsTools.ClsTools.CreateUniqueID(),
            //                                                    fSendLogUID = tSendInvoice.fLogUID,
            //                                                    fInvoiceId = invoiceID,

            //                                                };
            //                                                npsContext.tErrorsOfLogs.AddOrUpdate(e => e.fLogUID, tErrorslog);
            //                                                await npsContext.SaveChangesAsync();
            //                                            }
            //                                            catch (Exception ex)
            //                                            {
            //                                                Console.WriteLine($"Error logging error code {error.code}: {ex.Message}");
            //                                            }
            //                                        }
            //                                        var taxhistory = await
            //                                            npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
            //                                            .ToString().ToLower() == invoiceID.ToLower());
            //                                        if (taxhistory == null)
            //                                        {
            //                                            taxhistory = new tTaxHistoryStateParallel();
            //                                            taxhistory.ReferenceNumber = tSendInvoice.fReferencedID;
            //                                            taxhistory.fInvoiceID = Guid.Parse(invoiceID);
            //                                        }
            //                                        {
            //                                            taxhistory.fListOfErrorCaption =
            //                                                string.Join('-', inquiry.data.error.Select(a => a.message).ToArray());
            //                                            taxhistory.fSendState = 3;

            //                                            taxhistory.fListOfErrorCode =
            //                                                string.Join('-', inquiry.data.error.Select(a => a.code).ToArray());
            //                                            npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

            //                                        }
            //                                        await npsContext.SaveChangesAsync();
            //                                    }
            //                                    catch (Exception er)
            //                                    {

            //                                        Console.WriteLine(er.Message);
            //                                    }
            //                                }

            //                                //_logger.LogError("TissService GetInvoiceStatusByRefrenceAsync:" + retData.FirstOrDefault().data.error.FirstOrDefault().message);
            //                                result.Message = "فاکتور به دلیل  :" +
            //                                    retData.FirstOrDefault().data.error.FirstOrDefault().message
            //                                    + " ثبت نشده است ";
            //                                {
            //                                    var message = "فاکتور به دلیل  :" +
            //                                    retData.FirstOrDefault().data.error.FirstOrDefault().message
            //                                    + " ثبت نشده است ";
            //                                    await BMain._hubContext.Clients.All.SendAsync("SendToTaxEventsError", message);
            //                                }
            //                                break;
            //                            case "pending":
            //                                result.Message = "فاکتور هنوز تعیین تکلیف نشده است";

            //                                _context.TaxGovermentInvoiceFinalInsertUpdate(invoiceID, "PENDING",
            //                                    2, retData.FirstOrDefault().uid.ToString(), currcttax.ReferenceNumber);



            //                                using (var npsContext = new NPSGeneralContext())
            //                                {
            //                                    var maxLastOrder = await npsContext.tSendInvoiceTaxTissLogs.
            //                                        Where(a => a.fInvoiceID.ToString().ToLower() == invoiceID.ToLower()).OrderByDescending(a => a.fID)
            //                                        .FirstOrDefaultAsync();

            //                                    tSendInvoiceTaxTissLog tSendInvoice = new tSendInvoiceTaxTissLog()
            //                                    {
            //                                        fInvoiceID = Guid.Parse(invoiceID),
            //                                        fLastSendDate = DateTime.Now,
            //                                        fLogUID = ClsTools.ClsTools.CreateUniqueID(),
            //                                        fReferencedID = currcttax.ReferenceNumber,
            //                                        fStatus = 2,
            //                                        fOrder = ((short)((maxLastOrder == null ? 0 : maxLastOrder.fOrder) + 1))
            //                                    };
            //                                    npsContext.tSendInvoiceTaxTissLogs.Add(tSendInvoice);
            //                                    var taxhistory = await
            //                                       npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
            //                                       .ToString().ToLower() == invoiceID.ToLower());
            //                                    if (taxhistory != null)
            //                                    {
            //                                        taxhistory.fListOfErrorCaption = "درحال بررسی";
            //                                        taxhistory.fListOfErrorCode = "درحال بررسی";
            //                                        npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

            //                                    }
            //                                    if (taxhistory == null)
            //                                    {
            //                                        taxhistory = new tTaxHistoryStateParallel();
            //                                        taxhistory.ReferenceNumber = tSendInvoice.fReferencedID;
            //                                        taxhistory.fInvoiceID = Guid.Parse(invoiceID);
            //                                    }
            //                                    {
            //                                        taxhistory.fSendState = 2;

            //                                        taxhistory.fListOfErrorCaption = "درحال بررسی";
            //                                        taxhistory.fListOfErrorCode = "درحال بررسی";
            //                                        npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

            //                                    }
            //                                    await npsContext.SaveChangesAsync();
            //                                }

            //                                {
            //                                    var message = "صورتحساب هنوز اعتبارسنجی نشده و در صف بررسی میباشد";
            //                                    await BMain._hubContext.Clients.All.SendAsync("SendToTaxEventsError", message);
            //                                }
            //                                break;
            //                            case "gatewaygimeout":
            //                                result.Message = "gatewaygimeout" + retData.FirstOrDefault().data.error.FirstOrDefault().message;
            //                                result.Success = false;

            //                                break;


            //                            default:
            //                                using (var npsContext = new NPSGeneralContext())
            //                                {
            //                                    var errror = new errorDetail()
            //                                    {
            //                                        code = "0000",
            //                                        details = "فاکتور پیدا نشد!",
            //                                        message = "فاکتور پیدا نشد!"
            //                                    };
            //                                    await _context.LogErrorsAsync(npsContext, new List<errorDetail> { errror });
            //                                    var taxhistory = await
            //                                    npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
            //                                    .ToString().ToLower() == invoiceID.ToLower());
            //                                    if (taxhistory == null)
            //                                    {
            //                                        taxhistory = new tTaxHistoryStateParallel();
            //                                        taxhistory.ReferenceNumber = currcttax.ReferenceNumber;
            //                                        taxhistory.fInvoiceID = Guid.Parse(invoiceID);
            //                                    }
            //                                    {
            //                                        taxhistory.fListOfErrorCaption =
            //                                            string.Join('-', "فاکتور پیدا نشد!");
            //                                        taxhistory.fSendState = 3;

            //                                        taxhistory.fListOfErrorCode =
            //                                            string.Join('-', "فاکتور پیدا نشد!");
            //                                        npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

            //                                    }
            //                                    await npsContext.SaveChangesAsync();
            //                                }
            //                                result.Message = $"Unknown Status: {inquiry.status}";


            //                                _context.TaxGovermentInvoiceFinalInsertUpdate(invoiceID, "Unknown Error", 0, "", currcttax.ReferenceNumber);
            //                                result.Success = false;
            //                                break;
            //                        }



            //                    }
            //                }
            //            }
            //            catch (Exception ex)
            //            {
            //                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
            //.LogError($"::TissService::" +
            //$"PostAsync:model " + ex.Message + ex.InnerException?.Message, ex);
            //                result.Success = false;
            //                result.Data = ex;
            //                result.Message = ex.Message;
            //                //_logger.LogError("TisService SendInvoiceAsync:" + ex.ToString());
            //            }
            //            return result;
        }
        public async Task<List<GeneralInvoiceHeaderViewModel>> 
            GetAllInvoiceByInqFromServer(SearchParameters search, string? operationId = null)
        {
            List<GeneralInvoiceHeaderViewModel> list = new List<GeneralInvoiceHeaderViewModel>();
            try
            {
                //search.StorID = BMain.SrvInfo.StoreId;
                list = (await _context.GetAllInvoice(search));

                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
.LogInfoMessage($"::TissService::" +
$"PostAsync:model::" + list.Count.ToString());

                if (list != null && list.Any() && list.Count > 0)
                    list = await GetInvoiceStatusByReferenceListEnhanced(list, operationId);
            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
.LogError($"::TissService::" +
$"PostAsync:model " + ex.Message + ex.InnerException?.Message, ex);
                throw;
            }
            return list;

        }
        /// <summary>
        /// دریافت استعلام
        /// </summary>
        /// <param name="models"></param>
        /// <returns></returns>


        public async Task<List<GeneralInvoiceHeaderViewModel>>
            GetInvoiceStatusByReferenceListEnhanced(List<GeneralInvoiceHeaderViewModel> models, string? operationId = null)
        {
            ResultModel result = new ResultModel();

            try
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
            .LogInfoMessage($"::TissService::" +
                       $"GetInvoiceStatusByReferenceListEnhanced:Out: ");

                if (!ServiceTypes.IsIndependentRimaCalculate(BMain.SrvInfo?.ServiceType))
                {
                    ServicePointManager.Expect100Continue = true;
                    ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls12;
                    ServicePointManager.ServerCertificateValidationCallback += (sender, cert, chain, sslPolicyErrors) => true;
                }
                if (GetRimaApiKey() != null || await Login() != null)

                    using (var client = CreateRimaHttpClient())
                    {
                        client.Timeout = TimeSpan.FromMinutes(5);
                        client.BaseAddress = BuildRimaApiUri();
                        client.DefaultRequestHeaders.Add("X-OrgId", BMain.SrvInfo.MEMORY_ID); // New header
                        SetRimaAuthentication(client, BMain.SrvInfo.FILE_KEY_PRIVATE?.Trim());

                        var references = models
                            .Where(a => a.fSendState == 2)
                            .Select(GetInquiryReference)
                            .Where(reference => Guid.TryParse(reference, out _))
                            .Distinct()
                            .ToList();

                        if (references.Count == 0)
                        {
                            var processed = 0;
                            var succeeded = 0;
                            var failed = 0;
                            foreach (var model in models)
                            {
                                model.WasQueriedFromTaxService = false;
                                model.InquiryFailed = model.fSendState == 2;
                                model.InqMessage = model.InquiryFailed
                                    ? "فاکتور شماره مرجع معتبر برای استعلام ندارد."
                                    : model.fListOfErrorCaption;
                                processed++;
                                if (model.fSendState == 4) succeeded++;
                                if (model.fSendState == 3 || model.InquiryFailed) failed++;

                                await SendOperationProgressAsync(
                                    "SendToTaxInq",
                                    operationId,
                                    "وضعیت ثبت‌شده فاکتور شماره " + model.RealInvoiceNumber + " بررسی شد.",
                                    processed,
                                    models.Count,
                                    succeeded,
                                    failed,
                                    processed == models.Count);
                            }
                            return models;
                        }

                        InqueryInvoiceBulk inqueryInvoice = new InqueryInvoiceBulk();
                        inqueryInvoice.ids = references;
                        var jsonRefs = JsonSerializer.Serialize(inqueryInvoice);

                        var content = new StringContent(jsonRefs, Encoding.UTF8, "application/json");

                        var response = await client.PostAsync(BuildRimaApiUri("Invoice/Inquiry"), content);
                        ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
              .LogInfoMessage($"::TissService::" +
                         $"PostAsync:StatusCode: " + response.StatusCode);

                        if (response != null && response.IsSuccessStatusCode)
                        {
                            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
              .LogInfoMessage($"::TissService::" +
                         $"PostAsync:response != null && response.IsSuccessStatusCode: ");
                            result.Success = true;
                            var responseData = await response.Content.ReadAsStringAsync();
                            var inquiries = JsonConvert.DeserializeObject<InvoiceInquiryViewModelIListResult>(responseData);
                            int countofAll = models.Count;
                            int countofSend = 0;
                            int countofSuccess = 0;
                            int countofFailed = 0;
                            using (var npsContext = new NPSGeneralContext())

                                foreach (var model in models)
                                {
                                    string status = "";
                                    model.WasQueriedFromTaxService = false;
                                    model.InquiryFailed = false;
                                    var reference = GetInquiryReference(model);
                                    var hasValidReference = Guid.TryParse(reference, out var referenceId);
                                    var inquiry = hasValidReference
                                        ? inquiries.data.FirstOrDefault(a => a.id == referenceId)
                                        : null;
                                    if (inquiry == null)
                                    {
                                        model.InqMessage = model.fListOfErrorCaption;
                                        status = model.SendStatStr;
                                        if (model.fSendState == 2)
                                        {
                                            model.InquiryFailed = true;
                                            model.InqMessage = hasValidReference
                                                ? "پاسخی برای شماره مرجع فاکتور دریافت نشد."
                                                : "فاکتور شماره مرجع معتبر برای استعلام ندارد.";
                                        }
                                    }
                                    else
                                    {
                                        model.WasQueriedFromTaxService = true;
                                        if (string.IsNullOrWhiteSpace(model.fTaxHistoryReferenceNumber))
                                            model.fTaxHistoryReferenceNumber = reference;
                                        //var model = models.FirstOrDefault(m => m.fTaxHistoryReferenceNumber == inquiry.referenceNumber);
                                        //if (model == null) continue;
                                        ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
                     .LogInfoMessage($"::TissService::" +
                                $"PostAsync:model " + inquiry.status);

                                        model.RimaResultModelInquiry = inquiry;
                                        result.Status = inquiry.status.ToString();
                                        var GuidID = Guid.Parse(model.InvoiceId);

                                        await SaveInvoiceInquiryLog(model.fTaxHistoryReferenceNumber, inquiry);

                                        switch (inquiry.status.ToString())
                                        {
                                            case "SUCCESS":
                                            case "success":
                                                status = "ثبت موفق";
                                                await HandleSuccessAsync(model, inquiry, npsContext);
                                                break;
                                            case "RIMA_VALIDATION_FAILED":
                                            case "ORG_FAILED":
                                            case "FAILED":
                                            case "failed":
                                                status = "خطا";
                                                await HandleFailedAsync(model, inquiry, npsContext);
                                                break;
                                            case "RIMA_UNKNOWN_FAILURE":
                                            case "RIMA_IN_QUEUE":
                                            case "RIMA_PROCESSING_FROM_QUEUE":
                                            case "RIMA_FAILED_ON_PERSIST":
                                            case "RIMA_UNKNOWN_QUEUE_FAILURE":
                                            case "RIMA_VALIDATION_FAILED_BY_SYSTEM":
                                            case "RIMA_CALCULATION_FAILED":
                                            case "RIMA_SUBMISSION_FAILED":
                                            case "RIMA_UNKNOWN_SUBMISSION_FAILURE":
                                            case "RIMA_SUBMISSION_PROCESSING":
                                            case "SENT_TO_ORG":
                                            case "ORG_IN_PROGRESS":
                                            case "PENDING":
                                            case "pending":
                                                status = "در حال بررسی";
                                                await HandlePendingAsync(model, inquiry);
                                                break;

                                            case "gatewaytimeout":
                                                status = "عدم دریافت پاسخ";
                                                model.InquiryFailed = true;
                                                model.InqMessage = "زمان انتظار برای پاسخ استعلام این فاکتور به پایان رسید.";
                                                result.Message = model.InqMessage;
                                                result.Success = false;
                                                break;

                                            default:
                                                if (ServiceTypes.IsIndependentRimaCalculate(BMain.SrvInfo?.ServiceType))
                                                {
                                                    await HandlePendingAsync(model, inquiry);
                                                    model.InquiryFailed = true;
                                                    model.InqMessage = "وضعیت نهایی این فاکتور هنوز مشخص نیست؛ استعلام را دوباره بررسی کنید.";
                                                    status = "در حال بررسی";
                                                    break;
                                                }
                                                goto case "ORG_NOT_FOUND";
                                            case "ORG_NOT_FOUND":
                                                status = "فاکتور پیدا نشد";
                                                model.fSendState = 3;
                                                model.InquiryFailed = true;
                                                model.fListOfErrorCaption = "فاکتور در سامانه مودیان پیدا نشد.";
                                                {
                                                    var errror = new errorDetail()
                                                    {
                                                        code = "0000",
                                                        details = "فاکتور پیدا نشد!",
                                                        message = "فاکتور پیدا نشد!"
                                                    };
                                                    await _context.LogErrorsAsync(npsContext, new List<errorDetail> { errror });

                                                    var taxhistory = await
                                                    npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
                                                    == GuidID);
                                                    if (taxhistory == null)
                                                    {
                                                        taxhistory = new tTaxHistoryStateParallel();
                                                        taxhistory.ReferenceNumber = model.fTaxHistoryReferenceNumber;
                                                        taxhistory.fInvoiceID = Guid.Parse(model.InvoiceId);
                                                    }
                                                    {
                                                        taxhistory.fListOfErrorCaption =
                                                            string.Join('-', "فاکتور پیدا نشد!");
                                                        taxhistory.fSendState = 3;

                                                        taxhistory.fListOfErrorCode =
                                                            string.Join('-', "فاکتور پیدا نشد!");
                                                        npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

                                                    }
                                                    await npsContext.SaveChangesAsync();
                                                }
                                                result.Message = $"Unknown Status: {inquiry.status}";
                                                model.InqMessage = "فاکتور پیدا نشد!";

                                                _context.TaxGovermentInvoiceFinalInsertUpdate(model.InvoiceId, "Unknown Error", 0, "", model.fTaxHistoryReferenceNumber);
                                                result.Success = false;
                                                break;
                                        }

                                        var inquiryLog = "RimaInquiryResponse::" + JsonSerializer.Serialize(new
                                        {
                                            invoiceId = model.InvoiceId,
                                            referenceNumber = model.fTaxHistoryReferenceNumber,
                                            status = inquiry.status,
                                            data = inquiry.data
                                        });
                                        var inquiryLogger = ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment);
                                        if (model.fSendState == 3 || model.InquiryFailed) inquiryLogger.LogError(inquiryLog);
                                        else inquiryLogger.LogInfoMessage(inquiryLog);
                                    }

                                    countofSend++;
                                    if (model.fSendState == 4) countofSuccess++;
                                    if (model.fSendState == 3 || model.InquiryFailed || (model.fSendState == 2 && !hasValidReference))
                                        countofFailed++;

                                    var message = "فاکتور شماره " + model.RealInvoiceNumber +
                                                  " بررسی شد. وضعیت: " + status;
                                    await SendOperationProgressAsync(
                                        "SendToTaxInq",
                                        operationId,
                                        message,
                                        countofSend,
                                        countofAll,
                                        countofSuccess,
                                        countofFailed,
                                        countofSend == countofAll);
                                }
                        }
                        else
                        {
                            var message = $"سرویس ریما پاسخ معتبری برای استعلام فاکتورها برنگرداند (کد {(int)response.StatusCode}).";
                            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).LogError(message);
                            foreach (var item in models)
                            {
                                item.WasQueriedFromTaxService = false;
                                item.InqMessage = item.fSendState == 2 ? message : item.fListOfErrorCaption;
                                item.InquiryFailed = item.fSendState == 2;
                            }

                            await GetOperationClients(operationId).SendAsync("SendToTaxEventsError", new
                            {
                                operationId,
                                message
                            });
                        }
                    }
                else
                {
                    //SendError
                    var message = "ارتباط با سامانه مودیان برقرار نشد";

                    await GetOperationClients(operationId).SendAsync("SendToTaxEventsError", new
                    {
                        operationId,
                        message
                    });

                    result.Success = false;
                    result.Message = "ارتباط با سامانه مودیان برقرار نشد";
                    foreach (var model in models.Where(a => a.fSendState == 2))
                    {
                        model.InquiryFailed = true;
                        model.InqMessage = result.Message;
                    }
                    return models;
                }

            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
         .LogError($"::TissService::" +
                    $"PostAsync:model " + ex.Message + ex.InnerException?.Message, ex);

                result.Success = false;
                result.Data = ex;
                result.Message = GetPersianRimaError(ex, "استعلام فاکتورها");
                foreach (var model in models.Where(a => a.fSendState == 2))
                {
                    model.InquiryFailed = true;
                    model.InqMessage = result.Message;
                }

                await GetOperationClients(operationId).SendAsync("SendToTaxEventsError", new
                {
                    operationId,
                    message = GetPersianRimaError(ex, "استعلام فاکتورها")
                });
            }

            return models;
        }

        private static string? GetInquiryReference(GeneralInvoiceHeaderViewModel model)
        {
            if (!string.IsNullOrWhiteSpace(model.fTaxHistoryReferenceNumber))
                return model.fTaxHistoryReferenceNumber;
            if (!string.IsNullOrWhiteSpace(model.taxReferenceNumber))
                return model.taxReferenceNumber;
            return model.ReferenceNumber;
        }


        private async Task SaveInvoiceInquiryLog(string referenceNumber, InvoiceInquiryViewModel inquiry)
        {
            _context.SaveInvoiceInquiryLog(
                referenceNumber,
                inquiry.status.ToString(),
                inquiry?.id.ToString(),
                JsonSerializer.Serialize(inquiry?.data),
                "a"
            );
        }
        private async Task HandleSuccessAsync(GeneralInvoiceHeaderViewModel model, InvoiceInquiryViewModel inquiry, NPSGeneralContext npsContext)
        {
            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)

            .LogInfoMessage($"::TissService::" +
                       $"HandleSuccessAsync:Out: " + model.InvoiceId.ToString() + "::");
            var GuidID = Guid.Parse(model.InvoiceId);

            _context.TaxGovermentInvoiceFinalInsertUpdate(model.InvoiceId, "SUCCESS",
                1, inquiry.id.ToString(), model.fTaxHistoryReferenceNumber);


            {
                var maxLastOrder = await npsContext.
                                       tSendInvoiceTaxTissLogs.Where
                                       (a => a.fInvoiceID
                                       == GuidID).
                                       OrderByDescending(a => a.fID).FirstOrDefaultAsync();

                if (maxLastOrder != null)
                {
                    maxLastOrder.fStatus = 4;
                    npsContext.tSendInvoiceTaxTissLogs.AddOrUpdate(maxLastOrder);
                    await npsContext.SaveChangesAsync();
                }
                else
                {
                    maxLastOrder = new tSendInvoiceTaxTissLog()
                    {
                        fInvoiceID = Guid.Parse(model.InvoiceId),
                        fLastSendDate = DateTime.Now,
                        fLogUID = ClsTools.ClsTools.CreateUniqueID(),
                        fReferencedID = model.fTaxHistoryReferenceNumber,
                        fStatus = 4,
                        fOrder = ((short)((maxLastOrder == null ? 0 : maxLastOrder.fOrder) + 1))
                    };
                    npsContext.tSendInvoiceTaxTissLogs.AddOrUpdate(e => e.fID, maxLastOrder);
                    await npsContext.SaveChangesAsync();
                }

                var taxhistory = await
                  npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
                  == GuidID);
                if (taxhistory == null)
                {
                    taxhistory = new tTaxHistoryStateParallel();
                    taxhistory.ReferenceNumber = maxLastOrder.fReferencedID;
                    taxhistory.fInvoiceID = Guid.Parse(model.InvoiceId);
                }
                if (taxhistory != null)
                {
                    taxhistory.fListOfErrorCaption = "ثبت موفق";
                    taxhistory.fListOfErrorCode = "ثبت موفق";
                    taxhistory.fSendState = 4;
                    npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);
                }
                await npsContext.SaveChangesAsync();
            }

            model.InqMessage = "فاکتور با موفقیت ثبت شده است.";
            model.fSendState = 4;
            model.fListOfErrorCaption = "ثبت موفق";
            model.fListOfErrorCode = "ثبت موفق";
        }

        private async Task HandleFailedAsync(GeneralInvoiceHeaderViewModel model, InvoiceInquiryViewModel inquiry, NPSGeneralContext npsContext)
        {
            var errorMessages = string.Join("::", inquiry.data.error.Select(e => e.message));
            var warningMessages = string.Join("::", inquiry.data.warning.Select(w => w.message));
            var GuidID = Guid.Parse(model.InvoiceId);

            {
                try
                {

                    await _context.LogErrorsAsync(npsContext, inquiry.data.error.Select(a => new errorDetail()
                    {
                        code = a.code,
                        details = a.detail,
                        message = a.message
                    }).ToList());

                    var maxLastOrder = await npsContext.
                                     tSendInvoiceTaxTissLogs.Where(a => a.fInvoiceID == GuidID).
                                     OrderByDescending(a => a.fID).FirstOrDefaultAsync();

                    if (maxLastOrder != null)
                    {
                        maxLastOrder.fStatus = 3;
                        npsContext.tSendInvoiceTaxTissLogs.AddOrUpdate(maxLastOrder);
                        await npsContext.SaveChangesAsync();

                    }
                    else
                    {
                        maxLastOrder = new tSendInvoiceTaxTissLog()
                        {
                            fInvoiceID = Guid.Parse(model.InvoiceId),
                            fLastSendDate = DateTime.Now,
                            fLogUID = ClsTools.ClsTools.CreateUniqueID(),
                            fReferencedID = model.fTaxHistoryReferenceNumber,
                            fStatus = 3,
                            fOrder = ((short)((maxLastOrder == null ? 0 : maxLastOrder.fOrder) + 1))
                        };
                        npsContext.tSendInvoiceTaxTissLogs.AddOrUpdate(e => e.fID, maxLastOrder);
                        await npsContext.SaveChangesAsync();
                    }
                    foreach (var error in inquiry.data.error)
                    {
                        try
                        {
                            var existingError = await npsContext.tTisTaxErrorTypes
                                .FirstOrDefaultAsync(e => e.fType == 1 && e.fCaption.ToLower().Trim() == error.message.ToLower().Trim());

                            if (existingError == null)
                            {
                                var newError = new tTisTaxErrorType
                                {
                                    fCaption = error.message,
                                    fDescription = error.message,
                                    fCode = error.code,
                                    fType = 1,
                                    fCreatedDateTime = DateTime.Now,
                                };
                                npsContext.tTisTaxErrorTypes.AddOrUpdate(e => e.fID, newError);
                                await npsContext.SaveChangesAsync();
                                existingError = await npsContext.tTisTaxErrorTypes
                                .FirstOrDefaultAsync(e => e.fType == 1 && e.fCaption.ToLower().Trim() == error.message.ToLower().Trim());
                            }

                            var tErrorslog = new tErrorsOfLog()
                            {
                                fCaption = error.message,
                                fErrorCode = error.code ?? error.message,
                                fErrorType = existingError.fID,
                                fLogUID = ClsTools.ClsTools.CreateUniqueID(),
                                fSendLogUID = maxLastOrder.fLogUID,
                                fInvoiceId = model.InvoiceId,
                            };
                            npsContext.tErrorsOfLogs.AddOrUpdate(e => e.fLogUID, tErrorslog);
                            await npsContext.SaveChangesAsync();
                        }
                        catch (Exception ex)
                        {
                            Console.WriteLine($"Error logging error code {error.code}: {ex.Message}");
                        }
                    }
                    var taxhistory = await
                        npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
                         == GuidID);
                    if (taxhistory == null)
                    {
                        taxhistory = new tTaxHistoryStateParallel();
                        taxhistory.ReferenceNumber = maxLastOrder.fReferencedID;
                        taxhistory.fInvoiceID = Guid.Parse(model.InvoiceId);
                    }
                    {
                        taxhistory.fListOfErrorCaption =
                            string.Join('-', inquiry.data.error.Select(a => a.message).ToArray());
                        taxhistory.fSendState = 3;

                        taxhistory.fListOfErrorCode =
                            string.Join('-', inquiry.data.error.Select(a => a.code).ToArray()) ?? "-";
                        if (string.IsNullOrEmpty(taxhistory.fListOfErrorCode))
                            taxhistory.fListOfErrorCode = "-";
                        if (string.IsNullOrEmpty(taxhistory.fListOfErrorCaption))
                            taxhistory.fListOfErrorCaption = "-";

                        if (string.IsNullOrEmpty(taxhistory.fTaxID))
                            taxhistory.fTaxID = model.fTaxID;
                        npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

                    }
                    await npsContext.SaveChangesAsync();

                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamTaxService)
    .LogWarningMessage($"::TissService::" +
               $"HandleFailed::inquiry.data.error.FirstOrDefault()::" + inquiry.data.error.FirstOrDefault()?.message);
                }
                catch (Exception ex)
                {
                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
        .LogError($"::TissService::" +
                   $"HandleFailed" + ex.Message + ex.InnerException?.Message, ex);

                    Console.WriteLine(ex.Message);
                }
            }

            _context.TaxGovermentInvoiceFinalInsertUpdate(model.InvoiceId, "FAILED", 0, inquiry.id.ToString(), model.fTaxHistoryReferenceNumber);

            model.InqMessage = $"فاکتور به دلیل این خطاها ثبت نگردید : {errorMessages}";
            model.fSendState = 3;
            model.fListOfErrorCaption = string.IsNullOrWhiteSpace(errorMessages) ? "ثبت فاکتور با خطا مواجه شد." : errorMessages;
            model.fListOfErrorCode = string.Join('-', inquiry.data.error.Select(a => a.code).ToArray()) ?? "-";
        }

        private async Task HandlePendingAsync(GeneralInvoiceHeaderViewModel model, InvoiceInquiryViewModel inquiry)
        {
            var GuidID = Guid.Parse(model.InvoiceId);

            _context.TaxGovermentInvoiceFinalInsertUpdate(model.InvoiceId, "PENDING", 2, inquiry.id.ToString(), model.fTaxHistoryReferenceNumber);
            using (var npsContext = new NPSGeneralContext())
            {
                var maxLastOrder = await npsContext.tSendInvoiceTaxTissLogs.
                    Where(a => a.fInvoiceID == GuidID).OrderByDescending(a => a.fID)
                    .FirstOrDefaultAsync();

                if (maxLastOrder != null)
                {
                    maxLastOrder.fStatus = 2;
                    npsContext.tSendInvoiceTaxTissLogs.AddOrUpdate(maxLastOrder);
                    await npsContext.SaveChangesAsync();

                }
                else
                {
                    maxLastOrder = new tSendInvoiceTaxTissLog()
                    {
                        fInvoiceID = Guid.Parse(model.InvoiceId),
                        fLastSendDate = DateTime.Now,
                        fLogUID = ClsTools.ClsTools.CreateUniqueID(),
                        fReferencedID = model.fTaxHistoryReferenceNumber,
                        fStatus = 2,
                        fOrder = ((short)((maxLastOrder == null ? 0 : maxLastOrder.fOrder) + 1))

                    };
                    npsContext.tSendInvoiceTaxTissLogs.AddOrUpdate(e => e.fID, maxLastOrder);
                    await npsContext.SaveChangesAsync();
                }
                var taxhistory = await
                   npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
                    == GuidID);
                if (taxhistory != null)
                {
                    taxhistory.fListOfErrorCaption = "درحال بررسی";
                    taxhistory.fListOfErrorCode = "درحال بررسی";
                    npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);

                }
                if (taxhistory == null)
                {
                    taxhistory = new tTaxHistoryStateParallel();
                    taxhistory.ReferenceNumber = maxLastOrder.fReferencedID;
                    taxhistory.fInvoiceID = Guid.Parse(model.InvoiceId);
                }
                {
                    taxhistory.fSendState = 2;

                    taxhistory.fListOfErrorCaption = "درحال بررسی";
                    taxhistory.fListOfErrorCode = "درحال بررسی";
                    npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);
                }
                await npsContext.SaveChangesAsync();
            }
            model.InqMessage = "صورتحساب هنوز اعتبارسنجی نشده و در صف بررسی میباشد";
            model.fSendState = 2;
            model.fListOfErrorCaption = "درحال بررسی";
            model.fListOfErrorCode = "درحال بررسی";
        }

        public Task GetNotFinishedLastRefrenceIdAsync()
        {
            throw new NotImplementedException();
        }

        public async Task<ResultModel> SendGroupInvoices2(List<Guid> Ids)
        {
            ResultModel result = new ResultModel();
            result.Count = 0;
            try
            {
                var idsST = "";
                foreach (var item in Ids)
                {
                    idsST += item.ToString();
                }
                var invoices = GetGroupingInvoice(idsST, false);
                if (invoices != null)
                {

                    var options = CreateRimaInvoiceJsonOptions();
                    options.WriteIndented = true;
                    var data = JsonSerializer.Serialize(invoices, options);
                    data = data.Replace("\r\n", "").Replace("\n", "").Replace("\\", "").Replace("  ", "").Replace("   ", "");
                    //SaveInvoiceJsonToLog(data);

                    ServicePointManager.Expect100Continue = true;
                    ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls12;
                    ServicePointManager.ServerCertificateValidationCallback += (sender, cert, chain, sslPolicyErrors) => true;

                    using (var client = CreateRimaHttpClient())
                    {
                        client.Timeout = new TimeSpan(0, 5, 0);
                        // client.BaseAddress = new Uri(taxSetting.Url);

                        client.DefaultRequestHeaders.Add("X-OrgId", BMain.SrvInfo.MEMORY_ID);  //New 
                        var token = BMain.SrvInfo.FILE_KEY_PRIVATE;
                        SetRimaAuthentication(client, token);

                        //var content = new StringContent(invoice.ToString(), Encoding.UTF8, "application/json");
                        //var res = client.PostAsync("api/invoices/async", content).Result;
                        HttpRequestMessage request = new HttpRequestMessage(HttpMethod.Post, BuildRimaApiUri("invoices/async"))
                        {
                            Content = new StringContent(data.ToString(), null, "application/json")
                        };

                        HttpResponseMessage res = await client.SendAsync(request);
                        if (res.StatusCode == HttpStatusCode.OK || res.StatusCode == HttpStatusCode.Accepted || res.IsSuccessStatusCode)
                        {


                            var rdata = await res.Content.ReadAsStringAsync();
                            List<InquiryByRef> retData = JsonConvert.DeserializeObject<List<InquiryByRef>>(rdata);

                            foreach (var r in retData)
                            {

                                var referenceNumber = r.referenceNumber;




                                //_context.CreateSaveInvoiceResult(invoiceId, referenceNumber, r.hasError ? r.data.error.ToString() : "Sent", r.taxId, referenceNumber);
                                //_context.TaxGovermentInvoiceFinalInsertUpdate(invoiceId, r.hasError ? r.data.error.ToString() : "Sent", r.taxId, referenceNumber, isCancel);

                                result.Success = true;
                                result.Message = "با موفقیت ثبت شد.";
                                // result.Data = packetres;
                            }

                        }
                        else
                        {

                            result.Success = false;
                            result.Message = "ارتباط با سامانه مودیان برقرار نشد";

                        }

                    }



                }
                else
                    result.Message = "No Invoice Found"; result.Success = false;

                result.Success = true;
            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
             LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
         + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);

                result.Data = ex;
                result.Message = ex.Message;
                //_logger.LogError("TissService SendGroupInvoices:" + ex.ToString());
                result.Success = false;
            }
            return result;
        }

        /// <summary>
        /// Original 1
        /// </summary>
        /// <param name="InvoiceID"></param>
        /// <returns></returns>
        public async Task<ResultModel> GetInvoiceByID(string InvoiceID)
        {
            ResultModel result = new ResultModel();
            try
            {
                ServicePointManager.Expect100Continue = true;
                ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls | SecurityProtocolType.Tls11
                    | SecurityProtocolType.Tls12;
                ServicePointManager.ServerCertificateValidationCallback += (sender, cert, chain, sslPolicyErrors) => true;

                using (var client = CreateRimaHttpClient())
                {
                    client.Timeout = new TimeSpan(0, 5, 0);
                    client.BaseAddress = BuildRimaApiUri();

                    client.DefaultRequestHeaders.Add("X-OrgId", BMain.SrvInfo.MEMORY_ID);  //New 

                    SetRimaAuthentication(client, BMain.SrvInfo.FILE_KEY_PRIVATE);
                    List<string> refs = new List<string>();
                    refs.Add(InvoiceID);
                    var jrefs = JsonSerializer.Serialize(refs);


                    var content = new StringContent(jrefs.ToString(), Encoding.UTF8, "application/json");
                    var res = await client.PostAsync(BuildRimaApiUri("inquiry/byInvoiceId"),
                        content);
                    if (res != null)
                    {
                        result.Success = true;
                        // result.Data = packetres;

                        var data = await res.Content.ReadAsStringAsync();

                        List<InquiryByRef> retData = JsonConvert.DeserializeObject<List<InquiryByRef>>(data);
                        result.Status = retData.FirstOrDefault().status.ToString();
                        switch (retData.FirstOrDefault().status.ToString().ToLower())
                        {
                            case "success":
                                //SaveInvoiceInquiryLog(string refId, string status, string uId, string data, string packetType)

                                _context.TaxGovermentInvoiceFinalInsertUpdate(InvoiceID, "فاکتور با موفقیت ثبت شده است", 1,
                                    retData.FirstOrDefault().uid.ToString(), InvoiceID);
                                //void TaxGovermentInvoiceFinalInsertUpdate(string invoiceId, string lastStatus, string TaxId, string lastRefId, bool IsCancel);
                                result.Message = "فاکتور با موفقیت ثبت شده است";
                                break;
                            case "failed":
                                _context.SaveInvoiceInquiryLog(InvoiceID, "failed", retData.FirstOrDefault().uid,
                                    retData.FirstOrDefault().data.ToString(), "a");

                                //_context.TaxGovermentInvoiceFinalInsertUpdate(refId, "فاکتور با موفقیت ثبت شده است", 1, retData.FirstOrDefault().taxId.ToString(), refId);
                                _context.TaxGovermentInvoiceFinalInsertUpdate(InvoiceID,
                                    retData.FirstOrDefault().data.error.FirstOrDefault().message, 0,
                                    retData.FirstOrDefault().uid.ToString(), InvoiceID);

                                //_logger.LogError("TissService GetInvoiceStatusByRefrenceAsync:" + retData.FirstOrDefault().data.error.FirstOrDefault().message);
                                result.Message = "فاکتور به دلیل  :" +
                                    retData.FirstOrDefault().data.error.FirstOrDefault().message
                                    + " ثبت نشده است";

                                break;
                            case "pending":
                                result.Message = "فاکتور هنوز تعیین تکلیف نشده است";

                                _context.TaxGovermentInvoiceFinalInsertUpdate(InvoiceID, "فاکتور هنوز تعیین تکلیف نشده است",
                                    2, retData.FirstOrDefault().uid.ToString(), InvoiceID);

                                _context.SaveInvoiceInquiryLog(InvoiceID, "Pendding", retData.FirstOrDefault().uid,
                                    retData.FirstOrDefault().data.ToString(), "a");
                                break;
                            case "gatewaygimeout":
                                result.Message = "gatewaygimeout" + retData.FirstOrDefault().data.error.FirstOrDefault().message;
                                result.Success = false;
                                break;

                            default:
                                result.Message = "نامشخص:" + retData.FirstOrDefault().status.ToString();
                                _context.TaxGovermentInvoiceFinalInsertUpdate(InvoiceID, "خطای نامشخص روی داده است", 0, "", InvoiceID);
                                result.Success = false;
                                break;
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
             LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
         + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);

                result.Success = false;
                result.Data = ex;
                result.Message = GetPersianRimaError(ex, "ارسال گروهی فاکتورها");
                //_logger.LogError("TisService SendInvoiceAsync:" + ex.ToString());
            }
            return result;
        }

        public async Task<List<GeneralInvoiceHeaderViewModel>> GetAllInvoice(SearchParameters search)
        {
            List<GeneralInvoiceHeaderViewModel> list = new List<GeneralInvoiceHeaderViewModel>();
            try
            {
                //.StorID = BMain.SrvInfo.StoreId;
                list = (await _context.GetAllInvoice(search));
            }
            catch (Exception ex)
            {
                if (ServiceTypes.IsIndependentRimaCalculate(BMain.SrvInfo?.ServiceType)) throw;
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
             LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
         + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);
            }
            return list;
        }
        public static SemaphoreSlim _SemaphoreSlimForLimitSend = new SemaphoreSlim(10);

        public static SemaphoreSlim _SemaphoreSlimForLimitSendForGrouping
            = new SemaphoreSlim(10);
        private sealed class OperationProgress
        {
            public int Total { get; init; }
            public int Processed;
            public int Succeeded;
            public int Failed;
            public List<string> FailureMessages { get; } = new();
            public object SyncRoot { get; } = new object();
        }

        private const string UnscopedOperationGroup = "__rima_unscoped_operations__";

        private static IClientProxy GetOperationClients(string? operationId)
        {
            // عملیات زمان‌بندی‌شده یا کلاینت قدیمی نباید پیام خود را روی صفحه همه کاربران پخش کند.
            return BMain._hubContext.Clients.Group(
                string.IsNullOrWhiteSpace(operationId) ? UnscopedOperationGroup : operationId);
        }

        private static Task SendOperationProgressAsync(
            string eventName,
            string? operationId,
            string message,
            int processed,
            int total,
            int succeeded,
            int failed,
            bool completed = false)
        {
            return GetOperationClients(operationId).SendAsync(eventName, new
            {
                operationId,
                message,
                processed,
                total,
                succeeded,
                failed,
                completed
            });
        }
        public const int MaxBatchSizeInBytes = 2 * 1024 * 1024;
        public const int MaxCurrentCount = 10;
        public async Task<ResultModel> SendGroupInvoicesForGroupingAsync(List<DTOInvoiceLimitParameter> ids, string? operationId = null)
        {
            var result = new ResultModel { Count = 0, Success = false };
            var independentCustomer = ServiceTypes.IsIndependentRimaCalculate(BMain.SrvInfo?.ServiceType) ? BMain.SrvInfo : null;
            var independentLeases = new List<IndependentRimaSendPolicy.SendLease>();
            using var independentScope = independentCustomer != null ? new IndependentRimaSendPolicy.SendScope(independentCustomer) : null;

            // --- متغیرهای محلی برای جلوگیری از state sharing در concurrent calls ---
            var invoiceMetadata = new Dictionary<Guid, DTOInvoiceLimitParameter>();
            foreach (var item in ids)
            {
                if (Guid.TryParse(item.InvoiceID, out var gId))
                {
                    // اگر تکراری وجود دارد، نادیده می‌گیریم تا خطا ندهد
                    if (!invoiceMetadata.ContainsKey(gId))
                    {
                        invoiceMetadata.Add(gId, item);
                    }
                }
            }
            var progress = new OperationProgress { Total = ids.Count };
            var idsSnapshot = ids;
            try
            {
                var logger = ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment);
                logger.LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}:: SendGroupInvoicesForGroupingAsync :: Start");

                // مرحله ۱: سریالایز کردن فاکتورهای معتبر
                var invoiceDataMap = new Dictionary<Guid, string>();

                using (var npsContext = new NPSGeneralContext())
                {
                    foreach (var item in ids)
                    {
                        if (!Guid.TryParse(item.InvoiceID, out var invoiceGuid))
                        {
                            logger.LogInfoMessage($"Invalid InvoiceID: {item.InvoiceID}");
                            await MarkFailedAsync(progress, operationId, "شناسه یکی از فاکتورها معتبر نیست.");
                            continue;
                        }

                        if (independentCustomer != null)
                        {
                            var lease = await IndependentRimaSendPolicy.TryAcquireAsync(independentCustomer, invoiceGuid, scope: independentScope);
                            if (lease == null)
                            {
                                await MarkFailedAsync(progress, operationId, "فاکتور در حال ارسال یا استعلام است، قبلاً تأیید شده، یا هنوز آمادهٔ ارسال نیست.");
                                continue;
                            }
                            independentLeases.Add(lease);
                        }

                        var sendLogs = await npsContext.tSendInvoiceTaxTissLogs
                            .Where(a => a.fInvoiceID == invoiceGuid)
                            .ToListAsync();

                        bool isStatusValid = (independentCustomer != null
                                                ? !sendLogs.Any(a => a.fStatus == 4)
                                                : !sendLogs.Any(a => a.fStatus == 2 || a.fStatus == 4)) &&
                                             (item.Status == 0 || item.Status == 1 || item.Status == 3);

                        if (isStatusValid)
                        {
                            var serializedInvoice = await GetSerializedInvoiceAsync(item, false, progress, operationId);
                            if (serializedInvoice != null)
                            {
                                invoiceDataMap[item.InvoiceGuidID] = serializedInvoice;
                                if (invoiceMetadata.TryGetValue(item.InvoiceGuidID, out var metaItem))
                                {
                                    // اینجا به زور مقدار جدید را داخل دیکشنری می‌نویسیم
                                    metaItem.TaxGuid = item.TaxGuid;

                                    // لاگ برای اطمینان بیشتر (اختیاری)
                                    // logger.LogInfoMessage($"Explicitly set TaxGuid for {item.InvoiceGuidID}: {item.TaxGuid}");
                                }
                            }
                            else
                            {
                                await MarkFailedAsync(progress, operationId, "یکی از فاکتورها به دلیل اطلاعات ناقص آماده ارسال نشد.");
                            }
                        }
                        else
                        {
                            await MarkFailedAsync(progress, operationId, "یکی از فاکتورها قبلاً ارسال شده یا وضعیت قابل ارسال ندارد.");
                        }
                    }
                }

                if (invoiceDataMap.Count == 0)
                {
                    logger.LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}:: آیتم‌های بارگذاری نمی‌شود");
                    result.Message = "آیتم‌ها بارگذاری نمی‌شود";
                    return result;
                }

                // مرحله ۲: ایجاد batch‌ها بر اساس حجم بایت و تعداد
                var batches = new List<List<Guid>>();
                var currentBatch = new List<Guid>();
                int currentBatchSize = 0;
                int currentSendCount = 0;

                foreach (var id in invoiceDataMap.Keys)
                {
                    var invoiceSize = Encoding.UTF8.GetByteCount(invoiceDataMap[id]);

                    if ((currentBatchSize + invoiceSize > MaxBatchSizeInBytes) || currentSendCount >= MaxCurrentCount)
                    {
                        if (currentBatch.Count > 0)
                        {
                            batches.Add(currentBatch);
                            currentBatch = new List<Guid>();
                            currentBatchSize = 0;
                            currentSendCount = 0;
                        }
                    }

                    currentBatch.Add(id);
                    currentBatchSize += invoiceSize;
                    currentSendCount++;
                }

                if (currentBatch.Count > 0)
                {
                    batches.Add(currentBatch);
                }

                // مرحله ۳: اجرای همزمان batch‌ها با محدودیت 20 تسک
                using var semaphore = new SemaphoreSlim(20, 20); // initialCount: 20, maxCount: 20
                var tasks = new List<Task>();

                foreach (var batch in batches)
                {
                    // Capture batch and map for closure safety
                    var capturedBatch = batch;
                    tasks.Add(SendBatchWithThrottlingAsync(capturedBatch, invoiceDataMap, invoiceMetadata, semaphore, progress, operationId));
                }

                await Task.WhenAll(tasks).ConfigureAwait(false);

                result.Success = progress.Failed == 0 && progress.Processed == progress.Total;
                result.Count = progress.Succeeded;
                result.Message = result.Success
                    ? "همه فاکتورها با موفقیت ارسال شدند."
                    : $"عملیات پایان یافت؛ {progress.Succeeded} فاکتور موفق و {progress.Failed} فاکتور ناموفق بود.";
                if (!result.Success)
                    result.Message += Environment.NewLine + string.Join(Environment.NewLine, progress.FailureMessages.Distinct());
            }
            catch (Exception ex)
            {
                var logger = ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment);
                logger.LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}:: Error: {ex.Message}", ex);
                result.Message = GetPersianRimaError(ex, "ارسال گروهی فاکتورها");
                result.Data = ex;
                result.Success = false;
                await MarkFailedAsync(
                    progress,
                    operationId,
                    "ارسال فاکتورها پیش از تکمیل با خطا متوقف شد.",
                    Math.Max(0, progress.Total - progress.Processed));
            }

            finally
            {
                foreach (var lease in independentLeases) lease.Dispose();
            }
            return result;
        }

        private static async Task MarkFailedAsync(OperationProgress progress, string? operationId, string message, int count = 1)
        {
            await MarkProgressAsync(progress, operationId, message, false, count);
        }

        private static async Task MarkSucceededAsync(OperationProgress progress, string? operationId, string message)
        {
            await MarkProgressAsync(progress, operationId, message, true, 1);
        }

        private static async Task MarkProgressAsync(
            OperationProgress progress,
            string? operationId,
            string message,
            bool succeeded,
            int count)
        {
            int processed;
            int succeededCount;
            int failedCount;
            int appliedCount;
            lock (progress.SyncRoot)
            {
                appliedCount = Math.Min(Math.Max(0, count), Math.Max(0, progress.Total - progress.Processed));
                progress.Processed += appliedCount;
                if (succeeded) progress.Succeeded += appliedCount;
                else
                {
                    progress.Failed += appliedCount;
                    if (appliedCount > 0 && !string.IsNullOrWhiteSpace(message))
                        progress.FailureMessages.Add(message);
                }

                processed = progress.Processed;
                succeededCount = progress.Succeeded;
                failedCount = progress.Failed;
            }

            if (appliedCount == 0)
                return;

            await SendOperationProgressAsync(
                "SendToTaxState",
                operationId,
                message,
                processed,
                progress.Total,
                succeededCount,
                failedCount,
                processed >= progress.Total);
        }

        private static async Task SaveSendFailureAsync(
            Guid invoiceId,
            DTOInvoiceLimitParameter invoiceMetadata,
            string message)
        {
            using var context = new NPSGeneralContext();
            var taxHistory = await context.tTaxHistoryStateParallels
                .FirstOrDefaultAsync(item => item.fInvoiceID == invoiceId);
            if (taxHistory == null)
            {
                taxHistory = new tTaxHistoryStateParallel
                {
                    fInvoiceID = invoiceId
                };
            }

            taxHistory.fLastSendDate = DateTime.Now;
            taxHistory.fSendState = 3;
            taxHistory.fListOfErrorCaption = string.IsNullOrWhiteSpace(message)
                ? "ارسال فاکتور توسط سرویس ریما رد شد."
                : message;
            taxHistory.fListOfErrorCode = "RIMA_SEND_FAILED";
            if (string.IsNullOrWhiteSpace(taxHistory.fTaxID))
                taxHistory.fTaxID = invoiceMetadata.TaxGuid;

            context.tTaxHistoryStateParallels.AddOrUpdate(item => item.fID, taxHistory);
            await context.SaveChangesAsync();
        }

        // --- متد کمکی برای مدیریت semaphore بدون Task.Run ---
        private async Task SendBatchWithThrottlingAsync(
            List<Guid> batch,
            Dictionary<Guid, string> invoiceDataMap,
            Dictionary<Guid, DTOInvoiceLimitParameter> invoiceMetadata, 
            SemaphoreSlim semaphore,
            OperationProgress progress,
            string? operationId)
        {
            await semaphore.WaitAsync().ConfigureAwait(false);
            try
            {
                await SendBatchAsync(batch, invoiceDataMap, invoiceMetadata, progress, operationId).ConfigureAwait(false);
            }
            finally
            {
                semaphore.Release();
            }
        }

        private static JsonSerializerOptions CreateRimaInvoiceJsonOptions()
        {
            var useV0 = GetRimaApiKey() != null;
            var resolver = new DefaultJsonTypeInfoResolver();
            resolver.Modifiers.Add(typeInfo =>
            {
                if (typeof(BodyItemDto).IsAssignableFrom(typeInfo.Type))
                {
                    var property = typeInfo.Properties.FirstOrDefault(property => property.Name == "pspd");
                    if (property != null)
                        typeInfo.Properties.Remove(property);
                }

                if (useV0 && typeInfo.Type == typeof(InvoiceHeaderInputModel))
                {
                    var sellerId = typeInfo.Properties.FirstOrDefault(property => property.Name == "tins");
                    if (sellerId != null)
                        typeInfo.Properties.Remove(sellerId);

                    foreach (var property in typeInfo.Properties.Where(property => property.Name is "crn" or "scc"))
                        property.ShouldSerialize = (header, _) => ((InvoiceHeaderInputModel)header).inp != 1;

                    // V0 rejects buyer data on type-2 standard sales, including a default tob.
                    foreach (var property in typeInfo.Properties.Where(property =>
                        property.Name is "tob" or "bid" or "tinb" or "bpc" or "bbc" or "bpn"))
                        property.ShouldSerialize = (header, _) =>
                            header is not InvoiceHeaderInputModel { inty: 2, inp: 1 };
                }
            });

            return new JsonSerializerOptions
            {
                WriteIndented = false,
                Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
                DefaultIgnoreCondition = useV0 ? JsonIgnoreCondition.WhenWritingNull : JsonIgnoreCondition.Never,
                TypeInfoResolver = resolver
            };
        }

        private async Task<string> GetSerializedInvoiceAsync(
            DTOInvoiceLimitParameter invoice,
            bool isCancel,
            OperationProgress? progress = null,
            string? operationId = null)
        {
            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
    LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
+ " ExecCommandToObject ::GetSerializedInvoiceAsync");
            var Date1 = DateTime.Now;
            var CurrentInvoice = await GetInvoice(invoice, isCancel);
            var timespan = (DateTime.Now - Date1).TotalSeconds;
            if (CurrentInvoice == null) return null;
            if (CurrentInvoice.body.Any(a => string.IsNullOrEmpty(a.sstid)))
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
    LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
+ " CurrentInvoice.body.Any(a => string.IsNullOrEmpty(a.sstid)) ::GetSerializedInvoiceAsync");
                var GuidID = Guid.Parse(invoice.InvoiceID);
                using (var npsContext = new NPSGeneralContext())
                {
                    var taxhistory = await
                       npsContext.tTaxHistoryStateParallels.FirstOrDefaultAsync(a => a.fInvoiceID
                        == GuidID);

                    if (taxhistory == null)
                    {
                        taxhistory = new tTaxHistoryStateParallel
                        {
                            fInvoiceID = GuidID,
                            fLastSendDate = DateTime.Now
                        };
                    }
                    {
                        taxhistory.fListOfErrorCaption =
                            "یکی از اقلام شناسه کالا ندارد!";
                        taxhistory.fSendState = 3;

                        taxhistory.fListOfErrorCode = "یکی از اقلام شناسه کالا ندارد!";
                        if (string.IsNullOrEmpty(taxhistory.fListOfErrorCode))
                            taxhistory.fListOfErrorCode = "-";
                        if (string.IsNullOrEmpty(taxhistory.fListOfErrorCaption))
                            taxhistory.fListOfErrorCaption = "-";

                        npsContext.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, taxhistory);
                        await npsContext.SaveChangesAsync();
                    }
                }

                return null;
            }

            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
    LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
+ "!! CurrentInvoice.body.Any(a => string.IsNullOrEmpty(a.sstid)) NOT NULL ::GetSerializedInvoiceAsync");

            var options = CreateRimaInvoiceJsonOptions();

            var data = JsonSerializer.Serialize(CurrentInvoice, options);
            try
            {

                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJson).
                          LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
                      + "TaxJson:InvoiceID:" + invoice.InvoiceID + ":inno:" + CurrentInvoice.header.inno + "::\r\n" + data);

            }
            catch
            {
            }


            data = data.Replace("\r\n", "").Replace("\n", "").Replace("\\", "").Replace("  ", "").Replace("   ", "");
            if (data.StartsWith("[") && data.EndsWith("]"))
            {
                data = data.Substring(1, data.Length - 2);

            }
            try
            {

                var message = @"فاکتور به شماره: " + CurrentInvoice.header.inno +
                                    " و مبلغ :" + CurrentInvoice.header.tprdis +
                                    " با موفقیت برای ارسال آماده شد. " +
                                    " :: زمان صرف شده: " + timespan.ToString() + " ثانیه";

                if (progress == null)
                    await GetOperationClients(operationId).SendAsync("SendToTaxEvents", message);
                else
                    await SendOperationProgressAsync(
                        "SendToTaxEvents",
                        operationId,
                        message,
                        progress.Processed,
                        progress.Total,
                        progress.Succeeded,
                        progress.Failed);

            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
             LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
         + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);


            }
            return data;
        }

        // Send a batch of invoices based on their serialized data
        private async Task SendBatchAsync(List<Guid> batch, Dictionary<Guid, string> invoiceDataMap,
            Dictionary<Guid, DTOInvoiceLimitParameter> invoiceMetadata, OperationProgress progress, string? operationId)
        {
            await _SemaphoreSlimForLimitSendForGrouping.WaitAsync();
            try
            {
                // Gather the invoice data for the batch
                //var invoiceDataList = new List<string>();
                var invoiceBatchData = new Dictionary<Guid, string>();
                foreach (var id in batch)
                {
                    if (invoiceDataMap.TryGetValue(id, out var serializedInvoice))
                    {
                        //invoiceDataList.Add(serializedInvoice);
                        invoiceBatchData[id] = serializedInvoice;
                    }
                }

                if (invoiceBatchData.Any())
                {
                    // Send the batch of invoices to the API
                    // await SendInvoiceBatchAsync(invoiceDataList);
                    await SendInvoiceBatchAsync(invoiceBatchData, invoiceMetadata, progress, operationId);
                }
            }
            catch (Exception ex)
            {
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
             LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
         + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);

            }
            finally
            {
                _SemaphoreSlimForLimitSendForGrouping.Release();
            }
        }

        // Method to send a batch of serialized invoice data
        private async Task<ResultModel> SendInvoiceBatchAsync
            (Dictionary<Guid, string> invoiceBatchData,
            Dictionary<Guid, DTOInvoiceLimitParameter> invoiceMetadata,
            OperationProgress progress,
            string? operationId)
        {
            ResultModel result = new ResultModel();
            var accountedInvoiceIds = new HashSet<Guid>();
            var failedInvoiceIds = new HashSet<Guid>();
            try
            {
                // Combine the serialized invoice data into a JSON array string
                var combinedData = "[" + string.Join(",", invoiceBatchData.Values) + "]";
                if (GetRimaApiKey() != null || await Login() != null)
                    using (var client = CreateRimaHttpClient())
                    {
                        client.Timeout = new TimeSpan(0, 5, 0);
                        client.DefaultRequestHeaders.Add("X-orgid", BMain.SrvInfo.MEMORY_ID);
                        var token = BMain.SrvInfo.FILE_KEY_PRIVATE?.Trim().Replace("\r\n", "") ?? "";

                        /// DefaultRequestHeaders.Authorization = Token Login from Login
                        /// /auth/login
                        SetRimaAuthentication(client, token);

                        var content = new StringContent(combinedData, Encoding.UTF8, "application/json");
                        var res = await client.PostAsync(BuildRimaApiUri("Invoice/Send"),
                            content);
                        //HttpResponseMessage res = await client.SendAsync(request);
                        ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
                     LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
                 + " StatusCode ::" + res.StatusCode);
                        {
                            var resultofSend = await res.Content.ReadAsStringAsync();
                            var responses = RimaBatchResponseParser.Parse(invoiceBatchData, resultofSend, (int)res.StatusCode);
                            var batchLog = "RimaBatchResponse::" + JsonSerializer.Serialize(new
                                {
                                    httpStatus = (int)res.StatusCode,
                                    invoiceIds = invoiceBatchData.Keys,
                                    response = resultofSend
                                });
                            var batchLogger = ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment);
                            if (responses.Any(response => !response.Accepted)) batchLogger.LogError(batchLog);
                            else batchLogger.LogInfoMessage(batchLog);
                            using (var context = new NPSGeneralContext())
                                foreach (var r in responses)
                                {
                                    try
                                    {
                                        var responseInvoiceNumber = r.InvoiceNumber;
                                        var invoiceId = r.InvoiceId;
                                        ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
                            LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
                        + " Send ::" + r.ReferenceNumber);

                                        var invoicejson = invoiceBatchData[invoiceId];
                                        var responseMessage = r.Message;

                                        if (!r.Accepted)
                                        {
                                            if (accountedInvoiceIds.Add(invoiceId))
                                            {
                                                failedInvoiceIds.Add(invoiceId);
                                                await MarkFailedAsync(
                                                    progress,
                                                    operationId,
                                                    string.IsNullOrWhiteSpace(responseMessage)
                                                        ? "ارسال یک فاکتور توسط سرویس ریما رد شد."
                                                        : responseMessage);

                                                if (r.Rejected && invoiceMetadata.TryGetValue(invoiceId, out var failedInvoiceMetadata))
                                                {
                                                    try
                                                    {
                                                        await SaveSendFailureAsync(invoiceId, failedInvoiceMetadata, responseMessage);
                                                    }
                                                    catch (Exception persistenceException)
                                                    {
                                                        ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment)
                                                            .LogError(
                                                                $"ثبت وضعیت ردشدن فاکتور {invoiceId} در دیتابیس انجام نشد.",
                                                                persistenceException);
                                                    }
                                                }
                                            }
                                            result.Success = false;
                                            result.Message = string.IsNullOrWhiteSpace(responseMessage)
                                                ? "ارسال یک یا چند فاکتور توسط سرویس ریما رد شد."
                                                : responseMessage;
                                            continue;
                                        }

                                        var referenceNumber = r.ReferenceNumber;
                                        try
                                        {
                                            ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJsonResultOfTiss).
                                                      LogInfoMessage($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
                                                  + "TaxJson:InvoiceID:" + invoiceId + ":taxId:"
                                                  + referenceNumber + ":referenceNumber:" + referenceNumber + "::\r\n" + invoicejson);

                                        }
                                        catch
                                        {
                                        }

                                        if (invoiceId != Guid.Empty)
                                        {
                                            if (invoiceMetadata.TryGetValue(invoiceId, out var currentItemObject))
                                            {

                                                _context.CreateSaveInvoiceResult(invoiceId.ToString(), referenceNumber?.ToString(), "Sent", currentItemObject.TaxGuid, referenceNumber?.ToString());
                                                _context.TaxGovermentInvoiceFinalInsertUpdate(invoiceId.ToString(), "Sent", currentItemObject.TaxGuid, referenceNumber?.ToString(), false);

                                                {
                                                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJsonResultOfTiss).
                                                      LogInfoMessage($"tTaxHistoryStateParallels.FirstOrDefaultAsync-------- IN");
                                                    var updatetax = await context.tTaxHistoryStateParallels.FirstOrDefaultAsync
                                                        (a => a.fInvoiceID == invoiceId);

                                                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJsonResultOfTiss).
                                                      LogInfoMessage($"tTaxHistoryStateParallels.FirstOrDefaultAsync-------- OUT");
                                                    if (updatetax == null)
                                                    {
                                                        updatetax = new tTaxHistoryStateParallel()
                                                        {
                                                            fInvoiceID = invoiceId,
                                                            fLastSendDate = DateTime.Now,
                                                            fListOfErrorCaption = "در حال بررسی",
                                                            fListOfErrorCode = "در حال بررسی",
                                                            fSendState = 2,
                                                            ReferenceNumber = referenceNumber?.ToString()
                                                        };
                                                    }
                                                    updatetax.ReferenceNumber = referenceNumber?.ToString();
                                                    updatetax.fLastSendDate = DateTime.Now;
                                                    updatetax.fSendState = 2;
                                                    updatetax.fTaxID = currentItemObject.TaxGuid;
                                                    updatetax.fListOfErrorCaption = "در حال بررسی";
                                                    updatetax.fListOfErrorCode = "در حال بررسی";
                                                    context.tTaxHistoryStateParallels.AddOrUpdate(a => a.fID, updatetax);
                                                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJsonResultOfTiss).
                                              LogInfoMessage($"SaveChangesAsync-------- in");
                                                    await context.SaveChangesAsync();

                                                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJsonResultOfTiss).
                    LogInfoMessage($"SaveChangesAsync-------- OUT");

                                                    var maxLastOrder = await context.
                                  tSendInvoiceTaxTissLogs.Where(a => a.fInvoiceID == invoiceId).
                                  OrderByDescending(a => a.fID).FirstOrDefaultAsync();

                                                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJsonResultOfTiss).
                    LogInfoMessage($"maxLastOrder = await context.-------- OUT");
                                                    tSendInvoiceTaxTissLog tSendInvoice = new tSendInvoiceTaxTissLog()
                                                    {
                                                        fInvoiceID = updatetax.fInvoiceID,
                                                        fLastSendDate = DateTime.Now,
                                                        fLogUID = ClsTools.ClsTools.CreateUniqueID(),
                                                        fReferencedID = referenceNumber?.ToString(),
                                                        fStatus = 2,
                                                        fOrder = ((short)((maxLastOrder == null ? 0 : maxLastOrder.fOrder) + 1)),
                                                        fTaxID = currentItemObject.TaxGuid
                                                    };
                                                    context.tSendInvoiceTaxTissLogs.AddOrUpdate(tSendInvoice);

                                                    await context.SaveChangesAsync();


                                                    ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxJsonResultOfTiss).
                LogInfoMessage($"maxLastOrder = await context---SaveChangesAsync - 1978+++.-------- OUT");
                                                    _ = BMain.ScheduleOperationAsync(invoiceId.ToString());
                                                }

                                                var message = @"فاکتور به شماره: " + responseInvoiceNumber +
                                                   " با موفقیت ثبت گردید.";

                                                if (accountedInvoiceIds.Add(invoiceId))
                                                    await MarkSucceededAsync(progress, operationId, message);
                                            }
                                        }
                                        if (failedInvoiceIds.Count == 0)
                                            result.Message = "با موفقیت ثبت شد.";
                                    }
                                    catch (Exception ef)
                                    {
                                        if (accountedInvoiceIds.Add(r.InvoiceId))
                                        {
                                            failedInvoiceIds.Add(r.InvoiceId);
                                            var message = r.Accepted
                                                ? $"ریما فاکتور {r.InvoiceNumber} را پذیرفت، ولی ذخیره نتیجه کامل نشد. شماره پیگیری: {r.ReferenceNumber}؛ پیش از ارسال مجدد وضعیت بررسی شود."
                                                : r.Message;
                                            await MarkFailedAsync(progress, operationId, message);
                                        }
                                        ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
                 LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
             + "  ::" + ef.Message + "::" + ef.InnerException?.Message, ef);
                                    }
                                }

                            var missingResults = Math.Max(0, invoiceBatchData.Count - accountedInvoiceIds.Count);
                            if (missingResults > 0)
                                await MarkFailedAsync(
                                    progress,
                                    operationId,
                                    "برای بخشی از فاکتورها پاسخ نهایی قابل پردازش دریافت نشد.",
                                    missingResults);

                            result.Success = failedInvoiceIds.Count == 0 && missingResults == 0;
                            if (!result.Success && string.IsNullOrWhiteSpace(result.Message))
                                result.Message = "ارسال یک یا چند فاکتور کامل نشد.";
                        }
                    }
                else
                {
                    //SendError
                    var message = "ارتباط با سامانه مودیان برقرار نشد";
                    await MarkFailedAsync(progress, operationId, message, invoiceBatchData.Count);
                    await GetOperationClients(operationId).SendAsync("SendToTaxEventsError", new
                    {
                        operationId,
                        message
                    });
                    result.Success = false;
                    result.Message = "ارتباط با سامانه مودیان برقرار نشد";
                    return result;
                }
            }
            catch (Exception ex)
            {
                result.Success = false;
                result.Data = ex;
                result.Message = GetPersianRimaError(ex, "ارسال فاکتورها");
                var remainingInBatch = Math.Max(0, invoiceBatchData.Count - accountedInvoiceIds.Count);
                if (remainingInBatch > 0)
                    await MarkFailedAsync(progress, operationId, result.Message, remainingInBatch);
                ClsTools.Logger.NPSLogger.GetLogger(ClsTools.Logger.ModuleName.ArghamCompany_TaxGoverment).
              LogError($"BaranDB:{MethodBase.GetCurrentMethod().DeclaringType.Name}::"
          + "  ::" + ex.Message + "::" + ex.InnerException?.Message, ex);
            }

            return result;
        }

    }


    public class ResultSignUp
    {
        public bool isSuccess { get; set; }
        public object messages { get; set; }

    }
    public class SignUpInputModel
    {
        public string username { get; set; }
        public string password { get; set; }
        public string fiscalId { get; set; }
        public string economicId { get; set; }
    }
    //public class LoginUserResponse
    //{
    //    public string token { get; set; }
    //    public Int64 expiresIn { get; set; }

    //}
    public class SignInInputModel
    {
        public string username { get; set; }
        public string password { get; set; }

    }
    public class ApplicantAccessTokenApplicantAuthenticationStatusResult
    {
        public bool isSuccess { get; set; }
        public List<string>? messages { get; set; }
        public ApplicantAccessToken? data { get; set; }
        public ApplicantAuthenticationStatus status { get; set; }
    }
    public class ApplicantAccessToken
    {
        public string? token { get; set; }
        public string? expiresIn { get; set; }

    }

    public enum ApplicantAuthenticationStatus
    {
        Success = 200,
        BadRequest = 400,
        Forbidden = 403,
        InternalServerError = 500
    }

}
public class InvoiceRegisterViewModelResultListResult
{
    public bool isSuccess { get; set; }
    public List<string>? messages { get; set; }
    public List<InvoiceRegisterViewModelResult>? data { get; set; }
}

public class InvoiceRegisterViewModelResult
{
    public bool isSuccess { get; set; }
    public List<string>? messages { get; set; }
    public InvoiceRegisterViewModel? data { get; set; }
}

public class InvoiceRegisterViewModel
{
    public Guid? id { get; set; }
    public string? inno { get; set; }
}
public class InvoiceHeaderInputModel
{
    public string? taxid { get; set; }
    public long? indatim { get; set; }
    public long? indati2m { get; set; }
    public int? inty { get; set; }
    public string? inno { get; set; }
    public string? irtaxid { get; set; }
    public int? inp { get; set; }
    public int? ins { get; set; }
    public string? tins { get; set; }
    public int? tob { get; set; }
    public string? bid { get; set; }
    public string? tinb { get; set; }
    public string? sbc { get; set; }
    public string? bpc { get; set; }
    public string? bbc { get; set; }
    public int? ft { get; set; }
    public string? bpn { get; set; }
    public string? scln { get; set; }
    public string? scc { get; set; }
    public string? crn { get; set; }
    public string? billid { get; set; }
    public double? tprdis { get; set; }
    public double? tdis { get; set; }
    public double? tadis { get; set; }
    public double? tvam { get; set; }
    public double? todam { get; set; }
    public double? tbill { get; set; }
    public int? setm { get; set; }
    public double? cap { get; set; }
    public double? insp { get; set; }
    public double? tvop { get; set; }
    public double? tax17 { get; set; }
    public string? cdcn { get; set; }
    public int? cdcd { get; set; }
    public double? tonw { get; set; }
    public double? torv { get; set; }
    public double? tocv { get; set; }
    public string? tinc { get; set; }
}
public class InvoiceItemInputModel
{
    public string? sstid { get; set; }
    public string? sstt { get; set; }
    public string? mu { get; set; }
    public double? am { get; set; }
    public double? fee { get; set; }
    public double? cfee { get; set; }
    public string? cut { get; set; }
    public double? exr { get; set; }
    public double? prdis { get; set; }
    public double? dis { get; set; }
    public double? adis { get; set; }
    public double? vra { get; set; }
    public double? vam { get; set; }
    public string? odt { get; set; }
    public double? odr { get; set; }
    public double? odam { get; set; }
    public string? olt { get; set; }
    public double? olr { get; set; }
    public double? olam { get; set; }
    public double? consfee { get; set; }
    public double? spro { get; set; }
    public double? bros { get; set; }
    public double? tcpbs { get; set; }
    public double? cop { get; set; }
    public double? vop { get; set; }
    public string? bsrn { get; set; }
    public double? tsstam { get; set; }
    public double? nw { get; set; }
    public double? ssrv { get; set; }
    public double? sscv { get; set; }
    public double? cui { get; set; }
}
public class InvoicePaymentInputModel
{
    public string? iinn { get; set; }
    public string? acn { get; set; }
    public string? trmn { get; set; }
    public string? trn { get; set; }
    public string? pcn { get; set; }
    public string? pid { get; set; }
    public long? pdt { get; set; }
    public int? pmt { get; set; }
    public long? pv { get; set; }
}
public class InvoiceInputModel
{
    public InvoiceHeaderInputModel? header { get; set; }
    public List<BodyItemDto>? body { get; set; }
    public List<InvoicePaymentInputModel>? payments { get; set; }
}

public class InvoiceEntityIListResult
{
    public bool isSuccess { get; set; }
    public List<string> messages { get; set; } // Assuming messages are strings; adjust type as necessary
    //public List<invoiceEntity> data { get; set; } // List of invoiceEntity objects
}

public class InvoiceInquiryViewModelIListResult
{
    public bool isSuccess { get; set; }
    public List<string> messages { get; set; } = new List<string>();
    public List<InvoiceInquiryViewModel> data { get; set; } = new List<InvoiceInquiryViewModel>();
}

public class InvoiceInquiryViewModel
{
    public Guid id { get; set; }
    public string status { get; set; }
    public InvoiceInquiryData data { get; set; }
}

public class InvoiceInquiryData
{
    public List<InvoiceInquiryLog> error { get; set; } = new List<InvoiceInquiryLog>();
    public List<InvoiceInquiryLog> warning { get; set; } = new List<InvoiceInquiryLog>();
}

public class InvoiceInquiryLog
{
    public string code { get; set; }
    public string message { get; set; }
    public List<string> detail { get; set; } = new List<string>();
}

public class InqueryInvoiceBulk
{
    // Property to hold a list of nullable GUIDs
    public List<string> ids { get; set; }

    // Constructor
    public InqueryInvoiceBulk()
    {
        ids = new List<string>();
    }
}
