SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleSource
Import BlitzMax.LocaleDates
If Not TLocaleDateFormat.Available() Or TLocaleNumberFormat.Available() Then Throw "Expected only date formatting"

Function Check(actual:String,expected:String)
	If actual<>expected Then Throw "Expected ["+expected+"] got ["+actual+"]"
End Function

Local dt:SDateTime=New SDateTime(2026,3,5,15,4,9)
Local ctx:TLocaleContext=New TLocaleContext("en-US")
Local args:TMessageArg[]=[TMessageArg.CreateDateTime("stamp",dt)]
Check(ctx.FormatDateTime(dt,"full"),"Thursday, March 5, 2026 at 3:04:09 PM")
Check(ctx.FormatDate(dt,"short"),"3/5/26")
Check(ctx.FormatTemplate("{stamp:date:full} {stamp:time:short:24}",args),"Thursday, March 5, 2026 15:04")
Check(ctx.FormatTime(New SDateTime(2024,2,29,0,5,0),"short",12),"12:05 AM")
Check(ctx.FormatTime(New SDateTime(2024,2,29,12,5,0),"short",12),"12:05 PM")
ctx.locale="en_GB"
Check(ctx.FormatDate(dt,"short"),"05/03/2026")
Check(ctx.FormatTime(dt,"short"),"15:04")
ctx.locale="de-DE"
Check(ctx.FormatTemplate("{stamp:datetime:full:24}",args),"Donnerstag, 5. März 2026 um 15:04:09")
Check(ctx.FormatTemplate("{stamp:time:12}",args),"03:04:09 PM")
ctx.locale="ru-RU"
Check(ctx.FormatDate(dt,"long"),"5 марта 2026 г.")
ctx.locale="ar-EG"
Check(ctx.FormatTime(dt,"short",24),"١٥:٠٤")
ctx.locale="fr-FR"
Check(ctx.FormatDate(New SDateTime(2024,2,29,0,0,0),"full"),"jeudi 29 février 2024")
Local invalid:Int
Try
	ctx.FormatDate(New SDateTime(1900,2,29,0,0,0))
Catch problem:String
	invalid=True
End Try
If Not invalid Then Throw "Accepted invalid date"
Local msg:TSourceMessage=New TSourceMessage
Local param:TSourcePlaceholder=New TSourcePlaceholder
param.name="stamp"
param.kind="datetime"
msg.placeholders=[param]
msg.name="event"
msg.text="{stamp:date} {stamp:time:short:12}"
ValidateTemplate(msg,"test")
For Local text:String=EachIn ["{stamp:time:full}","{stamp:time:13}","{stamp:date:24}","{stamp:datetime:full:12:24}","{stamp:number}","{stamp:date} {stamp:percent}"]
	Local rejected:Int
	msg.text=text
	Try
		ValidateTemplate(msg,"test")
	Catch problem:String
		rejected=True
	End Try
	If Not rejected Then Throw "Invalid template accepted "+text
Next
ctx.locale="yo-NG"
Check(ctx.FormatTime(New SDateTime(2024,2,29,0,5,0),"short"),"0:5")
ctx.locale="zh-TW"
Check(ctx.FormatDate(dt,"short"),"2026/3/5")
Print "Date and time checks passed"
