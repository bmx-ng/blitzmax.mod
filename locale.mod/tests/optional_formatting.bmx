' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleSource

' Neither the core nor the catalogue compiler should pull in regional tables.
If TLocaleNumberFormat.Available() Or TLocaleDateFormat.Available() Or TLocaleRelativeTimeFormat.Available() Then Throw "Unexpected renderer"
Local ctx:TLocaleContext=New TLocaleContext("en-US")
Local args:TMessageArg[]=[TMessageArg.CreateInt("n",1234)]
Local msg:TLocalisedMessage=TLocalisedMessage.CreatePlural("demo",1,"n",["","{n} item","","","","{n} items"],args)
If ctx.Render(msg)<>"1234 items" Then Throw "Plain plural failed"
If ctx.FormatTemplate("{n:number}",args)<>"{n:number}" Then Throw "Lost unavailable placeholder"
If ctx.FormatTemplate("{stamp:date}",[TMessageArg.CreateDateTime("stamp",New SDateTime(2026,3,5,0,0,0))])<>"{stamp:date}" Then Throw "Lost unavailable date"
If ctx.FormatTemplate("{n:relative:day}",args)<>"{n:relative:day}" Then Throw "Lost unavailable relative time"
For Local moduleName:String=EachIn ["BlitzMax.LocaleNumbers","BlitzMax.LocaleDates","BlitzMax.LocaleRelativeTime"]
	Local explained:Int
	Try
		If moduleName.EndsWith("Numbers") Then
			ctx.FormatNumber("1234")
		Else If moduleName.EndsWith("RelativeTime") Then
			ctx.FormatRelativeTime(-1,"day")
		Else
			ctx.FormatDate(New SDateTime(2026,3,5,0,0,0))
		End If
	Catch issue:String
		explained=issue.Contains(moduleName)
	End Try
	If Not explained Then Throw "Missing import guidance for "+moduleName
Next

Function CheckImports(source:TMessageFile,numbers:Int,dates:Int,decimals:Int=False,relative:Int=False)
	Local code:String=GenerateLocaleBindings(source)
	If code.Contains("Import BlitzMax.LocaleNumbers")<>numbers Then Throw "Unexpected number dependency"
	If code.Contains("Import BlitzMax.LocaleDates")<>dates Then Throw "Unexpected date dependency"
	If code.Contains("Import BlitzMax.LocaleRelativeTime")<>relative Then Throw "Unexpected relative time dependency"
	If code.Contains("Import Math.Decimal")<>decimals Then Throw "Unexpected decimal dependency"
End Function

Local source:TMessageFile=New TMessageFile
source.locale="en"
source.domain="demo"
Local items:TSourceMessage=New TSourceMessage
items.name="items"
items.id=1
items.pluralArgument="n"
items.forms[PLURAL_ONE]="{n} item"
items.forms[PLURAL_OTHER]="{n} items {{n:number}}"
Local arg:TSourcePlaceholder=New TSourcePlaceholder
arg.name="n"
arg.kind="integer"
items.placeholders=[arg]
source.messages=[items]
CheckImports(source,False,False)
items.forms[PLURAL_OTHER]="{n:relative:minute}"
CheckImports(source,False,False,False,True)
items.forms[PLURAL_OTHER]="{n:number} / {n:relative:minute}"
CheckImports(source,True,False,False,True)
items.forms[PLURAL_OTHER]="{n:number} items"
CheckImports(source,True,False)
Local detail:TSourceMessage=New TSourceMessage
detail.id=2
detail.name="detail"
detail.text="{value:time:short}"
Local param:TSourcePlaceholder=New TSourcePlaceholder
param.name="value"
param.kind="datetime"
detail.placeholders=[param]
source.messages=[items,detail]
CheckImports(source,True,True)
items.lifecycle="removed"
CheckImports(source,False,True)
detail.text="{value}"
CheckImports(source,False,True)
param.kind="decimal"
CheckImports(source,False,False,True)
detail.text="{value:currency:EUR}"
CheckImports(source,True,False,True)
Print "Optional formatter checks passed"
