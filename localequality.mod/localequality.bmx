' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict
Rem
bbdoc: Check translations for likely mistakes without modifying a catalogue.
about: Pass a glossary for terminology checks and #TLocalePluralRequirements for language-specific
coverage. Treat results as review suggestions.
End Rem
Module BlitzMax.LocaleQuality
ModuleInfo "Version: 0.03"
ModuleInfo "License: zlib/libpng"

Import BlitzMax.LocaleSource
Import BlitzMax.LocaleGlossary
Import BRL.StringBuilder

Rem
bbdoc: Categories of advisory translation warnings.
End Rem
Enum ELocaleQuality
	Rem
	bbdoc: A preferred glossary translation was not found.
	End Rem
	Terminology
	Rem
	bbdoc: The translation has a different ending mark from the source.
	End Rem
	Punctuation
	Rem
	bbdoc: Spacing or line breaks may have changed unintentionally.
	End Rem
	Whitespace
	Rem
	bbdoc: The translation appears to repeat the English wording.
	End Rem
	Untranslated
	Rem
	bbdoc: A required plural form has no translation.
	End Rem
	MissingPlural
End Enum

Rem
bbdoc: Switches for individual quality checks. All checks are enabled by default.
End Rem
Type TLocaleQualityRules
	Rem
	bbdoc: Enable preferred terminology checks and ending punctuation checks independently.
	End Rem
	Field terminology:Int = True, punctuation:Int = True
	Rem
	bbdoc: Report missing forms when plural requirements or a gap mask are supplied.
	End Rem
	Field missingPlurals:Int = True
	Rem
	bbdoc: Enable whitespace checks and detection of unchanged English wording independently.
	End Rem
	Field whitespace:Int = True, untranslated:Int = True
End Type

' One table per selector type and rule, shared across a whole language.
Rem
bbdoc: Caches required plural categories for a target language across messages.
End Rem
Type TLocalePluralRequirements
	Rem
	bbdoc: Target locale used to look up CLDR rules.
	End Rem
	Field tag:String
	Rem
	bbdoc: Lazily populated samples for integer and decimal selectors under cardinal and ordinal rules.
	End Rem
	Field samples:String[][]=New String[][4]

	Rem
	bbdoc: Creates a reusable plural coverage checker.
	param: Target language tag, including a region if applicable.
	End Rem
	Method New(language:String)
		tag=language
	End Method

	Rem
	bbdoc: Identifies required but empty forms, including the mandatory other form.
	returns: Bit mask with bit i set for each missing category i.
	param: Plural source message declaring the selector type and rule.
	param: Six target strings indexed by PLURAL category.
	End Rem
	Method Missing:Int(message:TSourceMessage,values:String[])
		Local fractional:Int=message.DecimalSelector()
		Local key:Int=2*message.ordinal+fractional
		If Not samples[key] Then samples[key]=TLocalePluralRules.Samples(tag,fractional,message.ordinal)
		Return Gaps(samples[key],values)
	End Method

	Rem
	bbdoc: Checks only active plural translations that have been started.
	returns: Missing-form mask, or zero for absent, inactive, non-plural or completely empty entries.
	param: English source message.
	param: Matching target entry.
	End Rem
	Method Incomplete:Int(original:TSourceMessage,translation:TSourceMessage)
		If Not original Or original.lifecycle Or Not original.IsPlural() Or Not translation Then Return 0
		For Local value:String=EachIn translation.forms
			If value Then Return Missing(original,translation.forms)
		Next
		Return 0
	End Method

	Rem
	bbdoc: Evaluates plural coverage, optionally substituting an unsaved edit.
	returns: Bit mask of required forms containing no non-whitespace text.
	param: Six example strings from #TLocalePluralRules.Samples.
	param: Six current target forms.
	param: Category being edited, or -1 to use all saved values.
	param: Proposed wording for the edited category.
	End Rem
	Function Gaps:Int(required:String[],values:String[],editing:Int=-1,text:String="")
		Local mask:Int
		For Local i:Int=0 Until PLURAL_FORM_COUNT
			If Not required[i] And i<>PLURAL_OTHER Then Continue
			Local value:String=values[i]
			If i=editing Then value=text
			If Not value.Trim() Then mask :| 1 Shl i
		Next
		Return mask
	End Function

End Type

Rem
bbdoc: An advisory finding for one message or plural form.
End Rem
Type TLocaleWarning
	Rem
	bbdoc: Rule category, affected form index, human-readable explanation and optional rule-specific detail.
	End Rem
	Field kind:ELocaleQuality, category:Int, message:String, subject:String

	Rem
	bbdoc: Creates a warning for a particular form.
	param: Rule that produced the finding.
	param: PLURAL form index.
	param: Explanation for the translator.
	param: Optional detail distinguishing related findings.
	End Rem
	Method New(kind:ELocaleQuality,category:Int,message:String,subject:String="")
		Self.kind = kind
		Self.category = category
		Self.message = message
		Self.subject = subject
	End Method

	' Scope this key to a project and target language. Only the effective
	' wording for this form participates, so unrelated plural edits are safe.
	Rem
	bbdoc: Identifies a dismissal for the current wording of a warning.
	returns: A key to store within the current project and language.
	param: English message.
	param: Translated message.
	about: A change to the affected wording invalidates the dismissal. An edit to another plural form
	does not.
	End Rem
	Method ExceptionKey:String(original:TSourceMessage,translation:TSourceMessage)
		Local source:String = original.text, target:String = translation.text
		If original.IsPlural() Then
			source = original.forms[category]
			If Not source Then source = original.forms[PLURAL_OTHER]
			target = translation.forms[category]
		End If
		Local snapshot:TSourceMessage = New TSourceMessage
		snapshot.text = source.Length+":"+source+target.Length+":"+target+subject
		Return original.id+"|"+original.SelectorSignature()+"|"+category+"|"+Int(kind)+"|"+WordingFingerprint(snapshot)
	End Method
End Type

Rem
bbdoc: Advisory checks for a source message and its translation. Neither message is modified.
End Rem
Type TLocaleQuality
	Rem
	bbdoc: Checks a translated message without modifying it.
	returns: Warnings for the message and its individual forms.
	param: English message.
	param: Matching translation.
	param: Optional project terminology.
	param: Enabled checks, or Null for defaults.
	param: Target language requirements, or Null to omit plural gap checks.
	End Rem
	Function Check:TLocaleWarning[](original:TSourceMessage,translation:TSourceMessage,glossary:TLocaleGlossary=Null,rules:TLocaleQualityRules=Null,requirements:TLocalePluralRequirements=Null)
		Local gaps:Int
		If requirements Then gaps=requirements.Incomplete(original,translation)
		Return CheckWithGaps(original,translation,glossary,rules,gaps)
	End Function

	' Editors also use the precomputed mask for navigation and dashboard totals.
	Rem
	bbdoc: Checks a message using an existing plural coverage calculation.
	returns: Warnings including enabled missing-form checks.
	param: English message.
	param: Target message.
	param: Project terminology or Null.
	param: Rule settings or Null for defaults.
	param: Bit mask of missing categories returned by Incomplete.
	End Rem
	Function CheckWithGaps:TLocaleWarning[](original:TSourceMessage,translation:TSourceMessage,glossary:TLocaleGlossary,rules:TLocaleQualityRules,gaps:Int)
		Local issues:TLocaleWarning[]
		If Not original Or original.lifecycle Or Not translation Then Return issues
		If Not original.IsPlural() Then Return CheckText(original.text,translation.text,glossary,PLURAL_OTHER,rules)
		For Local i:Int = 0 Until PLURAL_FORM_COUNT
			If (gaps & (1 Shl i)) And (Not rules Or rules.missingPlurals) Then
				issues :+ [New TLocaleWarning(ELocaleQuality.MissingPlural,i,"Missing plural form",PluralName(i))]
				Continue
			End If
			If Not translation.forms[i] Then Continue
			Local source:String = original.forms[i]
			If Not source Then source = original.forms[PLURAL_OTHER]
			issues :+ CheckText(source,translation.forms[i],glossary,i,rules)
		Next
		Return issues
	End Function

	Rem
	bbdoc: Compares a single source and target string, ignoring placeholder names in wording checks.
	returns: Advisory warnings, empty if either string is empty.
	param: English text.
	param: Translated text.
	param: Optional target language glossary.
	param: Form index to attach to each warning.
	param: Rule settings or Null for defaults.
	End Rem
	Function CheckText:TLocaleWarning[](source:String,target:String,glossary:TLocaleGlossary=Null,category:Int=PLURAL_OTHER,rules:TLocaleQualityRules=Null)
		Local issues:TLocaleWarning[]
		If Not source Or Not target Then Return issues
		If Not rules Then rules = New TLocaleQualityRules
		Local translated:String, words:String
		If rules.untranslated Or (rules.terminology And glossary) Then translated = Fold(WithoutTokens(target).ToLower())
		If rules.untranslated Then words = WithoutTokens(source).ToLower()
		Local hits:TGlossaryMatch[]
		If glossary And (rules.terminology Or rules.untranslated) Then hits = glossary.Match(source)
		If rules.terminology And hits.Length Then
			Local seen:TStringMap = New TStringMap
			Local breaks:Byte[]
			For Local hit:TGlossaryMatch = EachIn hits
				Local term:TGlossaryTerm = hit.term
				If seen.Contains(term.english) Then Continue
				seen.Insert(term.english,term)
				If Not breaks Then breaks = UnibreakWordBreaks(translated,glossary.locale)
				If Not ContainsTerm(translated,Fold(term.preferred.ToLower()),breaks) Then
					issues :+ [New TLocaleWarning(ELocaleQuality.Terminology,category,"Preferred translation for “"+term.english+"” is “"+term.preferred+"”.",term.english.Length+":"+term.english+term.preferred)]
				End If
			Next
		End If
		Local mark:String
		If rules.punctuation Then mark = Ending(source)
		If mark And Ending(target)<>mark Then
			issues :+ [New TLocaleWarning(ELocaleQuality.Punctuation,category,"Check the ending. English ends with “"+mark+"”.")]
		End If
		Local spacing:String
		If rules.whitespace Then spacing = SpacingDifference(source,target)
		If spacing Then issues :+ [New TLocaleWarning(ELocaleQuality.Whitespace,category,spacing)]
		If rules.untranslated And Letters(words) And Wording(Fold(words))=Wording(translated) Then
			If Not hits.Length Or Not AllApproved(source,hits) Then
				issues :+ [New TLocaleWarning(ELocaleQuality.Untranslated,category,"The wording matches English. Check whether it needs translating.")]
			End If
		End If
		Return issues
	End Function

	Private
	Function ContainsTerm:Int(text:String,term:String,breaks:Byte[])
		If Not term Then Return False
		Local at:Int = text.Find(term)
		While at>=0
			If breaks[at] And breaks[at+term.Length] Then Return True
			at = text.Find(term,at+1)
		Wend
		Return False
	End Function

	Function AllApproved:Int(source:String,hits:TGlossaryMatch[])
		Local pos:Int
		For Local hit:TGlossaryMatch = EachIn hits
			If Letters(WithoutTokens(source[pos..hit.first])) Or hit.term.english.ToLower()<>hit.term.preferred.ToLower() Then Return False
			pos = hit.last
		Next
		Return Not Letters(WithoutTokens(source[pos..]))
	End Function

	' Hide argument names while preserving a word boundary between adjacent words.
	Function WithoutTokens:String(text:String)
		If Not text.Contains("{") Then Return text
		Local result:TStringBuilder = New TStringBuilder
		Local i:Int
		While i<text.Length
			If text[i]=123 And i+1<text.Length Then
				If text[i+1]=123 Then
					result.Append("{{")
					i :+ 2
					Continue
				End If
				Local finish:Int = text.Find("}",i+1)
				If finish>=0 Then
					result.Append(" ")
					i = finish+1
					Continue
				End If
			End If
			result.AppendChar(text[i])
			i :+ 1
		Wend
		Return result.ToString()
	End Function

	Function Letters:Int(text:String)
		Return text.ToUpper()<>text.ToLower()
	End Function

	Function Space:Int(c:Int)
		Return c=32 Or (c>=9 And c<=13) Or c=160 Or (c>=$2000 And c<=$200a) Or c=$202f Or c=$3000
	End Function

	Function Fold:String(text:String)
		Local output:TStringBuilder = New TStringBuilder
		Local gap:Int
		For Local i:Int = 0 Until text.Length
			If Space(text[i]) Then
				gap = True
			Else
				If gap And output.Length() Then output.Append(" ")
				output.AppendChar(text[i])
				gap = False
			End If
		Next
		Return output.ToString()
	End Function

	' A punctuation-only edit can still leave the English wording untouched.
	Function Wording:String(text:String)
		Local n:Int = text.Length
		While n>0 And " .。．۔।?？؟!！:：;；؛,，،、…".Contains(text[n-1..n])
			n :- 1
		Wend
		Return text[..n]
	End Function

	Function Ending:String(text:String)
		Local i:Int = text.Length-1
		While i>=0 And (Space(text[i]) Or "~q'’”»›)]}」』】".Contains(text[i..i+1]) Or text[i]=$200f Or text[i]=$200e)
			i :- 1
		Wend
		If i<0 Then Return ""
		Local c:String = text[i..i+1]
		If c="…" Or (i>=2 And text[i-2..i+1]="...") Then Return "…"
		If ".。．۔।".Contains(c) Then Return "."
		If "?？؟".Contains(c) Then Return "?"
		If "!！".Contains(c) Then Return "!"
		If ":：".Contains(c) Then Return ":"
		If ";；؛".Contains(c) Then Return ";"
		If ",，،、".Contains(c) Then Return ","
		Return ""
	End Function

	Function SpacingDifference:String(source:String,target:String)
		Local a:String = source.Replace("~r~n","~n").Replace("~r","~n")
		Local b:String = target.Replace("~r~n","~n").Replace("~r","~n")
		Local first:String[] = a.Split("~n"), second:String[] = b.Split("~n")
		If first.Length<>second.Length Then Return "Line break count differs from English."
		For Local i:Int = 0 Until first.Length
			Local x:String = first[i], y:String = second[i]
			Local start:Int, finish:Int
			While start<x.Length And Space(x[start])
				start :+ 1
			Wend
			While finish<y.Length And Space(y[finish])
				finish :+ 1
			Wend
			If x[..start]<>y[..finish] Then Return "Leading whitespace differs from English."
			start = x.Length
			finish = y.Length
			While start>0 And Space(x[start-1])
				start :- 1
			Wend
			While finish>0 And Space(y[finish-1])
				finish :- 1
			Wend
			If x[start..]<>y[finish..] Then Return "Trailing whitespace differs from English."
			If x.Split("~t").Length<>y.Split("~t").Length Then Return "Tab count differs from English."
			If ExtraSpaces(y)>ExtraSpaces(x) Then Return "Check for repeated spaces."
		Next
		Return ""
	End Function

	Function ExtraSpaces:Int(text:String)
		Local extra:Int
		For Local i:Int = 1 Until text.Length
			If Space(text[i]) And Space(text[i-1]) Then extra :+ 1
		Next
		Return extra
	End Function
End Type
