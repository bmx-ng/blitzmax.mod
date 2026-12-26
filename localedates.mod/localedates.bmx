' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict

Rem
bbdoc: Enable regional Gregorian dates, month and weekday names, and clock patterns for BlitzMax.Locale.
about: Import this module to use #TLocaleContext.FormatDate, FormatTime and FormatDateTime or
temporal placeholders. Supply the desired local time as SDateTime. Formatting does not convert time
zones.
End Rem
Module BlitzMax.LocaleDates
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng, Unicode-3.0"

Import BlitzMax.Locale
Include "date_profiles.bmx"

Private
Type TRegionalDateRenderer Implements ILocaleDateRenderer
	Method Profile:String[](locale:String)
		Return LocaleProfile(locale,TDateProfiles.languages,TDateProfiles.records)
	End Method
	Method Render:String(fmt:TLocaleDateFormat,dt:SDateTime,profile:String[])
		TLocaleDateFormat.Validate(dt,fmt.needsDate,fmt.needsTime)
		Local pattern:String=TDateProfiles.patterns[Int(profile[fmt.patternIndex])]
		Local result:String, pos:Int
		While pos<pattern.Length
			Local mark:Int=pattern.Find("#",pos)
			If mark<0 Then Return result+pattern[pos..]
			result :+ pattern[pos..mark]
			Local token:String=pattern[mark+1..mark+2]
			pos=mark+2
			Local value:Int, width:Int=1
			Select token
				Case "#"
					result :+ "#"
					Continue
				Case "M","W","P"
					Local stop:Int=pattern.Find(";",pos)
					Local labels:String[]=TDateProfiles.labels[Int(pattern[pos..stop])].Split("|")
					pos=stop+1
					Select token
						Case "M"
							result :+ labels[dt.month-1]
						Case "W"
							result :+ labels[Int(dt.DayOfWeek())-1]
						Case "P"
							If labels.Length=2 Then result :+ labels[dt.hour/12] Else result :+ labels[dt.hour]
					End Select
					Continue
				Case "Y"
					value=dt.year
				Case "y"
					value=dt.year Mod 100
					width=2
				Case "D","d"
					value=dt.day
					If token="D" Then width=2
				Case "h","H"
					value=dt.hour
					Select pattern[pos..pos+2]
						Case "11"
							value=dt.hour Mod 12
						Case "12"
							value=(dt.hour+11) Mod 12+1
						Case "24"
							If value=0 Then value=24
					End Select
					pos :+ 2
					If token="H" Then width=2
				Case "m","i"
					value=dt.minute
					If token="m" Then width=2
				Case "s","S"
					value=dt.second
					If token="s" Then width=2
			End Select
			Local text:String=String(value)
			If text.Length<width Then text="0"+text
			Local digits:String=profile[0], size:Int=digits.Length/10
			For Local j:Int=0 Until text.Length
				Local offset:Int=(57-text[j])*size
				result :+ digits[offset..offset+size]
			Next
		Wend
		Return result
	End Method
End Type

Global registered:Int=TLocaleDateFormat.Register(New TRegionalDateRenderer)
