SuperStrict
Framework BRL.StandardIO
Import BlitzMax.Locale

Function Check(actual:Int,expected:Int,description:String)
	If actual<>expected Then Throw description+" expected "+expected+" got "+actual
End Function

Local ctx:TLocaleContext=New TLocaleContext("pt_BR.UTF-8")
Check(ctx.CardinalCategory(0),PLURAL_ONE,"Brazilian zero")
ctx.locale="pt-PT"
Check(ctx.CardinalCategory(0),PLURAL_OTHER,"Portuguese zero")
Check(ctx.CardinalCategory(1),PLURAL_ONE,"European one")
Check(ctx.CardinalCategory("1.0"),PLURAL_OTHER,"European decimal")
Check(TLocalePluralRules.SelectInteger("PT_Latn_PT.UTF-8",0),PLURAL_OTHER,"script + region")
Check(TLocalePluralRules.SelectInteger("PT_BR",0),PLURAL_ONE,"regional fallback")
Check(TLocalePluralRules.SelectInteger("und",1),PLURAL_OTHER,"CLDR root")
Check(TLocalePluralRules.SelectInteger("ja",1),PLURAL_OTHER,"Japanese")
Check(TLocalePluralRules.SelectInteger("he",2),PLURAL_TWO,"Hebrew")
Check(TLocalePluralRules.SelectInteger("cy",6),PLURAL_MANY,"Welsh")
Check(TLocalePluralRules.SelectInteger("kw",40000),PLURAL_TWO,"Cornish thousands")
Check(TLocalePluralRules.SelectInteger("fr",1000000),PLURAL_MANY,"French million")
Check(TLocalePluralRules.SelectInteger("ru",Long("-9223372036854775808")),PLURAL_MANY,"minimum signed Long")
Check(TLocalePluralRules.SelectInteger("ru",Long("9007199254741001")),PLURAL_ONE,"above double precision")
Check(TLocalePluralRules.SelectDecimal("ru","-100000000000000000000000000000021"),PLURAL_ONE,"arbitrary precision")
Check(TLocalePluralRules.SelectDecimal("fr","1.1c6"),PLURAL_MANY,"compact million")
Check(TLocalePluralRules.SelectDecimal("cs","1.0"),PLURAL_MANY,"Czech visible fraction")
Check(TLocalePluralRules.SelectDecimal("is","1.010"),PLURAL_ONE,"trimmed fraction")
Check(TLocalePluralRules.SelectDecimal("sl","1.0"),PLURAL_FEW,"Slovenian decimals")
ctx.locale="en"
Check(ctx.OrdinalCategory(1),PLURAL_ONE,"first")
Check(ctx.OrdinalCategory(22),PLURAL_TWO,"second")
Check(ctx.OrdinalCategory(103),PLURAL_FEW,"third")
Check(ctx.OrdinalCategory(111),PLURAL_OTHER,"eleventh")
Check(ctx.CardinalCategory("1.0"),PLURAL_OTHER,"English decimal")
Local forms:String[]=["","one","","","","other"]
Local msg:TLocalisedMessage=TLocalisedMessage.CreatePlural("test",1,"n",forms,[TMessageArg.CreateDecimal("n","1.0")])
Check(ctx.PluralCategory(msg),PLURAL_OTHER,"typed decimal")
For Local language:String=EachIn ["de","fr","cy","ar","he","br","ru","ja","pl","kw","pt-PT","en","cs","sl","lt"]
	For Local ordinal:Int=0 To 1
		For Local decimals:Int=0 To 1
			Local values:String[]=TLocalePluralRules.Samples(language,decimals,ordinal)
			For Local i:Int=0 Until PLURAL_FORM_COUNT
				If values[i] Then Check(TLocalePluralRules.SelectDecimal(language,values[i],ordinal),i,language+" "+values[i])
			Next
		Next
	Next
Next
Local ranks:String[]=["","{n}st","{n}nd","{n}rd","","{n}th"]
Local second:TLocalisedMessage=TLocalisedMessage.CreatePlural("rank",1,"n",ranks,[TMessageArg.CreateInt("n",22)],True)
If ctx.Render(second)<>"22nd" Then Throw "ordinal message"
ctx.locale="fr"
If ctx.Render(second)<>"22nd" Then Throw "English ordinal fallback"
Check(ctx.PluralCategory(second),PLURAL_OTHER,"French ordinal")
Local fraction:TLocalisedMessage=TLocalisedMessage.CreatePlural("rank",1,"n",ranks,[TMessageArg.CreateDecimal("n","23.0")],True)
If ctx.Render(fraction)<>"23.0rd" Then Throw "decimal ordinal selector"
Print "CLDR plural rule checks passed"
