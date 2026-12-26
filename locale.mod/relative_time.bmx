' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict

Rem
bbdoc: Interface for formatting signed offsets. Import BlitzMax.LocaleRelativeTime for the supplied renderer.
End Rem
Interface ILocaleRelativeTimeRenderer
	Rem
	bbdoc: Looks up the regional relative time patterns.
	returns: Opaque data for this renderer.
	param: Language tag including any region.
	End Rem
	Method Profile:String[](locale:String)
	Rem
	bbdoc: Formats an offset in a specific unit.
	returns: A localised phrase describing the offset.
	param: Negative for past, positive for future.
	param: Unit index from #TLocaleRelativeTimeFormat.ResolveUnit.
	param: True to force a numeric phrase.
	param: Regional data returned by Profile.
	End Rem
	Method Render:String(value:Long,unitIndex:Int,numeric:Int,profile:String[])
End Interface

' Keep validation here so catalogue tools need no language tables.
Rem
bbdoc: Options for a relative time placeholder.
End Rem
Type TLocaleRelativeTimeFormat
	Rem
	bbdoc: Resolved time unit and flag to force numeric wording.
	End Rem
	Field unitIndex:Int, numeric:Int
	Private
	Global renderer:ILocaleRelativeTimeRenderer
	Public

	Rem
	bbdoc: Replaces the shared relative time renderer.
	returns: True after registration.
	param: Provider of regional relative time patterns.
	End Rem
	Function Register:Int(provider:ILocaleRelativeTimeRenderer)
		renderer=provider
		Return True
	End Function

	Rem
	bbdoc: Checks whether a relative time renderer is installed.
	returns: True if a provider is registered.
	End Rem
	Function Available:Int()
		Return renderer<>Null
	End Function

	Rem
	bbdoc: Maps a time unit to its renderer index. Throws for unknown units.
	returns: Zero-based index in the listed order.
	param: second, minute, hour, day, week, month, quarter or year, optionally ending in s.
	End Rem
	Function ResolveUnit:Int(unit:String)
		If unit.EndsWith("s") Then unit=unit[..unit.Length-1]
		Select unit
			Case "second"
				Return 0
			Case "minute"
				Return 1
			Case "hour"
				Return 2
			Case "day"
				Return 3
			Case "week"
				Return 4
			Case "month"
				Return 5
			Case "quarter"
				Return 6
			Case "year"
				Return 7
		End Select
		Throw "Unknown relative time unit "+unit
	End Function

	Rem
	bbdoc: Parses a relative time placeholder specification.
	returns: Unit and numeric mode for the placeholder.
	param: For example `relative:day` or `relative:week:numeric`. The default mode is auto.
	End Rem
	Function Parse:TLocaleRelativeTimeFormat(spec:String)
		Local parts:String[]=spec.Split(":")
		If parts.Length<2 Or parts.Length>3 Or parts[0]<>"relative" Then Throw "Expected relative:unit with optional auto or numeric"
		Local fmt:TLocaleRelativeTimeFormat=New TLocaleRelativeTimeFormat
		fmt.unitIndex=ResolveUnit(parts[1])
		If parts.Length=3 Then
			If parts[2]<>"numeric" And parts[2]<>"auto" Then Throw "Expected auto or numeric"
			fmt.numeric=parts[2]="numeric"
		End If
		Return fmt
	End Function

	Rem
	bbdoc: Obtains the registered renderer or throws if none is installed.
	returns: The active relative time provider.
	End Rem
	Function Provider:ILocaleRelativeTimeRenderer()
		If Not renderer Then Throw "Import BlitzMax.LocaleRelativeTime to enable relative time formatting"
		Return renderer
	End Function
End Type
