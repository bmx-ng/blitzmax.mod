' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Import BRL.Map
Import BRL.FileSystem
Import BRL.MaxUtil
Import BRL.Stream
Import Pub.StdC
Import Text.MPack
Import "profile_lookup.bmx"
Import "numbers.bmx"
Import "dates.bmx"
Import "relative_time.bmx"

Rem
bbdoc: File signature checked when loading a compiled locale catalogue.
End Rem
Const BMX_LOCALE_CATALOGUE_MAGIC:String = "bmx.locale"
Rem
bbdoc: Current binary catalogue format version written by the catalogue compiler.
End Rem
Const BMX_LOCALE_CATALOGUE_VERSION:Int = 2

Rem
bbdoc: Argument kind for literal strings and named select keys.
End Rem
Const MESSAGE_ARG_STRING:Int = 0
Rem
bbdoc: Argument kind for signed whole numbers, including relative time offsets.
End Rem
Const MESSAGE_ARG_INTEGER:Int = 1
Rem
bbdoc: Argument kind for decimal text that preserves significant trailing zeros for plural selection.
End Rem
Const MESSAGE_ARG_DECIMAL:Int = 2
Rem
bbdoc: Argument kind for a calendar date and time held by #TDateTimeArgument.
End Rem
Const MESSAGE_ARG_DATETIME:Int = 3

Rem
bbdoc: Index of the CLDR zero form. The numeric value 0 can select a different form depending on the language.
End Rem
Const PLURAL_ZERO:Int = 0
Rem
bbdoc: Index of the CLDR one form in a plural message.
End Rem
Const PLURAL_ONE:Int = 1
Rem
bbdoc: Index of the CLDR two form in a plural message.
End Rem
Const PLURAL_TWO:Int = 2
Rem
bbdoc: Index of the CLDR few form in a plural message.
End Rem
Const PLURAL_FEW:Int = 3
Rem
bbdoc: Index of the CLDR many form in a plural message.
End Rem
Const PLURAL_MANY:Int = 4
Rem
bbdoc: Index of the required other form, also used when a selected form is empty.
End Rem
Const PLURAL_OTHER:Int = 5
Rem
bbdoc: Number of slots in a plural form array, including categories unused by a particular language.
End Rem
Const PLURAL_FORM_COUNT:Int = 6

Include "plural_rules.inc.bmx"
Include "select.inc.bmx"

Rem
bbdoc: A named substitution for a message template.
about: Use the factory matching the placeholder type. A string containing digits cannot act as a
numeric plural selector.
End Rem
Type TMessageArg
	Rem
	bbdoc: Placeholder name without braces. Matching is case-sensitive.
	End Rem
	Field name:String
	Rem
	bbdoc: Literal substitution text or the invariant representation of a numeric value.
	End Rem
	Field value:String
	Rem
	bbdoc: One of the MESSAGE_ARG constants identifying the value type.
	End Rem
	Field kind:Int
	Rem
	bbdoc: Original signed value for an integer argument.
	End Rem
	Field integerValue:Long
	' A diagnostic can supply a prefix in value and render its detail in the same locale.
	Rem
	bbdoc: Optional message rendered in the same context and appended to the substitution.
	End Rem
	Field nestedMessage:TLocalisedMessage

	Rem
	bbdoc: Supplies a string placeholder or a select key.
	returns: A string argument.
	param: Placeholder name without braces.
	param: Literal text or the key of a select branch.
	End Rem
	Function Create:TMessageArg(name:String, value:String)
		Local argument:TMessageArg = New TMessageArg
		argument.name = name
		argument.value = value
		Return argument
	End Function

	' Accept TDecimal or invariant decimal text without linking Math.Decimal
	' into every application that uses the locale runtime.
	Rem
	bbdoc: Supplies a decimal argument without converting it through floating point.
	returns: A decimal argument retaining the string representation.
	param: Placeholder name without braces.
	param: Invariant decimal text or an object such as TDecimal whose ToString returns that text.
	End Rem
	Function CreateDecimal:TMessageArg(name:String, value:Object)
		If Not value Then Throw "Expected a decimal value"
		Local argument:TMessageArg = Create(name,value.ToString())
		argument.kind = MESSAGE_ARG_DECIMAL
		Return argument
	End Function

	Rem
	bbdoc: Supplies a date or time placeholder.
	returns: An argument containing a copy of the timestamp.
	param: Placeholder name without braces.
	param: Calendar and clock values to format.
	End Rem
	Function CreateDateTime:TMessageArg(name:String,value:SDateTime)
		Local arg:TDateTimeArgument=New TDateTimeArgument
		arg.name=name
		arg.kind=MESSAGE_ARG_DATETIME
		arg.stamp=value
		Return arg
	End Function

	Rem
	bbdoc: Supplies an integer for substitution, plural selection or relative time.
	returns: An integer argument.
	param: Placeholder name without braces.
	param: Signed whole number.
	End Rem
	Function CreateInt:TMessageArg(name:String, value:Long)
		Local argument:TMessageArg = Create(name, String(value))
		argument.kind = MESSAGE_ARG_INTEGER
		argument.integerValue = value
		Return argument
	End Function
End Type

Rem
bbdoc: Date and time argument created by #TMessageArg.CreateDateTime.
End Rem
Type TDateTimeArgument Extends TMessageArg
	Rem
	bbdoc: Calendar and clock components used by the date renderer.
	End Rem
	Field stamp:SDateTime
End Type

Rem
bbdoc: A message reference that can be rendered again after the language changes.
about: Use a generated binding or one of the factory functions. Keep the reference instead of
caching its rendered text when the interface language can change.
End Rem
Type TLocalisedMessage
	Rem
	bbdoc: Catalogue domain used to look up the message.
	End Rem
	Field domain:String
	Rem
	bbdoc: Permanent positive message ID within the domain.
	End Rem
	Field id:Int
	Rem
	bbdoc: Embedded English template, or the other form of an English plural.
	End Rem
	Field defaultText:String
	Rem
	bbdoc: English templates indexed by the PLURAL constants for a plural message.
	End Rem
	Field defaultForms:String[]
	Rem
	bbdoc: Name of the numeric argument used to choose a form. Empty for a single template.
	End Rem
	Field pluralArgument:String
	Rem
	bbdoc: True for ordinal selection, such as a position in a sequence.
	End Rem
	Field ordinal:Int
	Rem
	bbdoc: Named values retained for subsequent calls to Render.
	End Rem
	Field arguments:TMessageArg[]

	Rem
	bbdoc: Creates a message with one English fallback template.
	returns: A message ready for deferred rendering.
	param: Non-empty catalogue domain.
	param: Positive ID assigned by the source catalogue.
	param: English template to use if no translation is available.
	param: Named substitutions, or Null for plain text.
	End Rem
	Function Create:TLocalisedMessage(domain:String, id:Int, defaultText:String, arguments:TMessageArg[] = Null)
		If Not domain.length Then Throw "A localised message requires a domain"
		If id <= 0 Then Throw "A localised message ID must be positive"
		Local message:TLocalisedMessage = New TLocalisedMessage
		message.domain = domain
		message.id = id
		message.defaultText = defaultText
		If arguments Then
			message.arguments = arguments
		Else
			message.arguments = New TMessageArg[0]
		End If
		Return message
	End Function

	Rem
	bbdoc: Creates a plural message with English fallback forms.
	returns: A message that selects its form when rendered.
	param: Non-empty catalogue domain.
	param: Positive source message ID.
	param: Name of an integer or decimal argument.
	param: Six English templates indexed by the PLURAL constants, with a non-empty PLURAL_OTHER.
	param: Substitutions including the selector.
	param: True to use ordinal rules instead of cardinal rules.
	End Rem
	Function CreatePlural:TLocalisedMessage(domain:String, id:Int, pluralArgument:String, forms:String[], arguments:TMessageArg[], ordinal:Int=False)
		If forms.length <> PLURAL_FORM_COUNT Or Not forms[PLURAL_OTHER].length Then Throw "A plural message requires six form slots and an 'other' form"
		Local message:TLocalisedMessage = Create(domain, id, forms[PLURAL_OTHER], arguments)
		message.pluralArgument = pluralArgument
		message.ordinal = ordinal
		message.defaultForms = forms
		Return message
	End Function

	Rem
	bbdoc: Tests whether this message declares a plural selector.
	returns: True if a selector name is set.
	End Rem
	Method IsPlural:Int()
		Return pluralArgument.length > 0
	End Method

	Rem
	bbdoc: Resolves the message using a specific language or the application default.
	returns: The translated text with arguments substituted, falling back to embedded English.
	param: Context to use, or Null to use #TLocale.
	End Rem
	Method Render:String(context:TLocaleContext = Null)
		If context Then Return context.Render(Self)
		Return TLocale.Render(Self)
	End Method
End Type

Rem
bbdoc: One compiled catalogue entry. Use the plural flag to choose between text and forms.
End Rem
Type TCompiledMessage
	Rem
	bbdoc: Translation template for a non-plural entry.
	End Rem
	Field text:String
	Rem
	bbdoc: Translation templates indexed by plural category.
	End Rem
	Field forms:String[]
	Rem
	bbdoc: True when the entry contains plural forms.
	End Rem
	Field plural:Int
End Type

Rem
bbdoc: Catalogues searched in order for a single domain.
End Rem
Type TLocaleCatalogueChain
	Rem
	bbdoc: Ordered catalogues. The first entry containing the requested ID wins.
	End Rem
	Field values:TLocaleCatalogue[]
End Type

Rem
bbdoc: A compiled .bmxcat file for one domain and locale.
about: Use #TLocaleContext.LoadCatalogue to load and register a file in one step.
End Rem
Type TLocaleCatalogue
	Rem
	bbdoc: Domain stored in the file header.
	End Rem
	Field domain:String
	Rem
	bbdoc: Language tag stored in the file header.
	End Rem
	Field locale:String
	Rem
	bbdoc: Entries indexed by message ID. Use Message to handle absent IDs safely.
	End Rem
	Field messages:TCompiledMessage[]
	Rem
	bbdoc: Presence flags indexed by message ID, including gaps in the registry.
	End Rem
	Field present:Byte[]

	Rem
	bbdoc: Reads and validates a compiled catalogue without registering it.
	returns: A catalogue ready to pass to UseCatalogue.
	param: Path to a .bmxcat file.
	about: Throws if the file cannot be read or its format is invalid.
	End Rem
	Function Load:TLocaleCatalogue(path:String)
		Local stream:TStream = ReadStream(path)
		If Not stream Then Throw "Unable to open locale catalogue: " + path

		Local reader:TMPackReader = New TMPackReader(stream, TMPackLimits.Create(1024 * 1024, 1024, 1024 * 1024, 8))
		Local catalogue:TLocaleCatalogue = New TLocaleCatalogue
		Local rootCount:UInt = reader.BeginArray()
		If rootCount <> 5 Then reader.FlagError(EMPackError.error_data)

		Local magic:String = reader.ReadString()
		Local version:Int = reader.ReadInt()
		catalogue.domain = reader.ReadString()
		catalogue.locale = reader.ReadString()
		Local entryCount:UInt = reader.BeginArray()
		If entryCount > UInt(2147483647) Then reader.FlagError(EMPackError.error_too_big)
		catalogue.messages = New TCompiledMessage[Int(entryCount)]
		catalogue.present = New Byte[Int(entryCount)]
		For Local index:Int = 0 Until Int(entryCount)
			If reader.NextType() = EMPackType.type_nil Then
				reader.ReadNil()
			Else If reader.NextType() = EMPackType.type_str Then
				Local message:TCompiledMessage = New TCompiledMessage
				message.text = reader.ReadString()
				catalogue.messages[index] = message
				catalogue.present[index] = True
			Else If reader.NextType() = EMPackType.type_array Then
				Local formCount:UInt = reader.BeginArray()
				If formCount <> PLURAL_FORM_COUNT Then reader.FlagError(EMPackError.error_data)
				Local message:TCompiledMessage = New TCompiledMessage
				message.plural = True
				message.forms = New String[PLURAL_FORM_COUNT]
				For Local formIndex:Int = 0 Until PLURAL_FORM_COUNT
					If reader.NextType() = EMPackType.type_nil Then
						reader.ReadNil()
					Else
						message.forms[formIndex] = reader.ReadString()
					End If
				Next
				reader.DoneArray()
				If Not message.forms[PLURAL_OTHER].length Then reader.FlagError(EMPackError.error_data)
				catalogue.messages[index] = message
				catalogue.present[index] = True
			Else
				reader.FlagError(EMPackError.error_type)
			End If
		Next
		reader.DoneArray()
		reader.DoneArray()

		If magic <> BMX_LOCALE_CATALOGUE_MAGIC Or version <> BMX_LOCALE_CATALOGUE_VERSION Or Not catalogue.domain.length Or Not catalogue.locale.length Then
			reader.FlagError(EMPackError.error_data)
		End If
		Local result:EMPackError = reader.Free()
		stream.Close()
		If result <> EMPackError.ok Then Throw "Invalid locale catalogue '" + path + "' (MessagePack error " + Int(result) + ")"
		Return catalogue
	End Function

	Rem
	bbdoc: Checks whether the file provides a particular message.
	returns: True for a present positive ID.
	param: Permanent message ID.
	End Rem
	Method Contains:Int(id:Int)
		Return id > 0 And id < present.length And present[id]
	End Method

	Rem
	bbdoc: Looks up a compiled template without rendering it.
	returns: The entry or Null if the ID is absent.
	param: Permanent message ID.
	End Rem
	Method Message:TCompiledMessage(id:Int)
		If Contains(id) Then Return messages[id]
	End Method
End Type

Rem
bbdoc: A language preference and its ordered catalogue chains.
about: Create separate contexts to render several languages in the same application. Loading a
domain searches regional catalogues before base languages.
End Rem
Type TLocaleContext
	Rem
	bbdoc: Map from lowercase domain names to catalogue chains. Use UseCatalogue to add entries.
	End Rem
	Field catalogues:TMap = New TMap
	Rem
	bbdoc: Normalised locale used for catalogue discovery and regional formatting.
	End Rem
	Field locale:String = "en"

	Rem
	bbdoc: Creates an empty context.
	param: Language tag such as de-AT. Defaults to English.
	End Rem
	Method New(locale:String = "en")
		Self.locale = NormalizeLocale(locale)
	End Method

	Rem
	bbdoc: Appends a catalogue to its domain's lookup order. The first registration for a locale wins.
	param: Loaded catalogue to register.
	End Rem
	Method UseCatalogue(catalogue:TLocaleCatalogue)
		If Not catalogue Then Throw "Cannot use a null locale catalogue"
		Local key:String = catalogue.domain.ToLower()
		Local chain:TLocaleCatalogueChain = TLocaleCatalogueChain(catalogues.ValueForKey(key))
		If Not chain Then
			chain = New TLocaleCatalogueChain
			catalogues.Insert(key, chain)
		End If
		For Local existing:TLocaleCatalogue = EachIn chain.values
			If existing.locale = catalogue.locale Then Return
		Next
		chain.values :+ [catalogue]
	End Method

	Rem
	bbdoc: Loads a compiled file and registers it in this context.
	returns: The catalogue read from disk.
	param: Path to a .bmxcat file.
	End Rem
	Method LoadCatalogue:TLocaleCatalogue(path:String)
		Local catalogue:TLocaleCatalogue = TLocaleCatalogue.Load(path)
		UseCatalogue(catalogue)
		Return catalogue
	End Method

	Rem
	bbdoc: Removes all registered catalogues while retaining the locale.
	End Rem
	Method Clear()
		catalogues = New TMap
	End Method

	Rem
	bbdoc: Loads a domain from a directory containing locale subdirectories.
	returns: Number of matching catalogue files loaded.
	param: Domain name, without the file extension.
	param: Root containing paths such as de/example.bmxcat.
	End Rem
	Method LoadDomain:Int(domain:String, catalogueRoot:String)
		Return LoadDomainFromRoots(domain, [catalogueRoot])
	End Method

	Rem
	bbdoc: Searches each locale candidate across all roots before trying its parent language.
	returns: Number of matching files loaded, or zero if none were found.
	param: Domain name without the file extension.
	param: Catalogue directories in descending priority.
	about: The first root wins for the same locale. A regional translation in a later root takes
	priority over a base language in an earlier root.
	End Rem
	Method LoadDomainFromRoots:Int(domain:String, catalogueRoots:String[])
		Local loaded:Int
		Local candidate:String = locale
		While candidate.length And candidate <> "en"
			For Local catalogueRoot:String = EachIn catalogueRoots
				If Not catalogueRoot.length Then Continue
				Local path:String = catalogueRoot + "/" + candidate + "/" + domain.ToLower() + ".bmxcat"
				If FileType(path) = FILETYPE_FILE Then
					Local catalogue:TLocaleCatalogue = TLocaleCatalogue.Load(path)
					If catalogue.domain.ToLower() <> domain.ToLower() Then Throw "Locale catalogue domain mismatch: " + path
					If NormalizeLocale(catalogue.locale) <> candidate Then Throw "Locale catalogue locale mismatch: " + path
					UseCatalogue(catalogue)
					loaded :+ 1
				End If
			Next
			Local separator:Int = candidate.FindLast("-")
			If separator < 0 Then Exit
			candidate = candidate[..separator]
		Wend
		Return loaded
	End Method

	Rem
	bbdoc: Resolves an ID, selects a plural form if needed and formats the template.
	returns: Rendered text, or an empty string for Null.
	param: Message containing fallback wording and arguments.
	about: Plural selection follows the language of the chosen wording, including English when the
	translation is missing.
	End Rem
	Method Render:String(message:TLocalisedMessage)
		If Not message Then Return ""
		Local templateText:String = message.defaultText
		Local chain:TLocaleCatalogueChain = TLocaleCatalogueChain(catalogues.ValueForKey(message.domain.ToLower()))
		Local compiled:TCompiledMessage
		Local sourceCatalogue:TLocaleCatalogue
		If chain Then
			For Local catalogue:TLocaleCatalogue = EachIn chain.values
				compiled = catalogue.Message(message.id)
				If compiled Then
					sourceCatalogue = catalogue
					Exit
				End If
			Next
		End If
		If message.IsPlural() Then
			' The plural rule belongs to the selected text, including embedded English.
			Local forms:String[] = message.defaultForms
			Local sourceLocale:String = "en"
			If compiled And compiled.plural Then
				forms = compiled.forms
				sourceLocale = NormalizeLocale(sourceCatalogue.locale)
			End If
			templateText = PluralText(forms, PluralCategoryForLocale(message, sourceLocale))
		Else If compiled And Not compiled.plural Then
			templateText = compiled.text
		End If
		Return FormatTemplate(templateText, message.arguments)
	End Method

	Rem
	bbdoc: Selects a category using this context's language and the message's selector.
	returns: A PLURAL category index.
	param: Message containing the selector argument and rule kind.
	End Rem
	Method PluralCategory:Int(message:TLocalisedMessage)
		Return PluralCategoryForLocale(message, locale)
	End Method

	Rem
	bbdoc: Selects the cardinal form for this locale.
	returns: A PLURAL category index.
	param: Signed whole number.
	End Rem
	Method CardinalCategory:Int(value:Long)
		Return TLocalePluralRules.SelectInteger(locale,value)
	End Method

	Rem
	bbdoc: Selects the cardinal form for this locale.
	returns: A PLURAL category index.
	param: Invariant decimal text. Visible trailing zeros can change the category.
	End Rem
	Method CardinalCategory:Int(value:String)
		Return TLocalePluralRules.SelectDecimal(locale,value)
	End Method

	Rem
	bbdoc: Selects the ordinal form for this locale.
	returns: A PLURAL category index.
	param: Signed whole number.
	End Rem
	Method OrdinalCategory:Int(value:Long)
		Return TLocalePluralRules.SelectInteger(locale,value,True)
	End Method

	Rem
	bbdoc: Selects the ordinal form for this locale.
	returns: A PLURAL category index.
	param: Invariant decimal text. Visible trailing zeros can change the category.
	End Rem
	Method OrdinalCategory:Int(value:String)
		Return TLocalePluralRules.SelectDecimal(locale,value,True)
	End Method

	Rem
	bbdoc: Selects a form for a message in an explicit language.
	returns: A PLURAL category index, using the value zero if no numeric selector is found.
	param: Message containing the selector and arguments.
	param: Language of the wording being selected.
	End Rem
	Function PluralCategoryForLocale:Int(message:TLocalisedMessage, language:String)
		For Local argument:TMessageArg = EachIn message.arguments
			If Not argument Or argument.name<>message.pluralArgument Then Continue
			If argument.kind=MESSAGE_ARG_INTEGER Then Return TLocalePluralRules.SelectInteger(language,argument.integerValue,message.ordinal)
			If argument.kind=MESSAGE_ARG_DECIMAL Then Return TLocalePluralRules.SelectDecimal(language,argument.value,message.ordinal)
		Next
		Return TLocalePluralRules.SelectInteger(language,0,message.ordinal)
	End Function

	Rem
	bbdoc: Normalises a language tag for catalogue lookup.
	returns: A lowercase hyphenated tag without encoding or modifier, or en for blank, C or POSIX.
	param: Language tag or environment locale such as de_DE.UTF-8.
	End Rem
	Function NormalizeLocale:String(value:String)
		Local result:String = value.Trim().ToLower().Replace("_", "-")
		Local dot:Int = result.Find(".")
		If dot >= 0 Then result = result[..dot]
		Local modifier:Int = result.Find("@")
		If modifier >= 0 Then result = result[..modifier]
		If result = "c" Or result = "posix" Or Not result.length Then Return "en"
		Return result
	End Function

	Rem
	bbdoc: Looks up a plural template with fallback to PLURAL_OTHER.
	returns: The requested non-empty form, the other form, or an empty string.
	param: Templates indexed by category.
	param: PLURAL category index.
	End Rem
	Method PluralText:String(forms:String[], category:Int)
		If forms And category >= 0 And category < forms.length And forms[category].length Then Return forms[category]
		If forms And forms.length > PLURAL_OTHER Then Return forms[PLURAL_OTHER]
	End Method

	Private
	Field numberLocale:String, numberProfile:String[]
	Field dateLocale:String, dateProfile:String[]
	Field relativeLocale:String, relativeProfile:String[]

	Method RenderRelativeTime:String(value:Long,unitIndex:Int,numeric:Int)
		Local provider:ILocaleRelativeTimeRenderer=TLocaleRelativeTimeFormat.Provider()
		If Not relativeProfile Or relativeLocale<>locale Then
			relativeProfile=provider.Profile(locale)
			relativeLocale=locale
		End If
		Return provider.Render(value,unitIndex,numeric,relativeProfile)
	End Method

	Method RenderDate:String(value:SDateTime,spec:String)
		If Not dateProfile Or dateLocale<>locale Then
			dateProfile=TLocaleDateFormat.Profile(locale)
			dateLocale=locale
		End If
		Return TLocaleDateFormat.Parse(spec).Render(value,dateProfile)
	End Method

	Method ProfileData:String[]()
		If Not numberProfile Or numberLocale<>locale Then
			numberProfile=TLocaleNumberFormat.Profile(locale)
			numberLocale=locale
		End If
		Return numberProfile
	End Method
	Public

	Rem
	bbdoc: Formats an offset such as yesterday or in two weeks using BlitzMax.LocaleRelativeTime.
	returns: A localised relative time phrase.
	param: Signed quantity, negative for past and positive for future.
	param: English unit name from second through year, including quarter.
	param: True to force a number even when a special phrase exists.
	End Rem
	Method FormatRelativeTime:String(value:Long,unit:String,numeric:Int=False)
		Return RenderRelativeTime(value,TLocaleRelativeTimeFormat.ResolveUnit(unit),numeric)
	End Method

	Rem
	bbdoc: Formats a Gregorian date using BlitzMax.LocaleDates.
	returns: The localised date.
	param: Timestamp whose date fields are used.
	param: short, medium, long or full.
	End Rem
	Method FormatDate:String(value:SDateTime,style:String="medium")
		Return RenderDate(value,"date:"+style)
	End Method

	Rem
	bbdoc: Formats a local time using BlitzMax.LocaleDates.
	returns: The localised time.
	param: Timestamp whose time fields are used.
	param: short or medium.
	param: 0 for the regional default, 12 or 24 for a specific clock.
	End Rem
	Method FormatTime:String(value:SDateTime,style:String="medium",clock:Int=0)
		Local spec:String="time:"+style
		If clock Then spec :+ ":"+clock
		Return RenderDate(value,spec)
	End Method

	Rem
	bbdoc: Formats both date and time using BlitzMax.LocaleDates.
	returns: The combined localised date and time.
	param: Timestamp to display without time zone conversion.
	param: short, medium, long or full.
	param: 0 for the regional default, 12 or 24 for a specific clock.
	End Rem
	Method FormatDateTime:String(value:SDateTime,style:String="medium",clock:Int=0)
		Local spec:String="datetime:"+style
		If clock Then spec :+ ":"+clock
		Return RenderDate(value,spec)
	End Method

	Rem
	bbdoc: Formats a number using BlitzMax.LocaleNumbers.
	returns: The localised number.
	param: An object such as TDecimal whose ToString returns invariant decimal text.
	param: Fraction digits from 0 to 100, or -1 for automatic precision.
	param: True to use the regional digit grouping pattern.
	End Rem
	Method FormatNumber:String(value:Object,precision:Int=-1,grouping:Int=True)
		If Not value Then Throw "Expected a decimal value"
		Return FormatNumber(value.ToString(),precision,grouping)
	End Method

	Rem
	bbdoc: Formats a number using BlitzMax.LocaleNumbers.
	returns: The localised number.
	param: Invariant decimal text using a point as the decimal separator.
	param: Fraction digits from 0 to 100, or -1 for automatic precision.
	param: True to use the regional digit grouping pattern.
	End Rem
	Method FormatNumber:String(value:String,precision:Int=-1,grouping:Int=True)
		Local fmt:TLocaleNumberFormat=New TLocaleNumberFormat
		fmt.precision=precision
		fmt.grouping=grouping
		Return fmt.Render(value,ProfileData())
	End Method

	Rem
	bbdoc: Formats a currency amount using BlitzMax.LocaleNumbers.
	returns: The localised currency amount.
	param: An object such as TDecimal whose ToString returns invariant decimal text.
	param: Three-letter currency code such as EUR.
	param: Fraction digits from 0 to 100, or -1 for the currency default.
	param: True to use the regional digit grouping pattern.
	End Rem
	Method FormatCurrency:String(value:Object,code:String,precision:Int=-1,grouping:Int=True)
		If Not value Then Throw "Expected a decimal value"
		Return FormatCurrency(value.ToString(),code,precision,grouping)
	End Method

	Rem
	bbdoc: Formats a currency amount using BlitzMax.LocaleNumbers.
	returns: The localised currency amount.
	param: Invariant decimal text using a point as the decimal separator.
	param: Three-letter currency code such as EUR.
	param: Fraction digits from 0 to 100, or -1 for the currency default.
	param: True to use the regional digit grouping pattern.
	End Rem
	Method FormatCurrency:String(value:String,code:String,precision:Int=-1,grouping:Int=True)
		Local fmt:TLocaleNumberFormat=New TLocaleNumberFormat
		fmt.style="currency"
		fmt.currency=code
		fmt.precision=precision
		fmt.grouping=grouping
		Return fmt.Render(value,ProfileData())
	End Method

	Rem
	bbdoc: Formats a percentage using BlitzMax.LocaleNumbers.
	returns: The localised percentage.
	param: An object such as TDecimal whose ToString returns invariant decimal text (0.25 represents 25 percent).
	param: Fraction digits from 0 to 100, or -1 for automatic precision.
	param: True to use the regional digit grouping pattern.
	End Rem
	Method FormatPercent:String(value:Object,precision:Int=-1,grouping:Int=True)
		If Not value Then Throw "Expected a decimal value"
		Return FormatPercent(value.ToString(),precision,grouping)
	End Method

	Rem
	bbdoc: Formats a percentage using BlitzMax.LocaleNumbers.
	returns: The localised percentage.
	param: Invariant decimal text using a point as the decimal separator (0.25 represents 25 percent).
	param: Fraction digits from 0 to 100, or -1 for automatic precision.
	param: True to use the regional digit grouping pattern.
	End Rem
	Method FormatPercent:String(value:String,precision:Int=-1,grouping:Int=True)
		Local fmt:TLocaleNumberFormat=New TLocaleNumberFormat
		fmt.style="percent"
		fmt.precision=precision
		fmt.grouping=grouping
		Return fmt.Render(value,ProfileData())
	End Method

	Rem
	bbdoc: Substitutes named arguments and resolves select expressions without a catalogue lookup.
	returns: Formatted text with unresolved placeholders left intact.
	param: Template such as `Hello {name}`. Double literal braces to escape them.
	param: Named values matching the template.
	about: Formatted placeholders require the corresponding optional renderer module.
	End Rem
	Method FormatTemplate:String(templateText:String, arguments:TMessageArg[])
		If templateText.Contains(":select}") Then
			Try
				templateText=TLocaleSelect.Resolve(templateText,arguments)
			Catch invalid:String
				Return templateText
			End Try
		End If
		Local result:String
		Local index:Int
		While index < templateText.length
			If templateText[index] = 123 Then
				If index + 1 < templateText.length And templateText[index + 1] = 123 Then
					result :+ "{"
					index :+ 2
					Continue
				End If
				Local closing:Int = templateText.Find("}", index + 1)
				If closing > index + 1 Then
					Local name:String = templateText[index + 1..closing]
					Local separator:Int=name.Find(":")
					Local spec:String
					If separator>=0 Then
						spec=name[separator+1..]
						name=name[..separator]
					End If
					Local replacement:String
					Local found:Int
					For Local argument:TMessageArg = EachIn arguments
						If argument And argument.name = name Then
							replacement = argument.value
							If argument.kind=MESSAGE_ARG_DATETIME Then
								If separator<0 Then spec="datetime"
								Try
									replacement=RenderDate(TDateTimeArgument(argument).stamp,spec)
								Catch invalidDate:String
									Exit
								End Try
							Else If separator>=0 Then
								If argument.kind=MESSAGE_ARG_STRING Then Exit
								Try
									If spec.StartsWith("relative:") Then
										If argument.kind<>MESSAGE_ARG_INTEGER Then Exit
										Local fmt:TLocaleRelativeTimeFormat=TLocaleRelativeTimeFormat.Parse(spec)
										replacement=RenderRelativeTime(argument.integerValue,fmt.unitIndex,fmt.numeric)
									Else
										replacement=TLocaleNumberFormat.Parse(spec).Render(replacement,ProfileData())
									End If
								Catch invalid:String
									Exit
								End Try
							End If
							If argument.nestedMessage Then replacement :+ Render(argument.nestedMessage)
							found = True
							Exit
						End If
					Next
					If found Then
						result :+ replacement
					Else
						result :+ templateText[index..closing + 1]
					End If
					index = closing + 1
					Continue
				End If
			Else If templateText[index] = 125 And index + 1 < templateText.length And templateText[index + 1] = 125 Then
				result :+ "}"
				index :+ 2
				Continue
			End If
			result :+ Chr(templateText[index])
			index :+ 1
		Wend
		Return result
	End Method
End Type

Rem
bbdoc: Application-wide access to localised messages.
about: Use #TLocaleContext when changing one view's language must leave other views alone.
End Rem
Type TLocale
	Rem
	bbdoc: Shared context used when a message is rendered without an explicit context.
	End Rem
	Global defaultContext:TLocaleContext = New TLocaleContext(SystemLocale())

	Rem
	bbdoc: Reads the locale preference from the environment.
	returns: The first non-empty value of BMX_LOCALE, LC_ALL, LC_MESSAGES or LANG, normalised with English as the fallback.
	End Rem
	Function SystemLocale:String()
		Local value:String = getenv_("BMX_LOCALE")
		If Not value.length Then value = getenv_("LC_ALL")
		If Not value.length Then value = getenv_("LC_MESSAGES")
		If Not value.length Then value = getenv_("LANG")
		Return TLocaleContext.NormalizeLocale(value)
	End Function

	Rem
	bbdoc: Replaces the default context and clears its previously loaded catalogues.
	param: New language tag. Load the required domains after this call.
	End Rem
	Function SetLocale(locale:String)
		defaultContext = New TLocaleContext(locale)
	End Function

	Rem
	bbdoc: Reads the application's current locale preference.
	returns: Normalised tag of the default context.
	End Rem
	Function Locale:String()
		Return defaultContext.locale
	End Function

	Rem
	bbdoc: Registers a compiled catalogue in the default context.
	param: Catalogue to append to its domain's search order.
	End Rem
	Function UseCatalogue(catalogue:TLocaleCatalogue)
		defaultContext.UseCatalogue(catalogue)
	End Function

	Rem
	bbdoc: Loads and registers a catalogue in the default context.
	returns: The loaded catalogue.
	param: Path to a .bmxcat file.
	End Rem
	Function LoadCatalogue:TLocaleCatalogue(path:String)
		Return defaultContext.LoadCatalogue(path)
	End Function

	Rem
	bbdoc: Discards all default catalogues and resets the application language to English.
	End Rem
	Function Clear()
		defaultContext = New TLocaleContext("en")
	End Function

	Rem
	bbdoc: Loads translations for the current language and its parent locales.
	returns: Number of matching catalogue files loaded.
	param: Domain name without the file extension.
	param: Directory containing locale subdirectories.
	End Rem
	Function LoadDomain:Int(domain:String, catalogueRoot:String)
		Return defaultContext.LoadDomain(domain, catalogueRoot)
	End Function

	Rem
	bbdoc: Resets the default context and loads the requested toolchain translations.
	param: Domain names such as language and bcc.
	param: Language tag, or empty to use SystemLocale.
	param: SDK root, or empty to use BlitzMaxPath.
	about: BMX_LOCALE_PATH takes priority over the SDK bin/locales directory for matching locales.
	End Rem
	Function ConfigureToolchain(domains:String[], locale:String = "", sdkPath:String = "")
		If Not locale.length Then locale = SystemLocale()
		If Not sdkPath.length Then sdkPath = BlitzMaxPath()
		SetLocale(locale)
		Local roots:String[] = New String[0]
		Local extraRoot:String = getenv_("BMX_LOCALE_PATH")
		If extraRoot.length Then roots :+ [extraRoot]
		roots :+ [sdkPath + "/bin/locales"]
		For Local domain:String = EachIn domains
			If domain.length Then defaultContext.LoadDomainFromRoots(domain, roots)
		Next
	End Function

	Rem
	bbdoc: Renders a message through the default context.
	returns: Translated text or embedded English with arguments substituted.
	param: Message to render.
	End Rem
	Function Render:String(message:TLocalisedMessage)
		Return defaultContext.Render(message)
	End Function
End Type
