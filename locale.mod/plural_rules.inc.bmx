' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

Private
Include "plural_data.inc.bmx"
Public

Rem
bbdoc: CLDR plural selection for cardinal quantities and ordinal positions.
about: Use these functions to select a form without loading catalogues. Returned indices correspond
to the PLURAL constants.
End Rem
Type TLocalePluralRules
	Private

	Function RuleId:Int(language:String,ordinal:Int)
		Local tag:String=TLocaleContext.NormalizeLocale(language)
		Local cut:Int=tag.Find("-")
		If cut>=0 Then
			Local base:String=tag[..cut]
			Local rest:String=tag[cut+1..]
			' A script may precede the region. Extensions never override it.
			If rest.Find("-")=4 Then rest=rest[5..]
			Local region:String=rest.Split("-")[0]
			If region.Length=2 Or region.Length=3 Then
				Local regional:Int=Lookup(base+"-"+region,ordinal)
				If regional>=0 Then Return regional
			End If
			tag=base
		End If
		Local result:Int=Lookup(tag,ordinal)
		If result<0 Then Return Lookup("root",ordinal)
		Return result
	End Function

	Function Lookup:Int(tag:String,ordinal:Int)
		If tag.Contains("|") Or tag.Contains(":") Then Return -1
		Local pos:Int=LanguageRules.Find("|"+tag+":")
		If pos<0 Then Return -1
		pos :+ tag.Length+2
		If ordinal Then pos :+ 2
		Return (LanguageRules[pos]-48)*10+LanguageRules[pos+1]-48
	End Function

	' Preserve small exact values, nonzero magnitude and every CLDR residue
	' without negating the minimum Long or overflowing on large decimals.
	Function Digit:Int(value:Int,nextDigit:Int)
		value=value*10+nextDigit
		If value>=1000000 Then Return 1000000+value Mod 1000000
		Return value
	End Function

	Public
	Rem
	bbdoc: Selects a category for a signed whole number.
	returns: Plural form index for the magnitude of the number.
	param: Language tag including any region.
	param: Whole number to classify.
	param: True for ordinal rules.
	End Rem
	Function SelectInteger:Int(language:String,value:Long,ordinal:Int=False)
		Local i:Int
		If value>=1000000 Or value<=-1000000 Then
			i=1000000+Abs(Int(value Mod 1000000))
		Else
			i=Abs(Int(value))
		End If
		Return EvaluatePluralRule(RuleId(language,ordinal),i,0,0,0,0)
	End Function

	' Decimal text preserves visible trailing zeros. CLDR compact samples
	' such as 1.2c6 denote 1,200,000 with compact exponent 6.
	Rem
	bbdoc: Selects a category without losing visible fractional digits.
	returns: Plural form index for this spelling of the value.
	param: Language tag including any region.
	param: Invariant decimal text such as 1.00, optionally with a compact exponent such as 1.2c6.
	param: True for ordinal rules.
	about: Invalid decimal syntax throws. In languages sensitive to fractional digits, 1 and 1.0 can
	select different forms.
	End Rem
	Function SelectDecimal:Int(language:String,value:String,ordinal:Int=False)
		Local start:Int,point:Int=-1,exponent:Int,limit:Int=value.Length
		If value.StartsWith("-") Or value.StartsWith("+") Then start=1
		Local compact:Int=value.Find("c")
		If compact>=0 Then
			Local suffix:String=value[compact+1..]
			exponent=Int(suffix)
			If exponent<0 Or exponent>9999 Or String(exponent)<>suffix Then Throw "Invalid compact plural exponent"
			limit=compact
		End If
		If start>=limit Then Throw "Expected a decimal plural value"
		Local i:Int,v:Int,f:Int,t:Int
		For Local pos:Int=start Until limit
			Local d:Int=value[pos]-48
			If value[pos]=46 And point<0 And pos>start And pos<limit-1 Then
				point=pos
			Else If d<0 Or d>9 Then
				Throw "Invalid decimal plural value"
			Else If point<0 Or pos-point<=exponent Then
				i=Digit(i,d)
			Else
				v :+ 1
				f=Digit(f,d)
				If d Then t=f
			End If
		Next
		Local padding:Int=exponent
		If point>=0 Then padding :- limit-point-1
		For Local j:Int=0 Until Min(7,padding)
			i=Digit(i,0)
		Next
		Return EvaluatePluralRule(RuleId(language,ordinal),i,v,f,t,exponent)
	End Function

	' One sample per category, empty for unreachable forms. Decimal
	' selectors accept whole values too, so prefer the integer sample.
	Rem
	bbdoc: Finds illustrative values for a language's plural categories.
	returns: Six strings indexed by PLURAL category, empty where no sample is available.
	param: Language tag including any region.
	param: Allow fractional examples when no integer example exists.
	param: True for ordinal rules.
	End Rem
	Function Samples:String[](language:String,decimals:Int=False,ordinal:Int=False)
		Local row:String[]=RuleSamples.Split("|")[RuleId(language,ordinal)].Split(",")
		Local result:String[]=row[..PLURAL_FORM_COUNT]
		If decimals Then
			For Local i:Int=0 Until PLURAL_FORM_COUNT
				If Not result[i] Then result[i]=row[i+PLURAL_FORM_COUNT]
			Next
		End If
		Return result
	End Function
End Type
