' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib
SuperStrict

Rem
bbdoc: Interface for a regional number formatter. Import BlitzMax.LocaleNumbers for the supplied implementation.
End Rem
Interface ILocaleNumberRenderer
	Rem
	bbdoc: Converts an unsigned decimal to fixed-point notation.
	returns: Unsigned decimal text rounded with ties away from zero.
	param: Invariant magnitude without a sign.
	param: Fraction digits or -1 to preserve precision.
	param: Power of ten to apply before rounding.
	End Rem
	Method Fixed:String(value:String,places:Int,shift:Int)
	Rem
	bbdoc: Looks up regional number formatting data.
	returns: Opaque profile for use with the same renderer.
	param: Locale tag such as fr-CA.
	End Rem
	Method Profile:String[](locale:String)
	Rem
	bbdoc: Formats an amount with the supplied options and locale.
	returns: Display text including any sign, currency or percentage symbol.
	param: Parsed formatting options.
	param: Signed invariant decimal text.
	param: Profile returned by this renderer.
	End Rem
	Method Render:String(fmt:TLocaleNumberFormat,value:String,profileData:String[])
End Interface

Rem
bbdoc: Parsed options for a number, currency or percentage placeholder.
about: Applications can call the FormatNumber, FormatCurrency and FormatPercent methods on
#TLocaleContext directly.
End Rem
Type TLocaleNumberFormat
	Rem
	bbdoc: Numeric style, optional currency code, fraction digits (-1 for automatic) and digit grouping preference.
	End Rem
	Field style:String = "number", currency:String, precision:Int = -1, grouping:Int = True

	Rem
	bbdoc: Parses a numeric format specification without requiring a renderer.
	returns: Validated format options.
	param: Style and optional precision and grouping, for example `currency:EUR:2:nogroup`.
	about: Throws on an unknown option, missing currency code or precision outside 0 to 100.
	End Rem
	Function Parse:TLocaleNumberFormat(spec:String)
		Local parts:String[] = spec.Split(":")
		Local fmt:TLocaleNumberFormat = New TLocaleNumberFormat
		fmt.style = parts[0]
		Local i:Int = 1
		Select fmt.style
			Case "currency"
				If parts.Length<2 Then Throw "Expected a currency code"
				fmt.currency = CurrencyCode(parts[1])
				i :+ 1
			Case "number","percent"
			Default
				Throw "Unknown numeric format "+spec
		End Select
		If i<parts.Length And parts[i]<>"nogroup" And parts[i]<>"group" Then
			fmt.precision = Int(parts[i])
			If fmt.precision<0 Or fmt.precision>100 Or String(fmt.precision)<>parts[i] Then Throw "Expected precision from 0 to 100"
			i :+ 1
		End If
		If i<parts.Length Then
			If parts[i]<>"group" And parts[i]<>"nogroup" Then Throw "Expected group or nogroup"
			fmt.grouping = parts[i]="group"
			i :+ 1
		End If
		If i<>parts.Length Then Throw "Unexpected number format option"
		Return fmt
	End Function

	Rem
	bbdoc: Validates the syntax of a currency code.
	returns: The uppercase code.
	param: Three ASCII letters, for example eur.
	End Rem
	Function CurrencyCode:String(code:String)
		code = code.ToUpper()
		If code.Length<>3 Then Throw "Expected a three-letter currency code"
		For Local i:Int=0 Until 3
			If code[i]<65 Or code[i]>90 Then Throw "Expected a three-letter currency code"
		Next
		Return code
	End Function

	Private
	Global renderer:ILocaleNumberRenderer
	Public

	Rem
	bbdoc: Replaces the shared number renderer.
	returns: True after registration.
	param: Provider implementing regional formatting.
	End Rem
	Function Register:Int(provider:ILocaleNumberRenderer)
		renderer=provider
		Return True
	End Function

	Rem
	bbdoc: Checks whether regional number formatting is installed.
	returns: True if a renderer is registered.
	End Rem
	Function Available:Int()
		Return renderer<>Null
	End Function

	Rem
	bbdoc: Rounds and scales a decimal using the registered renderer.
	returns: Unsigned fixed-point text with a decimal point when needed.
	param: Invariant unsigned decimal text.
	param: Fraction digits from 0 to 100, or -1 to preserve precision.
	param: Decimal shift before rounding, for example 2 for percent.
	End Rem
	Function Fixed:String(value:String,places:Int,shift:Int=0)
		If Not renderer Then Throw "Import BlitzMax.LocaleNumbers to enable regional formatting"
		Return renderer.Fixed(value,places,shift)
	End Function

	Rem
	bbdoc: Looks up regional number formatting data.
	returns: Opaque profile for use with the same renderer.
	param: Locale tag such as fr-CA.
	End Rem
	Function Profile:String[](locale:String)
		If Not renderer Then Throw "Import BlitzMax.LocaleNumbers to enable regional formatting"
		Return renderer.Profile(locale)
	End Function

	Rem
	bbdoc: Applies these options using the registered renderer.
	returns: Localised display text.
	param: Invariant signed decimal text.
	param: Regional data returned by Profile.
	End Rem
	Method Render:String(value:String,profileData:String[])
		If Not renderer Then Throw "Import BlitzMax.LocaleNumbers to enable regional formatting"
		Return renderer.Render(Self,value,profileData)
	End Method
End Type
