SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleGettext

Function Check(ok:Int,label:String)
	If Not ok Then Throw label
End Function

If AppArgs.Length>=3 Then
	Local source:TMessageFile = TMessageFile.Load(AppArgs[1])
	Local translation:TMessageFile = TMessageFile.Load(AppArgs[2],True)
	For Local mode:Int = 0 To 1
		Local locale:String = translation.locale
		Local catalogue:TMessageFile = translation
		If mode Then locale = ""; catalogue = Null
		Local text:String = TLocaleGettext.Encode(source,catalogue)
		Local report:TGettextImport = TLocaleGettext.Prepare(source,locale,text)
		Check(Not report.issues.Length," ".Join(report.issues))
		For Local original:TSourceMessage = EachIn source.messages
			If original.lifecycle Then Continue
			Local prior:TSourceMessage = original
			If Not mode Then prior = FindById(translation.messages,original.id)
			Local entry:TSourceMessage = FindById(report.entries,original.id)
			Local state:String = EffectiveTranslationState(original,prior)
			Check(state=EffectiveTranslationState(original,entry),original.name+" state")
			If state<>"missing" And state<>"review-empty" Then Check(WordingFingerprint(prior)=WordingFingerprint(entry),original.name+" content")
		Next
		Print locale+" round trip "+report.entries.Length+" entries"
	Next
End If

Function Reject(source:TMessageFile,text:String)
	Try
		TLocaleGettext.Prepare(source,"de",text)
	Catch problem:String
		Return
	End Try
	Throw "Expected a rejected document"
End Function

Local english:TMessageFile = New TMessageFile
english.locale = "en"
english.domain = "sample"
english.nextId = 42
Local message:TSourceMessage = New TSourceMessage
message.name = "files"
message.id = 35
message.pluralArgument = "n"
message.forms[PLURAL_ONE] = "A file"
message.forms[PLURAL_OTHER] = "{n} files"
message.forms[PLURAL_ZERO] = "No files"
Local arg:TSourcePlaceholder = New TSourcePlaceholder
arg.name = "n"
arg.kind = "integer"
message.placeholders = [arg]
Local title:TSourceMessage = New TSourceMessage
title.id = 41
title.name = "open"
title.text = "Open"
english.messages = [message,title]
Local foreign:TMessageFile = New TMessageFile
foreign.domain = english.domain
Local entry:TSourceMessage = New TSourceMessage
entry.name = message.name
entry.id = message.id
entry.pluralArgument = "n"
entry.placeholders = message.placeholders
For Local i:Int = 0 Until PLURAL_FORM_COUNT
	entry.forms[i] = " {n} "+PluralName(i)+" ~q😀~q~n~t\"
Next
foreign.messages = [entry]
message.ordinal=True
entry.ordinal=True
foreign.locale="fr"
Local ranks:TGettextImport=TLocaleGettext.Prepare(english,"fr",TLocaleGettext.Encode(english,foreign))
Check(ranks.entries.Length=1 And ranks.entries[0].ordinal,"ordinal PO metadata")
message.ordinal=False
entry.ordinal=False
For Local tag:String = EachIn ["ar","de","ja","pl","ru","cs","ro","sl","fr"]
	foreign.locale = tag
	For Local status:String = EachIn ["confirmed","review","draft","review-empty"]
		entry.translated = status="confirmed"
		entry.translationState = status
		Local data:String = TLocaleGettext.Encode(english,foreign)
		Local imported:TGettextImport = TLocaleGettext.Prepare(english,tag,data)
		Check(imported.entries.Length=1 And imported.missing=1 And Not imported.issues.Length,tag+" "+" ".Join(imported.issues))
		Check(EffectiveTranslationState(message,imported.entries[0])=status,tag+" "+status)
		If status<>"review-empty" Then Check(WordingFingerprint(imported.entries[0])=WordingFingerprint(entry),tag+" forms")
	Next
Next
Local pot:String = TLocaleGettext.Encode(english)
Local template:TGettextImport = TLocaleGettext.Prepare(english,"",pot)
Check(template.entries.Length=2 And WordingFingerprint(template.entries[0])=WordingFingerprint(message),"POT source forms")
Local blank:TMessageFile = New TMessageFile
blank.domain = english.domain
blank.nextId = 1
template = TLocaleGettext.Prepare(blank,"",pot)
Check(template.entries.Length=2 And template.entries[0].id=35 And template.entries[0].pluralArgument="n","POT definitions")
Local po:String = "#, fuzzy, no-c-format~n#| msgid ~qEarlier~q~nmsgid ~qOp~q~n~qen~q~nmsgstr ~qÖff~q~n~qnen~q~n~n#~~ msgid ~qObsolete~q~n#~~ msgstr ~qAlt~q~n"
Local incoming:TGettextImport = TLocaleGettext.Prepare(english,"de",Chr($feff)+po.Replace("~n","~r~n"))
Check(incoming.entries.Length=1 And incoming.entries[0].text="Öffnen" And incoming.entries[0].translationState="review","multiline fuzzy without context")
Reject(english,po+po)
Reject(english,"msgid ~qOpen~q~nmsgstr ~qDamage")
Reject(english,"msgid ~q~q~nmsgstr ~qLanguage: fr\n~q~n~n"+po)
Check(TLocaleGettext.Prepare(english,"de",po.Replace("Öff","{wrong}")).issues.Length=1,"unknown placeholder")
Check(TLocaleGettext.Prepare(english,"de",po.Replace("Op","Cl")).issues.Length=1,"unknown wording")
Print "PO and POT checks passed"

Local inspected:TGettextDocument = TLocaleGettext.Inspect(pot,True)
Check(inspected.domain="sample" And inspected.messages.Length=2 And inspected.messages[0].english[PLURAL_ZERO]="No files","inspect sparse POT before creation")
Check(inspected.messages[0].context="bmx:35:files" And inspected.messages[0].signature="n|n:integer","inspect identity and types")
inspected = TLocaleGettext.Inspect(po)
Check(inspected.messages[0].status="review" And inspected.messages[0].targets[PLURAL_OTHER]="Öffnen","inspect fuzzy PO without registry")
foreign.locale = "ar"
entry.translated = True
inspected = TLocaleGettext.Inspect(TLocaleGettext.Encode(english,foreign))
Check(inspected.language="ar" And inspected.messages[0].targets[PLURAL_TWO]=entry.forms[PLURAL_TWO],"inspect Arabic form order")
Print "Gettext inspection checks passed"

Local visit:String = "msgid ~qWelcome back, %1$s! Your last visit was on %2$s~q~nmsgstr ~q%2$s — Willkommen, %1$s!~q~n"
Local pages:String = "msgid ~q%d page read.~q~nmsgid_plural ~q%d pages read.~q~nmsgstr[0] ~qEine Seite gelesen wurde.~q~nmsgstr[1] ~q%d Seiten gelesen wurden.~q~n"
Local formatted:TGettextDocument = TLocaleGettext.Inspect(visit+"~n"+pages)
Check(formatted.messages[0].signature="|arg1:string|arg2:string","numbered strings")
Check(formatted.messages[0].targets[PLURAL_OTHER]="{arg2} — Willkommen, {arg1}!","translated argument order")
Check(formatted.messages[1].signature="count|count:integer","printf selector")
Check(formatted.messages[1].english[PLURAL_ONE]="{count} page read." And formatted.messages[1].english[PLURAL_OTHER]="{count} pages read.","normalize both sources")
Check(formatted.messages[1].targets[PLURAL_ONE]="Eine Seite gelesen wurde." And formatted.messages[1].targets[PLURAL_OTHER]="{count} Seiten gelesen wurden.","implicit singular")
Local simple:String = "msgid ~q%s read %d%%~q~nmsgstr ~q%2$d%% (%1$s, %1$s)~q~n"
formatted = TLocaleGettext.Inspect(simple)
Check(formatted.messages[0].signature="|arg1:string|arg2:integer" And formatted.messages[0].targets[PLURAL_OTHER]="{arg2}% ({arg1}, {arg1})","implicit numbering, repetitions and percent")
formatted = TLocaleGettext.Inspect("#, no-c-format~n"+simple)
Check(formatted.messages[0].english[PLURAL_OTHER]="%s read %d%%","literal flag")
formatted = TLocaleGettext.Inspect("msgid ~q50% discount~q~nmsgstr ~q50% Rabatt~q~n")
Check(formatted.messages[0].english[PLURAL_OTHER]="50% discount","ordinary percent")
Local rawPot:String = "msgid ~qOne page~q~nmsgid_plural ~q%d pages~q~nmsgstr[0] ~q~q~nmsgstr[1] ~q~q~n"
template = TLocaleGettext.Prepare(blank,"",rawPot)
Check(template.entries.Length=1 And template.entries[0].pluralArgument="count","POT count only present in other")
Local registry:TMessageFile = New TMessageFile
registry.locale = "en"
registry.domain = "sample"
registry.messages = template.entries
incoming = TLocaleGettext.Prepare(registry,"de",rawPot.Replace("msgstr[1] ~q~q","msgstr[1] ~q%d Seiten~q"))
Check(incoming.entries.Length=1 And incoming.entries[0].forms[PLURAL_OTHER]="{count} Seiten","PO reimport matches converted project")
Check(TLocaleGettext.Prepare(registry,"de",rawPot.Replace("msgstr[1] ~q~q","msgstr[1] ~q%s Seiten~q")).issues.Length=1,"incompatible translated type")
Check(TLocaleGettext.Prepare(blank,"",rawPot.Replace("%d pages","%02d of %d pages")).issues.Length=1,"avoid shifted arguments in mixed formats")
Print "Gettext printf checks passed"
template = TLocaleGettext.Prepare(blank,"","msgid ~qPay {price:currency:EUR}~q~nmsgstr ~q~q~n")
Check(template.entries.Length=1 And template.entries[0].placeholders[0].kind="decimal","infer decimal in POT")
template = TLocaleGettext.Prepare(blank,"","msgid ~qStart {stamp:date:full} {stamp:time:short}~q~nmsgstr ~q~q~n")
Check(template.entries.Length=1 And template.entries[0].placeholders.Length=1 And template.entries[0].placeholders[0].kind="datetime","infer shared datetime argument in POT")
template = TLocaleGettext.Prepare(blank,"","msgid ~qUpdated {offset:relative:minute}~q~nmsgstr ~q~q~n")
Check(template.entries.Length=1 And template.entries[0].placeholders[0].kind="integer","infer signed relative time offset in POT")
