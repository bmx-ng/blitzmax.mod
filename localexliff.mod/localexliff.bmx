' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Rem
bbdoc: Exchange catalogue messages using XLIFF.
about: Use #TLocaleXLIFF to export messages or stage an import for review before changing the
project.
End Rem
Module BlitzMax.LocaleXLIFF
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import BlitzMax.LocaleSource
Import Text.XML
Import BRL.RamStream
Import BRL.StringBuilder

Private
Function EscapeXML:String(value:String)
	For Local i:Int = 0 Until value.Length
		Local c:Int = value[i]
		If (c<32 And c<>9 And c<>10 And c<>13) Or c>65533 Then Throw "Invalid XML character"
	Next
	Return value.Replace("&","&amp;").Replace("<","&lt;").Replace(">","&gt;").Replace("~q","&quot;").Replace("~r","&#13;")
End Function

Const XLF_NS:String = "urn:oasis:names:tc:xliff:document:2.0"

Function Signature:String(msg:TSourceMessage)
	Local parts:String[]
	For Local arg:TSourcePlaceholder = EachIn msg.placeholders
		parts :+ [arg.name+":"+arg.kind]
	Next
	parts.Sort()
	Return msg.SelectorSignature()+"|"+"|".Join(parts)
End Function

Function Categories:Int[](locale:String,decimals:Int=False,ordinal:Int=False)
	Local used:Int[] = New Int[PLURAL_FORM_COUNT]
	Local samples:String[]=TLocalePluralRules.Samples(locale,decimals,ordinal)
	For Local i:Int=0 Until PLURAL_FORM_COUNT
		used[i]=samples[i]<>""
	Next
	used[PLURAL_OTHER]=True
	Return used
End Function

' Stable IDs across reordered arguments and repeated uses of the same argument.
Function InlineText:String(value:String,key:String)
	Local result:String, start:Int, i:Int
	Local counts:TStringMap = New TStringMap
	While i<value.Length
		If value[i]<>123 Then i :+ 1; Continue
		If i+1<value.Length And value[i+1]=123 Then i :+ 2; Continue
		Local closing:Int = value.Find("}",i+1)
		If closing<0 Then Throw "Unclosed placeholder"
		Local arg:String = value[i+1..closing]
		Local occurrence:Int = Int(String(counts.ValueForKey(arg)))+1
		counts.Insert(arg,String(occurrence))
		Local token:String = EscapeXML("{"+arg+"}")
		If arg.StartsWith("#") Then arg=".choice."+arg[1..]
		result :+ EscapeXML(value[start..i])+"<ph id=~q"+key+"_"+EscapeXML(arg)+"_"+occurrence+"~q equiv=~q"+token+"~q disp=~q"+token+"~q/>"
		i = closing+1
		start = i
	Wend
	Return result+EscapeXML(value[start..])
End Function

Function WriteSegment(out:TStringBuilder,key:String,english:String,value:String,status:String)
	Local state:String = "initial"
	If value Then
		state = "translated"
		If status="confirmed" Then state = "final"
	End If
	out.Append("   <segment id=~q"+key+"~q state=~q"+state+"~q")
	If status.StartsWith("review") Then out.Append(" subState=~qbmx:review~q")
	out.Append("><source>"+InlineText(english,key)+"</source>")
	If value Then out.Append("<target>"+InlineText(value,key)+"</target>")
	out.Append("</segment>~n")
End Function

Function SourceForm:String(msg:TSourceMessage,i:Int)
	If msg.forms[i] Then Return msg.forms[i]
	Return msg.forms[PLURAL_OTHER]
End Function

Function WriteUnit(out:TStringBuilder,msg:TSourceMessage,target:TSourceMessage,used:Int[])
	Local status:String = EffectiveTranslationState(msg,target)
	If status="missing" Or status="review-empty" Then target = New TSourceMessage Else ValidateTemplate(target,msg.name)
	out.Append("  <unit id=~q"+msg.id+"~q name=~q"+EscapeXML(msg.name)+"~q xml:space=~qpreserve~q canResegment=~qno~q")
	out.Append(" bmx:signature=~q"+EscapeXML(Signature(msg))+"~q bmx:fingerprint=~q"+WordingFingerprint(msg)+"~q")
	Local branches:TLocaleBranches
	If TLocaleBranches.Needed(msg) Or TLocaleBranches.Needed(target) Then
		branches=New TLocaleBranches
		branches.Export(msg,target,used)
		out.Append(" bmx:variants=~q"+EscapeXML(branches.Manifest())+"~q")
	Else If msg.IsPlural() Then
		Local keys:String[]
		For Local i:Int = 0 Until PLURAL_FORM_COUNT
			If used[i] Or msg.forms[i] Or target.forms[i] Then keys :+ [PluralName(i)]
		Next
		out.Append(" bmx:forms=~q"+",".Join(keys)+"~q")
	End If
	out.Append(">~n")
	If msg.description Or (branches And branches.fallbacks) Then
		out.Append("   <notes>")
		If msg.description Then out.Append("<note>"+EscapeXML(msg.description)+"</note>")
		If branches Then
			For Local path:String=EachIn branches.paths
				If branches.UsesFallback(path) Then out.Append("<note category=~qbmx-fallback~q>"+TLocaleBranches.Id(path)+" uses the other branch. Leave empty to keep this choice.</note>")
			Next
		End If
		out.Append("</notes>~n")
	End If
	If branches Then
		For Local path:String=EachIn branches.paths
			WriteSegment(out,TLocaleBranches.Id(path),String(branches.sources.ValueForKey(path)),String(branches.targets.ValueForKey(path)),status)
		Next
	Else If msg.IsPlural() Then
		For Local i:Int = 0 Until PLURAL_FORM_COUNT
			If used[i] Or msg.forms[i] Or target.forms[i] Then WriteSegment(out,PluralName(i),SourceForm(msg,i),target.forms[i],status)
		Next
	Else
		WriteSegment(out,"text",msg.text,target.text,status)
	End If
	out.Append("  </unit>~n")
End Function

' Walk mixed text and inline elements in document order, including UTF-8
' supplementary characters. Do not silently flatten unfamiliar markup.
Function ReadText:String(node:TxmlNode,key:String,msg:TSourceMessage)
	Local part:Byte Ptr = bmx_mxmlWalkNext(node.nodePtr,node.nodePtr,MXML_DESCEND)
	Local value:String
	Local seen:TStringMap = New TStringMap
	While part
		Select bmx_mxmlGetType(part)
			Case MXML_OPAQUE
				value :+ bmx_mxmlGetContent(part)
			Case MXML_ELEMENT
				Local child:TxmlNode = TxmlNode._create(part)
				Local tag:String = child.getName()
				If tag="ph" Then
					Local id:String = child.getAttribute("id")
					Local split:Int = id.FindLast("_")
					If Not id.StartsWith(key+"_") Or split<=key.Length+1 Or Int(id[split+1..])<1 Or String(Int(id[split+1..]))<>id[split+1..] Or seen.Contains(id) Then Throw "Invalid placeholder ID "+id
					seen.Insert(id,id)
					Local arg:String = id[key.Length+1..split]
					If arg.StartsWith(".choice.") Then arg="#"+arg[8..]
					Local token:String = "{"+arg+"}"
					Local equiv:String = child.getAttribute("equiv")
					If (equiv And equiv<>token) Or child.getFirstChild() Then Throw "Changed placeholder "+id
					Local declared:Int
					For Local param:TSourcePlaceholder = EachIn msg.placeholders
						If param.name=arg.Split(":")[0] Then declared = True
					Next
					If Not declared And Not arg.StartsWith("#") And Not arg.StartsWith(":") Then Throw "Unknown placeholder "+token
					value :+ token
				Else If tag.StartsWith("![CDATA[") Then
					value :+ bmx_mxmlGetCDATA(part)
				Else If Not tag.StartsWith("!--") Then
					Throw "Unsupported inline element "+tag
				End If
			Default
				Throw "Unsupported segment content"
		End Select
		part = bmx_mxmlWalkNext(part,node.nodePtr,MXML_NO_DESCEND)
	Wend
	Return value
End Function

Function ReadUnit:TSourceMessage(unit:TxmlNode,msg:TSourceMessage,used:Int[])
	If Not msg Or msg.lifecycle Then Throw "Unknown or inactive message"
	If unit.getAttribute("name") And unit.getAttribute("name")<>msg.name Then Throw "Message name differs"
	Local fingerprint:String = unit.getAttribute("bmx:fingerprint")
	If fingerprint And fingerprint<>WordingFingerprint(msg) Then Throw "English wording changed"
	Local sig:String = unit.getAttribute("bmx:signature")
	If sig And sig<>Signature(msg) Then Throw "Placeholder definition changed"
	Local result:TSourceMessage = New TSourceMessage
	result.name = msg.name
	result.id = msg.id
	result.placeholders = msg.placeholders
	result.pluralArgument = msg.pluralArgument
	result.ordinal = msg.ordinal
	result.sourceFingerprint = WordingFingerprint(msg)
	result.sourceWording = msg
	Local seen:TStringMap = New TStringMap
	Local review:Int, draft:Int
	Local manifest:String=unit.getAttribute("bmx:variants")
	Local branches:TLocaleBranches
	If manifest Then branches=New TLocaleBranches
	For Local segment:TxmlNode = EachIn unit.getChildren()
		Local tag:String = segment.getName()
		If tag="notes" Or tag="originalData" Or tag.StartsWith("!--") Or tag.Contains(":") Then Continue
		If tag<>"segment" Then Throw "Unsupported unit element "+tag
		Local key:String = segment.getAttribute("id")
		If seen.Contains(key) Then Throw "Duplicate segment "+key
		seen.Insert(key,key)
		Local category:Int = -1
		Local english:String = msg.text
		If Not branches And msg.IsPlural() Then
			For Local i:Int = 0 Until PLURAL_FORM_COUNT
				If key=PluralName(i) Then category = i
			Next
			If category<0 Then Throw "Unknown plural form "+key
			english = SourceForm(msg,category)
		Else If Not branches And key<>"text" Then
			Throw "Expected text segment"
		End If
		Local sourceNode:TxmlNode, targetNode:TxmlNode
		For Local child:TxmlNode = EachIn segment.getChildren()
			Select child.getName()
				Case "source"
					If sourceNode Then Throw "Duplicate source"
					sourceNode = child
				Case "target"
					If targetNode Then Throw "Duplicate target"
					targetNode = child
				Default
					If Not child.getName().StartsWith("!--") Then Throw "Unexpected segment content"
			End Select
		Next
		If Not sourceNode Then Throw "Missing source "+key
		Local sourceText:String=ReadText(sourceNode,key,msg)
		If Not branches And sourceText<>english Then Throw "English text differs in "+key
		Local value:String
		If targetNode Then value = ReadText(targetNode,key,msg)
		If Not branches Then
			If category<0 Then result.text = value Else result.forms[category] = value
		End If
		Local state:String = segment.getAttribute("state")
		If segment.getAttribute("subState")="bmx:review" Then review = True
		Select state
			Case "reviewed","final"
				If Not value Then Throw "Empty confirmed target"
			Case "","initial","translated"
				If value Then draft = True
			Default
				Throw "Invalid segment state"
		End Select
		If branches Then
			Local status:String="confirmed"
			If state<>"reviewed" And state<>"final" Then status="draft"
			If review Then status="review"
			branches.Add(key,sourceText,value,status)
		End If
	Next
	If branches Then
		branches.Assemble(manifest)
		Return branches.Entry(msg)
	End If
	If seen.IsEmpty() Then Throw "No segments"
	Local exported:String = unit.getAttribute("bmx:forms")
	If exported Then
		For Local key:String = EachIn exported.Split(",")
			If Not seen.Contains(key) Then Throw "Missing segment "+key
		Next
	End If
	If msg.IsPlural() Then
		For Local i:Int = 0 Until PLURAL_FORM_COUNT
			If ((Not exported And used[i]) Or msg.forms[i]) And Not seen.Contains(PluralName(i)) Then Throw "Missing segment "+PluralName(i)
		Next
	End If
	result.translated = False
	If Not result.text And Not "".Join(result.forms) Then
		If Not review Then Return Null
		result.translationState = "review-empty"
	Else
		ValidateTemplate(result,msg.name)
		If review Then
			result.translationState = "review"
		Else If draft Then
			result.translationState = "draft"
		Else
			result.translated = True
			result.translationState = "confirmed"
		End If
	End If
	Return result
End Function

Public
Rem
bbdoc: Proposed translations and diagnostics for a single language.
End Rem
Type TXLIFFImport
	Rem
	bbdoc: Accepted entries, individual import problems and the count of missing translations.
	End Rem
	Field entries:TSourceMessage[], issues:String[], missing:Int
End Type

Rem
bbdoc: Converts between BlitzMax catalogues and XLIFF documents.
End Rem
Type TLocaleXLIFF
	Rem
	bbdoc: Exports catalogue messages for translation.
	returns: Document text to save as UTF-8.
	param: Canonical English registry.
	param: Target catalogue.
	End Rem
	Function Encode:String(source:TMessageFile,translation:TMessageFile)
		ValidateTranslation(source,translation)
		Local out:TStringBuilder = New TStringBuilder
		Local locale:String = TLocaleContext.NormalizeLocale(translation.locale)
		Local used:Int[] = Categories(locale), fractional:Int[]=Categories(locale,True), positions:Int[]=Categories(locale,False,True), decimalPositions:Int[]=Categories(locale,True,True)
		out.Append("<?xml version=~q1.0~q encoding=~qUTF-8~q?>~n")
		out.Append("<xliff xmlns=~q"+XLF_NS+"~q xmlns:bmx=~qurn:blitzmax:locale:1~q version=~q2.0~q srcLang=~qen~q trgLang=~q"+EscapeXML(locale)+"~q>~n")
		out.Append(" <file id=~qcatalogue~q original=~q"+EscapeXML(source.domain)+"~q>~n")
		Local active:Int
		For Local msg:TSourceMessage = EachIn source.messages
			If msg.lifecycle Then Continue
			active :+ 1
			ValidateTemplate(msg,msg.name)
			Local categoriesForMessage:Int[]=used
			If msg.DecimalSelector() Then categoriesForMessage=fractional
			If msg.ordinal Then
				categoriesForMessage=positions
				If msg.DecimalSelector() Then categoriesForMessage=decimalPositions
			End If
			WriteUnit(out,msg,FindById(translation.messages,msg.id),categoriesForMessage)
		Next
		If Not active Then Throw "No active messages to export"
		out.Append(" </file>~n</xliff>~n")
		Return out.ToString()
	End Function

	Rem
	bbdoc: Checks imported messages against the registry without writing a catalogue.
	returns: Proposed entries and diagnostics. A malformed document can raise an exception.
	param: Canonical English registry.
	param: Expected target language tag.
	param: Imported XLIFF XML.
	End Rem
	Function Prepare:TXLIFFImport(source:TMessageFile,locale:String,xml:String)
		If Not xml Then Throw "Empty XLIFF document"
		If xml[0]=$feff Then xml = xml[1..]
		Local length:Size_T
		Local bytes:Byte Ptr = xml.ToUTF8String(length)
		Local doc:TxmlDoc
		Local report:TXLIFFImport = New TXLIFFImport
		Try
			doc = TxmlDoc.parseFile(CreateRamStream(bytes,length,True,False))
			If Not doc Then Throw "Cannot parse XLIFF XML"
			Local root:TxmlNode = doc.getRootElement()
			While root And root.getName().StartsWith("!")
				root = root.nextSibling()
			Wend
			If Not root Or root.getName()<>"xliff" Or root.getAttribute("version")<>"2.0" Or root.getAttribute("xmlns")<>XLF_NS Then Throw "Expected XLIFF 2.0"
			locale = TLocaleContext.NormalizeLocale(locale)
			If root.getAttribute("srcLang").ToLower()<>"en" Or locale="en" Or TLocaleContext.NormalizeLocale(root.getAttribute("trgLang"))<>locale Then Throw "Expected en → "+locale
			Local file:TxmlNode
			For Local node:TxmlNode = EachIn root.getChildren()
				If node.getName()<>"file" Then Continue
				If file Then Throw "Expected one catalogue"
				file = node
			Next
			If Not file Or file.getAttribute("original")<>source.domain Then Throw "Expected domain "+source.domain
			Local used:Int[] = Categories(locale), fractional:Int[]=Categories(locale,True), positions:Int[]=Categories(locale,False,True), decimalPositions:Int[]=Categories(locale,True,True)
			Local seen:TStringMap = New TStringMap
			Local count:Int
			report.entries = New TSourceMessage[source.messages.Length]
			For Local unit:TxmlNode = EachIn file.getChildren()
				If unit.getName()="group" Then Throw "Grouped units are unsupported"
				If unit.getName()<>"unit" Then Continue
				Local id:String = unit.getAttribute("id")
				If seen.Contains(id) Then Throw "Duplicate message ID "+id
				seen.Insert(id,id)
				Try
					If String(Int(id))<>id Then Throw "Invalid permanent ID"
					Local original:TSourceMessage=FindById(source.messages,Int(id))
					Local categoriesForMessage:Int[]=used
					If original And original.DecimalSelector() Then categoriesForMessage=fractional
					If original And original.ordinal Then
						categoriesForMessage=positions
						If original.DecimalSelector() Then categoriesForMessage=decimalPositions
					End If
					Local entry:TSourceMessage = ReadUnit(unit,original,categoriesForMessage)
					If entry Then
						report.entries[count] = entry
						count :+ 1
					Else
						report.missing :+ 1
					End If
				Catch issue:String
					report.issues :+ ["#"+id+" "+unit.getAttribute("name")+" — "+issue]
				End Try
			Next
			If seen.IsEmpty() Then Throw "No XLIFF units"
			report.entries = report.entries[..count]
		Finally
			If doc Then doc.Free()
			MemFree(bytes)
		End Try
		Return report
	End Function
End Type
