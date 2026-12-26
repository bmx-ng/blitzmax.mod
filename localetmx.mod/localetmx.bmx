' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Rem
bbdoc: Exchange translation memory entries using TMX 1.4.
about: Use #TLocaleTMX.Prepare to inspect import counts before saving the returned memory.
End Rem
Module BlitzMax.LocaleTMX
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import BlitzMax.LocaleMemory
Import Text.XML
Import BRL.RamStream
Import BRL.StringBuilder

Rem
bbdoc: Preview of a TMX import. The original memory is unchanged.
End Rem
Type TTMXImport
	Rem
	bbdoc: Copy of the existing memory with accepted translation units added.
	End Rem
	Field memory:TTranslationMemory
	Rem
	bbdoc: Diagnostic text for an import problem, empty when none was recorded.
	End Rem
	Field issue:String
	Rem
	bbdoc: Counts of additions, duplicates, unmatched units, unsupported units and invalid data.
	End Rem
	Field added:Int, duplicates:Int, unmatched:Int, unsupported:Int, invalid:Int
End Type

Private
Function EscapeXML:String(value:String)
	For Local i:Int = 0 Until value.Length
		Local c:Int = value[i]
		If (c<32 And c<>9 And c<>10 And c<>13) Or c>65533 Then Throw "Invalid XML character"
	Next
	Return value.Replace("&","&amp;").Replace("<","&lt;").Replace(">","&gt;").Replace("~q","&quot;").Replace("~r","&#13;")
End Function

Function Property(output:TStringBuilder,key:String,value:String)
	output.Append("    <prop type=~qx-bmx-").Append(key).Append("~q>").Append(EscapeXML(value)).Append("</prop>~n")
End Function

Function Segment(output:TStringBuilder,language:String,value:String)
	output.Append("    <tuv xml:lang=~q").Append(EscapeXML(language)).Append("~q><seg>").Append(EscapeXML(value)).Append("</seg></tuv>~n")
End Function

Function Identity:String(unit:TTranslationUnit)
	Local result:String
	For Local value:String = EachIn [unit.signature]+unit.sources+unit.targets
		result :+ value.Length+":"+value
	Next
	Return result
End Function

Function Child:TxmlNode(parent:TxmlNode,name:String)
	Local node:TxmlNode = TxmlNode(parent.getFirstChild())
	While node
		If node.getName()=name Then Return node
		node = node.nextSibling()
	Wend
End Function

' Read through Text.XML's String accessors. Its builder UTF-8 fast path
' currently rejects supplementary characters (for example emoji).
Function Content:String(node:TxmlNode)
	Local part:Byte Ptr = bmx_mxmlWalkNext(node.nodePtr,node.nodePtr,MXML_DESCEND)
	Local value:String
	While part
		Select bmx_mxmlGetType(part)
			Case MXML_OPAQUE
				value :+ bmx_mxmlGetContent(part)
			Case MXML_ELEMENT
				value :+ bmx_mxmlGetCDATA(part)
		End Select
		part = bmx_mxmlWalkNext(part,node.nodePtr,MXML_NO_DESCEND)
	Wend
	Return value
End Function

Function Plain:Int(node:TxmlNode)
	Local childNode:TxmlNode = TxmlNode(node.getFirstChild())
	While childNode
		Local name:String = childNode.getName()
		If Not name.StartsWith("![CDATA[") And Not name.StartsWith("!--") Then Return False
		childNode = childNode.nextSibling()
	Wend
	Return True
End Function

' Prefer exact tags. An unqualified language can pair with a single
' regional variant, but two different regions are never conflated.
Function Variant:TxmlNode(tu:TxmlNode,wanted:String)
	Local match:TxmlNode, score:Int, tied:Int
	For Local tuv:TxmlNode = EachIn tu.getChildren()
		If tuv.getName()<>"tuv" Then Continue
		Local tag:String = tuv.getAttribute("xml:lang")
		If Not tag Then tag = tuv.getAttribute("lang")
		tag = TLocaleContext.NormalizeLocale(tag)
		Local rank:Int
		If tag=wanted Then
			rank = 2
		Else If tag.StartsWith(wanted+"-") Or wanted.StartsWith(tag+"-") Then
			rank = 1
		End If
		If rank>score Then
			score = rank
			match = tuv
			tied = False
		Else If rank=score Then
			tied = True
		End If
	Next
	If match And Not tied Then Return Child(match,"seg")
End Function

Function InferSignature:String(value:String)
	Local args:TStringMap = New TStringMap, formatted:TStringMap = New TStringMap
	CollectTemplatePlaceholders(value,"TMX","TMX",args,formatted)
	Local parts:String[]
	For Local name:String = EachIn args.Keys()
		If name.Contains(":") Or name.Contains("|") Then Throw "Invalid placeholder"
		If formatted.Contains(name) Then parts :+ [name+":"+String(formatted.ValueForKey(name))] Else parts :+ [name+":string"]
	Next
	parts.Sort()
	Return "|"+"|".Join(parts)
End Function

Type TTMXReader
	Field summary:TTMXImport = New TTMXImport
	Field groups:TStringMap = New TStringMap, known:TStringMap = New TStringMap
	Field rejected:TStringMap = New TStringMap
	Field project:String, nextId:Int = 1

	Method Add(unit:TTranslationUnit)
		Local key:String = Identity(unit)
		If known.Contains(key) Then
			summary.duplicates :+ 1
			Return
		End If
		nextId = summary.memory.AppendUnit(project,nextId,unit)+1
		known.Insert(key,key)
		summary.added :+ 1
	End Method

	Method ReadUnit(tu:TxmlNode,ordinal:Int)
		Local props:TStringMap = New TStringMap
		For Local prop:TxmlNode = EachIn tu.getChildren()
			If prop.getName()="prop" And prop.getAttribute("type").StartsWith("x-bmx-") Then props.Insert(prop.getAttribute("type")[6..],Content(prop))
		Next
		Local group:String = String(props.ValueForKey("group"))
		Local source:TxmlNode = Variant(tu,"en"), target:TxmlNode = Variant(tu,summary.memory.locale)
		If Not source Or Not target Then
			summary.unmatched :+ 1
			If group Then rejected.Insert(group,group)
			Return
		End If
		If Not Plain(source) Or Not Plain(target) Then
			summary.unsupported :+ 1
			If group Then rejected.Insert(group,group)
			Return
		End If
		Try
			Local a:String = Content(source), b:String = Content(target)
			If Not a.Trim() Or Not b.Trim() Then Throw "Empty segment"
			Local signature:String = String(props.ValueForKey("signature"))
			If Not signature Then signature = InferSignature(a)
			Local name:String = String(props.ValueForKey("name"))
			If Not name Then name = tu.getAttribute("tuid")
			If Not name Then name = "TMX "+ordinal
			If Not group Then
				Local unit:TTranslationUnit = New TTranslationUnit
				unit.name = name
				unit.signature = signature
				unit.sources = [a]
				unit.targets = [b]
				Add(unit)
				Return
			End If
			Local unit:TTranslationUnit = TTranslationUnit(groups.ValueForKey(group))
			If Not unit Then
				unit = New TTranslationUnit
				unit.name = name
				unit.signature = signature
				unit.sources = New String[PLURAL_FORM_COUNT]
				unit.targets = New String[PLURAL_FORM_COUNT]
				groups.Insert(group,unit)
			End If
			If unit.signature<>signature Or unit.name<>name Then Throw "Inconsistent plural metadata"
			Local category:Int = -1
			For Local i:Int = 0 Until PLURAL_FORM_COUNT
				If PluralName(i)=String(props.ValueForKey("form")) Then category=i
				Local extra:String = String(props.ValueForKey("source-"+PluralName(i)))
				If extra Then unit.sources[i]=extra
			Next
			If category<0 Or unit.targets[category] Then Throw "Invalid plural category"
			If Not props.Contains("fallback") Then unit.sources[category] = a
			unit.targets[category] = b
		Catch problem:String
			If group Then rejected.Insert(group,group)
			summary.issue = problem
			summary.invalid :+ 1
		End Try
	End Method

	Method Read(root:TxmlNode)
		If Not root Or root.getName()<>"tmx" Or Not Child(root,"header") Then Throw "Expected a TMX document"
		If Not root.getAttribute("version").StartsWith("1.") Then Throw "Expected TMX 1.x"
		Local body:TxmlNode = Child(root,"body")
		If Not body Then Throw "Missing TMX body"
		Local ordinal:Int
		For Local tu:TxmlNode = EachIn body.getChildren()
			If tu.getName()<>"tu" Then Continue
			ordinal :+ 1
			ReadUnit(tu,ordinal)
		Next
		For Local key:String = EachIn groups.Keys()
			If rejected.Contains(key) Then Continue
			Try
				Add(TTranslationUnit(groups.ValueForKey(key)))
			Catch problem:String
				summary.issue = problem
				summary.invalid :+ 1
			End Try
		Next
	End Method
End Type

Public
Rem
bbdoc: Reads and writes translation memory XML in memory.
End Rem
Type TLocaleTMX
	Rem
	bbdoc: Exports a translation memory.
	returns: TMX document text to save as UTF-8.
	param: Memory to export.
	End Rem
	Function Encode:String(memory:TTranslationMemory)
		Local output:TStringBuilder = New TStringBuilder
		output.Append("<?xml version=~q1.0~q encoding=~qUTF-8~q?>~n<tmx version=~q1.4~q>~n")
		output.Append("  <header creationtool=~qBlitzMax~q creationtoolversion=~q1~q segtype=~qblock~q o-tmf=~qBlitzMax.LocaleMemory~q adminlang=~qen~q srclang=~qen~q datatype=~qplaintext~q/>~n  <body>~n")
		Local group:Int
		For Local unit:TTranslationUnit = EachIn memory.Snapshots()
			group :+ 1
			For Local i:Int = 0 Until unit.targets.Length
				If Not unit.targets[i].Trim() Then Continue
				output.Append("  <tu tuid=~q").Append(String(group)+"-"+i).Append("~q>~n")
				Property(output,"name",unit.name)
				Property(output,"signature",unit.signature)
				Local source:String = unit.sources[i]
				If unit.targets.Length>1 Then
					Property(output,"group",String(group))
					Property(output,"form",PluralName(i))
					If Not source Then
						source = unit.sources[PLURAL_OTHER]
						Property(output,"fallback","1")
					End If
					If i=PLURAL_OTHER Then
						For Local j:Int = 0 Until PLURAL_FORM_COUNT
							If unit.sources[j] And Not unit.targets[j] Then Property(output,"source-"+PluralName(j),unit.sources[j])
						Next
					End If
				End If
				Segment(output,"en",source)
				Segment(output,memory.locale,unit.targets[i])
				output.Append("  </tu>~n")
			Next
		Next
		Return output.Append("  </body>~n</tmx>~n").ToString()
	End Function

	' Parse into a detached candidate. The caller decides whether to publish it.
	Rem
	bbdoc: Parses TMX and merges usable units into a copy. Invalid documents can raise an exception.
	returns: Proposed memory and import statistics.
	param: Existing memory, or a new empty memory.
	param: TMX document text.
	param: Source label for newly imported units.
	End Rem
	Function Prepare:TTMXImport(memory:TTranslationMemory,xml:String,label:String="TMX")
		If Not xml Then Throw "Empty TMX document"
		If xml[0]=$feff Then xml = xml[1..]
		Local reader:TTMXReader = New TTMXReader
		reader.project = "TMX · "+label
		reader.summary.memory = TTranslationMemory.Decode(memory.Encode())
		For Local unit:TTranslationUnit = EachIn memory.Snapshots()
			Local key:String = Identity(unit)
			reader.known.Insert(key,key)
		Next
		Local length:Size_T
		Local bytes:Byte Ptr = xml.ToUTF8String(length)
		Local doc:TxmlDoc
		Try
			doc = TxmlDoc.parseFile(CreateRamStream(bytes,length,True,False))
			If Not doc Then Throw "Cannot parse TMX XML"
			Local root:TxmlNode = doc.getRootElement()
			While root And root.getName().StartsWith("!")
				root = root.nextSibling()
			Wend
			reader.Read(root)
		Finally
			If doc Then doc.Free()
			MemFree(bytes)
		End Try
		Return reader.summary
	End Function
End Type
