' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Rem
bbdoc: Exchange catalogue messages using gettext PO and POT.
about: Use #TLocaleGettext to export messages or stage an import for review before changing the
project.
End Rem
Module BlitzMax.LocaleGettext
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import BlitzMax.LocaleSource
Import BRL.StringBuilder

Rem
bbdoc: Proposed translations and diagnostics for a single language.
End Rem
Type TGettextImport
	Rem
	bbdoc: Accepted entries, individual import problems and the count of missing translations.
	End Rem
	Field entries:TSourceMessage[], issues:String[], missing:Int
End Type

' Detached for project creation. Message definitions may still need editing.
Rem
bbdoc: Parsed gettext data for creating a project without an existing English registry.
End Rem
Type TGettextDocument
	Rem
	bbdoc: Domain and language read from the header.
	End Rem
	Field domain:String, language:String
	Rem
	bbdoc: Messages available for inspection.
	End Rem
	Field messages:TGettextMessage[]
End Type

Rem
bbdoc: Source wording, translations and metadata for one gettext message.
End Rem
Type TGettextMessage
	Rem
	bbdoc: Context, translator guidance, argument signature, translation state and fallback markers.
	End Rem
	Field context:String, description:String, signature:String, status:String, fallbacks:String
	Rem
	bbdoc: Plural indicator and English templates indexed by plural category.
	End Rem
	Field plural:Int, english:String[] = New String[PLURAL_FORM_COUNT]
	Rem
	bbdoc: Translated templates indexed by plural category.
	End Rem
	Field targets:String[] = New String[PLURAL_FORM_COUNT]
End Type

Private
Type TPluralOrder
	Field forms:Int[] = [PLURAL_ONE,PLURAL_OTHER]
	Field rule:String = "(n != 1)"

	Method Has:Int(category:Int)
		For Local form:Int = EachIn forms
			If form=category Then Return True
		Next
	End Method

	Method New(locale:String)
		Select locale.Split("-")[0]
			Case "ja","ko","zh","th","vi","id","ms","my","lo","km"
				forms = [PLURAL_OTHER]
				rule = "0"
			Case "fr","pt"
				If TLocalePluralRules.SelectInteger(locale,0)=PLURAL_ONE Then rule = "(n > 1)"
			Case "ar"
				forms = [PLURAL_ZERO,PLURAL_ONE,PLURAL_TWO,PLURAL_FEW,PLURAL_MANY,PLURAL_OTHER]
				rule = "(n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : n%100>=3 && n%100<=10 ? 3 : n%100>=11 ? 4 : 5)"
			Case "cs","sk"
				forms = [PLURAL_ONE,PLURAL_FEW,PLURAL_OTHER]
				rule = "(n==1 ? 0 : n>=2 && n<=4 ? 1 : 2)"
			Case "ro"
				forms = [PLURAL_ONE,PLURAL_FEW,PLURAL_OTHER]
				rule = "(n==1 ? 0 : n==0 || (n%100>=1 && n%100<=19) ? 1 : 2)"
			Case "sl"
				forms = [PLURAL_ONE,PLURAL_TWO,PLURAL_FEW,PLURAL_OTHER]
				rule = "(n%100==1 ? 0 : n%100==2 ? 1 : n%100==3 || n%100==4 ? 2 : 3)"
			Case "pl","ru","be","uk"
				forms = [PLURAL_ONE,PLURAL_FEW,PLURAL_MANY]
				Local first:String = "n%10==1 && n%100!=11"
				If locale.Split("-")[0]="pl" Then first = "n==1"
				rule = "("+first+" ? 0 : n%10>=2 && n%10<=4 && (n%100<12 || n%100>14) ? 1 : 2)"
		End Select
	End Method
End Type

Function QuotePO:String(value:String)
	If value.Contains(Chr(0)) Then Throw "NUL in gettext string"
	Return TomlQuote(value)
End Function

Function DecodePO:String(value:String)
	If value.Length<2 Or value[0]<>34 Or value[value.Length-1]<>34 Then Throw "Expected a quoted string"
	Local i:Int = 1, start:Int = 1, decoded:String
	While i<value.Length-1
		If value[i]=34 Then Throw "Unexpected quote"
		If value[i]<>92 Then i :+ 1; Continue
		decoded :+ value[start..i]
		i :+ 1
		If i>=value.Length-1 Then Throw "Incomplete escape"
		Select value[i]
			Case 92,34,39,63
				decoded :+ Chr(value[i])
			Case 110
				decoded :+ "~n"
			Case 114
				decoded :+ "~r"
			Case 116
				decoded :+ "~t"
			Case 97
				decoded :+ Chr(7)
			Case 98
				decoded :+ Chr(8)
			Case 102
				decoded :+ Chr(12)
			Case 118
				decoded :+ Chr(11)
			Default
				Throw "Unsupported gettext escape"
		End Select
		i :+ 1
		start = i
	Wend
	Return decoded+value[start..value.Length-1]
End Function

Function Singular:String(msg:TSourceMessage)
	If Not msg.IsPlural() Then Return msg.text
	If msg.forms[PLURAL_ONE] Then Return msg.forms[PLURAL_ONE]
	Return msg.forms[PLURAL_OTHER]
End Function

Function Definition:String(msg:TSourceMessage)
	Local args:String[]
	For Local arg:TSourcePlaceholder = EachIn msg.placeholders
		args :+ [arg.name+":"+arg.kind]
	Next
	args.Sort()
	Return msg.SelectorSignature()+"|"+"|".Join(args)
End Function

Function ValidIdentifier:Int(value:String)
	If Not value Then Return False
	For Local i:Int = 0 Until value.Length
		Local c:Int = value[i]
		If c=95 Or (c>=65 And c<=90) Or (c>=97 And c<=122) Or (i>0 And c>=48 And c<=57) Then Continue
		Return False
	Next
	Return True
End Function

Function WriteBranches(out:TStringBuilder,msg:TSourceMessage,target:TSourceMessage,locale:String)
	ValidateTemplate(msg,msg.name)
	Local status:String=EffectiveTranslationState(msg,target)
	If status="missing" Or status="review-empty" Then target=Null
	If target Then ValidateTemplate(target,msg.name)
	Local used:Int[]=New Int[PLURAL_FORM_COUNT]
	Local samples:String[]=TLocalePluralRules.Samples(locale,msg.DecimalSelector(),msg.ordinal)
	For Local i:Int=0 Until PLURAL_FORM_COUNT
		used[i]=samples[i]<>""
	Next
	Local parts:TLocaleBranches=New TLocaleBranches
	parts.Export(msg,target,used)
	Local first:Int=True
	For Local path:String=EachIn parts.paths
		out.Append("~n")
		For Local line:String=EachIn msg.description.Replace("~r","").Split("~n")
			If line.StartsWith("bmx-") Then line=" "+line
			If line Then out.Append("#. "+line+"~n")
		Next
		If parts.UsesFallback(path) Then out.Append("#. bmx-hint: Uses the other branch. Leave empty to keep this choice.~n")
		If first Then
			out.Append("#. bmx-definition: "+Definition(msg)+"~n")
			out.Append("#. bmx-source: "+WordingFingerprint(msg)+"~n")
			out.Append("#. bmx-variants: "+parts.Manifest()+"~n")
			first=False
		End If
		If status="review" Or status="draft" Or status="review-empty" Then
			out.Append("# bmx-state: "+status+"~n#, fuzzy~n")
		End If
		out.Append("msgctxt "+QuotePO("bmx:"+msg.id+":"+msg.name+":"+TLocaleBranches.Id(path))+"~n")
		out.Append("msgid "+QuotePO(String(parts.sources.ValueForKey(path)))+"~n")
		out.Append("msgstr "+QuotePO(String(parts.targets.ValueForKey(path)))+"~n")
	Next
End Function

Function WriteEntry(out:TStringBuilder,original:TSourceMessage,target:TSourceMessage,order:TPluralOrder)
	ValidateTemplate(original,original.name)
	If Not Singular(original) Then Throw "Empty msgid for "+original.name
	out.Append("~n")
	Local state:String = EffectiveTranslationState(original,target)
	If state="missing" Or state="review-empty" Then target = Null
	If target Then
		ValidateTemplate(target,target.name)
		For Local i:Int = 0 Until PLURAL_FORM_COUNT
			If target.forms[i] And Not order.Has(i) Then out.Append("# bmx-target-"+PluralName(i)+": "+QuotePO(target.forms[i])+"~n")
		Next
	End If
	If state="review" Or state="draft" Or state="review-empty" Then out.Append("# bmx-state: "+state+"~n")
	For Local line:String = EachIn original.description.Replace("~r","").Split("~n")
		If line.StartsWith("bmx-") Then line = " "+line
		If line Then out.Append("#. "+line+"~n")
	Next
	out.Append("#. bmx-definition: "+Definition(original)+"~n")
	out.Append("#. bmx-source: "+WordingFingerprint(original)+"~n")
	If original.IsPlural() Then
		For Local i:Int = 0 Until PLURAL_FORM_COUNT
			If i=PLURAL_OTHER Or (i=PLURAL_ONE And original.forms[i]) Then Continue
			If original.forms[i] Or i=PLURAL_ONE Then out.Append("#. bmx-english-"+PluralName(i)+": "+QuotePO(original.forms[i])+"~n")
		Next
	End If
	If state="review" Or state="draft" Or state="review-empty" Then out.Append("#, fuzzy~n")
	out.Append("msgctxt "+QuotePO("bmx:"+original.id+":"+original.name)+"~n")
	out.Append("msgid "+QuotePO(Singular(original))+"~n")
	If original.IsPlural() Then
		out.Append("msgid_plural "+QuotePO(original.forms[PLURAL_OTHER])+"~n")
		For Local i:Int = 0 Until order.forms.Length
			Local value:String
			If target Then value = target.forms[order.forms[i]]
			out.Append("msgstr["+i+"] "+QuotePO(value)+"~n")
		Next
	Else
		Local value:String
		If target Then value = target.text
		out.Append("msgstr "+QuotePO(value)+"~n")
	End If
End Function

' Normalize the subset of printf that has an exact named-placeholder
' equivalent. Each string numbers implicit arguments independently, but
' the English singular and plural together define one shared argument list.
Type TPOFormat
	Field kinds:TStringMap = New TStringMap, names:TStringMap = New TStringMap
	Field firstInteger:Int, unsupported:Int

	' A skipped conversion would change the positions of subsequent arguments.
	Function LooksLikeConversion:Int(text:String,i:Int)
		While i<text.Length And "hljztL.*+-#0123456789".Contains(Chr(text[i]))
			i :+ 1
		Wend
		Return i<text.Length And "uoxXfFeEgGaAcCpndis".Contains(Chr(text[i]))
	End Function

	Method Scan:String(text:String,discover:Int)
		Local i:Int, start:Int, implicit:Int, positional:Int, result:String
		While i<text.Length
			If text[i]<>37 Then i :+ 1; Continue
			Local mark:Int = i
			i :+ 1
			If i>=text.Length Then Exit
			If text[i]=37 Then
				If Not discover Then result :+ text[start..mark]+"%"; start = i+1
				i :+ 1
				Continue
			End If
			Local digits:Int = i
			While i<text.Length And text[i]>=48 And text[i]<=57
				i :+ 1
			Wend
			Local slot:Int
			If i>digits Then
				If i>=text.Length Then Exit
				If text[i]<>36 Then
					If LooksLikeConversion(text,i) Then unsupported = True
					Continue
				End If
				slot = Int(text[digits..i])
				If slot<1 Or String(slot)<>text[digits..i] Then Throw "Invalid printf argument position"
				i :+ 1
			End If
			If i>=text.Length Then Exit
			Local kind:String
			Select text[i]
				Case 115
					kind = "string"
				Case 100,105
					kind = "integer"
				Default
					If slot Or LooksLikeConversion(text,i) Then unsupported = True
					Continue
			End Select
			If slot Then
				positional = True
			Else
				implicit :+ 1
				slot = implicit
			End If
			If positional And implicit Then Throw "Mixed numbered and unnumbered printf arguments"
			Local key:String = String(slot)
			If discover And Not kinds.Contains(key) Then
				kinds.Insert(key,kind)
				If kind="integer" And (Not firstInteger Or slot<firstInteger) Then firstInteger = slot
			End If
			If String(kinds.ValueForKey(key))<>kind Then Throw "Missing or incompatible printf argument "+key
			i :+ 1
			If Not discover Then
				result :+ text[start..mark]+"{"+String(names.ValueForKey(key))+"}"
				start = i
			End If
		Wend
		If Not discover Then
			If unsupported Then Throw "Unsupported printf format. Convert the arguments to named placeholders first."
			Return result+text[start..]
		End If
	End Method

	Method Convert(po:TPOEntry)
		If po.literalPercent Or po.Info("bmx-definition") Then Return
		Local singularText:String = po.Get("msgid"), pluralText:String = po.Get("msgid_plural")
		Scan(singularText,True)
		Scan(pluralText,True)
		If kinds.IsEmpty() And (unsupported Or Not po.printf) Then Return

		Local existing:TStringMap = New TStringMap, formatted:TStringMap = New TStringMap
		CollectTemplatePlaceholders(singularText,"msgid","PO",existing,formatted)
		CollectTemplatePlaceholders(pluralText,"msgid_plural","PO",existing,formatted)
		Local selector:String, args:String[]
		If po.indexed Then
			For Local arg:String = EachIn ["count","n","number","total"]
				If existing.Contains(arg) Then selector = arg; Exit
			Next
		End If
		For Local arg:String = EachIn existing.Keys()
			If arg=selector Then
				args :+ [arg+":integer"]
			Else If formatted.Contains(arg) Then
				args :+ [arg+":"+String(formatted.ValueForKey(arg))]
			Else
				args :+ [arg+":string"]
			End If
		Next
		For Local key:String = EachIn kinds.Keys()
			Local name:String = "arg"+key
			While existing.Contains(name)
				name :+ "_"
			Wend
			If po.indexed And Not selector And Int(key)=firstInteger Then
				name = "count"
				selector = name
			End If
			names.Insert(key,name)
			args :+ [name+":"+String(kinds.ValueForKey(key))]
		Next
		args.Sort()
		If Not kinds.IsEmpty() Then po.meta.Insert("bmx-definition",selector+"|"+"|".Join(args))
		po.values.Insert("msgid",Scan(singularText,False))
		If po.indexed Then po.values.Insert("msgid_plural",Scan(pluralText,False))
		Local targets:String[]
		For Local key:String = EachIn po.values.Keys()
			If key.StartsWith("msgstr") Then targets :+ [key]
		Next
		For Local key:String = EachIn targets
			po.values.Insert(key,Scan(po.Get(key),False))
		Next
	End Method
End Type

Type TPOEntry
	Field printf:Int, literalPercent:Int
	Field values:TStringMap = New TStringMap, meta:TStringMap = New TStringMap
	Field key:String, fuzzy:Int, indexed:Int, count:Int, description:String

	Method Get:String(name:String)
		Return String(values.ValueForKey(name))
	End Method

	Method Info:String(name:String)
		Return String(meta.ValueForKey(name))
	End Method

	Method Read(line:String)
		If line.StartsWith("#") Then
			If line.StartsWith("#,") Then
				For Local flag:String = EachIn line[2..].Split(",")
					Select flag.Trim()
						Case "fuzzy"
							fuzzy = True
						Case "no-c-format","no-php-format","no-python-format"
							literalPercent = True
						Case "c-format","php-format","python-format"
							printf = True
					End Select
				Next
			Else If line.StartsWith("#. ") Or line.StartsWith("# ") Then
				Local comment:String = line[line.Find(" ")+1..]
				Local colon:Int = comment.Find(":")
				If comment.StartsWith("bmx-") And colon>0 Then
					Local name:String = comment[..colon]
					If meta.Contains(name) Then Throw "Duplicate "+name
					meta.Insert(name,comment[colon+1..].Trim())
				Else If line.StartsWith("#. ") Then
					If description Then description :+ "~n"
					description :+ comment
				End If
			End If
			Return
		End If
		If line[0]=34 Then
			If Not key Then Throw "Unexpected continuation"
			values.Insert(key,Get(key)+DecodePO(line))
			Return
		End If
		Local split:Int = line.Find("~q")
		If split<1 Then Throw "Expected gettext keyword"
		key = line[..split].Trim()
		If values.Contains(key) Then Throw "Duplicate "+key
		Select key
			Case "msgctxt","msgid","msgid_plural","msgstr"
			Default
				Local slot:Int = Int(key[7..key.Length-1])
				If slot<0 Or slot>=PLURAL_FORM_COUNT Or key<>"msgstr["+slot+"]" Then Throw "Unexpected "+key
				indexed = True
				count :+ 1
		End Select
		values.Insert(key,DecodePO(line[split..]))
	End Method
End Type

Type TPOBranches
	Field parts:TLocaleBranches=New TLocaleBranches, header:TPOEntry, problem:String
End Type

Type TPOReader
	Field groups:TStringMap=New TStringMap
	Field document:TGettextDocument
	Field source:TMessageFile, language:String, order:TPluralOrder, template:Int
	Field report:TGettextImport = New TGettextImport
	Field seen:TStringMap = New TStringMap, names:TStringMap = New TStringMap
	Field sequence:Int, header:Int, total:Int

	Method HeaderFields(value:String)
		If header Or total Then Throw "Unexpected gettext header"
		header = True
		For Local line:String = EachIn value.Split("~n")
			Local split:Int = line.Find(":")
			If split<0 Then Continue
			Local fieldValue:String = line[split+1..].Trim()
			Select line[..split].ToLower()
				Case "x-blitzmax-domain"
					If document Then document.domain = fieldValue
					If Not document And fieldValue<>source.domain Then Throw "Expected domain "+source.domain
				Case "language"
					If document And fieldValue Then document.language = TLocaleContext.NormalizeLocale(fieldValue)
					If Not document And Not template And fieldValue And TLocaleContext.NormalizeLocale(fieldValue)<>language Then Throw "Expected language "+language
				Case "content-type"
					Local mime:String = fieldValue.ToLower().Replace(" ","")
					If mime.Contains("charset=") And Not mime.Contains("charset=utf-8") And Not mime.Contains("charset=utf8") And Not (template And mime.EndsWith("charset=charset")) Then Throw "Expected UTF-8"
				Case "plural-forms"
					If Not template And Not document Then
						Local rule:String = fieldValue.Replace(" ","").Replace("~t","")
						If Not rule.StartsWith("nplurals="+order.forms.Length+";") Then Throw "Unexpected plural count for "+language
						If order.forms.Length=2 And (rule.Contains("n==1") Or rule.Contains("n<2")) And Not rule.Contains("?") Then Throw "Unsupported reversed plural slots"
					End If
			End Select
		Next
	End Method

	Method Resolve:TSourceMessage(po:TPOEntry)
		Local context:String = po.Get("msgctxt"), name:String, id:Int
		Local found:TSourceMessage
		If context.StartsWith("bmx:") Then
			Local parts:String[] = context.Split(":")
			If parts.Length<>3 Or Int(parts[1])<=0 Or String(Int(parts[1]))<>parts[1] Or Not parts[2] Then Throw "Invalid message context"
			id = Int(parts[1])
			name = parts[2]
			found = FindById(source.messages,id)
			If found And found.name<>name Then Throw "Message name differs"
		Else
			name = context
			For Local item:TSourceMessage = EachIn source.messages
				If context Then
					If item.name<>context Then Continue
				Else
					If Singular(item)<>po.Get("msgid") Or item.forms[PLURAL_OTHER]<>po.Get("msgid_plural") Then Continue
				End If
				If found Then Throw "Ambiguous English text"
				found = item
			Next
		End If
		If found Then
			If found.lifecycle Then Throw "Inactive message"
			If found.IsPlural()<>po.indexed Then Throw "Different plural definition"
			If po.Info("bmx-definition") And po.Info("bmx-definition")<>Definition(found) Then Throw "Placeholder definition changed"
			Return found
		End If
		If Not template Then Throw "Unknown message"
		If id And id<source.nextId Then Throw "Reserved message ID"
		If Not name Then name = "gettext.message_"+sequence
		For Local part:String = EachIn name.Split(".")
			If Not ValidIdentifier(part) Then Throw "Invalid message name"
		Next
		If Not PascalName(name) Then Throw "Empty binding name"
		If names.Contains(PascalName(name).ToLower()) Then Throw "Message name already reserved"
		found = New TSourceMessage
		found.name = name
		found.description = po.description
		If Not id Then id = sequence
		If id=$7fffffff Then Throw "No IDs available"
		found.id = id
		Local args:TStringMap = New TStringMap, formatted:TStringMap = New TStringMap
		CollectTemplatePlaceholders(po.Get("msgid"),name,"POT",args,formatted)
		CollectTemplatePlaceholders(po.Get("msgid_plural"),name,"POT",args,formatted)
		Local signature:String = po.Info("bmx-definition")
		If signature Then
			found.ReadSelectorSignature(signature.Split("|")[0])
			For Local part:String = EachIn signature.Split("|")[1..]
				If Not part Then Continue
				Local pair:String[] = part.Split(":")
				If pair.Length<>2 Or Not IsLocaleArgumentKind(pair[1]) Then Throw "Invalid argument type"
				Local arg:TSourcePlaceholder = New TSourcePlaceholder
				arg.name = pair[0]
				arg.kind = pair[1]
				found.placeholders :+ [arg]
			Next
		Else
			For Local key:String = EachIn args.Keys()
				Local arg:TSourcePlaceholder = New TSourcePlaceholder
				arg.name = key
				arg.kind = "string"
				If formatted.Contains(key) Then arg.kind=String(formatted.ValueForKey(key))
				If po.indexed And (key="count" Or key="n") Then
					If found.pluralArgument Then Throw "Ambiguous plural selector"
					found.pluralArgument = key
					arg.kind = "integer"
				End If
				found.placeholders :+ [arg]
			Next
		End If
		For Local arg:TSourcePlaceholder = EachIn found.placeholders
			If Not ValidIdentifier(arg.name) Then Throw "Invalid placeholder name"
		Next
		If po.indexed<>found.IsPlural() Then Throw "Expected a named {count} or {n} selector"
		Return found
	End Method

	Method Convert:TSourceMessage(po:TPOEntry,original:TSourceMessage)
		Local result:TSourceMessage = New TSourceMessage
		result.name = original.name
		result.id = original.id
		result.description = original.description
		result.placeholders = original.placeholders
		result.pluralArgument = original.pluralArgument
		result.ordinal = original.ordinal
		If template Then
			If Not po.Get("msgid").Trim() Or (po.indexed And Not po.Get("msgid_plural").Trim()) Then Throw "Missing English text"
			If original.IsPlural() Then
				result.forms = original.forms[..]
				result.forms[PLURAL_ONE] = po.Get("msgid")
				result.forms[PLURAL_OTHER] = po.Get("msgid_plural")
				For Local i:Int = 0 Until PLURAL_FORM_COUNT
					Local extra:String = po.Info("bmx-english-"+PluralName(i))
					If extra And i<>PLURAL_OTHER Then
						If i<>PLURAL_ONE Or po.Get("msgid")=po.Get("msgid_plural") Then result.forms[i] = DecodePO(extra)
					End If
				Next
			Else
				result.text = po.Get("msgid")
			End If
			ValidateTemplate(result,"POT")
			Return result
		End If
		If Singular(original)<>po.Get("msgid") Or original.forms[PLURAL_OTHER]<>po.Get("msgid_plural") Then Throw "English wording differs"
		If po.Info("bmx-source") And po.Info("bmx-source")<>WordingFingerprint(original) Then Throw "Stale English source"
		If original.IsPlural() Then
			If po.count<>order.forms.Length Then Throw "Incorrect plural count"
			For Local i:Int = 0 Until order.forms.Length
				Local key:String = "msgstr["+i+"]"
				If Not po.values.Contains(key) Then Throw "Missing "+key
				result.forms[order.forms[i]] = po.Get(key)
			Next
			For Local i:Int = 0 Until PLURAL_FORM_COUNT
				Local extra:String = po.Info("bmx-target-"+PluralName(i))
				If extra And Not order.Has(i) Then result.forms[i] = DecodePO(extra)
			Next
			If Not order.Has(PLURAL_OTHER) And Not result.forms[PLURAL_OTHER] Then result.forms[PLURAL_OTHER] = result.forms[PLURAL_MANY]
		Else
			result.text = po.Get("msgstr")
		End If
		result.sourceWording = original
		result.sourceFingerprint = WordingFingerprint(original)
		result.translated = Not po.fuzzy
		result.translationState = "confirmed"
		If Not result.text And Not "".Join(result.forms) Then
			If Not po.fuzzy Or po.Info("bmx-state")<>"review-empty" Then Return Null
			result.translationState = "review-empty"
			Return result
		End If
		If po.fuzzy Then
			result.translationState = "review"
			If po.Info("bmx-state")="draft" Then result.translationState = "draft"
		End If
		ValidateTemplate(result,"PO")
		Return result
	End Method

	Method Capture(po:TPOEntry)
		Local item:TGettextMessage = New TGettextMessage
		item.context = po.Get("msgctxt")
		item.description = po.description
		item.signature = po.Info("bmx-definition")
		item.plural = po.indexed
		If item.plural Then
			item.english[PLURAL_ONE] = po.Get("msgid")
			item.english[PLURAL_OTHER] = po.Get("msgid_plural")
			Local slots:Int[] = New TPluralOrder(document.language).forms
			If template Or Not document.language Or slots.Length<>po.count Then
				Select po.count
					Case 1
						slots = [PLURAL_OTHER]
					Case 2
						slots = [PLURAL_ONE,PLURAL_OTHER]
					Case 3
						slots = [PLURAL_ONE,PLURAL_FEW,PLURAL_OTHER]
					Case 4
						slots = [PLURAL_ONE,PLURAL_TWO,PLURAL_FEW,PLURAL_OTHER]
					Case 5
						slots = [PLURAL_ONE,PLURAL_TWO,PLURAL_FEW,PLURAL_MANY,PLURAL_OTHER]
					Case 6
						slots = [PLURAL_ZERO,PLURAL_ONE,PLURAL_TWO,PLURAL_FEW,PLURAL_MANY,PLURAL_OTHER]
				End Select
			End If
			For Local i:Int = 0 Until po.count
				Local key:String = "msgstr["+i+"]"
				If Not po.values.Contains(key) Then Throw "Missing "+key
				item.targets[slots[i]] = po.Get(key)
			Next
			For Local i:Int = 0 Until PLURAL_FORM_COUNT
				Local extra:String = po.Info("bmx-english-"+PluralName(i))
				If extra And i<>PLURAL_OTHER And (i<>PLURAL_ONE Or po.Get("msgid")=po.Get("msgid_plural")) Then item.english[i] = DecodePO(extra)
				extra = po.Info("bmx-target-"+PluralName(i))
				If extra And Not item.targets[i] Then item.targets[i] = DecodePO(extra)
			Next
			If Not item.targets[PLURAL_OTHER] And slots[slots.Length-1]=PLURAL_MANY Then item.targets[PLURAL_OTHER] = item.targets[PLURAL_MANY]
		Else
			item.english[PLURAL_OTHER] = po.Get("msgid")
			item.targets[PLURAL_OTHER] = po.Get("msgstr")
		End If
		item.status = "confirmed"
		If po.fuzzy Then
			item.status = "review"
			If po.Info("bmx-state")="draft" Then item.status = "draft"
		End If
		If Not "".Join(item.targets) Then
			item.status = "missing"
			If po.fuzzy And po.Info("bmx-state")="review-empty" Then item.status = "review-empty"
		End If
		document.messages :+ [item]
	End Method

	Method CollectBranch(po:TPOEntry,context:String[])
		Local key:String="bmx:"+context[1]+":"+context[2]
		Local group:TPOBranches=TPOBranches(groups.ValueForKey(key))
		If Not group Then group=New TPOBranches; groups.Insert(key,group)
		Try
			If template Or po.indexed Then Throw "Expected a single PO variant"
			If po.Info("bmx-variants") Then
				If group.header Then Throw "Duplicate variant metadata"
				group.header=po
			End If
			Local state:String="confirmed"
			If po.fuzzy Then
				state="review"
				If po.Info("bmx-state")="draft" Then state="draft"
			End If
			group.parts.Add(context[3],po.Get("msgid"),po.Get("msgstr"),state)
		Catch issue:String
			group.problem=issue
		End Try
	End Method

	Method FinishBranches(key:String,group:TPOBranches)
		Local headerEntry:TPOEntry=group.header, parts:TLocaleBranches=group.parts
		If group.problem Then Throw group.problem
		If Not headerEntry Then Throw "Missing variant metadata"
		parts.Assemble(headerEntry.Info("bmx-variants"))
		If document Then
			Local item:TGettextMessage=New TGettextMessage
			item.context=key
			item.description=headerEntry.description
			item.signature=headerEntry.Info("bmx-definition")
			item.english=parts.english
			item.targets=parts.values
			item.plural=parts.plural
			item.fallbacks=parts.fallbacks
			item.status="confirmed"
			If parts.draft Then item.status="draft"
			If parts.review Then item.status="review"
			If Not "".Join(item.targets) Then
				item.status="missing"
				If parts.review Then item.status="review-empty"
			End If
			document.messages:+[item]
			Return
		End If
		headerEntry.values.Insert("msgctxt",key)
		headerEntry.indexed=parts.plural
		Local original:TSourceMessage=Resolve(headerEntry)
		If headerEntry.Info("bmx-source")<>WordingFingerprint(original) Then Throw "Stale English source"
		Local entry:TSourceMessage=parts.Entry(original)
		If entry Then report.entries:+[entry] Else report.missing:+1
	End Method

	Method Finish(po:TPOEntry)
		If Not po.key Then Return
		If template Then
			For Local key:String = EachIn po.values.Keys()
				If key.StartsWith("msgstr") And po.Get("msgid") And po.Get(key) Then Throw "Use PO import for translated entries"
			Next
		End If
		If Not po.values.Contains("msgid") Or po.indexed<>po.values.Contains("msgid_plural") Or po.indexed=po.values.Contains("msgstr") Then Throw "Incomplete gettext entry"
		If Not po.Get("msgid") Then
			HeaderFields(po.Get("msgstr"))
			Return
		End If
		total :+ 1
		Local context:String[]=po.Get("msgctxt").Split(":")
		If context.Length=4 And context[0]="bmx" Then
			CollectBranch(po,context)
			Return
		End If
		Local original:TSourceMessage, entry:TSourceMessage
		Try
			If po.Get("msgid").Contains("%") Or po.Get("msgid_plural").Contains("%") Then
				Local formatting:TPOFormat = New TPOFormat
				formatting.Convert(po)
			End If
			If document Then Capture(po); Return
			original = Resolve(po)
			entry = Convert(po,original)
		Catch issue:String
			If document Then Throw po.Get("msgid")+" — "+issue
			report.issues :+ [po.Get("msgctxt")+" "+po.Get("msgid")+" — "+issue]
			Return
		End Try
		If seen.Contains(String(original.id)) Then Throw "Duplicate message ID "+original.id
		seen.Insert(String(original.id),original.name)
		names.Insert(PascalName(original.name).ToLower(),original.name)
		sequence = Max(sequence,original.id+1)
		If entry Then
			report.entries :+ [entry]
		Else
			report.missing :+ 1
		End If
	End Method

	Method Read(text:String)
		If Not text Or text.Contains(Chr(0)) Then Throw "Expected gettext text"
		If text[0]=$feff Then text = text[1..]
		sequence = source.nextId
		For Local msg:TSourceMessage = EachIn source.messages
			names.Insert(PascalName(msg.name).ToLower(),msg.name)
		Next
		Local po:TPOEntry = New TPOEntry, number:Int
		For Local raw:String = EachIn text.Replace("~r~n","~n").Replace("~r","~n").Split("~n")
			number :+ 1
			Local line:String = raw.Trim()
			Try
				If Not line Or (po.values.Contains("msgid") And (line.StartsWith("#") Or line.StartsWith("msgctxt") Or (line.StartsWith("msgid") And Not line.StartsWith("msgid_plural")))) Then
					Finish(po)
					po = New TPOEntry
				End If
				If line And Not line.StartsWith("#~~") Then po.Read(line)
			Catch problem:String
				Throw "Line "+number+" — "+problem
			End Try
		Next
		Finish(po)
		For Local key:String=EachIn groups.Keys()
			Local id:String=key.Split(":")[1]
			If seen.Contains(id) Then Throw "Duplicate message ID "+id
			seen.Insert(id,key)
			Try
				FinishBranches(key,TPOBranches(groups.ValueForKey(key)))
			Catch issue:String
				If document Then Throw key+" — "+issue
				report.issues:+[key+" — "+issue]
			End Try
		Next
		If Not total Then Throw "No active gettext entries"
	End Method
End Type

Public
Rem
bbdoc: Converts between BlitzMax catalogues and gettext PO and POT documents.
End Rem
Type TLocaleGettext
	Rem
	bbdoc: Reads a gettext file without matching it to an existing registry.
	returns: Parsed document for project creation.
	param: PO or POT text.
	param: True when reading a POT template.
	End Rem
	Function Inspect:TGettextDocument(text:String,template:Int=False)
		Local reader:TPOReader = New TPOReader
		reader.document = New TGettextDocument
		reader.source = New TMessageFile
		reader.template = template
		reader.Read(text)
		Return reader.document
	End Function

	Rem
	bbdoc: Exports catalogue messages for translation.
	returns: Document text to save as UTF-8.
	param: Canonical English registry.
	param: Target catalogue, or Null to create a POT template.
	End Rem
	Function Encode:String(source:TMessageFile,translation:TMessageFile=Null)
		If source.locale<>"en" Then Throw "Expected English source"
		Local locale:String = "en"
		If translation Then
			ValidateTranslation(source,translation)
			locale = TLocaleContext.NormalizeLocale(translation.locale)
		End If
		Local order:TPluralOrder = New TPluralOrder(locale)
		Local out:TStringBuilder = New TStringBuilder
		out.Append("msgid ~q~q~nmsgstr ~q~q~n")
		out.Append(QuotePO("Project-Id-Version: "+source.domain+"~n")+"~n")
		out.Append(QuotePO("X-BlitzMax-Domain: "+source.domain+"~n")+"~n")
		out.Append(QuotePO("MIME-Version: 1.0~n")+"~n")
		out.Append(QuotePO("Content-Type: text/plain; charset=UTF-8~n")+"~n")
		out.Append(QuotePO("Content-Transfer-Encoding: 8bit~n")+"~n")
		If translation Then
			out.Append(QuotePO("Language: "+locale.Replace("-","_")+"~n")+"~n")
			out.Append(QuotePO("Plural-Forms: nplurals="+order.forms.Length+"; plural="+order.rule+";~n")+"~n")
		End If
		Local active:Int
		For Local msg:TSourceMessage = EachIn source.messages
			If msg.lifecycle Then Continue
			Local target:TSourceMessage
			If translation Then target = FindById(translation.messages,msg.id)
			If translation And (TLocaleBranches.Needed(msg) Or TLocaleBranches.Needed(target)) Then
				WriteBranches(out,msg,target,locale)
			Else
				WriteEntry(out,msg,target,order)
			End If
			active :+ 1
		Next
		If Not active Then Throw "No active messages"
		Return out.ToString()
	End Function

	Rem
	bbdoc: Checks imported messages against the registry without writing a catalogue.
	returns: Proposed entries and diagnostics. A malformed document can raise an exception.
	param: Canonical English registry.
	param: Expected target language tag.
	param: Imported gettext PO and POT text.
	End Rem
	Function Prepare:TGettextImport(source:TMessageFile,locale:String,text:String)
		Local reader:TPOReader = New TPOReader
		reader.source = source
		reader.template = Not locale
		reader.language = TLocaleContext.NormalizeLocale(locale)
		reader.order = New TPluralOrder(reader.language)
		reader.Read(text)
		Return reader.report
	End Function
End Type
