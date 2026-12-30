using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using Microsoft.SqlServer.TransactSql.ScriptDom;

public static class DbUsageSqlReferences
{
    public class Ref {
        public string Name,Schema,Database,Server,Mode,Owner,Kind;
        public int Line;
    }
    public class Result { public List<Ref> References=new List<Ref>();public List<Ref> Definitions=new List<Ref>();public List<string> Errors=new List<string>();public int DynamicExecs; }
    private static SchemaObjectName NameOf(object node) {
        for(int i=0;i<6 && node!=null;i++) {
            if(node is SchemaObjectName)return (SchemaObjectName)node;
            var t=node.GetType();var p=t.GetProperty("SchemaObjectName")??t.GetProperty("ProcedureReference")??t.GetProperty("Name");
            if(p==null)return null;node=p.GetValue(node,null);
        }
        return null;
    }
    private static Ref From(SchemaObjectName n,string mode,string owner,int line,string kind="?") {
        if(n==null || n.BaseIdentifier==null)return null;
        return new Ref{Name=n.BaseIdentifier.Value,Schema=n.SchemaIdentifier==null?"dbo":n.SchemaIdentifier.Value,
            Database=n.DatabaseIdentifier==null?null:n.DatabaseIdentifier.Value,Server=n.ServerIdentifier==null?null:n.ServerIdentifier.Value,
            Mode=mode,Owner=owner,Line=line,Kind=kind};
    }
    private class Ctes : TSqlFragmentVisitor {
        public HashSet<string> Names=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> Aliases=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        public override void ExplicitVisit(CommonTableExpression n){Names.Add(n.ExpressionName.Value);base.ExplicitVisit(n);}
        public override void ExplicitVisit(NamedTableReference n){if(n.Alias!=null)Aliases.Add(n.Alias.Value);}
    }
    private class Collector : TSqlFragmentVisitor {
        public Result Output;public string Owner;public HashSet<string> Cte,Aliases;
        private void Add(Ref r){if(r!=null && !r.Name.StartsWith("#") && !r.Name.StartsWith("@") && !r.Name.Contains("__dynamic"))Output.References.Add(r);}
        public override void ExplicitVisit(NamedTableReference n){
            if(n.SchemaObject.Identifiers.Count==1 && (Cte.Contains(n.SchemaObject.BaseIdentifier.Value)||Aliases.Contains(n.SchemaObject.BaseIdentifier.Value)))return;
            Add(From(n.SchemaObject,"data",Owner,n.StartLine));
        }
        public override void ExplicitVisit(ExecutableProcedureReference n){
            var name=NameOf(n);if(name==null)Output.DynamicExecs++;else Add(From(name,"execute",Owner,n.StartLine,"P"));base.ExplicitVisit(n);
        }
        public override void ExplicitVisit(ExecutableStringList n){
            Output.DynamicExecs++;
            foreach(var text in n.Strings.OfType<StringLiteral>()){
                var nested=Parse(text.Value,1);
                Output.References.AddRange(nested.References);Output.Definitions.AddRange(nested.Definitions);
            }
            base.ExplicitVisit(n);
        }
        public override void ExplicitVisit(TruncateTableStatement n){Add(From(n.TableName,"write",Owner,n.StartLine,"U"));}
        public override void ExplicitVisit(CreateTableStatement n){var r=From(n.SchemaObjectName,"definition",Owner,n.StartLine,"U");if(r!=null)Output.Definitions.Add(r);base.ExplicitVisit(n);}
        public override void ExplicitVisit(FunctionCall n){
            var name=n.FunctionName.Value;
            if(new[]{"OBJECT_ID","COL_LENGTH"}.Contains(name.ToUpperInvariant()) && n.Parameters.Count>0 && n.Parameters[0] is StringLiteral){
                string text=((StringLiteral)n.Parameters[0]).Value;
                var parts=text.Replace("[", "").Replace("]", "").Split('.');
                var r=new Ref{Name=parts[parts.Length-1],Schema=parts.Length>=2?parts[parts.Length-2]:"dbo",Database=parts.Length>=3?parts[parts.Length-3]:null,Mode="check",Owner=Owner,Kind="?",Line=n.StartLine};
                if(n.Parameters.Count>1 && n.Parameters[1] is StringLiteral && name.ToUpperInvariant()=="OBJECT_ID")r.Kind=((StringLiteral)n.Parameters[1]).Value;
                Add(r);
            }
            var target=n.CallTarget as MultiPartIdentifierCallTarget;
            if(target!=null){var ids=target.MultiPartIdentifier.Identifiers;Add(new Ref{Name=name,Schema=ids.Count>0?ids[ids.Count-1].Value:"dbo",Database=ids.Count>1?ids[ids.Count-2].Value:null,Server=ids.Count>2?ids[ids.Count-3].Value:null,Mode="function",Owner=Owner,Kind="FN",Line=n.StartLine});}
            base.ExplicitVisit(n);
        }
    }
    public static Result Parse(string sql,int depth=0){
        var result=new Result();if(depth>2)return result;
        // string.Format parameters stand for values, not SQL syntax. Preserve
        // the surrounding identifier tokens while making templates parsable.
        sql=Regex.Replace(sql,@"\{\d+(?:[^{}]*)\}","0");
        IList<ParseError> errors;var root=new TSql160Parser(true).Parse(new StringReader(sql),out errors);
        foreach(var error in errors.Take(4))result.Errors.Add(error.Line+": "+error.Message);
        var script=root as TSqlScript;if(script==null)return result;
        foreach(var batch in script.Batches)foreach(var statement in batch.Statements){
            string type=statement.GetType().Name;string kind=type.Contains("Procedure")?"P":type.Contains("View")?"V":type.Contains("Function")?"FN":null;
            string owner=null;
            if(kind!=null && (type.StartsWith("Create")||type.StartsWith("Alter"))){
                var def=From(NameOf(statement),"definition",null,statement.StartLine,kind);
                if(def!=null){owner=def.Schema+"."+def.Name;def.Owner=owner;result.Definitions.Add(def);}
            }
            var ctes=new Ctes();statement.Accept(ctes);
            statement.Accept(new Collector{Output=result,Owner=owner,Cte=ctes.Names,Aliases=ctes.Aliases});
        }
        return result;
    }
}
