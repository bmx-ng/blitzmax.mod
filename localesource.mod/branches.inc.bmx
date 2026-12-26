' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

' Shared projection for PO contexts and XLIFF segments. The manifest
' records ordering and omissions, never a second copy of the translated text.
Rem
bbdoc: Converts nested select expressions to independently translatable segments for interchange.
about: Use a fresh instance per message. On export call Export and save Manifest alongside the
segments. On import call Add for each segment, then Assemble and Entry.
End Rem
Type TLocaleBranches
	Rem
	bbdoc: Source and translated segment text indexed by branch path.
	End Rem
	Field sources:TStringMap=New TStringMap, targets:TStringMap=New TStringMap
	Rem
	bbdoc: Combined, source and target paths, followed by paths with inferred or empty source wording.
	End Rem
	Field paths:String[], original:String[], translated:String[], implied:String[], blanks:String[]
	Rem
	bbdoc: Explicit fallback markers and accumulated draft and review flags.
	End Rem
	Field fallbacks:String, draft:Int, review:Int
	Rem
	bbdoc: Reassembled English and translated forms. Nonplural text uses PLURAL_OTHER.
	End Rem
	Field english:String[]=New String[PLURAL_FORM_COUNT], values:String[]=New String[PLURAL_FORM_COUNT]
	Rem
	bbdoc: True when the segments represent plural forms.
	End Rem
	Field plural:Int

	Rem
	bbdoc: Checks whether a message contains select expressions.
	returns: True if branch export is needed.
	param: Message to inspect, or Null.
	End Rem
	Function Needed:Int(msg:TSourceMessage)
		If Not msg Then Return False
		If msg.text.Contains(":select}") Then Return True
		For Local form:String=EachIn msg.forms
			If form.Contains(":select}") Then Return True
		Next
	End Function

	Rem
	bbdoc: Converts a path to a readable segment identifier.
	returns: Dotted representation of the path.
	param: Internal branch path.
	End Rem
	Function Id:String(path:String)
		Return path.Replace("/#",".").Replace("/",".")
	End Function

	Rem
	bbdoc: Recursively separates branches and records their traversal order.
	param: Template fragment.
	param: Parent path.
	param: Map to populate with segment text.
	param: Array to append visited paths to.
	End Rem
	Method SplitPart(value:String,path:String,items:TStringMap,order:String[] Var)
		order:+[path]
		Local offset:Int, wording:String, counts:TStringMap=New TStringMap
		For Local block:TLocaleSelect=EachIn TLocaleSelect.Scan(value)
			If block.first<offset Then Continue
			Local n:Int=Int(String(counts.ValueForKey(block.name)))+1
			counts.Insert(block.name,String(n))
			Local link:String="#"+block.name
			If n>1 Then link:+"."+n
			wording:+value[offset..block.first]+"{"+link+"}"
			offset=block.last
			For Local i:Int=0 Until block.keys.Length
				SplitPart(value[block.starts[i]..block.stops[i]],path+"/"+link+"/"+block.keys[i],items,order)
			Next
		Next
		items.Insert(path,wording+value[offset..])
	End Method

	Rem
	bbdoc: Splits a source and optional translation into matching segments.
	param: English message.
	param: Translation or Null.
	param: Flags indexed by plural category for forms needed by the target language.
	End Rem
	Method Export(msg:TSourceMessage,target:TSourceMessage,used:Int[])
		If Not target Then target=New TSourceMessage
		fallbacks=target.variantFallbacks
		plural=msg.IsPlural()
		If plural Then
			For Local i:Int=0 Until PLURAL_FORM_COUNT
				If Not (used[i] Or msg.forms[i] Or target.forms[i]) Then Continue
				Local name:String=PluralName(i), source:String=msg.forms[i]
				If Not source Then implied:+[name]; source=msg.forms[PLURAL_OTHER]
				SplitPart(source,name,sources,original)
				If target.forms[i] Then SplitPart(target.forms[i],name,targets,translated)
			Next
		Else
			SplitPart(msg.text,"text",sources,original)
			If target.text Then SplitPart(target.text,"text",targets,translated)
		End If
		paths=original[..]
		For Local path:String=EachIn translated
			If Not sources.Contains(path) Then paths:+[path]
		Next
		For Local path:String=EachIn paths
			If Not String(sources.ValueForKey(path)) Then
				blanks:+[path]
				sources.Insert(path,"["+Id(path)+"]")
			End If
		Next
	End Method

	Rem
	bbdoc: Checks for intentional fallback on a branch or its ancestors.
	returns: True if the path is covered by a fallback choice.
	param: Branch path.
	End Rem
	Method UsesFallback:Int(path:String)
		For Local marker:String=EachIn fallbacks.Split(" ")
			If Not marker Then Continue
			Local name:String="text"
			If plural Then name=PluralName(Int(marker[..1]))
			Local parent:String=name+marker[1..]
			If path=parent Or path.StartsWith(parent+"/") Then Return True
		Next
	End Method

	Rem
	bbdoc: Records segment ordering, omissions and fallback choices.
	returns: Metadata to pass to Assemble during import.
	End Rem
	Method Manifest:String()
		Return "1|"+",".Join(original)+"|"+",".Join(translated)+"|"+",".Join(implied)+"|"+",".Join(blanks)+"|"+fallbacks
	End Method

	Rem
	bbdoc: Adds one imported segment. Duplicate paths raise an error.
	param: Unique branch path.
	param: Source wording.
	param: Target wording.
	param: Translation status.
	End Rem
	Method Add(key:String,source:String,value:String,state:String)
		If sources.Contains(key) Then Throw "Duplicate variant "+key
		sources.Insert(key,source)
		targets.Insert(key,value)
		If state.StartsWith("review") Then review=True
		If value And state="draft" Then draft=True
	End Method

	Rem
	bbdoc: Validates imported paths and reconstructs templates from their segments.
	param: Metadata from Manifest.
	End Rem
	Method Assemble(manifestText:String)
		Local fields:String[]=manifestText.Split("|")
		If fields.Length<>6 Or fields[0]<>"1" Then Throw "Invalid variant metadata"
		If Not fields[1] Then Throw "Missing variant paths"
		original=fields[1].Split(",")
		If fields[2] Then translated=fields[2].Split(",")
		plural=original[0]<>"text"
		Local input:TStringMap=sources, output:TStringMap=targets
		sources=New TStringMap
		targets=New TStringMap
		Local expected:TStringMap=New TStringMap
		For Local path:String=EachIn original+translated
			If expected.Contains(path) Then Continue
			Local key:String=Id(path)
			If Not input.Contains(key) Then Throw "Missing variant "+key
			Local source:String=String(input.ValueForKey(key))
			If (","+fields[4]+",").Contains(","+path+",") Then
				If source<>"["+key+"]" Then Throw "Changed empty source "+key
				source=""
			End If
			sources.Insert(path,source)
			targets.Insert(path,output.ValueForKey(key))
			input.Remove(key)
			expected.Insert(path,path)
		Next
		If Not input.IsEmpty() Then Throw "Unexpected variant"
		Local included:TStringMap=New TStringMap
		For Local path:String=EachIn translated
			included.Insert(path,path)
		Next
		For Local path:String=EachIn original
			If Not String(targets.ValueForKey(path)) Then Continue
			Local parent:String=path
			Repeat
				If Not included.Contains(parent) Then included.Insert(parent,parent); translated:+[parent]
				Local cut:Int=parent.FindLast("/#")
				If cut<0 Then Exit
				parent=parent[..cut]
			Forever
		Next
		Local kept:String[]
		For Local marker:String=EachIn fields[5].Split(" ")
			If Not marker Then Continue
			Local slot:Int=Int(marker[..1])
			If slot<0 Or slot>=PLURAL_FORM_COUNT Or (Not plural And slot<>PLURAL_OTHER) Or Not marker.StartsWith(String(slot)+"/#") Or marker.EndsWith("/other") Then Throw "Invalid fallback "+marker
			Local prefix:String="text"
			If plural Then prefix=PluralName(slot)
			Local path:String=prefix+marker[1..]
			If Not sources.Contains(path) Then Throw "Unknown fallback "+marker
			If Not included.Contains(path) Then kept:+[marker]
		Next
		fallbacks=" ".Join(kept)
		Local inheritedForms:String[]
		Local readSource:TStringMap=New TStringMap, readTarget:TStringMap=New TStringMap
		For Local i:Int=0 Until PLURAL_FORM_COUNT
			Local name:String=PluralName(i)
			If Not plural Then
				If i<>PLURAL_OTHER Then Continue
				name="text"
			End If
			If Not sources.Contains(name) Then Continue
			Local wording:String=Compose(name,original,sources,readSource,False,0)
			If (","+fields[3]+",").Contains(","+name+",") Then
				If Not plural Or i=PLURAL_OTHER Then Throw "Invalid inherited source "+name
				inheritedForms:+[wording]
			Else
				english[i]=wording
			End If
			If included.Contains(name) Then values[i]=Compose(name,translated,targets,readTarget,True,0)
		Next
		For Local inherited:String=EachIn inheritedForms
			If inherited<>english[PLURAL_OTHER] Then Throw "English wording differs in inherited form"
		Next
		For Local path:String=EachIn original
			If Not readSource.Contains(path) Then Throw "Detached source "+path
		Next
		For Local path:String=EachIn translated
			If Not readTarget.Contains(path) Then Throw "Detached translation "+path
		Next
	End Method

	Rem
	bbdoc: Expands branch references recursively when reassembling a template.
	returns: Template containing the reconstructed select expressions.
	param: Root path to expand.
	param: Ordered branch paths.
	param: Segment text by path.
	param: Map tracking visited paths.
	param: True when composing the translation.
	param: Current nesting depth.
	End Rem
	Method Compose:String(path:String,order:String[],items:TStringMap,seen:TStringMap,isTarget:Int,depth:Int)
		If depth>16 Or seen.Contains(path) Then Throw "Invalid variant link "+path
		seen.Insert(path,path)
		Local value:String=String(items.ValueForKey(path))
		If TLocaleSelect.Scan(value).Length Then Throw "Unexpected selector in "+path
		Local groups:TStringMap=New TStringMap
		For Local child:String=EachIn order
			If Not child.StartsWith(path+"/#") Then Continue
			Local suffix:String=child[path.Length+1..], parts:String[]=suffix.Split("/")
			If parts.Length<>2 Then Continue
			Local link:String=parts[0], key:String=parts[1]
			If Not TLocaleSelect.ValidKey(link[1..].Split(".")[0]) Or Not TLocaleSelect.ValidKey(key) Or key="end" Then Throw "Invalid branch "+child
			Local block:String=String(groups.ValueForKey(link))
			If Not block Then block="{"+link[1..].Split(".")[0]+":select}"
			block:+ "{:"+key+"}"+Compose(child,order,items,seen,isTarget,depth+1)
			groups.Insert(link,block)
		Next
		If isTarget And Not value And Not groups.IsEmpty() Then
			value=String(sources.ValueForKey(path))
			Local rest:String=value
			For Local link:String=EachIn groups.Keys()
				rest=rest.Replace("{"+link+"}","")
			Next
			If rest.Trim() Then Throw "Translate shared wording in "+path
		End If
		Local result:String, start:Int, i:Int
		While i<value.Length
			If value[i]<>123 Then i:+1; Continue
			If value[i+1..i+2]="{" Then i:+2; Continue
			If value[i+1..i+2]<>"#" Then i:+1; Continue
			Local stop:Int=value.Find("}",i+2)
			If stop<0 Then Throw "Incomplete variant link in "+path
			Local link:String=value[i+1..stop]
			If Not groups.Contains(link) Then Throw "Unexpected variant link "+link
			result:+value[start..i]+String(groups.ValueForKey(link))+"{:end}"
			groups.Remove(link)
			start=stop+1
			i=start
		Wend
		If Not groups.IsEmpty() Then Throw "Missing variant link in "+path
		result:+value[start..]
		TLocaleSelect.Scan(result)
		Return result
	End Method

	Rem
	bbdoc: Creates a translation from reassembled segments.
	returns: Validated translation or Null when no wording or review is present.
	param: English message defining the arguments and ID.
	End Rem
	Method Entry:TSourceMessage(msg:TSourceMessage)
		If plural<>msg.IsPlural() Then Throw "Different plural definition"
		If plural Then
			For Local i:Int=0 Until PLURAL_FORM_COUNT
				If english[i]<>msg.forms[i] Then Throw "English wording differs"
			Next
		Else If english[PLURAL_OTHER]<>msg.text Then
			Throw "English wording differs"
		End If
		Local result:TSourceMessage=New TSourceMessage
		result.name=msg.name
		result.id=msg.id
		result.placeholders=msg.placeholders
		result.pluralArgument=msg.pluralArgument
		result.ordinal=msg.ordinal
		result.sourceWording=msg
		result.sourceFingerprint=WordingFingerprint(msg)
		result.variantFallbacks=fallbacks
		If plural Then result.forms=values[..] Else result.text=values[PLURAL_OTHER]
		result.translated=False
		If Not "".Join(values) Then
			If Not review Then Return Null
			result.translationState="review-empty"
			Return result
		End If
		ValidateTemplate(result,msg.name)
		result.translationState="draft"
		If review Then
			result.translationState="review"
		Else If Not draft Then
			result.translationState="confirmed"
			result.translated=True
		End If
		Return result
	End Method
End Type
