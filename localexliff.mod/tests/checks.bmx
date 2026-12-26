SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleXLIFF

Local source:TMessageFile = New TMessageFile
source.locale = "en"
source.domain = "sample"
Local msg:TSourceMessage = New TSourceMessage
msg.name = "greet"
msg.id = 17
msg.text = " Hi {name} & <😀> {{x}} "
Local arg:TSourcePlaceholder = New TSourcePlaceholder
arg.name = "name"
arg.kind = "string"
msg.placeholders = [arg]
source.messages = [msg]
Local translation:TMessageFile = New TMessageFile
translation.domain = source.domain
translation.locale = "ar"
Local target:TSourceMessage = New TSourceMessage
target.name = msg.name
target.id = msg.id
target.placeholders = msg.placeholders
target.text = " مرحبا {name} 😀 "
translation.messages = [target]
Local xml:String = TLocaleXLIFF.Encode(source,translation)
Local report:TXLIFFImport = TLocaleXLIFF.Prepare(source,"ar",xml)
If report.entries.Length<>1 Or report.entries[0].text<>target.text Then Throw "Round trip failed"

Local originalEnglish:String=msg.text, originalTarget:String=target.text
arg.kind="decimal"
msg.text="Pay {name:currency:EUR}"
target.text="Zahle {name:currency:EUR}"
report=TLocaleXLIFF.Prepare(source,translation.locale,TLocaleXLIFF.Encode(source,translation))
Check(report.entries.Length=1 And report.entries[0].text=target.text,"formatted currency token")
msg.text=originalEnglish
target.text=originalTarget
arg.kind="string"

Function Check(ok:Int,label:String)
	If Not ok Then Throw label
End Function

Function Reject(source:TMessageFile,xml:String)
	Try
		TLocaleXLIFF.Prepare(source,"ar",xml)
	Catch reason:String
		Return
	End Try
	Throw "Expected document rejection"
End Function

Local plural:TSourceMessage = New TSourceMessage
plural.id = 51
plural.name = "count"
plural.pluralArgument = "n"
plural.description = "Items & names"
Local num:TSourcePlaceholder = New TSourcePlaceholder
num.name = "n"
num.kind = "integer"
plural.placeholders = [num,arg]
plural.forms[PLURAL_ONE] = "One for {name}"
plural.forms[PLURAL_OTHER] = "{n} for {name}"
Local translated:TSourceMessage = New TSourceMessage
translated.id = plural.id
translated.name = plural.name
translated.pluralArgument = "n"
translated.placeholders = plural.placeholders
translated.forms[PLURAL_ZERO] = "لا شيء"
translated.forms[PLURAL_OTHER] = "{name} — {n}"
translated.translated = False
translated.translationState = "review"
Local empty:TSourceMessage = New TSourceMessage
empty.name = "new"
empty.id = 70
empty.text = "New"
source.messages :+ [plural,empty]
translation.messages :+ [translated]
xml = TLocaleXLIFF.Encode(source,translation)
If AppArgs.Length>1 Then SaveText(xml,AppArgs[1],ETextStreamFormat.UTF8,False)
report = TLocaleXLIFF.Prepare(source,"ar",xml)
Check(Not report.issues.Length And report.missing=1 And report.entries.Length=2,"plural units "+" ".Join(report.issues))
Check(report.entries[0].translated And report.entries[1].translationState="review","status")
Check(report.entries[1].forms[PLURAL_ZERO]="لا شيء" And report.entries[1].forms[PLURAL_OTHER]="{name} — {n}" And Not report.entries[1].forms[PLURAL_ONE],"sparse plural")
Check(xml.Contains("id=~qtwo~q") And xml.Contains("id=~qfew~q"),"target categories")
Reject(source,xml.Replace("trgLang=~qar~q","trgLang=~qde~q"))
Reject(source,xml.Replace("original=~qsample~q","original=~qwrong~q"))
Reject(source,xml.Replace("id=~q51~q","id=~q17~q"))
For Local changed:String = EachIn [xml.Replace(" Hi "," Bye "),xml.Replace("name:string~q bmx:fingerprint=~q"+WordingFingerprint(msg),"name:integer~q bmx:fingerprint=~q"+WordingFingerprint(msg)), ..
	xml.Replace("id=~qfew~q","id=~qone~q"),xml.Replace("id=~q51~q","id=~q451~q"),xml.Replace("equiv=~q{n}~q","equiv=~q{count}~q"), ..
	xml.Replace("<target> مرحبا ","<target><bad/>"),xml.Replace("<ph id=~qtext_name_1~q equiv=~q{name}~q disp=~q{name}~q/> 😀","😀")]
	report = TLocaleXLIFF.Prepare(source,"ar",changed)
	Check(report.issues.Length=1 And report.entries.Length=1,"skip invalid unit "+" ".Join(report.issues))
Next
report = TLocaleXLIFF.Prepare(source,"ar",xml.Replace("state=~qfinal~q","state=~qtranslated~q"))
Check(report.entries[0].translationState="draft","translated is a draft")
report = TLocaleXLIFF.Prepare(source,"ar",xml.Replace("state=~qfinal~q","state=~qreviewed~q"))
Check(report.entries[0].translated,"reviewed is confirmed")
target.translated = False
target.translationState = "review-empty"
report = TLocaleXLIFF.Prepare(source,"ar",TLocaleXLIFF.Encode(source,translation))
Check(report.entries[0].translationState="review-empty" And Not report.entries[0].text,"empty review")
plural.ordinal=True
translated.ordinal=True
Local positions:String=TLocaleXLIFF.Encode(source,translation)
Local positionsReport:TXLIFFImport=TLocaleXLIFF.Prepare(source,"ar",positions)
Check(FindById(positionsReport.entries,51).ordinal,"ordinal XLIFF round trip")
plural.ordinal=False
translated.ordinal=False
Check(TLocaleXLIFF.Prepare(source,"ar",positions).issues.Length>0,"reject a changed plural rule")
Print "XLIFF checks passed"

' Optional end-to-end fixture using a real catalogue pair.
If AppArgs.Length=4 Then
	source = TMessageFile.Load(AppArgs[2])
	translation = TMessageFile.Load(AppArgs[3],True)
	xml = TLocaleXLIFF.Encode(source,translation)
	SaveText(xml,AppArgs[1],ETextStreamFormat.UTF8,False)
	report = TLocaleXLIFF.Prepare(source,translation.locale,xml)
	Check(Not report.issues.Length,"Invalid entries "+" ".Join(report.issues))
	For Local original:TSourceMessage = EachIn source.messages
		If original.lifecycle Then Continue
		Local prior:TSourceMessage = FindById(translation.messages,original.id)
		Local imported:TSourceMessage = FindById(report.entries,original.id)
		Local state:String = EffectiveTranslationState(original,prior)
		Check(state=EffectiveTranslationState(original,imported),original.name+" state")
		If state<>"missing" And state<>"review-empty" Then Check(WordingFingerprint(prior)=WordingFingerprint(imported),original.name+" content")
	Next
	Print translation.locale+" round trip "+report.entries.Length+" entries, "+report.missing+" missing"
End If
