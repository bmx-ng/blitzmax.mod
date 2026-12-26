' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Rem
bbdoc: Manage preferred translations for English terms in one target language.
about: Use #TLocaleGlossary.Match to annotate source text and Encode to save project terminology as
JSON.
End Rem
Module BlitzMax.LocaleGlossary
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import BlitzMax.Locale
Import Text.JSON
Import Text.Unibreak
Import Collections.StringMap
Import BRL.LinkedList

Rem
bbdoc: An English term paired with its preferred translation.
End Rem
Type TGlossaryTerm
	Rem
	bbdoc: Source phrase and preferred target wording.
	End Rem
	Field ReadOnly english:String, preferred:String

	Rem
	bbdoc: Creates a term without registering it. Use Put to add it to a glossary.
	param: English word or phrase.
	param: Preferred target text.
	End Rem
	Method New(english:String,preferred:String)
		Self.english = english
		Self.preferred = preferred
	End Method
End Type

Rem
bbdoc: An occurrence of a glossary term in English text.
End Rem
Type TGlossaryMatch
	Rem
	bbdoc: Zero-based UTF-16 start, exclusive end and matching term. Use text[first..last] to preserve the original casing.
	End Rem
	Field first:Int, last:Int, term:TGlossaryTerm
End Type

Rem
bbdoc: Preferred terminology for a single project and target language.
End Rem
Type TLocaleGlossary
	Rem
	bbdoc: Normalised target language of the glossary.
	End Rem
	Field ReadOnly locale:String
	Private
	Field terms:TStringMap = New TStringMap, termsList:TList = New TList
	Field longest:Int
	Public

	Rem
	bbdoc: Creates an empty glossary for one language.
	param: Target locale other than en or und.
	End Rem
	Method New(language:String)
		locale = TLocaleContext.NormalizeLocale(language)
		For Local i:Int = 0 Until locale.Length
			Local c:Int = locale[i]
			If c<>45 And (c<48 Or c>57) And (c<97 Or c>122) Then Throw "Invalid glossary language"
		Next
		If locale="en" Or locale="und" Then Throw "Choose a glossary target language"
	End Method

	Rem
	bbdoc: Looks up an entire term ignoring case and surrounding whitespace.
	returns: The stored term or Null if absent.
	param: English word or phrase.
	End Rem
	Method Find:TGlossaryTerm(english:String)
		Return TGlossaryTerm(terms.ValueForKey(english.Trim().ToLower()))
	End Method

	Rem
	bbdoc: Enumerates the current terms.
	returns: An array of term references suitable for editing or removal.
	End Rem
	Method Entries:TGlossaryTerm[]()
		Local result:TGlossaryTerm[] = New TGlossaryTerm[termsList.Count()]
		Local i:Int
		For Local term:TGlossaryTerm = EachIn termsList
			result[i] = term
			i :+ 1
		Next
		Return result
	End Method

	Rem
	bbdoc: Adds a new term or replaces an existing one, including its English spelling.
	returns: The newly stored term.
	param: Unique English term, matched without regard to case.
	param: Preferred translation for this project.
	param: Existing term returned by Find or Entries when editing, otherwise Null.
	about: Both strings must be non-empty single lines without placeholder braces. Duplicate terms are
	rejected.
	End Rem
	Method Put:TGlossaryTerm(english:String,preferred:String,previous:TGlossaryTerm=Null)
		english = english.Trim()
		preferred = preferred.Trim()
		If Not english Or Not preferred Then Throw "Enter both the English term and its preferred translation."
		For Local value:String = EachIn [english,preferred]
			If value.Contains("{") Or value.Contains("}") Or value.Contains("~n") Or value.Contains("~r") Then Throw "Use a single line without placeholder braces."
		Next
		Local existing:TGlossaryTerm = Find(english)
		If existing And existing<>previous Then Throw "This English term already has a translation."
		If previous Then Remove(previous)
		Local term:TGlossaryTerm = New TGlossaryTerm(english,preferred)
		Local key:String = english.ToLower()
		terms.Insert(key,term)
		termsList.AddLast(term)
		longest = Max(longest,key.Length)
		Return term
	End Method

	Rem
	bbdoc: Removes a stored term. Throws if the term has already been removed or replaced.
	param: Current term reference returned by the glossary.
	End Rem
	Method Remove(term:TGlossaryTerm)
		If Not term Or Find(term.english)<>term Then Throw "This term no longer exists."
		Local key:String = term.english.ToLower()
		terms.Remove(key)
		termsList.Remove(term)
		If key.Length=longest Then
			longest = 0
			For Local other:TGlossaryTerm = EachIn termsList
				longest = Max(longest,other.english.Length)
			Next
		End If
	End Method

	' Non-overlapping UTF-16 ranges in current English, never in placeholder names.
	Rem
	bbdoc: Searches English text for whole terms without matching placeholder names.
	returns: Non-overlapping ranges in reading order, preferring the longest match at each position.
	param: Source template to annotate.
	End Rem
	Method Match:TGlossaryMatch[](text:String)
		Local result:TGlossaryMatch[]
		If Not text Or terms.IsEmpty() Then Return result
		Local breaks:Byte[] = UnibreakWordBreaks(text,"en")
		Local lower:String = text.ToLower()
		Local i:Int
		While i<text.Length
			If text[i]=123 Then
				If i+1<text.Length And text[i+1]=123 Then
					i :+ 2
					Continue
				End If
				Local closing:Int = text.Find("}",i+1)
				If closing<0 Then Exit
				i = closing+1
				Continue
			End If
			Local best:TGlossaryTerm
			If breaks[i] Then
				' Probe whole-word endings longest first, independently of glossary size.
				For Local finish:Int = Min(text.Length,i+longest) Until i Step -1
					If Not breaks[finish] Then Continue
					best = TGlossaryTerm(terms.ValueForKey(lower[i..finish]))
					If best Then Exit
				Next
			End If
			If best Then
				Local hit:TGlossaryMatch = New TGlossaryMatch
				hit.first = i
				i :+ best.english.Length
				hit.last = i
				hit.term = best
				result :+ [hit]
			Else
				i :+ 1
			End If
		Wend
		Return result
	End Method

	Rem
	bbdoc: Serialises all terms and the target locale.
	returns: JSON text suitable for saving in a project file.
	End Rem
	Method Encode:String()
		Local root:TJSONObject = New TJSONObject.Create()
		root.Set("format","LocaleGlossary/1")
		root.Set("locale",locale)
		Local entries:TJSONObject = New TJSONObject.Create()
		For Local term:TGlossaryTerm = EachIn termsList
			entries.Set(term.english,term.preferred)
		Next
		root.Set("terms",entries)
		Return root.SaveString(JSON_SORT_KEYS,2)
	End Method

	Rem
	bbdoc: Loads a glossary from JSON and validates each term.
	returns: A new glossary containing the saved terms.
	param: JSON produced by Encode.
	End Rem
	Function Decode:TLocaleGlossary(data:String)
		Local problem:TJSONError
		Local root:TJSONObject = TJSONObject(TJSON.Load(data,JSON_REJECT_DUPLICATES,problem))
		If Not root Or Not TJSONString(root.Get("format")) Or TJSONString(root.Get("format")).Value()<>"LocaleGlossary/1" Then Throw "Invalid glossary format."
		Local entries:TJSONObject = TJSONObject(root.Get("terms"))
		If Not entries Or Not TJSONString(root.Get("locale")) Then Throw "Invalid glossary contents."
		Local glossary:TLocaleGlossary = New TLocaleGlossary(TJSONString(root.Get("locale")).Value())
		For Local entry:TJSON = EachIn entries
			If Not TJSONString(entry) Then Throw "Expected a preferred translation."
			glossary.Put(entry.key,TJSONString(entry).Value())
		Next
		Return glossary
	End Function

End Type
