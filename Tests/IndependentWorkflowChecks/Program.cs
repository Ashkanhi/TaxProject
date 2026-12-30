using System.Data.SqlClient;
using System.Text.Json;
using TaxServiceAndApp.Models.SharedDTO;
using TaxWebAppCore8.BI;

if (args is not ["--configuration", var configPath]) throw new ArgumentException("Supply --configuration APPSETTINGS; only disposable databases are modified.");
using var config = JsonDocument.Parse(File.ReadAllText(configPath));
var template = new SqlConnectionStringBuilder(config.RootElement.GetProperty("ConnectionStrings").GetProperty("TaxConfiguration").GetString());
var suffix = Guid.NewGuid().ToString("N");
var source = "Codex_Workflow_Source_" + suffix;
var target = "Codex_Workflow_Target_" + suffix;
var created = new List<string>();
string Connection(string name) => new SqlConnectionStringBuilder(template.ConnectionString) { InitialCatalog = name, ConnectTimeout = 10, Pooling = false }.ConnectionString;
object? Sql(string name,string sql) { using var connection = new SqlConnection(Connection(name)); connection.Open(); using var command = new SqlCommand(sql,connection) {CommandTimeout=30}; return command.ExecuteScalar(); }
int checks=0;
void Check(bool valid,string detail) { if(!valid) throw new InvalidOperationException(detail); checks++; Console.WriteLine("PASS: "+detail); }
DirectoryInfo? root = new(AppContext.BaseDirectory);
while(root!=null && !File.Exists(Path.Combine(root.FullName,"TaxWebAppCore8","Models","DBScript","IndependentRimaLoadInvoices.sql"))) root=root.Parent;
using var catalog=JsonDocument.Parse(File.ReadAllText(Path.Combine(root!.FullName,"TaxWebAppCore8","Resources","DatabaseSetup","Catalog.json")));
var now = new DateTime(2024,5,20,12,0,0);
var first=Guid.NewGuid();var existing=Guid.NewGuid();var third=Guid.NewGuid();
var customer=new DTOServerInfo {ServiceType=ServiceTypes.IndependentRimaCalculate};customer.SetDatabaseConnection(Connection(target));
var workflow=new IndependentRimaWorkflow(customer);
SearchParameters Search() => new() {DateFrom=now.Date,DateTo=now.Date,StorIDs=[1]};
try
{
 foreach(var database in new[]{source,target}) {Sql("master",$"CREATE DATABASE [{database}];");created.Add(database);}
 Sql(source,$"""
  CREATE TABLE dbo.Store(StoreID int NOT NULL,Name nvarchar(50) NULL,StatusID int NOT NULL);
  INSERT dbo.Store VALUES(1,N'Fixture store',243),(2,N'Other store',243);
  CREATE TABLE dbo.InvoiceFixture(InvoiceID uniqueidentifier NOT NULL,CustomerName nvarchar(50),InvoiceNumber nvarchar(50),
    tbill decimal(18,0),tdis decimal(18,0),tvam decimal(18,0),tadis decimal(18,0),BusinessDate datetime,InvoiceDate datetime,BookerStoreID int);
  INSERT dbo.InvoiceFixture VALUES('{first}',N'New fixture',N'1-1-101',1100,0,100,1000,'20240520','20240520',1),
     ('{existing}',N'Changed source',N'1-1-102',9900,0,900,9000,'20240520','20240520',1),
     (NEWID(),N'Wrong store',N'2-1-103',1100,0,100,1000,'20240520','20240520',2),
     (NEWID(),N'Wrong date',N'1-1-104',1100,0,100,1000,'20240519','20240519',1);
  """);
 foreach(var name in new[]{"TaxConfiguration","TaxHistory","tTaxHistoryStateParallel","TaxUnitMapping"})
   Sql(target,catalog.RootElement.GetProperty("Items").EnumerateArray().Single(x=>x.GetProperty("Name").GetString()==name).GetProperty("Sql").GetString()!);
 Sql(target,$"""
  INSERT dbo.TaxConfiguration(SettingKey,SettingValue,SettingType) VALUES(N'ServiceType',N'IndependentRimaCalculate',N'Public');
  INSERT dbo.TaxUnitMapping(UnitOfMeasureID,TaxUnitID,TaxUnitName) VALUES(1,N'1627',N'Fixture unit');
  INSERT dbo.TaxHistory(InvoiceId,StoreName,CustomerName,InvoiceNumberSt,TotalPrice,NetPrice,BusinessDate,StoreID)
    VALUES('{existing}',N'Existing store',N'Keep customer',N'keep-invoice',77,70,'20240520',1);
  INSERT dbo.tTaxHistoryStateParallel(fInvoiceID,fSendState,ReferenceNumber,fTaxID,fListOfErrorCode,fListOfErrorCaption)
    VALUES('{existing}',4,N'keep-reference',N'keep-tax-id',N'',N'');
  """);
 Sql(target,$"CREATE VIEW dbo.Uv_CalcTaxpayer_Header AS SELECT * FROM [{source}].dbo.InvoiceFixture;");
 Sql(target,$"CREATE VIEW dbo.Uv_IndependentRima_Stores AS SELECT StoreID,Name,StatusID FROM [{source}].dbo.Store;");
 Sql(target,File.ReadAllText(Path.Combine(root.FullName,"TaxWebAppCore8","Models","DBScript","IndependentRimaLoadInvoices.sql")));
 Check(await workflow.LoadInvoicesAsync(Search(),default)==1,"load adds only the new invoice in the selected store/date");
 Check(await workflow.LoadInvoicesAsync(Search(),default)==0,"repeated load is idempotent");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceId='{existing}' AND CustomerName=N'Keep customer' AND TotalPrice=77"))==1,
   "existing invoice values are not overwritten from sales");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{existing}' AND fSendState=4 AND ReferenceNumber=N'keep-reference' AND fTaxID=N'keep-tax-id'"))==1,
   "accepted state, tracking reference and tax ID remain unchanged");
 Check(Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.tTaxHistoryStateParallel WHERE fInvoiceID='{first}' AND fSendState=1"))==1,"only newly loaded invoices get an unsent state");
 var classic = new DTOServerInfo {ServiceType="RimaCalculate"};classic.SetDatabaseConnection("invalid");
 bool rejected=false;try{await new IndependentRimaWorkflow(classic).LoadInvoicesAsync(Search(),default);}catch(InvalidOperationException){rejected=true;}
 Check(rejected,"classic RimaCalculate cannot enter the independent loading path");
 Sql(target,"DELETE dbo.TaxUnitMapping;");
 rejected=false;try{await workflow.LoadInvoicesAsync(Search(),default);}catch(SqlException ex) when(ex.Number==51000){rejected=true;}
 Check(rejected && Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM dbo.TaxHistory"))==2,"missing unit mapping reports a blocker without changing history");
 Sql(target,"INSERT dbo.TaxUnitMapping(UnitOfMeasureID,TaxUnitID,TaxUnitName) VALUES(1,N'1627',N'Fixture unit');");
 Sql(source,$"INSERT dbo.InvoiceFixture VALUES('{third}',N'Third fixture',N'1-1-105',1100,0,100,1000,'20240520','20240520',1);");
 Sql(target,"CREATE TRIGGER dbo.FailNewState ON dbo.tTaxHistoryStateParallel AFTER INSERT AS THROW 51000,'Injected fixture failure',1;");
 rejected=false;try{await workflow.LoadInvoicesAsync(Search(),default);}catch(SqlException){rejected=true;}
 Check(rejected && Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceId='{third}'"))==0,"failure to create state rolls back the newly inserted invoice");
 Sql(target,"DROP TRIGGER dbo.FailNewState;");
 var parallel=await Task.WhenAll(workflow.LoadInvoicesAsync(Search(),default),workflow.LoadInvoicesAsync(Search(),default));
 Check(parallel.Sum()==1 && Convert.ToInt32(Sql(target,$"SELECT COUNT(*) FROM dbo.TaxHistory WHERE InvoiceId='{third}'"))==1,"concurrent loads create one invoice without duplicates");
 Check(Convert.ToInt32(Sql(source,"SELECT COUNT(*) FROM dbo.InvoiceFixture"))==5 && Convert.ToInt32(Sql(source,"SELECT COUNT(*) FROM sys.tables"))==2,
  "workflow never writes to the sales database or creates tax objects there");
 Check(Convert.ToInt32(Sql(target,"SELECT COUNT(*) FROM sys.tables WHERE name IN(N'Store',N'InvoiceFixture')"))==0,"sales tables stay in sales; tax modules execute in the independent database");
 Console.WriteLine($"PASS: {checks} independent workflow checks; only disposable databases changed.");
}
finally
{
 foreach(var database in created.AsEnumerable().Reverse())
 {
  if(!System.Text.RegularExpressions.Regex.IsMatch(database,"^Codex_Workflow_(Source|Target)_[a-f0-9]{32}$")) throw new InvalidOperationException("Unsafe cleanup target");
  Sql("master",$"ALTER DATABASE [{database}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;DROP DATABASE [{database}];");
 }
}
