SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleSource

Function Check(ok:Int,why:String)
	If Not ok Then Throw why
End Function

Function Invalid(text:String,kind:String="string")
	Local msg:TSourceMessage=New TSourceMessage
	msg.text=text
	Local p:TSourcePlaceholder=New TSourcePlaceholder
	p.name="role"
	p.kind=kind
	msg.placeholders=[p]
	Try
		ValidateTemplate(msg,"test")
	Catch problem:String
		Return
	End Try
	Throw "Accepted malformed select "+text
End Function

Local ctx:TLocaleContext=New TLocaleContext("en")
Local selectRole:String="{role:select}{:admin}Owner{:other}Guest{:end}"
Local hello:String="{formality:select}{:other}Hi{:formal}Welcome{:end} {name}!"
Local args:TMessageArg[]=[TMessageArg.Create("role","admin"),TMessageArg.Create("formality","formal"),TMessageArg.Create("name","{role}")]
Check(ctx.FormatTemplate(selectRole+" "+hello,args)="Owner Welcome {role}!","siblings, named substitution is literal")
Check(ctx.FormatTemplate(selectRole,Null)="Guest","missing argument")
Check(ctx.FormatTemplate(selectRole,[TMessageArg.Create("role","Admin")])="Guest","case sensitive fallback")
Check(ctx.FormatTemplate("{{role:select}} {{:end}}",args)="{role:select} {:end}","escaped markers")
Local nested:String="{gender:select}{:female}Her "+selectRole+"{:other}Their "+hello+"{:end}"
Check(ctx.FormatTemplate(nested,args)="Their Welcome {role}!","skip nested branch")
Check(ctx.FormatTemplate(nested,args+[TMessageArg.Create("gender","female")])="Her Owner","nested match")
Local forms:String[]=["","{n} "+selectRole,"","","","{n} "+hello]
Check(ctx.Render(TLocalisedMessage.CreatePlural("test",1,"n",forms,args+[TMessageArg.CreateInt("n",1)]))="1 Owner","plural with select")
Invalid("{role:select}{:admin}Owner{:end}")
Invalid("{role:select}{:other}Guest")
Invalid("{role:select}{:other}A{:other}B{:end}")
Invalid("{role:select}x{:other}A{:end}")
Invalid("{role:select}{:other}{bad}{:end}")
Invalid("{role}{:end}")
Invalid(selectRole+"{role:number}")
Invalid(selectRole,"integer")
Invalid("{role:select}{:bad key}A{:other}B{:end}")
Invalid("{role:select}{:admin}A{:admin}B{:other}C{:end}")
Check(ctx.FormatTemplate("{grammaticalCase:select}{:dative}dem{:other}der{:end}",[TMessageArg.Create("grammaticalCase","dative")])="dem","case selection")
Local deep:String="{role}"
For Local i:Int=1 To 17
	deep="{role:select}{:other}"+deep+"{:end}"
Next
Invalid(deep)
Local header:String="format = 1~ndomain = ~qdemo~q~nlocale = "
Local entry:String="~n[[message]]~nid = 1~nname = ~qtitle~q~nplaceholders = [{ name = ~qrole~q, type = ~qstring~q }]~ntext = "
Local en:TMessageFile=TMessageFile.Parse(header+"~qen~q~nnext_id = 2"+entry+TomlQuote(selectRole))
Local de:TMessageFile=TMessageFile.Parse(header+"~qde~q"+entry+TomlQuote("{role:select}{:other}Gast{:admin}Leitung{:end}"))
Check(GenerateLocaleBindings(en).Contains("Title:TLocalisedMessage(role:String)"),"string selector binding")
Local implicitDe:TMessageFile=TMessageFile.Parse(header+"~qde~q"+entry+TomlQuote("{role:select}{:other}Gast{:end}")+"~nvariant_fallbacks = ~q5/#role/admin~q")
If AppArgs.Length>1 Then
	CompileCatalogue(en,de,AppArgs[1])
	Local german:TLocaleContext=New TLocaleContext("de")
	german.LoadCatalogue(AppArgs[1])
	Check(german.Render(TLocalisedMessage.Create("demo",1,selectRole,args))="Leitung","compiled translated select")
	Local synced:String=AppArgs[1]+".toml"
	SyncTranslation(en,"de",implicitDe,synced)
	Local restored:TMessageFile=TMessageFile.Load(synced)
	Check(restored.messages[0].variantFallbacks="5/#role/admin","sync preserves deliberate fallback")
	CompileCatalogue(en,restored,AppArgs[1]+".fallback")
	Local fallback:TLocaleContext=New TLocaleContext("de")
	fallback.LoadCatalogue(AppArgs[1]+".fallback")
	Check(fallback.Render(TLocalisedMessage.Create("demo",1,selectRole,args))="Gast","omitted key uses other at runtime")
End If
Print "Locale select checks passed"
