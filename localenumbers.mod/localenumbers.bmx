' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict

Rem
bbdoc: Enable regional decimal, currency and percentage formatting for BlitzMax.Locale.
about: Import this module once to install the number renderer. Use #TLocaleContext.FormatNumber with
invariant text or a TDecimal for exact input. For example, `FormatCurrency("12.50", "EUR")` uses
regional separators and currency placement.
End Rem
Module BlitzMax.LocaleNumbers
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng, Unicode-3.0"

Import BlitzMax.Locale
Import BRL.StringBuilder
Include "profiles.bmx"

Private
Type TRegionalNumberRenderer Implements ILocaleNumberRenderer
	' Record fields from tools/number_profiles.mjs, cached per context
	' 0..4 decimal separator, group separator, secondary stride, minimum digits, digit glyphs
	' 5..8 negative pattern, percent pattern, currency fallback, currency table index
	' 9..12 primary stride, monetary decimal and group separators, negative percent pattern
	Method Profile:String[](locale:String)
		Return LocaleProfile(locale,TNumberProfiles.languages,TNumberProfiles.records)
	End Method

	' Returns an unsigned fixed-point value, rounding ties away from zero.
	Method Fixed:String(value:String,places:Int,shift:Int)
		If places < -1 Or places>100 Then Throw "Invalid decimal precision"
		Local point:Int=-1, endAt:Int=value.Length
		For Local i:Int=0 Until value.Length
			Select value[i]
				Case 48,49,50,51,52,53,54,55,56,57
				Case 46
					If point>=0 Then Throw "Invalid decimal"
					point=i
				Case 69,101
					Local exponent:String=value[i+1..]
					If exponent.StartsWith("+") Or exponent.StartsWith("-") Then exponent=exponent[1..]
					If Not exponent Or exponent.Length>4 Then Throw "Invalid exponent"
					For Local j:Int=0 Until exponent.Length
						If exponent[j]<48 Or exponent[j]>57 Then Throw "Invalid exponent"
					Next
					shift :+ Int(value[i+1..])
					endAt=i
					Exit
				Default
					Throw "Invalid decimal"
			End Select
		Next
		Local digits:String=value[..endAt].Replace(".","")
		If Not digits Then Throw "Expected decimal digits"
		If point<0 Then point=digits.Length
		point :+ shift
		If point<=0 Then
			digits=""[..1-point].Replace(" ","0")+digits
			point=1
		End If
		If places=-1 Then places=Max(0,digits.Length-point)
		Local keep:Int=point+places
		If keep>digits.Length Then
			digits :+ ""[..keep-digits.Length].Replace(" ","0")
		Else If keep<digits.Length Then
			If digits[keep]>=53 Then
				Local i:Int=keep-1
				While i>=0 And digits[i]=57
					i :- 1
				Wend
				Local tail:String=""[..keep-i-1].Replace(" ","0")
				If i<0 Then
					digits="1"+tail
					point :+ 1
				Else
					digits=digits[..i]+Chr(digits[i]+1)+tail
				End If
			Else
				digits=digits[..keep]
			End If
		End If
		Local first:Int
		While first<point-1 And digits[first]=48
			first :+ 1
		Wend
		If places Then Return digits[first..point]+"."+digits[point..]
		Return digits[first..]
	End Method

	Method Render:String(fmt:TLocaleNumberFormat,value:String,profileData:String[])
		Local negative:Int=value.StartsWith("-")
		If negative Or value.StartsWith("+") Then value=value[1..]
		Local places:Int=fmt.precision, shift:Int, pattern:String="#"
		Local decimalMark:String=profileData[0], separator:String=profileData[1]
		Select fmt.style
			Case "currency"
				decimalMark=profileData[10]
				separator=profileData[11]
				Local code:String=TLocaleNumberFormat.CurrencyCode(fmt.currency)
				If places=-1 Then places=TNumberProfiles.Precision(code)
				Local choices:String=TNumberProfiles.patterns[Int(profileData[8])]
				Local pos:Int=choices.Find("|"+code+"=")
				If pos<0 Then
					pattern=profileData[7].Replace("@",code)
				Else
					Local variant:String[]=choices[pos+5..choices.Find("|",pos+5)].Split("^")
					pattern=variant[0]
					If variant.Length=3 Then
						decimalMark=variant[1]
						separator=variant[2]
					End If
				End If
			Case "percent"
				shift=2
				If negative Then pattern=profileData[12] Else pattern=profileData[6]
				negative=False
			Case "number"
			Default
				Throw "Unknown numeric format "+fmt.style
		End Select
		Local parts:String[]=Fixed(value,places,shift).Split(".")
		Local whole:String=parts[0], minimum:Int=Int(profileData[3]), stride:Int=Int(profileData[2])
		Local primary:Int=Int(profileData[9])
		Local result:TStringBuilder=New TStringBuilder
		For Local i:Int=0 Until whole.Length
			Local remaining:Int=whole.Length-i
			If fmt.grouping And minimum And whole.Length>=minimum And i And remaining>=primary And (remaining-primary) Mod stride=0 Then result.Append(separator)
			result.AppendChar(whole[i])
		Next
		If parts.Length>1 Then result.Append(decimalMark).Append(parts[1])
		Local text:String=result.ToString()
		Local nativeDigits:String=profileData[4]
		If nativeDigits<>"9876543210" Then
			Local size:Int=nativeDigits.Length/10
			For Local i:Int=0 Until 10
				text=text.Replace(String(9-i),nativeDigits[i*size..(i+1)*size])
			Next
		End If
		Local split:Int=pattern.Find(";")
		If split>=0 Then
			If negative Then pattern=pattern[split+1..] Else pattern=pattern[..split]
		Else If negative Then
			pattern=profileData[5].Replace("#",pattern)
		End If
		Return pattern.Replace("#",text)
	End Method
End Type

Global registered:Int=TLocaleNumberFormat.Register(New TRegionalNumberRenderer)
