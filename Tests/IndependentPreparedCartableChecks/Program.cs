using System.Data;
using System.Data.SqlClient;
using System.Text.Json;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;

if(args is not ["--configuration",var configPath]) throw new ArgumentException("Supply --configuration APPSETTINGS; only disposable databases are changed.");
using var config=JsonDocument.Parse(File.ReadAllText(configPath));
var template=new SqlConnectionStringBuilder(config.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
var suffix=Guid.NewGuid().ToString("N");var source="Codex_Prepared_Source_"+suffix;var target="Codex_Prepared_Target_"+suffix;
var created=new List<string>();var checks=0;
DirectoryInfo? root=new(AppContext.BaseDirectory);
while(root!=null&&!File.Exists(Path.Combine(root.FullName,"TaxWebAppCore8","Models","DBScript","IndependentPreparedCartable.Schema.sql")))root=root.Parent;
var scripts=Path.Combine(root!.FullName,"TaxWebAppCore8","Models","DBScript");
using var catalog=JsonDocument.Parse(File.ReadAllText(Path.Combine(root.FullName,"TaxWebAppCore8","Resources","DatabaseSetup","Catalog.json")));
var items=catalog.RootElement.GetProperty("Items").EnumerateArray().ToArray();
var columns=items.Single(x=>x.GetProperty("Name").GetString()=="Uv_CalcTaxpayer_Header").GetProperty("Columns").EnumerateArray().ToArray();
string Connection(string name)=>new SqlConnectionStringBuilder(template.ConnectionString){InitialCatalog=name,ConnectTimeout=10,Pooling=false}.ConnectionString;
DataTable Query(string db,string sql){using var connection=new SqlConnection(Connection(db));connection.Open();using var command=new SqlCommand(sql,connection){CommandTimeout=60};using var adapter=new SqlDataAdapter(command);var table=new DataTable();adapter.Fill(table);return table;}
object? Sql(string db,string sql){var data=Query(db,sql);return data.Rows.Count==0?null:data.Rows[0][0];}
void Check(bool valid,string detail){if(!valid)throw new InvalidOperationException(detail);checks++;Console.WriteLine("PASS: "+detail);}
string Type(JsonElement c){var t=c.GetProperty("TypeName").GetString()!;var len=c.GetProperty("MaxLength").GetInt32();return t switch{"decimal" or "numeric"=>$"{t}({c.GetProperty("Precision").GetInt32()},{c.GetProperty("Scale").GetInt32()})","varchar" or "nvarchar" or "char" or "nchar"=>$"{t}({(len<0?"max":(len/(t.StartsWith('n')?2:1)).ToString())})",_=>t};}
var first=Guid.NewGuid();var accepted=Guid.NewGuid();var bad=Guid.NewGuid();var later=Guid.NewGuid();var stock=Guid.NewGuid();var noGroup=Guid.NewGuid();
void Add(Guid id,bool bulk=false,bool missingCommodity=false,int count=2,bool missingGroup=false)
{
 Sql(source,bulk?$"INSERT dbo.StockDocument VALUES('{id}','20240520',1,1,123,'20240520',246,395);":$"INSERT dbo.SaleInvoice VALUES('{id}','20240520',1,1,N'1-1-123','20240520',NULL);");
 for(var i=1;i<=count;i++)
 {
  Sql(source,bulk?$"INSERT dbo.StockDocumentLineItem VALUES('{id}');":$"INSERT dbo.SaleInvoiceLineItem VALUES('{id}');");
  var vals=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase){["BookerStoreID"]="1",["BookerWorkstationID"]="1",["InvoiceID"]=$"'{id}'",["ItemID"]=$"'{Guid.NewGuid()}'",["BaranTypeId"]="1",["setm"]="1",["taxid"]="''",["indatim"]="N'2024-05-20T00:00:00Z'",["inty"]="2",["inno"]="12345",["irtaxid"]="N''",["inp"]="1",["ins"]="1",["tins"]="'12345678901'",["sstid"]=missingCommodity?"N''":"N'1234567890123'",["sstt"]="N'Fixture item'",["mu"]=bulk?"NULL":"1627",["am"]="1",["fee"]="500",["prdis"]="500",["dis"]="0",["adis"]="500",["vra"]="10",["vam"]="50",["tsstam"]="550",["InvoiceDate"]="'20240520'",["CustomerName"]="N'Fixture customer'",["BusinessDate"]="'20240520'",["InvoiceNumber"]="N'1-1-123'",["tprdis"]=(500*count).ToString(),["tdis"]="0",["tadis"]=(500*count).ToString(),["tvam"]=(50*count).ToString(),["tbill"]=(550*count).ToString(),["cap"]=(550*count).ToString(),["Ver"]="'1.0.0.2'"};
  vals["InvoiceTypeID"]=bulk?"395":"NULL";
  if(missingGroup){vals["vra"]="NULL";vals["vam"]="NULL";vals["tsstam"]="NULL";}
  Sql(source,"INSERT dbo.InvoiceFixture("+string.Join(',',vals.Keys.Select(x=>"["+x+"]"))+") VALUES("+string.Join(',',vals.Values)+");");
 }
}
DataTable Refresh(bool preview=false)=>Query(target,$"EXEC dbo.Usp_UpdateTaxCartable @FromDate='20240520',@ToDateExclusive='20240521',@PreviewOnly={(preview?1:0)};");
DataTable Read(Guid id,bool send=false)=>Query(target,$"EXEC dbo.Usp_IndependentRima_ReadPreparedInvoice '{id}',1,1,{(send?1:0)};");
try
{
 foreach(var db in new[]{source,target}){Sql("master",$"CREATE DATABASE [{db}];");created.Add(db);}
 Sql(source,"""
 CREATE TABLE dbo.Store(StoreID int,Name nvarchar(50),StatusID int);INSERT dbo.Store VALUES(1,N'Fixture store',243);
 CREATE TABLE dbo.SaleInvoice(InvoiceID uniqueidentifier,InvoiceDate datetime,BookerStoreID int,BookerWorkstationID int,InvoiceNumber nvarchar(50),BusinessDate date,InvoiceTypeID int NULL);
 CREATE TABLE dbo.SaleInvoiceCustomField(InvoiceID uniqueidentifier,TaxInnoNumber bigint,BookerWorkstationID int);
 CREATE TABLE dbo.SaleInvoiceLineItem(InvoiceID uniqueidentifier);
 CREATE TABLE dbo.StockDocument(DocumentID uniqueidentifier,DocumentDate datetime,BookerStoreID int,BookerWorkstationID int,DocumentCode bigint,BusinessDate date,StatusID int,DocumentTypeID int);
 CREATE TABLE dbo.StockDocumentLineItem(DocumentID uniqueidentifier);
 """);
 Sql(source,"CREATE PROCEDURE dbo.Usp_UpdateTaxCartable AS SELECT 7 AS LegacyVersion;");
 var sourceDefinition=(string)Sql(source,"SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.Usp_UpdateTaxCartable'));")!;
 Sql(source,"CREATE TABLE dbo.InvoiceFixture("+string.Join(',',columns.Select(c=>"["+c.GetProperty("Name").GetString()+"] "+Type(c)+" NULL"))+");");
 foreach(var name in new[]{"TaxConfiguration","TaxHistory","tTaxHistoryStateParallel","TaxUnitMapping","tSendInvoiceTaxTissLog","TaxGovermentInvoiceInfo"})
  Sql(target,items.Single(x=>x.GetProperty("Name").GetString()==name).GetProperty("Sql").GetString()!);
 Sql(target,$"INSERT dbo.TaxConfiguration VALUES(N'ServiceType',N'IndependentRimaCalculate',N'Public'),(N'SalesDatabaseName',N'{source}',N'Public');INSERT dbo.TaxUnitMapping(UnitOfMeasureID,TaxUnitID,TaxUnitName) VALUES(1,1627,N'Fixture unit');");
 Sql(target,File.ReadAllText(Path.Combine(scripts,"IndependentPreparedCartable.Schema.sql")));
 Sql(target,$"CREATE VIEW dbo.Uv_CalcTaxpayer_Header AS SELECT * FROM [{source}].dbo.InvoiceFixture;");
 Sql(target,$"CREATE VIEW dbo.Uv_IndependentRima_Stores AS SELECT StoreID,Name,StatusID FROM [{source}].dbo.Store;");
 Sql(target,File.ReadAllText(Path.Combine(scripts,"Usp_UpdateTaxCartable.IndependentRimaCalculate.sql")));
 Sql(target,File.ReadAllText(Path.Combine(scripts,"IndependentPreparedCartable.Read.sql")));
 Sql(target,File.ReadAllText(Path.Combine(scripts,"IndependentRimaLoadInvoices.sql")));
 Sql(target,File.ReadAllText(Path.Combine(scripts,"IndependentPreparedCartable.LegacyList.sql")).Replace("{{SalesDatabase}}","["+source+"]"));
 Sql(target,File.ReadAllText(Path.Combine(scripts,"IndependentPreparedCartable.List.sql")));
 Sql(target,File.ReadAllText(Path.Combine(scripts,"IndependentPreparedCartable.History.sql")));
 Add(first);Add(accepted);Add(bad,missingCommodity:true);Add(stock,bulk:true,count:1);Add(noGroup,missingGroup:true);
 Sql(target,$"INSERT dbo.TaxHistory(InvoiceId,StoreName,CustomerName,InvoiceNumberSt,TotalPrice,NetPrice,BusinessDate,StoreID) VALUES('{accepted}',N'Keep store',N'Keep customer',N'keep-invoice',77,70,'20240520',1);INSERT dbo.tTaxHistoryStateParallel(fInvoiceID,fSendState,fListOfErrorCode,fListOfErrorCaption,ReferenceNumber) VALUES('{accepted}',4,N'keep',N'keep',N'keep-reference');");
 var preview=Refresh(true);
 Check(Convert.ToInt32(preview.Rows[0]["AddedCount"])==4&&Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM dbo.TaxpayerInvoiceHeader"))==0,"preview calculates without publishing invoice data");
 var loaded=Refresh();Check(Convert.ToInt32(loaded.Rows[0]["AddedCount"])==4,"one preparation run publishes eligible headers and details");
 Check(Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM dbo.TaxHistory"))==1&&Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM dbo.tTaxHistoryStateParallel"))==1,"preparation does not create duplicate summaries or artificial send states");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{accepted}'"))==0,"accepted legacy invoice is preserved without re-preparing it");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.Uv_IndependentRima_LegacyCartable WHERE InvoiceId='{accepted}' AND NetPrice=70 AND fSendState=4"))==1 && Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.vw_TaxGovermentInvoiceHeaderForShow WHERE InvoiceId='{accepted}'"))==0,"historical data remains available separately while the live list contains prepared rows only");
 var read=Read(first);Check(read.Rows.Count==2&&Convert.ToDecimal(read.Rows[0]["fee"])==500&&Convert.ToDecimal(read.Rows[0]["tbill"])==1100,"cached reader returns the exact prepared financial values");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.vw_TaxGovermentInvoiceHeaderForShow WHERE InvoiceId='{first}' AND TotalPrice=1000 AND NetPrice=1100"))==1,"list totals and send rows come from the same prepared version");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.vwTaxHistory WHERE InvoiceId='{first}'"))==1,"history lookup works without copying a new invoice to TaxHistory");
 var again=Refresh();Check(Convert.ToInt32(again.Rows[0]["AddedCount"])==0&&Convert.ToInt32(again.Rows[0]["UpdatedCount"])==0,"unchanged nightly reruns do not replace rows or increment versions");
 var preparedId=Sql(target,$"SELECT PreparedId FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{first}'");
 Sql(source,$"UPDATE dbo.InvoiceFixture SET fee=600,prdis=600,adis=600,vam=60,tsstam=660,tprdis=1200,tadis=1200,tvam=120,tbill=1320,cap=1320 WHERE InvoiceID='{first}';");
 Check(Convert.ToDecimal(Read(first).Rows[0]["fee"])==500,"send reader does not recalculate when sales changes");
 Refresh();Check(Convert.ToDecimal(Read(first).Rows[0]["fee"])==600&&Equals(preparedId,Sql(target,$"SELECT PreparedId FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{first}'")),"unsent changes publish atomically while preserving header identity");
 Read(first,true);Sql(source,$"UPDATE dbo.InvoiceFixture SET fee=999 WHERE InvoiceID='{first}';");Refresh();
 Check(Convert.ToDecimal(Read(first).Rows[0]["fee"])==600&&Convert.ToInt64(Sql(target,$"SELECT PreparationVersion FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{first}'"))==2,"send preparation freezes the persisted version against later jobs");
 Check(Read(stock).Rows[0].IsNull("mu")&&Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.vw_TaxGovermentInvoiceHeaderForShow WHERE InvoiceId='{stock}' AND InvoiceDate='20240520'"))==1,"bulk invoices retain their own date and existing nullable-unit contract");
 Sql(source,$"UPDATE dbo.InvoiceFixture SET vra=0,vam=0,tsstam=500,tvam=0,tbill=500,cap=500 WHERE InvoiceID='{stock}';");Refresh();
 Check(Convert.ToString(Sql(target,$"SELECT PreparationStatus FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{stock}'"))=="Ready" && Read(stock).Rows[0].IsNull("ValidationCode"),"an explicit zero tax rate stays valid and is not confused with an unknown group or rate");
 Check(Read(bad).Rows.Count==2,"invalid invoice still displays its cached details for diagnosis");
 Check(Read(bad).Rows.Cast<DataRow>().All(row=>Convert.ToString(row["ValidationCode"])=="MissingCommodityId"),"missing commodity identifiers have a specific per-line validation category");
 Check(Read(noGroup).Rows.Count==2 && Read(noGroup).Rows.Cast<DataRow>().All(row=>Convert.ToString(row["ValidationCode"])=="MissingTaxGroup"),"all missing-group items remain visible with a distinct validation category");
 Check(Convert.ToString(Sql(target,$"SELECT PreparationStatus FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{noGroup}'"))=="Invalid","missing group or unknown tax rate makes the whole invoice invalid");
 bool groupRejected=false;try{Read(noGroup,true);}catch(SqlException ex)when(ex.Number==51000){groupRejected=true;}Check(groupRejected,"missing-group invoices remain blocked for sending");
 Check(Sql(target,$"SELECT FrozenAt FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{bad}'") is DBNull,"preview of invalid invoice does not freeze its prepared version");
 bool rejected=false;try{Read(bad,true);}catch(SqlException ex)when(ex.Number==51000){rejected=true;}Check(rejected,"incomplete commodity data cannot be read for sending");
 Check(Sql(target,$"SELECT FrozenAt FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{bad}'") is DBNull,"rejected send of invalid invoice leaves its prepared version unfrozen");
 Sql(target,"DROP VIEW dbo.Uv_CalcTaxpayer_Header;");Check(Read(first).Rows.Count==2,"prepared send works even without the live calculation view");Sql(target,$"CREATE VIEW dbo.Uv_CalcTaxpayer_Header AS SELECT * FROM [{source}].dbo.InvoiceFixture;");
 Add(later,count:1);Sql(target,"CREATE TRIGGER dbo.FailPreparedDetail ON dbo.TaxpayerInvoiceDetail AFTER INSERT AS THROW 51000,'Injected fixture failure',1;");
 rejected=false;try{Refresh();}catch(SqlException){rejected=true;}Check(rejected&&Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.TaxpayerInvoiceHeader WHERE InvoiceId='{later}'"))==0,"publish failure rolls back new header and detail rows");
 Sql(target,"DROP TRIGGER dbo.FailPreparedDetail;");var concurrent=await Task.WhenAll(Task.Run(()=>Refresh()),Task.Run(()=>Refresh()));
 Check(concurrent.Sum(x=>Convert.ToInt32(x.Rows[0]["AddedCount"]))==1,"concurrent jobs publish each new invoice once");
 var customer=new DTOServerInfo {ServiceType=ServiceTypes.IndependentRimaCalculate};customer.SetDatabaseConnection(Connection(target));
 var uiAdded=await new IndependentRimaWorkflow(customer).LoadInvoicesAsync(new SearchParameters{DateFrom=new DateTime(2024,5,20),DateTo=new DateTime(2024,5,20)},default);
 Check(uiAdded==0,"existing UI workflow delegates to the single preparation procedure");
 Sql(target,"UPDATE dbo.TaxConfiguration SET SettingValue=N'RimaCalculate' WHERE SettingKey=N'ServiceType';");rejected=false;try{Refresh();}catch(SqlException ex)when(ex.Number==51000){rejected=true;}
 Check(rejected&&Convert.ToInt32(Sql(source,"EXEC dbo.Usp_UpdateTaxCartable;"))==7,"independent job refuses classic mode and leaves the original procedure usable");
 Check((string)Sql(source,"SELECT OBJECT_DEFINITION(OBJECT_ID(N'dbo.Usp_UpdateTaxCartable'));")! == sourceDefinition,"Baran procedure definition stays unchanged");
 Sql(target,"DROP VIEW dbo.Uv_IndependentRima_LegacyCartable;DROP VIEW dbo.Uv_CalcTaxpayer_Header;");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.vw_TaxGovermentInvoiceHeaderForShow WHERE InvoiceId='{first}' AND InvoiceDate>='20240520' AND InvoiceDate<'20240521'"))==1,"dated list works with legacy and live calculation views unavailable");
 Check(Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM sys.columns WHERE object_id IN(OBJECT_ID(N'dbo.TaxpayerInvoiceHeader'),OBJECT_ID(N'dbo.TaxpayerInvoiceDetail')) AND name LIKE N'%Json%'"))==0,"prepared storage is relational and contains no JSON payload column");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{accepted}' AND ReferenceNumber=N'keep-reference' AND fSendState=4"))==1,"existing tracking references and accepted states survive all refreshes");
 Console.WriteLine($"PASS: {checks} prepared-cartable checks; only disposable databases changed.");
}
finally
{
 foreach(var db in created.AsEnumerable().Reverse())
 {if(!System.Text.RegularExpressions.Regex.IsMatch(db,"^Codex_Prepared_(Source|Target)_[a-f0-9]{32}$"))throw new InvalidOperationException("Unsafe cleanup target");Sql("master",$"ALTER DATABASE [{db}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;DROP DATABASE [{db}];");}
}
