' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict

Import Pub.Time

Rem
bbdoc: Interface for regional Gregorian date and clock formatting. Import BlitzMax.LocaleDates for the supplied renderer.
End Rem
Interface ILocaleDateRenderer
	Rem
	bbdoc: Looks up regional date and time patterns.
	returns: Opaque profile to pass to Render.
	param: Language tag including any region.
	End Rem
	Method Profile:String[](locale:String)
	Rem
	bbdoc: Formats the requested date and time components.
	returns: Localised display text.
	param: Parsed pattern and component selection.
	param: Date and time to display.
	param: Profile returned by this renderer.
	End Rem
	Method Render:String(fmt:TLocaleDateFormat,dt:SDateTime,profile:String[])
End Interface

Rem
bbdoc: Parsed date, time or combined date and time placeholder options.
End Rem
Type TLocaleDateFormat
	Rem
	bbdoc: Pattern index in the renderer profile and flags indicating which timestamp components are used.
	End Rem
	Field patternIndex:Int, needsDate:Int, needsTime:Int

	Rem
	bbdoc: Checks just the format prefix before parsing its options.
	returns: True for date, time or datetime.
	param: Format specification without the argument name.
	End Rem
	Function IsTemporal:Int(spec:String)
		Local kind:String=spec.Split(":")[0]
		Return kind="date" Or kind="time" Or kind="datetime"
	End Function

	Rem
	bbdoc: Parses a temporal specification and checks the style and clock options.
	returns: Validated pattern selection.
	param: For example `date:long`, `time:short:24` or `datetime:medium`.
	about: The default style is medium. Time alone accepts short or medium. Date and datetime also
	accept long and full.
	End Rem
	Function Parse:TLocaleDateFormat(spec:String)
		Local parts:String[]=spec.Split(":")
		If Not IsTemporal(spec) Then Throw "Unknown date or time format "+spec
		Local fmt:TLocaleDateFormat=New TLocaleDateFormat
		fmt.needsDate=parts[0]<>"time"
		fmt.needsTime=parts[0]<>"date"
		Local style:Int=1, cycle:Int, i:Int=1
		If i<parts.Length And parts[i]<>"12" And parts[i]<>"24" Then
			Select parts[i]
				Case "short"
					style=0
				Case "medium"
					style=1
				Case "long"
					style=2
				Case "full"
					style=3
				Default
					Throw "Unknown date or time style "+parts[i]
			End Select
			i :+ 1
		End If
		If i<parts.Length And fmt.needsTime Then
			Select parts[i]
				Case "12"
					cycle=1
				Case "24"
					cycle=2
				Default
					Throw "Expected clock 12 or 24"
			End Select
			i :+ 1
		End If
		If i<>parts.Length Then Throw "Unexpected date or time option"
		' Each record has digits, four date styles, then three sets of two
		' clock styles and four combined styles (regional, 12-hour, 24-hour).
		If Not fmt.needsTime Then
			fmt.patternIndex=1+style
		Else If Not fmt.needsDate Then
			If style>1 Then Throw "Time style must be short or medium"
			fmt.patternIndex=5+cycle*6+style
		Else
			fmt.patternIndex=7+cycle*6+style
		End If
		Return fmt
	End Function

	Rem
	bbdoc: Checks calendar and clock ranges and throws on invalid components.
	param: Timestamp to validate.
	param: Check the Gregorian date including leap years and years 1 to 9999.
	param: Check the hour, minute and second.
	End Rem
	Function Validate(dt:SDateTime,checkDate:Int=True,checkTime:Int=True)
		If checkDate Then
			If dt.year<1 Or dt.year>9999 Or dt.month<1 Or dt.month>12 Then Throw "Invalid Gregorian date"
			Local days:Int=31
			Select dt.month
				Case 4,6,9,11
					days=30
				Case 2
					days=28
					If dt.year Mod 4=0 And (dt.year Mod 100<>0 Or dt.year Mod 400=0) Then days=29
			End Select
			If dt.day<1 Or dt.day>days Then Throw "Invalid Gregorian date"
		End If
		If checkTime And (dt.hour<0 Or dt.hour>23 Or dt.minute<0 Or dt.minute>59 Or dt.second<0 Or dt.second>59) Then Throw "Invalid time"
	End Function

	Private
	Global renderer:ILocaleDateRenderer
	Public

	Rem
	bbdoc: Replaces the shared date and time renderer.
	returns: True after registration.
	param: Regional date renderer.
	End Rem
	Function Register:Int(provider:ILocaleDateRenderer)
		renderer=provider
		Return True
	End Function

	Rem
	bbdoc: Checks whether regional date and time formatting is installed.
	returns: True if a renderer is registered.
	End Rem
	Function Available:Int()
		Return renderer<>Null
	End Function

	Rem
	bbdoc: Looks up regional date and time patterns.
	returns: Opaque profile to pass to Render.
	param: Language tag including any region.
	End Rem
	Function Profile:String[](locale:String)
		If Not renderer Then Throw "Import BlitzMax.LocaleDates to enable regional formatting"
		Return renderer.Profile(locale)
	End Function

	Rem
	bbdoc: Applies the selected pattern using the registered renderer.
	returns: Localised date or time text.
	param: Calendar and clock fields to display.
	param: Regional data returned by Profile.
	End Rem
	Method Render:String(dt:SDateTime,profile:String[])
		If Not renderer Then Throw "Import BlitzMax.LocaleDates to enable regional formatting"
		Return renderer.Render(Self,dt,profile)
	End Method
End Type
