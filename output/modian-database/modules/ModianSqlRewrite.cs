using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using Microsoft.SqlServer.TransactSql.ScriptDom;

public static class ModianSqlRewrite
{
    public class Edit { public int Start; public int Length; public string Text; }
    public class RefInfo { public string Name; public string Alias; public string Database; }
    public class AuditResult { public string[] Writes; public string[] Executes; public string[] ExternalReads; }
    private static string Q(string value) { return "[" + value.Replace("]", "]]") + "]"; }
    private static TSqlFragment Parse(string sql)
    {
        IList<ParseError> errors;
        var fragment = new TSql160Parser(true).Parse(new StringReader(sql), out errors);
        if (errors.Count != 0) throw new InvalidOperationException(string.Join("; ", errors.Select(e => e.Line + ": " + e.Message)));
        return fragment;
    }
    private class Ctes : TSqlFragmentVisitor
    {
        public HashSet<string> Names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public override void ExplicitVisit(CommonTableExpression n) { Names.Add(n.ExpressionName.Value); base.ExplicitVisit(n); }
    }
    private class References : TSqlFragmentVisitor
    {
        public List<RefInfo> Values = new List<RefInfo>();
        public override void ExplicitVisit(NamedTableReference n)
        {
            Values.Add(new RefInfo { Name=n.SchemaObject.BaseIdentifier.Value, Alias=n.Alias == null ? null : n.Alias.Value,
                Database=n.SchemaObject.DatabaseIdentifier == null ? null : n.SchemaObject.DatabaseIdentifier.Value });
        }
    }
    private class Targets : TSqlFragmentVisitor
    {
        public HashSet<int> Offsets=new HashSet<int>();
        private void Add(TableReference r) { if(r!=null) Offsets.Add(r.StartOffset); }
        public override void ExplicitVisit(InsertSpecification n) { Add(n.Target); base.ExplicitVisit(n); }
        public override void ExplicitVisit(UpdateSpecification n) { Add(n.Target); base.ExplicitVisit(n); }
        public override void ExplicitVisit(DeleteSpecification n) { Add(n.Target); base.ExplicitVisit(n); }
    }
    private class Rewriter : TSqlFragmentVisitor
    {
        public string Source;
        public HashSet<string> Local, Known, Cte;
        public Dictionary<string,string> Overrides;
        public HashSet<int> TargetOffsets;
        public List<Edit> Edits = new List<Edit>();
        private bool Remote(string name) { return !Local.Contains(name) && Known.Contains(name); }
        private void Add(TSqlFragment node, string text) { Edits.Add(new Edit {Start=node.StartOffset,Length=node.FragmentLength,Text=text}); }
        public override void ExplicitVisit(NamedTableReference n)
        {
            var name=n.SchemaObject.BaseIdentifier.Value;
            if (name.StartsWith("#") || (n.SchemaObject.Identifiers.Count == 1 && Cte.Contains(name))) return;
            if (Overrides.ContainsKey(name)) { Add(n.SchemaObject, Overrides[name] + (n.Alias == null && !TargetOffsets.Contains(n.StartOffset) ? " AS " + Q(name) : "")); return; }
            if (Local.Contains(name)) { Add(n.SchemaObject, "[dbo]." + Q(name)); return; }
            if (!Remote(name)) { if(TargetOffsets.Contains(n.StartOffset)) return; throw new InvalidOperationException("Unresolved table reference: " + name); }
            Add(n.SchemaObject,Q(Source)+".[dbo]."+Q(name)+(n.Alias == null ? " AS "+Q(name) : ""));
        }
        public override void ExplicitVisit(TruncateTableStatement n)
        {
            var name=n.TableName.BaseIdentifier.Value;
            if(Overrides.ContainsKey(name)) Add(n.TableName,Overrides[name]);
            else if(Local.Contains(name)) Add(n.TableName,"[dbo]."+Q(name));
            else throw new InvalidOperationException("Unapproved truncate target: "+name);
        }
        public override void ExplicitVisit(ColumnReferenceExpression n)
        {
            if(n.MultiPartIdentifier==null) return;
            var ids=n.MultiPartIdentifier.Identifiers;
            bool star=n.ColumnType==ColumnType.Wildcard;
            int tableIndex=ids.Count-(star ? 1 : 2);
            if(tableIndex>=1) {
                string name=ids[tableIndex].Value;
                if(Remote(name) || Overrides.ContainsKey(name))
                    Add(n.MultiPartIdentifier,Q(name)+(star ? "" : "."+Q(ids[ids.Count-1].Value)));
            }
        }
        public override void ExplicitVisit(FunctionCall n)
        {
            var target=n.CallTarget as MultiPartIdentifierCallTarget;
            if(target!=null && target.MultiPartIdentifier.Identifiers.Count>0 && Known.Contains(n.FunctionName.Value))
                Add(target.MultiPartIdentifier,Q(Source)+".[dbo]");
            base.ExplicitVisit(n);
        }
    }
    public static string Rewrite(string sql, string source, string[] localNames, string[] knownNames, string[] overrideNames, string[] overrideTargets)
    {
        var root=Parse(sql); var ctes=new Ctes(); root.Accept(ctes); var targets=new Targets(); root.Accept(targets);
        var overrides=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        for(int i=0;i<overrideNames.Length;i++) overrides.Add(overrideNames[i],overrideTargets[i]);
        var visitor=new Rewriter { Source=source,Local=new HashSet<string>(localNames,StringComparer.OrdinalIgnoreCase),
            Known=new HashSet<string>(knownNames,StringComparer.OrdinalIgnoreCase),Cte=ctes.Names,Overrides=overrides,TargetOffsets=targets.Offsets };
        root.Accept(visitor);
        int previous=sql.Length;
        foreach(var edit in visitor.Edits.OrderByDescending(e=>e.Start)) {
            if(edit.Start+edit.Length>previous) throw new InvalidOperationException("Overlapping SQL rewrite edits.");
            sql=sql.Substring(0,edit.Start)+edit.Text+sql.Substring(edit.Start+edit.Length); previous=edit.Start;
        }
        Parse(sql);
        return sql;
    }
    private class Auditor : TSqlFragmentVisitor
    {
        public List<string> Writes=new List<string>(), Executes=new List<string>(), Reads=new List<string>();
        private string Target(TableReference table, FromClause from)
        {
            var named=table as NamedTableReference;
            if(named==null) return table is VariableTableReference ? "@variable" : "UNKNOWN";
            string name=named.SchemaObject.BaseIdentifier.Value;
            if(named.SchemaObject.DatabaseIdentifier!=null) return named.SchemaObject.DatabaseIdentifier.Value+".dbo."+name;
            if(from!=null) {
                var refs=new References(); from.Accept(refs);
                var resolved=refs.Values.FirstOrDefault(r=>string.Equals(r.Alias,name,StringComparison.OrdinalIgnoreCase));
                if(resolved!=null) return resolved.Database==null ? resolved.Name : resolved.Database+".dbo."+resolved.Name;
            }
            return name;
        }
        public override void ExplicitVisit(InsertSpecification n) { Writes.Add("INSERT:"+Target(n.Target,null)); base.ExplicitVisit(n); }
        public override void ExplicitVisit(UpdateSpecification n) { Writes.Add("UPDATE:"+Target(n.Target,n.FromClause)); base.ExplicitVisit(n); }
        public override void ExplicitVisit(DeleteSpecification n) { Writes.Add("DELETE:"+Target(n.Target,n.FromClause)); base.ExplicitVisit(n); }
        public override void ExplicitVisit(TruncateTableStatement n) { Writes.Add("TRUNCATE:"+(n.TableName.DatabaseIdentifier==null ? "" : n.TableName.DatabaseIdentifier.Value+".dbo.")+n.TableName.BaseIdentifier.Value); }
        public override void ExplicitVisit(SelectStatement n) { if(n.Into!=null) Writes.Add("SELECT INTO:"+n.Into.BaseIdentifier.Value); base.ExplicitVisit(n); }
        public override void ExplicitVisit(ExecuteStatement n) { Executes.Add("EXEC at line "+n.StartLine); base.ExplicitVisit(n); }
        public override void ExplicitVisit(NamedTableReference n) {
            if(n.SchemaObject.DatabaseIdentifier!=null) Reads.Add(n.SchemaObject.DatabaseIdentifier.Value+"."+(n.SchemaObject.SchemaIdentifier==null?"dbo":n.SchemaObject.SchemaIdentifier.Value)+"."+n.SchemaObject.BaseIdentifier.Value);
        }
    }
    public static AuditResult Audit(string sql)
    {
        var root=Parse(sql); var visitor=new Auditor(); root.Accept(visitor);
        return new AuditResult {Writes=visitor.Writes.Distinct().ToArray(),Executes=visitor.Executes.Distinct().ToArray(),ExternalReads=visitor.Reads.Distinct().OrderBy(x=>x).ToArray()};
    }
}
