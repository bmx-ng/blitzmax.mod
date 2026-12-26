SuperStrict
Framework BRL.StandardIO
Import BRL.TextStream
Import BlitzMax.LocaleGettext
Import BlitzMax.LocaleXLIFF

Function Check(ok:Int,label:String)
	If Not ok Then Throw label
End Function

Local en:TMessageFile=New TMessageFile, fr:TMessageFile=New TMessageFile
en.locale="en"
fr.locale="fr"
en.domain="example"
fr.domain=en.domain
Local msg:TSourceMessage=New TSourceMessage, target:TSourceMessage=New TSourceMessage
en.messages=[msg]
fr.messages=[target]
msg.id=7
msg.name="welcome"
For Local name:String=EachIn ["gender","tone","name"]
	Local arg:TSourcePlaceholder=New TSourcePlaceholder
	arg.name=name
	arg.kind="string"
	msg.placeholders:+[arg]
Next
target.placeholders=msg.placeholders
target.id=7
target.name=msg.name
msg.text="{gender:select}{:female}{tone:select}{:formal}Madam{:other}Hello{:end}{:male}Sir{:other}Welcome{:end}, {name}!"
target.text="{gender:select}{:other}Bienvenue{:female}{tone:select}{:other}Salut{:formal}Madame{:end}{:extra}Coucou{:end}, {name} !"
target.variantFallbacks="5/#gender/male"
Local po:String=TLocaleGettext.Encode(en,fr), xml:String=TLocaleXLIFF.Encode(en,fr)
If AppArgs.Length>1 Then
	SaveText(po,AppArgs[1]+".po",ETextStreamFormat.UTF8,False)
	SaveText(xml,AppArgs[1]+".xlf",ETextStreamFormat.UTF8,False)
End If
If AppArgs.Length>2 Then
	Local sorted:TGettextImport=TLocaleGettext.Prepare(en,"fr",LoadText(AppArgs[2]))
	Check(sorted.entries.Length=1 And sorted.entries[0].text=target.text And sorted.entries[0].variantFallbacks=target.variantFallbacks,"external PO round trip")
End If
Check(po.Contains("msgid ~qMadam~q~nmsgstr ~qMadame~q") And xml.Contains("<source>Madam</source><target>Madame</target>"),"separate branch")
Check(Not po.Contains(":select}") And Not xml.Contains(":select}"),"no expression syntax")
Local changed:String=target.text.Replace("Madame","Chère madame")
Local blocks:String[]=po.Split("~n~n"), reversed:String=blocks[0]
For Local i:Int=blocks.Length-1 To 1 Step -1
	reversed:+"~n~n"+blocks[i]
Next
Local report:TGettextImport=TLocaleGettext.Prepare(en,"fr",reversed.Replace("Madame","Chère madame"))
Local x:TXLIFFImport=TLocaleXLIFF.Prepare(en,"fr",xml.Replace("Madame","Chère madame"))
Check(report.entries.Length=1,"PO "+" ".Join(report.issues))
Check(x.entries.Length=1,"XLIFF "+" ".Join(x.issues))
For Local item:TSourceMessage=EachIn [report.entries[0],x.entries[0]]
	Check(item.text=changed And item.translated And item.variantFallbacks=target.variantFallbacks,"nested edit "+item.text)
Next
Local doc:TGettextDocument=TLocaleGettext.Inspect(po)
Check(doc.messages.Length=1 And doc.messages[0].english[5]=msg.text And doc.messages[0].fallbacks=target.variantFallbacks,"project creation")
report=TLocaleGettext.Prepare(en,"fr",po.Replace("msgid ~qSir~q~nmsgstr ~q~q","msgid ~qSir~q~nmsgstr ~qMonsieur~q"))
x=TLocaleXLIFF.Prepare(en,"fr",xml.Replace("<source>Sir</source>","<source>Sir</source><target>Monsieur</target>"))
Check(report.entries.Length=1 And x.entries.Length=1,"override fallback")
For Local item:TSourceMessage=EachIn [report.entries[0],x.entries[0]]
	Check(Not item.variantFallbacks And item.text.Contains("{:male}Monsieur"),"explicit translation replaces fallback")
Next
Check(TLocaleGettext.Prepare(en,"fr",po.Replace("Madame","{oops}")).issues.Length=1,"reject undeclared placeholder")
Check(TLocaleXLIFF.Prepare(en,"fr",xml.Replace("Madam</source>","Other</source>")).issues.Length=1,"stale English")
Check(TLocaleGettext.Prepare(en,"fr","~n~n".Join(blocks[..blocks.Length-1])).issues.Length=1,"missing PO branch")
Check(TLocaleXLIFF.Prepare(en,"fr",xml.Replace("id=~qtext.gender.male~q","id=~qtext.gender.other~q")).issues.Length=1,"duplicate XLIFF branch")
Local number:TSourcePlaceholder=New TSourcePlaceholder
number.name="count"
number.kind="integer"
msg.placeholders:+[number]
target.placeholders=msg.placeholders
msg.pluralArgument="count"
target.pluralArgument="count"
msg.forms[1]=msg.text+" {count}"
msg.forms[5]=msg.text+" {count}!"
target.forms[1]=target.text+" {count}"
target.forms[5]=target.text+" {count}!"
msg.text=""
target.text=""
target.translated=False
target.translationState="review"
po=TLocaleGettext.Encode(en,fr)
xml=TLocaleXLIFF.Encode(en,fr)
report=TLocaleGettext.Prepare(en,"fr",po)
x=TLocaleXLIFF.Prepare(en,"fr",xml)
Check(report.entries.Length=1,"plural PO "+" ".Join(report.issues))
Check(x.entries.Length=1,"plural XLIFF "+" ".Join(x.issues))
For Local item:TSourceMessage=EachIn [report.entries[0],x.entries[0]]
	Check(item.translationState="review" And item.variantFallbacks=target.variantFallbacks And WordingFingerprint(item)=WordingFingerprint(target),"plural review")
Next
Print "Variant exchange checks passed"

' Start with an empty language. The standalone link can be inferred from
' translated branches, without copying any English wording to the target.
fr.messages=Null
msg.pluralArgument=""
msg.forms=New String[PLURAL_FORM_COUNT]
msg.placeholders=msg.placeholders[..1]
msg.text="{gender:select}{:female}She{:other}They{:end}"
po=TLocaleGettext.Encode(en,fr)
xml=TLocaleXLIFF.Encode(en,fr)
Check(TLocaleGettext.Prepare(en,"fr",po).missing=1 And TLocaleXLIFF.Prepare(en,"fr",xml).missing=1,"untouched missing translation")
report=TLocaleGettext.Prepare(en,"fr",po.Replace("msgid ~qThey~q~nmsgstr ~q~q","msgid ~qThey~q~nmsgstr ~qIel~q"))
x=TLocaleXLIFF.Prepare(en,"fr",xml.Replace("<source>They</source>","<source>They</source><target>Iel</target>"))
Check(report.entries.Length=1 And x.entries.Length=1,"translate from empty")
For Local item:TSourceMessage=EachIn [report.entries[0],x.entries[0]]
	Check(item.text="{gender:select}{:other}Iel{:end}" And Not item.variantFallbacks,"untranslated branch stays unacknowledged")
Next
Print "Missing variant checks passed"
