' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleRelativeTime
Import BlitzMax.LocaleSource

Function Check(actual:String, expected:String)
	If actual<>expected Then Throw "Expected ["+expected+"] got ["+actual+"]"
End Function

If Not TLocaleRelativeTimeFormat.Available() Or TLocaleDateFormat.Available() Or TLocaleNumberFormat.Available() Then Throw "Unexpected format dependencies"
Local ctx:TLocaleContext=New TLocaleContext("en-US")
Check(ctx.FormatRelativeTime(-1,"day"),"yesterday")
Check(ctx.FormatRelativeTime(-1,"days",True),"1 day ago")
Check(ctx.FormatRelativeTime(-3,"minute"),"3 minutes ago")
Check(ctx.FormatRelativeTime(2,"weeks"),"in 2 weeks")
Check(ctx.FormatRelativeTime(0,"second"),"now")
Check(ctx.FormatRelativeTime(0,"day"),"today")
Check(ctx.FormatRelativeTime(1,"day"),"tomorrow")
Check(ctx.FormatRelativeTime(-1,"quarter"),"last quarter")
Check(ctx.FormatRelativeTime(1,"year",True),"in 1 year")
Check(ctx.FormatRelativeTime(Long("-9223372036854775808"),"hour"),"9,223,372,036,854,775,808 hours ago")
Local args:TMessageArg[]=[TMessageArg.CreateInt("offset",-1)]
Check(ctx.FormatTemplate("{offset:relative:day:auto} / {offset:relative:day:numeric}",args),"yesterday / 1 day ago")
ctx.locale="fr-FR"
Check(ctx.FormatRelativeTime(-2,"day"),"avant-hier")
ctx.locale="ru"
Check(ctx.FormatRelativeTime(-1,"minute"),"1 минуту назад")
Check(ctx.FormatRelativeTime(-3,"minute"),"3 минуты назад")
Check(ctx.FormatRelativeTime(-5,"minute"),"5 минут назад")
Check(ctx.FormatRelativeTime(-121,"minute"),"121 минуту назад")
ctx.locale="ar_EG"
Check(ctx.FormatRelativeTime(2,"minute"),"خلال دقيقتين")
Check(ctx.FormatRelativeTime(-3,"minute"),"قبل ٣ دقائق")
ctx.locale="en-IN"
Check(ctx.FormatRelativeTime(1234567,"year"),"in 12,34,567 years")
Local msg:TSourceMessage=New TSourceMessage
Local param:TSourcePlaceholder=New TSourcePlaceholder
param.name="offset"
param.kind="integer"
msg.placeholders=[param]
msg.name="updated"
msg.text="{offset:number} {offset:relative:day}"
ValidateTemplate(msg,"test")
For Local text:String=EachIn ["{offset:relative}","{offset:relative:}","{offset:relative:century}","{offset:relative:month:bad}","{offset:relative:week:auto:numeric}","{offset:relative:day} {offset:date}"]
	Local rejected:Int
	msg.text=text
	Try
		ValidateTemplate(msg,"test")
	Catch issue:String
		rejected=True
	End Try
	If Not rejected Then Throw "Accepted invalid template "+text
Next
msg.text="{offset:relative:week}"
For Local kind:String=EachIn ["string","decimal","datetime"]
	param.kind=kind
	Local rejected:Int
	Try
		ValidateTemplate(msg,"test")
	Catch issue:String
		rejected=True
	End Try
	If Not rejected Then Throw "Accepted "+kind+" as a relative offset"
Next
Print "Relative time checks passed"
