using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text.RegularExpressions;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

public static class DbUsageSourceScanner
{
    public class MethodInfo {
        public string Id,Project,File,Class,Name,ReturnType,Body,Category;
        public int Line; public bool Root; public string[] Bases;
        public List<CallInfo> Calls=new List<CallInfo>();
        public List<MemberInfo> Members=new List<MemberInfo>();
        public List<LiteralInfo> Literals=new List<LiteralInfo>();
        public Dictionary<string,string> Variables=new Dictionary<string,string>();
        public List<string> EntitySets=new List<string>();
    }
    public class CallInfo { public string Name,Receiver;public string[] Types;public int Line; }
    public class MemberInfo { public string Name,Receiver;public int Line;public string Operation; }
    public class LiteralInfo { public string Value,Context;public int Line;public bool Dynamic; }
    public class FieldInfo { public string Id,Project,File,Class,Name;public int Line;public List<LiteralInfo> Literals=new List<LiteralInfo>(); }
    public class ModelInfo { public string Project,File,Class,Table,Schema;public int Line; }
    public class SetInfo { public string Project,File,Context,Property,Entity;public int Line; }
    public class Result { public List<MethodInfo> Methods=new List<MethodInfo>(); public List<FieldInfo> Fields=new List<FieldInfo>();public List<ModelInfo> Models=new List<ModelInfo>();public List<SetInfo> Sets=new List<SetInfo>();public List<string> ParseDiagnostics=new List<string>(); }
    private static int Line(SyntaxNode n) { return n.GetLocation().GetLineSpan().StartLinePosition.Line+1; }
    private static string TypeName(TypeSyntax t) {
        if(t==null)return "";
        var s=t.ToString();int p=s.LastIndexOf('.');return p<0?s:s.Substring(p+1);
    }
    private static string Owner(SyntaxNode n) { var t=n.Ancestors().OfType<TypeDeclarationSyntax>().FirstOrDefault(); return t==null?"Program":t.Identifier.ValueText; }
    private static string Receiver(ExpressionSyntax x) { return x==null?"":x.ToString(); }
    private static bool Interesting(string s, HashSet<string> known) {
        return Regex.IsMatch(s,@"(?is)^\s*(?:SELECT|INSERT|UPDATE|DELETE|EXEC(?:UTE)?|CREATE|ALTER|DROP|TRUNCATE|WITH|DECLARE|IF|BEGIN|SET|MERGE|PRAGMA)\b") || known.Contains(s.Trim().Replace("[", "").Replace("]", "")) ||
          Regex.IsMatch(s,@"(?is)^\s*(?:dbo\.)?(?:TaxGoverment|Usp_)\w+\s+(?:N?'|\{|@)") ||
          (s.Length<256 && Regex.IsMatch(s,@"(?i)^(?:dbo\.)?(?:Tax|Omid|NewTax|Rima_|UV_|Uv_|vwTax|vw_Tax|tEntity|tErrors|tSend|tTis|tTax|Usp_)[A-Za-z0-9_]+$"));
    }
    private static string Context(SyntaxNode n) {
        var a=n.Ancestors().FirstOrDefault(x=>x is InvocationExpressionSyntax || x is ObjectCreationExpressionSyntax || x is ImplicitObjectCreationExpressionSyntax || x is AttributeSyntax);
        if(a is InvocationExpressionSyntax)return ((InvocationExpressionSyntax)a).Expression.ToString();
        if(a is ObjectCreationExpressionSyntax)return "new "+((ObjectCreationExpressionSyntax)a).Type;
        if(a is ImplicitObjectCreationExpressionSyntax)return "new implicit";
        if(a is AttributeSyntax)return "attribute "+((AttributeSyntax)a).Name;
        return "value";
    }
    private static List<LiteralInfo> Literals(SyntaxNode node,HashSet<string> known) {
        var result=new List<LiteralInfo>();
        foreach(var n in node.DescendantNodesAndSelf()) {
            if(n is LiteralExpressionSyntax && ((LiteralExpressionSyntax)n).IsKind(SyntaxKind.StringLiteralExpression)) {
                var s=((LiteralExpressionSyntax)n).Token.ValueText;
                if(Interesting(s,known))result.Add(new LiteralInfo{Value=s,Line=Line(n),Context=Context(n)});
            } else if(n is InterpolatedStringExpressionSyntax) {
                var b=new System.Text.StringBuilder();int i=0;
                foreach(var c in ((InterpolatedStringExpressionSyntax)n).Contents) {
                    if(c is InterpolatedStringTextSyntax)b.Append(((InterpolatedStringTextSyntax)c).TextToken.ValueText);
                    else b.Append("__dynamic"+(i++)+"__");
                }
                string s=b.ToString();if(Interesting(s,known))result.Add(new LiteralInfo{Value=s,Line=Line(n),Context=Context(n),Dynamic=true});
            }
        }
        return result;
    }
    private static void Fill(MethodInfo m,SyntaxNode node,HashSet<string> known) {
        m.Literals=Literals(node,known);
        foreach(var v in node.DescendantNodes().OfType<VariableDeclaratorSyntax>()) {
            var decl=v.Parent as VariableDeclarationSyntax;if(decl==null)continue;
            string type=TypeName(decl.Type);
            if(type=="var" && v.Initializer!=null) {
                var creation=v.Initializer.Value as ObjectCreationExpressionSyntax;
                if(creation!=null)type=TypeName(creation.Type);
            }
            m.Variables[v.Identifier.ValueText]=type;
        }
        foreach(var call in node.DescendantNodes().OfType<InvocationExpressionSyntax>()) {
            SimpleNameSyntax name=null;string receiver="";
            var member=call.Expression as MemberAccessExpressionSyntax;
            if(member!=null){name=member.Name;receiver=Receiver(member.Expression);}
            else name=call.Expression as SimpleNameSyntax;
            if(name==null)continue;
            var generic=name as GenericNameSyntax;
            var types=generic==null?new string[0]:generic.TypeArgumentList.Arguments.Select(TypeName).ToArray();
            m.Calls.Add(new CallInfo{Name=name.Identifier.ValueText,Receiver=receiver,Types=types,Line=Line(call)});
            if(name.Identifier.ValueText=="Set" && types.Length==1)m.EntitySets.Add(types[0]);
        }
        foreach(var creation in node.DescendantNodes().OfType<ObjectCreationExpressionSyntax>())
            m.Calls.Add(new CallInfo{Name="#ctor",Receiver=TypeName(creation.Type),Types=new string[0],Line=Line(creation)});
        foreach(var member in node.DescendantNodes().OfType<MemberAccessExpressionSyntax>()) {
            string operation="reference";
            if(member.Parent is MemberAccessExpressionSyntax) {
                string next=((MemberAccessExpressionSyntax)member.Parent).Name.Identifier.ValueText;
                operation=new[]{"Add","AddRange","AddOrUpdate","Remove","RemoveRange","Attach"}.Contains(next)?"write":"read";
            }
            m.Members.Add(new MemberInfo{Name=member.Name.Identifier.ValueText,Receiver=Receiver(member.Expression),Line=Line(member),Operation=operation});
        }
        foreach(var identifier in node.DescendantNodes().OfType<IdentifierNameSyntax>())
            if(!(identifier.Parent is MemberAccessExpressionSyntax))
                m.Members.Add(new MemberInfo{Name=identifier.Identifier.ValueText,Receiver="",Line=Line(identifier),Operation="identifier"});
    }
    public static Result Scan(string root,string[] files,string[] objectNames) {
        var result=new Result();var known=new HashSet<string>(objectNames,StringComparer.OrdinalIgnoreCase);
        foreach(var file in files) {
            var relative=Path.GetRelativePath(root,file).Replace('\\','/');string project=relative.Split('/')[0];
            if(project=="Tests")project=string.Join("/",relative.Split('/').Take(2));
            var tree=CSharpSyntaxTree.ParseText(File.ReadAllText(file),new CSharpParseOptions(LanguageVersion.Preview,preprocessorSymbols:new[]{"DEBUG","TRACE"}),file);
            var syntax=tree.GetRoot();
            foreach(var invocation in syntax.DescendantNodes().OfType<InvocationExpressionSyntax>()) {
                var member=invocation.Expression as MemberAccessExpressionSyntax;
                if(member==null || member.Name.Identifier.ValueText!="ToTable" || invocation.ArgumentList.Arguments.Count==0)continue;
                var literal=invocation.ArgumentList.Arguments[0].Expression as LiteralExpressionSyntax;
                var entity=member.Expression.DescendantNodesAndSelf().OfType<GenericNameSyntax>().FirstOrDefault(n=>n.Identifier.ValueText=="Entity");
                if(literal!=null && entity!=null && entity.TypeArgumentList.Arguments.Count==1)
                    result.Models.Add(new ModelInfo{Project=project,File=relative,Class=TypeName(entity.TypeArgumentList.Arguments[0]),Table=literal.Token.ValueText,Schema="dbo",Line=Line(invocation)});
            }
            foreach(var error in tree.GetDiagnostics().Where(d=>d.Severity==DiagnosticSeverity.Error).Take(5))result.ParseDiagnostics.Add(relative+":"+error.Location.GetLineSpan().StartLinePosition.Line+":"+error.Id);
            foreach(var type in syntax.DescendantNodes().OfType<TypeDeclarationSyntax>()) {
                var bases=type.BaseList==null?new string[0]:type.BaseList.Types.Select(x=>TypeName(x.Type)).ToArray();
                var fieldTypes=new Dictionary<string,string>();
                if(type.ParameterList!=null)foreach(var parameter in type.ParameterList.Parameters)fieldTypes[parameter.Identifier.ValueText]=TypeName(parameter.Type);
                foreach(var field in type.Members.OfType<FieldDeclarationSyntax>()) foreach(var v in field.Declaration.Variables)fieldTypes[v.Identifier.ValueText]=TypeName(field.Declaration.Type);
                string mapped=type.Identifier.ValueText,schema="dbo";bool tableAttribute=false;
                foreach(var attr in type.AttributeLists.SelectMany(x=>x.Attributes)) {
                    if(attr.Name.ToString().EndsWith("Table") && attr.ArgumentList!=null) {
                        var arg=attr.ArgumentList.Arguments.FirstOrDefault();var literal=arg==null?null:arg.Expression as LiteralExpressionSyntax;
                        if(literal!=null){mapped=literal.Token.ValueText;tableAttribute=true;}
                        foreach(var a in attr.ArgumentList.Arguments)if(a.NameEquals!=null && a.NameEquals.Name.Identifier.ValueText=="Schema" && a.Expression is LiteralExpressionSyntax)schema=((LiteralExpressionSyntax)a.Expression).Token.ValueText;
                    }
                }
                if(tableAttribute)result.Models.Add(new ModelInfo{Project=project,File=relative,Class=type.Identifier.ValueText,Table=mapped,Schema=schema,Line=Line(type)});
                foreach(var property in type.Members.OfType<PropertyDeclarationSyntax>()) {
                    var generic=property.Type.DescendantNodesAndSelf().OfType<GenericNameSyntax>().FirstOrDefault(x=>x.Identifier.ValueText=="DbSet");
                    if(generic!=null)result.Sets.Add(new SetInfo{Project=project,File=relative,Context=type.Identifier.ValueText,Property=property.Identifier.ValueText,Entity=TypeName(generic.TypeArgumentList.Arguments[0]),Line=Line(property)});
                    if(property.ExpressionBody!=null || property.AccessorList!=null || property.Initializer!=null) {
                        var p=new MethodInfo{Id=project+"|"+type.Identifier.ValueText+"|"+property.Identifier.ValueText+"|"+Line(property),Project=project,File=relative,Class=type.Identifier.ValueText,Name=property.Identifier.ValueText,Line=Line(property),ReturnType=TypeName(property.Type),Body=property.ToString(),Bases=bases,Category="property",Variables=new Dictionary<string,string>(fieldTypes)};
                        Fill(p,property,known);result.Methods.Add(p);
                    }
                }
                foreach(var method in type.Members) {
                    var md=method as MethodDeclarationSyntax;var ctor=method as ConstructorDeclarationSyntax;
                    if(md==null && ctor==null)continue;
                    string name=md==null?"#ctor":md.Identifier.ValueText;
                    bool isPublic=md!=null && md.Modifiers.Any(x=>x.IsKind(SyntaxKind.PublicKeyword));
                    bool noAction=md!=null && md.AttributeLists.SelectMany(x=>x.Attributes).Any(x=>x.Name.ToString().Contains("NonAction"));
                    bool rootMethod=(isPublic && type.Identifier.ValueText.EndsWith("Controller") && !noAction) ||
                        name=="Main" || name=="Application_Start" || (new[]{"Execute","ExecuteAsync","OnStart","StartAsync"}.Contains(name) && bases.Any(b=>new[]{"IJob","BackgroundService","ServiceBase","IHostedService"}.Contains(b)));
                    var info=new MethodInfo{Id=project+"|"+type.Identifier.ValueText+"|"+name+"|"+Line(method),Project=project,File=relative,Class=type.Identifier.ValueText,Name=name,Line=Line(method),Root=rootMethod,ReturnType=md==null?"":TypeName(md.ReturnType),Body=method.ToString(),Bases=bases,Category="method",Variables=new Dictionary<string,string>(fieldTypes)};
                    var pars=md==null?ctor.ParameterList.Parameters:md.ParameterList.Parameters;
                    foreach(var p in pars)info.Variables[p.Identifier.ValueText]=TypeName(p.Type);
                    Fill(info,method,known);result.Methods.Add(info);
                }
                foreach(var field in type.Members.OfType<FieldDeclarationSyntax>()) foreach(var v in field.Declaration.Variables) {
                    if(v.Initializer==null)continue;
                    result.Fields.Add(new FieldInfo{Id=project+"|"+type.Identifier.ValueText+"|"+v.Identifier.ValueText,Project=project,File=relative,Class=type.Identifier.ValueText,Name=v.Identifier.ValueText,Line=Line(v),Literals=Literals(v.Initializer,known)});
                    if(!field.Modifiers.Any(x=>x.IsKind(SyntaxKind.ConstKeyword))) {
                        var init=new MethodInfo{Id=project+"|"+type.Identifier.ValueText+"|#initializer|"+Line(v),Project=project,File=relative,Class=type.Identifier.ValueText,Name="#initializer",Line=Line(v),Body=v.Initializer.ToString(),Bases=bases,Category="initializer",Variables=new Dictionary<string,string>(fieldTypes)};
                        Fill(init,v.Initializer,known);result.Methods.Add(init);
                    }
                }
            }
            var globals=syntax.ChildNodes().OfType<GlobalStatementSyntax>().ToArray();
            if(globals.Length>0) {
                var main=new MethodInfo{Id=project+"|Program|#top|1",Project=project,File=relative,Class="Program",Name="#top",Line=1,Root=true,Body=string.Join("\n",globals.Select(x=>x.ToString())),Bases=new string[0],Category="top-level"};
                foreach(var g in globals)Fill(main,g,known);
                main.Literals=globals.SelectMany(g=>Literals(g,known)).ToList();result.Methods.Add(main);
            }
        }
        return result;
    }
}
