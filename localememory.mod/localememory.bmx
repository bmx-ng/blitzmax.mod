' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Rem
bbdoc: Index confirmed translations and retrieve compatible suggestions across projects.
about: Keep one #TTranslationMemory per target locale. Use #TTranslationSegmentIndex for shorter
fragments grouped by compatible context.
End Rem
Module BlitzMax.LocaleMemory
ModuleInfo "Version: 0.04"
ModuleInfo "License: zlib/libpng"

Import BlitzMax.LocaleSource
Import BRL.LinkedList
Import Text.JSON

Rem
bbdoc: A bilingual pair returned by a memory search or entry listing.
End Rem
Type TTranslationMatch
	Rem
	bbdoc: Similarity score, English source and target wording. Search reserves 100 for identical source text. Listings use zero.
	End Rem
	Field score:Int, source:String, translation:String
	Rem
	bbdoc: Originating project, message name, permanent ID and plural form index (-1 for a single message).
	End Rem
	Field project:String, name:String, id:Int, category:Int = -1
End Type

' Detached whole-message snapshot for exchange adapters.
Rem
bbdoc: Detached snapshot of a whole message used to exchange translation memory entries.
End Rem
Type TTranslationUnit
	Rem
	bbdoc: Project key, message name, ID and selector and argument signature.
	End Rem
	Field project:String, name:String, id:Int, signature:String
	Rem
	bbdoc: Parallel source and translation arrays with one slot for a single message or six for plurals.
	End Rem
	Field sources:String[], targets:String[]

	Rem
	bbdoc: Checks candidate translations against this unit's signature. Throws if a required value or placeholder is missing.
	param: One or six translations matching the unit's slot count.
	End Rem
	Method Validate(values:String[])
		If Not values.Length Or values.Length<>targets.Length Or Not values[values.Length-1].Trim() Then Throw "Missing required translation"
		Local msg:TSourceMessage = New TSourceMessage
		msg.name = name
		Local fields:String[] = signature.Split("|")
		If fields.Length<2 Then Throw "Invalid placeholder signature"
		msg.ReadSelectorSignature(fields[0])
		If (msg.pluralArgument<>"")<>(values.Length=PLURAL_FORM_COUNT) Then Throw "Inconsistent plural signature"
		For Local i:Int = 1 Until fields.Length
			If Not fields[i] Then Continue
			Local parts:String[] = fields[i].Split(":")
			If parts.Length<>2 Or Not parts[0] Or Not IsLocaleArgumentKind(parts[1]) Then Throw "Invalid placeholder signature"
			Local arg:TSourcePlaceholder = New TSourcePlaceholder
			arg.name = parts[0]
			arg.kind = parts[1]
			msg.placeholders :+ [arg]
		Next
		If values.Length=1 Then msg.text = values[0] Else msg.forms = values
		ValidateTemplate(msg,name)
	End Method
End Type

Private
' A correction applies only to the original confirmed pair. A removal
' remembers just its key and revision, never the deleted text.
Type TMemoryChange
	Field revision:String, targets:String[]
End Type

Type TMemoryUnit Extends TTranslationUnit
	Field items:TMemoryForm[]
	Field revision:String

	Method Stamp:String()
		If revision Then Return revision
		Local pair:TSourceMessage = New TSourceMessage
		For Local part:String = EachIn [signature]+sources+targets
			pair.text :+ part.Length+":"+part
		Next
		revision = WordingFingerprint(pair)
		Return revision
	End Method

End Type

Type TMemoryForm
	Field unit:TMemoryUnit, category:Int, text:String
	Field links:TLink[], hits:Int
End Type

Function ArgumentSignature:String(message:TSourceMessage)
	Local parts:String[]
	For Local param:TSourcePlaceholder = EachIn message.placeholders
		parts :+ [param.name+":"+param.kind]
	Next
	parts.Sort()
	Return message.SelectorSignature()+"|"+"|".Join(parts)
End Function

' Boundary trigrams also index one- and two-character labels.
Function Features:String[](text:String)
	Local seen:TStringMap = New TStringMap
	Local result:String[] = New String[text.Length+2]
	Local n:Int
	Local padded:String = "  "+text.Trim().ToLower()+"  "
	For Local i:Int = 0 Until padded.Length-2
		Local gram:String = padded[i..i+3]
		If seen.Contains(gram) Then Continue
		seen.Insert(gram,gram)
		result[n] = gram
		n :+ 1
	Next
	Return result[..n]
End Function

Function StringAt:String(row:TJSONArray,i:Int)
	Local value:TJSONString = TJSONString(row.Get(i))
	If Not value Then Throw "Invalid translation memory field"
	Return value.Value()
End Function

Function Match:TTranslationMatch(item:TMemoryForm,score:Int)
	Local suggestion:TTranslationMatch = New TTranslationMatch
	suggestion.score = score
	suggestion.source = item.text
	suggestion.translation = item.unit.targets[Max(0,item.category)]
	suggestion.project = item.unit.project
	suggestion.name = item.unit.name
	suggestion.id = item.unit.id
	suggestion.category = item.category
	Return suggestion
End Function

Function IndexForm(index:TStringMap,item:TMemoryForm)
	Local grams:String[] = Features(item.text)
	item.links = New TLink[grams.Length]
	Local n:Int
	For Local gram:String = EachIn grams
		Local bucket:TList = TList(index.ValueForKey(gram))
		If Not bucket Then
			bucket = New TList
			index.Insert(gram,bucket)
		End If
		item.links[n] = bucket.AddLast(item)
		n :+ 1
	Next
End Function

Function SearchForms:TTranslationMatch[](index:TStringMap,text:String,signature:String,category:Int,project:String,id:Int,limit:Int,minimum:Int)
	Local best:TTranslationMatch[]
	Local grams:String[] = Features(text)
	Local candidates:TList = New TList
	For Local gram:String = EachIn grams
		Local bucket:TList = TList(index.ValueForKey(gram))
		If Not bucket Then Continue
		For Local item:TMemoryForm = EachIn bucket
			If item.category<>category Or item.unit.signature<>signature Then Continue
			If project And item.unit.project=project And item.unit.id=id Then Continue
			If Not item.hits Then candidates.AddLast(item)
			item.hits :+ 1
		Next
	Next
	For Local item:TMemoryForm = EachIn candidates
		' Dice similarity of distinct character trigrams. Reserve 100 for literal equality.
		Local score:Int = Min(99,200*item.hits/(grams.Length+item.links.Length))
		item.hits = 0
		If item.text=text Then score = 100
		If score<minimum Then Continue
		Local unit:TMemoryUnit = item.unit
		Local value:String = unit.targets[Max(0,category)]
		Local pos:Int
		While pos<best.Length And best[pos].score>=score
			pos :+ 1
		Wend
		If pos>=limit Then Continue
		Local duplicate:Int = 0
		While duplicate<best.Length And best[duplicate].translation<>value
			duplicate :+ 1
		Wend
		If duplicate<pos Then Continue
		If duplicate=best.Length And best.Length<limit Then best = best[..best.Length+1]
		For Local i:Int = Min(duplicate,best.Length-1) Until pos Step -1
			best[i] = best[i-1]
		Next
		best[pos] = Match(item,score)
	Next
	Return best
End Function

Public
Rem
bbdoc: A transient index for translated fragments sharing one compatible context.
about: The caller groups fragments by selector path, arguments and form. Fragments
may contain local tokens and need not be independently valid catalogue messages.
End Rem
Type TTranslationSegmentIndex
	Private
	Field index:TStringMap = New TStringMap
	Public

	Rem
	bbdoc: Indexes a pair of fragments, ignoring blank source or target text.
	param: English fragment.
	param: Translated fragment.
	param: Project key identifying the origin.
	param: Message ID within that project.
	param: Message name for display.
	End Rem
	Method Add(source:String,translation:String,project:String,id:Int,name:String)
		If Not source.Trim() Or Not translation.Trim() Then Return
		Local unit:TMemoryUnit = New TMemoryUnit
		unit.project = project
		unit.id = id
		unit.name = name
		unit.targets = [translation]
		Local item:TMemoryForm = New TMemoryForm
		item.category = -1
		item.unit = unit
		item.text = source
		IndexForm(index,item)
	End Method

	Rem
	bbdoc: Ranks similar fragments in this index.
	returns: Matches in descending similarity order.
	param: English fragment to find.
	param: Current project key to exclude a self-match.
	param: Current message ID within that project.
	param: Maximum suggestions to return.
	param: Minimum score, with 100 requesting exact text only.
	End Rem
	Method Search:TTranslationMatch[](text:String,project:String="",id:Int=0,limit:Int=5,minimum:Int=55)
		If Not text.Trim() Or limit<=0 Then Return Null
		Return SearchForms(index,text,"",-1,project,id,limit,minimum)
	End Method
End Type

Rem
bbdoc: An in-memory index of confirmed English-to-target translations for one locale.
End Rem
Type TTranslationMemory
	Rem
	bbdoc: Normalised target locale shared by all entries.
	End Rem
	Field ReadOnly locale:String
	Private
	Field total:Int, changes:TStringMap = New TStringMap
	Field units:TStringMap = New TStringMap, index:TStringMap = New TStringMap
	Public

	Rem
	bbdoc: Creates an empty memory for one target language.
	param: Locale tag other than en or und.
	End Rem
	Method New(language:String)
		locale = TLocaleContext.NormalizeLocale(language)
		If locale="en" Or locale="und" Then Throw "Choose a translation memory target language"
	End Method

	Rem
	bbdoc: Counts indexed messages.
	returns: Message count, counting a plural message once.
	End Rem
	Method Count:Int()
		Return total
	End Method

	' Replace all previous entries for this project, including deleted messages.
	Rem
	bbdoc: Reindexes one project's confirmed translations and removes entries no longer present.
	param: Stable project key distinct from other projects in this memory.
	param: English catalogue.
	param: Corresponding translation in the memory's locale.
	End Rem
	Method IndexCatalogue(project:String,source:TMessageFile,target:TMessageFile)
		If TLocaleContext.NormalizeLocale(target.locale)<>locale Then Throw "Wrong translation memory language"
		ValidateTranslation(source,target)
		Local byId:TStringMap = New TStringMap
		For Local entry:TSourceMessage = EachIn target.messages
			byId.Insert(String(entry.id),entry)
		Next
		Local removed:TList = New TList
		For Local unit:TMemoryUnit = EachIn units.Values()
			If unit.project=project Then removed.AddLast(unit)
		Next
		For Local unit:TMemoryUnit = EachIn removed
			Forget(project,unit.id)
		Next
		For Local original:TSourceMessage = EachIn source.messages
			Update(project,original,TSourceMessage(byId.ValueForKey(String(original.id))))
		Next
	End Method

	' Replacing a confirmed unit with a draft or review removes the old suggestion.
	Rem
	bbdoc: Refreshes a single message after editing its translation.
	param: Stable project key.
	param: Canonical English message.
	param: Corresponding translation or Null if missing.
	about: A draft, unconfirmed revision or inactive source removes the old suggestion.
	End Rem
	Method Update(project:String,original:TSourceMessage,entry:TSourceMessage)
		Forget(project,original.id)
		If original.lifecycle Or EffectiveTranslationState(original,entry)<>"confirmed" Then Return
		If entry.id<>original.id Or entry.name<>original.name Or entry.SelectorSignature()<>original.SelectorSignature() Or Not SamePlaceholders(original.placeholders,entry.placeholders) Then Return
		If Not entry.IsPlural() And (Not original.text.Trim() Or Not entry.text.Trim()) Then Return
		If entry.IsPlural() And (Not original.forms[PLURAL_OTHER].Trim() Or Not entry.forms[PLURAL_OTHER].Trim()) Then Return
		Try
			ValidateTemplate(entry,original.name)
		Catch invalid:String
			Return
		End Try
		Local unit:TMemoryUnit = New TMemoryUnit
		unit.project = project
		unit.name = original.name
		unit.id = original.id
		unit.signature = ArgumentSignature(original)
		If original.IsPlural() Then
			unit.sources = original.forms[..]
			unit.targets = entry.forms[..]
		Else
			unit.sources = [original.text]
			unit.targets = [entry.text]
		End If
		Local key:String = project+"|"+unit.id
		Local change:TMemoryChange = TMemoryChange(changes.ValueForKey(key))
		If change Then
			If unit.Stamp()=change.revision Then
				If Not change.targets.Length Then Return
				unit.Validate(change.targets)
				unit.targets = change.targets[..]
			Else
				changes.Remove(key)
			End If
		End If
		Add(unit)
	End Method

	' Detached bilingual pairs, including each populated plural form.
	Rem
	bbdoc: Lists bilingual pairs for browsing or concordance search.
	returns: Detached entries, one per populated form, ordered by project and ID key.
	End Rem
	Method Entries:TTranslationMatch[]()
		Local keys:String[] = New String[total]
		Local size:Int
		For Local key:String = EachIn units.Keys()
			keys[size] = key
			size :+ 1
		Next
		keys.Sort()
		Local result:TTranslationMatch[] = New TTranslationMatch[total*PLURAL_FORM_COUNT]
		Local n:Int
		For Local key:String = EachIn keys
			Local unit:TMemoryUnit = TMemoryUnit(units.ValueForKey(key))
			For Local item:TMemoryForm = EachIn unit.items
				If Not item Then Continue
				result[n] = Match(item,0)
				n :+ 1
			Next
		Next
		Return result[..n]
	End Method

	Rem
	bbdoc: Exports the current contents as whole messages.
	returns: Detached units retaining plural forms and placeholder signatures.
	End Rem
	Method Snapshots:TTranslationUnit[]()
		Local snapshots:TTranslationUnit[] = New TTranslationUnit[total]
		Local i:Int
		For Local unit:TMemoryUnit = EachIn units.Values()
			Local copy:TTranslationUnit = New TTranslationUnit
			copy.project = unit.project
			copy.id = unit.id
			copy.name = unit.name
			copy.signature = unit.signature
			copy.sources = unit.sources[..]
			copy.targets = unit.targets[..]
			snapshots[i] = copy
			i :+ 1
		Next
		Return snapshots
	End Method

	' Assign a free ID within an import namespace. Never reuse removed IDs.
	Rem
	bbdoc: Adds a validated whole message under a free ID in an import namespace.
	returns: Assigned ID, skipping occupied and previously removed IDs.
	param: Non-empty namespace for imported units.
	param: First positive ID to try.
	param: Bilingual unit with matching source and target slot counts.
	End Rem
	Method AppendUnit:Int(project:String,start:Int,record:TTranslationUnit)
		If Not project Or Not record Or start<1 Or record.sources.Length<>record.targets.Length Or (record.sources.Length<>1 And record.sources.Length<>PLURAL_FORM_COUNT) Then Throw "Invalid translation unit"
		record.Validate(record.sources)
		record.Validate(record.targets)
		While units.Contains(project+"|"+start) Or changes.Contains(project+"|"+start)
			start :+ 1
			If start<1 Then Throw "No free translation memory ID"
		Wend
		Local unit:TMemoryUnit = New TMemoryUnit
		unit.id = start
		unit.project = project
		unit.name = record.name
		unit.signature = record.signature
		unit.sources = record.sources[..]
		unit.targets = record.targets[..]
		Add(unit)
		Return start
	End Method

	Rem
	bbdoc: Corrects a remembered translation without editing the project catalogue.
	param: Current entry identifying a message and form.
	param: Replacement wording compatible with the message signature.
	about: The correction is tied to the original confirmed revision. Save the memory with Encode to
	retain it.
	End Rem
	Method EditTranslation(entry:TTranslationMatch,value:String)
		Local unit:TMemoryUnit = Resolve(entry)
		If Not value.Trim() Then Throw "Enter a translation"
		If value=entry.translation Then Return
		Local updated:String[] = unit.targets[..]
		updated[Max(0,entry.category)] = value
		unit.Validate(updated)
		Local change:TMemoryChange = New TMemoryChange
		change.revision = unit.Stamp()
		change.targets = updated
		unit.targets = updated
		changes.Insert(unit.project+"|"+unit.id,change)
	End Method

	' Remove the complete remembered message, including its plural forms.
	Rem
	bbdoc: Removes the entire remembered message, including all plural forms, and records the removal for this revision.
	param: Current entry belonging to the message.
	End Rem
	Method RemoveEntry(entry:TTranslationMatch)
		Local unit:TMemoryUnit = Resolve(entry)
		Local change:TMemoryChange = New TMemoryChange
		change.revision = unit.Stamp()
		changes.Insert(unit.project+"|"+unit.id,change)
		Forget(unit.project,unit.id)
	End Method

	Rem
	bbdoc: Drops a message from the live index without recording a permanent removal.
	param: Project key.
	param: Permanent ID within the project.
	End Rem
	Method Forget(project:String,id:Int)
		Local key:String = project+"|"+id
		Local unit:TMemoryUnit = TMemoryUnit(units.ValueForKey(key))
		If Not unit Then Return
		For Local item:TMemoryForm = EachIn unit.items
			If Not item Then Continue
			Local grams:String[] = Features(item.text)
			For Local i:Int = 0 Until grams.Length
				item.links[i].Remove()
				If TList(index.ValueForKey(grams[i])).IsEmpty() Then index.Remove(grams[i])
			Next
		Next
		units.Remove(key)
		total :- 1
	End Method

	Rem
	bbdoc: Finds compatible translations for one English message or plural form.
	returns: Ranked matches with compatible selector and placeholder signatures.
	param: Source message to translate.
	param: PLURAL category for plural messages, ignored for single messages.
	param: Current project key to exclude the same message ID from that project.
	param: Maximum results to return.
	param: Minimum score from 0 to 100. Use 100 for exact matches.
	End Rem
	Method Search:TTranslationMatch[](message:TSourceMessage,category:Int=PLURAL_OTHER,project:String="",limit:Int=5,minimum:Int=55)
		Local best:TTranslationMatch[]
		If message.lifecycle Or limit<=0 Or category<0 Or category>=PLURAL_FORM_COUNT Then Return best
		Local text:String = message.text
		If message.IsPlural() Then
			text = message.forms[category]
			If Not text Then text = message.forms[PLURAL_OTHER]
		Else
			category = -1
		End If
		If Not text.Trim() Then Return best
		Local signature:String = ArgumentSignature(message)
		Return SearchForms(index,text,signature,category,project,message.id,limit,minimum)
	End Method

	Rem
	bbdoc: Serialises the memory, including corrections and removals.
	returns: JSON text for later use with Decode.
	End Rem
	Method Encode:String()
		Local data:TJSONArray = New TJSONArray.Create()
		Local version:String = "LocaleMemory/1"
		If Not changes.IsEmpty() Then version = "LocaleMemory/2"
		data.Append(New TJSONString.Create(version))
		data.Append(New TJSONString.Create(locale))
		If Not changes.IsEmpty() Then
			Local records:TJSONArray = New TJSONArray.Create()
			For Local key:String = EachIn changes.Keys()
				Local change:TMemoryChange = TMemoryChange(changes.ValueForKey(key))
				Local record:TJSONArray = New TJSONArray.Create()
				For Local part:String = EachIn [key,change.revision]+change.targets
					record.Append(New TJSONString.Create(part))
				Next
				records.Append(record)
			Next
			data.Append(records)
		End If
		For Local unit:TMemoryUnit = EachIn units.Values()
			Local row:TJSONArray = New TJSONArray.Create()
			For Local value:String = EachIn [unit.project,String(unit.id),unit.name,unit.signature]+unit.sources+unit.targets
				row.Append(New TJSONString.Create(value))
			Next
			data.Append(row)
		Next
		Return data.SaveString(JSON_COMPACT)
	End Method

	Rem
	bbdoc: Rebuilds a translation memory from saved JSON.
	returns: A new memory with a searchable index.
	param: Text returned by Encode.
	param: Optional project key to skip when its catalogue will be reindexed.
	End Rem
	Function Decode:TTranslationMemory(text:String,skipProject:String="")
		Local problem:TJSONError
		Local data:TJSONArray = TJSONArray(TJSON.Load(text,0,problem))
		If Not data Or data.Size()<2 Then Throw "Invalid translation memory"
		Local memory:TTranslationMemory = New TTranslationMemory(StringAt(data,1))
		Local first:Int = 2
		If StringAt(data,0)="LocaleMemory/2" Then
			Local records:TJSONArray = TJSONArray(data.Get(2))
			If Not records Then Throw "Invalid translation memory changes"
			For Local i:Int = 0 Until records.Size()
				Local record:TJSONArray = TJSONArray(records.Get(i))
				If Not record Or (record.Size()<>2 And record.Size()<>3 And record.Size()<>2+PLURAL_FORM_COUNT) Then Throw "Invalid translation memory change"
				Local key:String = StringAt(record,0)
				If memory.changes.Contains(key) Then Throw "Repeated translation memory change"
				Local change:TMemoryChange = New TMemoryChange
				change.revision = StringAt(record,1)
				For Local j:Int = 2 Until record.Size()
					change.targets :+ [StringAt(record,j)]
				Next
				memory.changes.Insert(key,change)
			Next
			first = 3
		Else If StringAt(data,0)<>"LocaleMemory/1" Then
			Throw "Invalid translation memory"
		End If
		For Local i:Int = first Until data.Size()
			Local row:TJSONArray = TJSONArray(data.Get(i))
			If Not row Or (row.Size()<>6 And row.Size()<>4+2*PLURAL_FORM_COUNT) Then Throw "Invalid translation memory entry"
			Local unit:TMemoryUnit = New TMemoryUnit
			unit.project = StringAt(row,0)
			If skipProject And unit.project=skipProject Then Continue
			unit.id = Int(StringAt(row,1))
			unit.name = StringAt(row,2)
			unit.signature = StringAt(row,3)
			Local size:Int = (row.Size()-4)/2
			unit.sources = New String[size]
			unit.targets = New String[size]
			For Local j:Int = 0 Until size
				unit.sources[j] = StringAt(row,j+4)
				unit.targets[j] = StringAt(row,j+4+size)
			Next
			If Not unit.sources[size-1].Trim() Or Not unit.targets[size-1].Trim() Or memory.units.Contains(unit.project+"|"+unit.id) Then Throw "Invalid translation memory unit"
			Local change:TMemoryChange = TMemoryChange(memory.changes.ValueForKey(unit.project+"|"+unit.id))
			If change Then
				unit.Validate(change.targets)
				unit.targets = change.targets[..]
				unit.revision = change.revision
			End If
			memory.Add(unit)
		Next
		Return memory
	End Function

	Private
	Method Resolve:TMemoryUnit(entry:TTranslationMatch)
		Local unit:TMemoryUnit = TMemoryUnit(units.ValueForKey(entry.project+"|"+entry.id))
		Local i:Int = Max(0,entry.category)
		If Not unit Or i>=unit.items.Length Or Not unit.items[i] Or unit.items[i].category<>entry.category Or unit.items[i].text<>entry.source Or unit.targets[i]<>entry.translation Then Throw "The memory entry has changed"
		Return unit
	End Method

	Method Add(unit:TMemoryUnit)
		Local items:TMemoryForm[] = New TMemoryForm[unit.sources.Length]
		For Local i:Int = 0 Until items.Length
			If Not unit.targets[i].Trim() Then Continue
			Local item:TMemoryForm = New TMemoryForm
			items[i] = item
			item.unit = unit
			item.category = i
			If items.Length=1 Then item.category = -1
			item.text = unit.sources[i]
			If Not item.text Then item.text = unit.sources[PLURAL_OTHER]
			IndexForm(index,item)
		Next
		total :+ 1
		unit.items = items
		units.Insert(unit.project+"|"+unit.id,unit)
	End Method
End Type
