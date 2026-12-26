' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict

Rem
bbdoc: Enable regional relative time phrases for BlitzMax.Locale.
about: Use #TLocaleContext.FormatRelativeTime with a signed offset and unit. For example,
`FormatRelativeTime(-1, "day")` can produce yesterday. Pass True as the third argument to request
numeric wording.
End Rem
Module BlitzMax.LocaleRelativeTime
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng, Unicode-3.0"

Import BlitzMax.Locale
Import BRL.StringBuilder
Include "relative_profiles.bmx"

Private
Type TRegionalRelativeTimeRenderer Implements ILocaleRelativeTimeRenderer
	Method Profile:String[](locale:String)
		Return LocaleProfile(locale,TRelativeProfiles.languages,TRelativeProfiles.records)
	End Method

	' Each profile stores its digit glyphs and grouping, a plural rule, seven
	' natural rows (-3 to +3), then the numeric rows selected by that rule.
	Method Render:String(value:Long,unitIndex:Int,numeric:Int,profile:String[])
		Local pattern:String
		If Not numeric And value>=-3 And value<=3 Then
			Local special:Int=Int(profile[9+Int(value)])
			If special>=0 Then pattern=TRelativeProfiles.rows[special].Split("|")[unitIndex]
		End If
		If Not pattern Then
			' Reduce before negating so even the minimum signed Long works.
			Local index:Int
			If value>-200 And value<200 Then
				index=Abs(Int(value))
			Else If value Mod 1000000=0 Then
				index=200
			Else If value Mod 1000=0 Then
				index=201+Abs(Int((value Mod 100000)/1000))
			Else
				index=100+Abs(Int(value Mod 100))
			End If
			Local rule:String=TRelativeProfiles.rules[Int(profile[5])]
			Local row:Int=Int(profile[13+rule[index]-48])
			pattern=TRelativeProfiles.rows[row].Split("|")[unitIndex*2+(value<0)]
		End If
		If Not pattern.Contains("#") Then Return pattern
		Local digits:String=profile[0], size:Int=digits.Length/10
		Local minimum:Int=Int(profile[2]), primary:Int=Int(profile[3]), stride:Int=Int(profile[4])
		Local text:String=String(value)
		If value<0 Then text=text[1..]
		Local result:TStringBuilder=New TStringBuilder
		For Local i:Int=0 Until text.Length
			Local left:Int=text.Length-i
			If minimum And text.Length>=minimum And i And left>=primary And (left-primary) Mod stride=0 Then result.Append(profile[1])
			Local offset:Int=(57-text[i])*size
			result.Append(digits[offset..offset+size])
		Next
		Return pattern.Replace("#",result.ToString())
	End Method
End Type

Global registered:Int=TLocaleRelativeTimeFormat.Register(New TRegionalRelativeTimeRenderer)
