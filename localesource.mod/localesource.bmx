' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Rem
bbdoc: Source catalogue parsing, template validation and compilation shared by authoring tools.
End Rem
Module BlitzMax.LocaleSource
ModuleInfo "Version: 0.01"
ModuleInfo "License: zlib/libpng"

Import BRL.Map
Import BRL.FileSystem
Import BRL.Stream
Import BRL.TextStream
Import BlitzMax.Locale
Import Text.MPack
Import Text.Toml

Rem
bbdoc: A named argument shared by a template and its generated binding.
End Rem
Type TSourcePlaceholder
	Rem
	bbdoc: Identifier inside braces, without the braces or format specifier.
	End Rem
	Field name:String
	Rem
	bbdoc: Argument type such as string, integer, decimal or datetime.
	End Rem
	Field kind:String
End Type

Rem
bbdoc: A person credited in a translation catalogue.
End Rem
Type TSourceContributor
	Rem
	bbdoc: Display name for the contributor.
	End Rem
	Field name:String
	Rem
	bbdoc: Optional description of the contribution.
	End Rem
	Field role:String
End Type

Rem
bbdoc: One catalogue entry with its permanent ID, argument declarations and translation state.
about: For a simple message set text. For a plural message set pluralArgument and populate forms by
PLURAL category, including PLURAL_OTHER. Call #ValidateTemplate before publishing edited wording.
End Rem
Type TSourceMessage
	Rem
	bbdoc: Positive permanent identifier within the domain. Keep reserved IDs when retiring messages.
	End Rem
	Field id:Int
	Rem
	bbdoc: Empty for an active message, or archived or removed for a retired message.
	End Rem
	Field lifecycle:String
	Rem
	bbdoc: Symbolic message name used to derive the generated API.
	End Rem
	Field name:String
	Rem
	bbdoc: Template for a message without a plural selector.
	End Rem
	Field text:String
	Rem
	bbdoc: Templates indexed by the PLURAL constants, with empty strings for absent forms.
	End Rem
	Field forms:String[] = New String[PLURAL_FORM_COUNT]
	Rem
	bbdoc: Name of the argument used to choose a plural form. Leave empty for ordinary messages.
	End Rem
	Field pluralArgument:String
	Rem
	bbdoc: Use ordinal rules for positions instead of the default cardinal rules for quantities.
	End Rem
	Field ordinal:Int
	Rem
	bbdoc: Context or guidance for the translator.
	End Rem
	Field description:String
	Rem
	bbdoc: Named parameters in generated function argument order.
	End Rem
	Field placeholders:TSourcePlaceholder[]
	Rem
	bbdoc: True for wording eligible for compilation. Set to False for unfinished translations.
	End Rem
	Field translated:Int = True
	Rem
	bbdoc: English fingerprint, editorial status, migration notes and explicit branch fallback markers.
	End Rem
	Field sourceFingerprint:String, translationState:String, migrationReference:String, variantFallbacks:String
	Rem
	bbdoc: English snapshots for the current baseline and the earlier wording under review.
	End Rem
	Field sourceWording:TSourceMessage, previousWording:TSourceMessage

	Rem
	bbdoc: Tests whether a plural selector is declared.
	returns: True when pluralArgument is nonempty.
	End Rem
	Method IsPlural:Int()
		Return pluralArgument.length > 0
	End Method

	' The selector is an identifier. Qualify only ordinals so old exchange
	' files and memory signatures remain valid.
	Rem
	bbdoc: Serialises the plural selector for exchange and translation memory matching.
	returns: The selector name with an ordinal prefix for ordinal rules, or an empty string for ordinary messages.
	End Rem
	Method SelectorSignature:String()
		If ordinal Then Return "ordinal:"+pluralArgument
		Return pluralArgument
	End Method

	Rem
	bbdoc: Restores the selector name and rule from a signature. An empty ordinal name raises an error.
	param: A value produced by SelectorSignature.
	End Rem
	Method ReadSelectorSignature(value:String)
		ordinal=value.StartsWith("ordinal:")
		If ordinal Then value=value[8..]
		If ordinal And Not value Then Throw "Missing ordinal selector"
		pluralArgument=value
	End Method

	Rem
	bbdoc: Checks whether the plural selector accepts fractional quantities.
	returns: True for a selector declared as decimal.
	End Rem
	Method DecimalSelector:Int()
		If Not IsPlural() Then Return False
		For Local param:TSourcePlaceholder=EachIn placeholders
			If param.name=pluralArgument Then Return param.kind="decimal"
		Next
	End Method
End Type

Rem
bbdoc: An English registry or translated catalogue in editable source form.
about: Load with editing enabled to work on incomplete templates. Validate edited messages before
generating bindings or compiling a catalogue.
End Rem
Type TMessageFile
	Rem
	bbdoc: Namespace shared by the registry and its translations.
	End Rem
	Field domain:String
	Rem
	bbdoc: Language tag of this file. The canonical registry uses en.
	End Rem
	Field locale:String
	Rem
	bbdoc: Next unassigned permanent ID in the English registry.
	End Rem
	Field nextId:Int
	Rem
	bbdoc: Contributor credits in file order.
	End Rem
	Field contributors:TSourceContributor[]
	Rem
	bbdoc: Catalogue entries in file order.
	End Rem
	Field messages:TSourceMessage[]

	' Editing permits incomplete message text. Validate each template before saving.
	Rem
	bbdoc: Reads a TOML catalogue from disk.
	returns: Parsed catalogue or an exception on invalid input.
	param: Path to the .bmxloc.toml file.
	param: Allow unfinished templates and a missing other form.
	End Rem
	Function Load:TMessageFile(path:String, editing:Int = False)
		Return FromTable(TToml.Load(path),path,editing)
	End Function

	Rem
	bbdoc: Reads a TOML catalogue from memory.
	returns: Parsed catalogue or an exception on invalid input.
	param: Catalogue text.
	param: Allow unfinished templates and a missing other form.
	End Rem
	Function Parse:TMessageFile(text:String,editing:Int=False)
		Return FromTable(TToml.Parse(text),"catalogue text",editing)
	End Function

	Private
	Function FromTable:TMessageFile(root:TTomlTable,path:String,editing:Int)
		If Not root Then Throw "Unable to open TOML file: " + path
		RequireInteger(root, "format", path, 1)
		Local result:TMessageFile = New TMessageFile
		result.domain = RequireString(root, "domain", path)
		result.locale = RequireString(root, "locale", path).ToLower()
		result.nextId = Int(OptionalInteger(root, "next_id", path, 0))
		Local contributorNode:ITomlNode = root["contributor"]
		If contributorNode Then
			If Not contributorNode.IsArray() Then Throw path + ": 'contributor' must be an array of tables"
			For Local node:ITomlNode = EachIn contributorNode.AsArray().value
				If Not node.IsTable() Then Throw path + ": every contributor must be a table"
				Local table:TTomlTable = node.AsTable()
				Local contributor:TSourceContributor = New TSourceContributor
				contributor.name = RequireString(table, "name", path)
				If Not contributor.name.Trim().length Then Throw path + ": contributor 'name' must not be empty"
				Local roleNode:ITomlNode = table["role"]
				If roleNode Then
					If Not roleNode.IsString() Then Throw path + ": contributor 'role' must be a string"
					contributor.role = roleNode.AsString()
				End If
				result.contributors :+ [contributor]
			Next
		End If
		Local messageNode:ITomlNode = root["message"]
		If Not messageNode Or Not messageNode.IsArray() Then Throw path + ": 'message' must be an array of tables"
		Local messageArray:TTomlArray = messageNode.AsArray()
		For Local node:ITomlNode = EachIn messageArray.value
			If Not node.IsTable() Then Throw path + ": every message must be a table"
			Local table:TTomlTable = node.AsTable()
			Local message:TSourceMessage = New TSourceMessage
			message.id = Int(RequireInteger(table, "id", path))
			If message.id <= 0 Then Throw path + ": message IDs must be positive"
			message.name = RequireString(table, "name", path)
			If result.locale="en" And table["lifecycle"] Then
				message.lifecycle = RequireString(table,"lifecycle",path)
				If message.lifecycle<>"archived" And message.lifecycle<>"removed" Then Throw path+": invalid lifecycle for "+message.name
			End If
			Local textNode:ITomlNode = table["text"]
			Local formsNode:ITomlNode = table["forms"]
			If textNode And textNode.IsString() And Not formsNode Then
				message.text = textNode.AsString()
			Else If formsNode And formsNode.IsTable() And Not textNode Then
				message.pluralArgument = RequireString(table, "plural", path)
				Local formsTable:TTomlTable = formsNode.AsTable()
				For Local formIndex:Int = 0 Until PLURAL_FORM_COUNT
					message.forms[formIndex] = OptionalString(formsTable, PluralName(formIndex))
				Next
				If Not editing And Not message.forms[PLURAL_OTHER].length Then Throw path + ": plural message '" + message.name + "' requires an 'other' form"
			Else
				Throw path + ": message '" + message.name + "' requires either 'text' or 'forms'"
			End If
			If table["plural_rule"] Then
				If Not message.IsPlural() Then Throw path+": plural_rule requires a plural selector for "+message.name
				Select RequireString(table,"plural_rule",path)
					Case "ordinal"
						message.ordinal=True
					Case "cardinal"
						message.ordinal=False
					Default
						Throw path+": expected cardinal or ordinal for "+message.name
				End Select
			End If
			message.description = OptionalString(table, "description")
			message.placeholders = OptionalPlaceholders(table, "placeholders", path)
			message.translated = OptionalBoolean(table, "translated", path, True)
			message.translationState = OptionalString(table, "maxui_state")
			message.migrationReference = OptionalString(table, "migration_reference")
			message.variantFallbacks = OptionalString(table, "variant_fallbacks")
			If table["source_fingerprint"] Then
				message.sourceFingerprint = RequireString(table, "source_fingerprint", path)
				If Not message.sourceFingerprint Then Throw path + ": empty source fingerprint for " + message.name
			End If
			message.sourceWording = ReadWording(table,"source_",message)
			message.previousWording = ReadWording(table,"previous_",message)
			If message.sourceWording And message.sourceFingerprint<>WordingFingerprint(message.sourceWording) Then Throw path+": inconsistent English snapshot for "+message.name
			For Local existing:TSourceMessage = EachIn result.messages
				If existing.id = message.id Then Throw path + ": duplicate message ID " + message.id
				If existing.name = message.name Then Throw path + ": duplicate message name '" + message.name + "'"
			Next
			If Not editing Then ValidateTemplate(message, path)
			result.messages :+ [message]
		Next
		If result.locale = "en" Then ValidateRegistry(result, path)
		Return result
	End Function
End Type

Rem
bbdoc: Reads a required TOML string, throwing if absent or of the wrong type.
returns: String stored under the key.
param: Containing table.
param: Field name.
param: Source label for diagnostics.
End Rem
Function RequireString:String(table:TTomlTable, key:String, path:String)
	Local node:ITomlNode = table[key]
	If Not node Or Not node.IsString() Then Throw path + ": '" + key + "' must be a string"
	Return node.AsString()
End Function

Rem
bbdoc: Reads an optional integer, throwing on a type mismatch.
returns: Stored integer or the supplied default.
param: Containing table.
param: Field name.
param: Source label for diagnostics.
param: Value to use when absent.
End Rem
Function OptionalInteger:Long(table:TTomlTable, key:String, path:String, defaultValue:Long)
	Local node:ITomlNode = table[key]
	If Not node Then Return defaultValue
	If Not node.IsInteger() Then Throw path + ": '" + key + "' must be an integer"
	Return node.AsLong()
End Function

Rem
bbdoc: Checks that the registry reserves a next ID above every assigned ID. Throws on failure.
param: English registry.
param: Source label for diagnostics.
End Rem
Function ValidateRegistry(source:TMessageFile, path:String)
	If source.nextId <= 1 Then Throw path + ": canonical English registry requires a positive 'next_id'"
	Local maxId:Int
	For Local message:TSourceMessage = EachIn source.messages
		If message.id >= source.nextId Then Throw path + ": message ID " + message.id + " must be below next_id " + source.nextId
		maxId = Max(maxId, message.id)
	Next
	If maxId >= source.nextId Then Throw path + ": next_id must exceed every assigned ID"
End Function

Rem
bbdoc: Reads an optional boolean, throwing on a type mismatch.
returns: Stored boolean or the supplied default.
param: Containing table.
param: Field name.
param: Source label for diagnostics.
param: Value to use when absent.
End Rem
Function OptionalBoolean:Int(table:TTomlTable, key:String, path:String, defaultValue:Int)
	Local node:ITomlNode = table[key]
	If Not node Then Return defaultValue
	If Not node.IsBoolean() Then Throw path + ": '" + key + "' must be a boolean"
	Return node.AsBoolean()
End Function

Rem
bbdoc: Reads a string if present.
returns: Field text or an empty string if absent or of another type.
param: Containing table.
param: Field name.
End Rem
Function OptionalString:String(table:TTomlTable, key:String)
	Local node:ITomlNode = table[key]
	If node And node.IsString() Then Return node.AsString()
End Function

Rem
bbdoc: Maps a plural index to its TOML key.
returns: Lowercase category name, defaulting to other.
param: A PLURAL category index.
End Rem
Function PluralName:String(index:Int)
	Select index
		Case PLURAL_ZERO Return "zero"
		Case PLURAL_ONE Return "one"
		Case PLURAL_TWO Return "two"
		Case PLURAL_FEW Return "few"
		Case PLURAL_MANY Return "many"
		Default Return "other"
	End Select
End Function

Rem
bbdoc: Reads a required integer and optionally checks its value.
returns: Validated integer.
param: Containing table.
param: Field name.
param: Source label for diagnostics.
param: Required value, or -1 to skip the comparison.
End Rem
Function RequireInteger:Long(table:TTomlTable, key:String, path:String, expected:Long = -1)
	Local node:ITomlNode = table[key]
	If Not node Or Not node.IsInteger() Then Throw path + ": '" + key + "' must be an integer"
	Local value:Long = node.AsLong()
	If expected >= 0 And value <> expected Then Throw path + ": unsupported " + key + " " + value
	Return value
End Function

Rem
bbdoc: Parses the argument declarations for a message.
returns: Ordered placeholders, empty when omitted.
param: Message table.
param: Field containing the declarations.
param: Source label for diagnostics.
End Rem
Function OptionalPlaceholders:TSourcePlaceholder[](table:TTomlTable, key:String, path:String)
	Local result:TSourcePlaceholder[] = New TSourcePlaceholder[0]
	Local node:ITomlNode = table[key]
	If Not node Then Return result
	If Not node.IsArray() Then Throw path + ": '" + key + "' must be an array"
	For Local item:ITomlNode = EachIn node.AsArray().value
		Local placeholder:TSourcePlaceholder = New TSourcePlaceholder
		If item.IsString() Then
			placeholder.name = item.AsString()
			placeholder.kind = "string"
		Else If item.IsTable() Then
			placeholder.name = RequireString(item.AsTable(), "name", path)
			placeholder.kind = RequireString(item.AsTable(), "type", path).ToLower()
		Else
			Throw path + ": '" + key + "' must contain strings or { name, type } tables"
		End If
		If Not IsLocaleArgumentKind(placeholder.kind) Then Throw path + ": unsupported placeholder type '" + placeholder.kind + "'"
		For Local existing:TSourcePlaceholder = EachIn result
			If existing.name = placeholder.name Then Throw path + ": duplicate placeholder '" + placeholder.name + "'"
		Next
		result :+ [placeholder]
	Next
	Return result
End Function

Rem
bbdoc: Tests a catalogue argument type name.
returns: True for a supported argument kind.
param: Type name from a placeholder declaration.
End Rem
Function IsLocaleArgumentKind:Int(kind:String)
	Return kind="string" Or kind="integer" Or kind="decimal" Or kind="datetime"
End Function

Rem
bbdoc: Validates a format specifier and infers the kind of argument it needs.
returns: A catalogue argument kind.
param: Specifier following the first colon in a placeholder.
End Rem
Function LocaleFormatKind:String(spec:String)
	If spec="select" Then Return "string"
	If spec.StartsWith("relative:") Then
		TLocaleRelativeTimeFormat.Parse(spec)
		Return "integer"
	End If
	If TLocaleDateFormat.IsTemporal(spec) Then
		TLocaleDateFormat.Parse(spec)
		Return "datetime"
	End If
	TLocaleNumberFormat.Parse(spec)
	Return "decimal"
End Function

Rem
bbdoc: Checks template syntax, placeholder declarations and selector compatibility. Throws on an invalid message.
param: Message to validate.
param: Source label for diagnostics.
End Rem
Function ValidateTemplate(message:TSourceMessage, path:String)
	If message.ordinal And Not message.IsPlural() Then Throw path+": ordinal rule requires a plural selector"
	If message.IsPlural() And Not message.forms[PLURAL_OTHER].length Then Throw path + ": missing other form in " + message.name
	Local seen:TStringMap = New TStringMap, formatted:TStringMap = New TStringMap
	If message.IsPlural() Then
		For Local form:String = EachIn message.forms
			If form.length Then CollectTemplatePlaceholders(form, message.name, path, seen, formatted)
		Next
	Else
		CollectTemplatePlaceholders(message.text, message.name, path, seen, formatted)
	End If
	For Local placeholder:TSourcePlaceholder = EachIn message.placeholders
		If Not seen.Contains(placeholder.name) Then Throw path + ": declared placeholder '" + placeholder.name + "' is unused in '" + message.name + "'"
		Local kind:String=String(formatted.ValueForKey(placeholder.name))
		If kind="string" And placeholder.kind<>"string" Then Throw path+": select requires a string argument for "+placeholder.name
		If kind="decimal" And placeholder.kind<>"integer" And placeholder.kind<>"decimal" Then Throw path + ": numeric format requires an integer or decimal argument for " + placeholder.name
		If kind="integer" And placeholder.kind<>"integer" Then Throw path + ": relative time requires an integer argument for " + placeholder.name
		If kind="datetime" And placeholder.kind<>"datetime" Then Throw path + ": date or time format requires a datetime argument for " + placeholder.name
		seen.Remove(placeholder.name)
	Next
	For Local undeclared:String = EachIn seen.Keys()
		Throw path + ": placeholder '" + undeclared + "' is not declared in '" + message.name + "'"
	Next
	If message.IsPlural() Then
		Local selector:TSourcePlaceholder
		For Local placeholder:TSourcePlaceholder = EachIn message.placeholders
			If placeholder.name = message.pluralArgument Then selector = placeholder; Exit
		Next
		If Not selector Then Throw path + ": plural selector '" + message.pluralArgument + "' is not declared in '" + message.name + "'"
		If selector.kind <> "integer" And selector.kind <> "decimal" Then Throw path + ": plural selector '" + message.pluralArgument + "' must be an integer or decimal"
	End If
End Function

Rem
bbdoc: Collects argument references from a template, including nested variants. Throws on malformed syntax.
param: Template to scan.
param: Message name for diagnostics.
param: Source label for diagnostics.
param: Map to populate with referenced names.
param: Optional map from name to inferred kind.
param: Optional set of format kinds encountered.
End Rem
Function CollectTemplatePlaceholders(templateText:String, messageName:String, path:String, seen:TStringMap, formatted:TStringMap=Null, formatsUsed:TStringMap=Null)
	Try
		TLocaleSelect.Scan(templateText)
	Catch problem:String
		Throw path+": "+messageName+" — "+problem
	End Try
	Local index:Int
	While index < templateText.length
		If templateText[index] = 123 Then
			If index + 1 < templateText.length And templateText[index + 1] = 123 Then index :+ 2; Continue
			Local closing:Int = templateText.Find("}", index + 1)
			If closing < 0 Then Throw path + ": unclosed placeholder in '" + messageName + "'"
			Local name:String = templateText[index + 1..closing]
			If name.StartsWith(":") Then index=closing+1; Continue
			Local separator:Int = name.Find(":")
			If separator>=0 Then
				Local kind:String
				Try
					kind=LocaleFormatKind(name[separator+1..])
				Catch issue:String
					Throw path+": "+messageName+" {"+name+"} — "+issue
				End Try
				name=name[..separator]
				If formatsUsed Then formatsUsed.Insert(kind,kind)
				If formatted Then
					Local prior:String=String(formatted.ValueForKey(name))
					If prior And prior<>kind Then
						If prior="string" Or kind="string" Or prior="datetime" Or kind="datetime" Then Throw path+": incompatible formats for "+name
						' An integer can appear as both a quantity and a relative offset.
						kind="integer"
					End If
					formatted.Insert(name,kind)
				End If
			End If
			If Not name.length Then Throw path + ": empty placeholder in '" + messageName + "'"
			seen.Insert(name, name)
			index = closing + 1
			Continue
		Else If templateText[index] = 125 Then
			If index + 1 < templateText.length And templateText[index + 1] = 125 Then index :+ 2; Continue
			Throw path + ": unmatched closing brace in '" + messageName + "'"
		End If
		index :+ 1
	Wend
End Function

Rem
bbdoc: Quotes a string for a catalogue field.
returns: Escaped TOML string including its quotes.
param: Unquoted text.
End Rem
Function TomlQuote:String(value:String)
	Return "~q" + value.Replace("\", "\\").Replace("~q", "\~q").Replace("~r", "\r").Replace("~n", "\n").Replace("~t", "\t") + "~q"
End Function

Rem
bbdoc: Appends the message definition and its translation flag to catalogue text.
returns: Updated TOML text.
param: Existing output.
param: Message to write.
param: Whether to mark the wording as translated.
End Rem
Function AppendTranslationMessage:String(output:String, message:TSourceMessage, translated:Int)
	output :+ "~n[[message]]~n"
	output :+ "id = " + message.id + "~n"
	output :+ "name = " + TomlQuote(message.name) + "~n"
	If Not translated Then output :+ "translated = false~n"
	If message.IsPlural() Then
		output :+ "plural = " + TomlQuote(message.pluralArgument) + "~n"
		If message.ordinal Then output :+ "plural_rule = ~qordinal~q~n"
		output :+ "forms = { "
		Local first:Int = True
		For Local formIndex:Int = 0 Until PLURAL_FORM_COUNT
			If message.forms[formIndex].length Then
				If Not first Then output :+ ", "
				output :+ PluralName(formIndex) + " = " + TomlQuote(message.forms[formIndex])
				first = False
			End If
		Next
		output :+ " }~n"
	Else
		output :+ "text = " + TomlQuote(message.text) + "~n"
	End If
	output :+ "placeholders = ["
	For Local index:Int = 0 Until message.placeholders.length
		If index Then output :+ ", "
		Local placeholder:TSourcePlaceholder = message.placeholders[index]
		output :+ "{ name = " + TomlQuote(placeholder.name) + ", type = " + TomlQuote(placeholder.kind) + " }"
	Next
	output :+ "]~n"
	Return output
End Function

Rem
bbdoc: Appends contributor credits to a catalogue.
returns: Updated TOML text.
param: Existing output.
param: Credits in the desired order.
End Rem
Function AppendContributors:String(output:String, contributors:TSourceContributor[])
	For Local contributor:TSourceContributor = EachIn contributors
		output :+ "~n[[contributor]]~n"
		output :+ "name = " + TomlQuote(contributor.name) + "~n"
		If contributor.role.length Then output :+ "role = " + TomlQuote(contributor.role) + "~n"
	Next
	Return output
End Function

Rem
bbdoc: Reads a saved English wording snapshot.
returns: Reconstructed wording or Null if absent.
param: Message table.
param: Snapshot field prefix.
param: Message supplying the definition.
End Rem
Function ReadWording:TSourceMessage(table:TTomlTable,prefix:String,entry:TSourceMessage)
	Local result:TSourceMessage
	If entry.IsPlural() Then
		Local node:ITomlNode = table[prefix+"forms"]
		If Not node Then Return Null
		If Not node.IsTable() Then Throw "Expected plural forms in "+prefix+"forms"
		result = New TSourceMessage
		result.pluralArgument = entry.pluralArgument
		result.ordinal = entry.ordinal
		For Local i:Int = 0 Until PLURAL_FORM_COUNT
			result.forms[i] = OptionalString(node.AsTable(),PluralName(i))
		Next
	Else
		If Not table[prefix+"text"] Then Return Null
		result = New TSourceMessage
		result.text = RequireString(table,prefix+"text",entry.name)
	End If
	Return result
End Function

Rem
bbdoc: Serialises an English wording snapshot.
returns: TOML for the snapshot.
param: Field prefix.
param: English wording to preserve.
End Rem
Function WordingField:String(prefix:String,message:TSourceMessage)
	If Not message.IsPlural() Then Return prefix+"text = "+TomlQuote(message.text)
	Local values:String[]
	For Local i:Int = 0 Until PLURAL_FORM_COUNT
		If message.forms[i] Then values :+ [PluralName(i)+" = "+TomlQuote(message.forms[i])]
	Next
	Return prefix+"forms = { "+", ".Join(values)+" }"
End Function

' A second sync before confirmation keeps the first comparison baseline.
' Approval by hand can leave review metadata behind, so prefer the current
' snapshot for a confirmed entry.
Rem
bbdoc: Finds the earlier English text to display during review.
returns: Previous wording if available, otherwise Null.
param: Current English message.
param: Translation carrying source metadata.
End Rem
Function ReviewWording:TSourceMessage(original:TSourceMessage,entry:TSourceMessage)
	If Not entry Then Return Null
	Local prior:TSourceMessage = entry.previousWording
	If entry.translated Then prior = Null
	If Not prior And SourceWordingChanged(original,entry) Then prior = entry.sourceWording
	If prior And WordingFingerprint(prior)<>WordingFingerprint(original) Then Return prior
End Function

Rem
bbdoc: Builds the metadata used to detect and explain English changes.
returns: TOML containing the fingerprint and wording snapshots.
param: Current English message.
param: Optional earlier English wording.
End Rem
Function SourceMetadata:String(original:TSourceMessage,prior:TSourceMessage = Null)
	Local fields:String = "source_fingerprint = "+TomlQuote(WordingFingerprint(original))+"~n"+WordingField("source_",original)
	If prior Then fields :+ "~n"+WordingField("previous_",prior)
	Return fields
End Function

' Version 1 hashes the parsed wording, independent of TOML layout and host
' byte order. Lengths separate adjacent forms, including absent categories.
Rem
bbdoc: Identifies the wording of a message for change tracking.
returns: A stable comparison string.
param: Message whose text or plural forms should be compared.
End Rem
Function WordingFingerprint:String(message:TSourceMessage)
	Local wording:String = "s"+message.text
	If message.IsPlural() Then
		wording = "p"
		For Local form:String = EachIn message.forms
			wording :+ form.length+":"+form
		Next
	End If
	' FNV-1a over UTF-16LE code units. This is a change detector.
	Local hash:ULong = $cbf29ce484222325:ULong
	For Local i:Int = 0 Until wording.length
		hash = (hash ~ ULong(wording[i] & 255)) * $100000001b3:ULong
		hash = (hash ~ ULong(wording[i] Shr 8)) * $100000001b3:ULong
	Next
	Return "v1:"+String(hash)
End Function

Rem
bbdoc: Compares a translation's stored baseline with the current English wording.
returns: True when a stored fingerprint exists and differs.
param: Current English message.
param: Translation to check.
End Rem
Function SourceWordingChanged:Int(original:TSourceMessage, entry:TSourceMessage)
	Return entry.sourceFingerprint<>"" And entry.sourceFingerprint<>WordingFingerprint(original)
End Function

' An explicit draft or review can be identical to the English skeleton.
Rem
bbdoc: Determines the editorial state, including reviews triggered by changed English wording.
returns: One of missing, draft, confirmed, review or review-empty.
param: Current English message.
param: Translation or Null if absent.
End Rem
Function EffectiveTranslationState:String(original:TSourceMessage, entry:TSourceMessage)
	If Not entry Then Return "missing"
	If entry.translated Then
		If SourceWordingChanged(original,entry) Then Return "review"
		Return "confirmed"
	End If
	Select entry.translationState
		Case "review","review-empty","draft"
			Return entry.translationState
	End Select
	Local baseline:String = entry.sourceFingerprint
	If Not baseline Then baseline = WordingFingerprint(original)
	If WordingFingerprint(entry)=baseline Or (Not entry.text And Not "".Join(entry.forms)) Then Return "missing"
	Return "draft"
End Function

Rem
bbdoc: Appends a translation with review metadata and fallback choices.
returns: Updated TOML text.
param: Existing output.
param: Current English message.
param: Translation or Null for a missing entry.
param: State from #EffectiveTranslationState.
End Rem
Function AppendLocalisedMessage:String(output:String, original:TSourceMessage, entry:TSourceMessage, state:String)
	Local content:TSourceMessage = entry
	If state="missing" Or state="review-empty" Then content = original
	output = AppendTranslationMessage(output,content,state="confirmed")
	Local prior:TSourceMessage
	If state="review" Or state="draft" Then prior = ReviewWording(original,entry)
	output :+ SourceMetadata(original,prior)+"~n"
	If state<>"confirmed" And state<>"missing" Then output :+ "maxui_state = "+TomlQuote(state)+"~n"
	If entry And entry.migrationReference And state<>"confirmed" Then output :+ "migration_reference = "+TomlQuote(entry.migrationReference)+"~n"
	' Explicitly accepted omissions are translator metadata, never runtime data.
	If entry And entry.variantFallbacks And content=entry Then output :+ "variant_fallbacks = "+TomlQuote(entry.variantFallbacks)+"~n"
	If entry And entry.description Then output :+ "description = "+TomlQuote(entry.description)+"~n"
	Return output
End Function

Rem
bbdoc: Writes a synchronised translation file in registry order.
returns: Number of previously confirmed entries newly marked for review.
param: Canonical English registry.
param: Target language tag other than en.
param: Existing translation, or Null to start a new one.
param: Destination file to create or replace.
about: Entries are matched by ID. Missing translations start with the English wording. Use a separate
output file to review the result before replacing the original translation.
End Rem
Function SyncTranslation:Int(source:TMessageFile, locale:String, existing:TMessageFile, outputPath:String)
	locale = TLocaleContext.NormalizeLocale(locale)
	If source.locale<>"en" Then Throw "Choose the canonical English registry."
	If locale = "en" Then Throw "A translation catalogue must not use the 'en' locale"
	If existing Then
		If existing.locale <> locale Then Throw "Existing translation locale does not match"
		ValidateTranslation(source,existing)
	End If
	Local output:String = "format = 1~n"
	output :+ "domain = " + TomlQuote(source.domain) + "~n"
	output :+ "locale = " + TomlQuote(locale) + "~n"
	If existing Then output = AppendContributors(output, existing.contributors)
	Local changed:Int
	For Local original:TSourceMessage = EachIn source.messages
		Local translated:TSourceMessage
		If existing Then translated = FindById(existing.messages, original.id)
		Local state:String = EffectiveTranslationState(original,translated)
		If state="review" And translated.translated Then changed :+ 1
		output = AppendLocalisedMessage(output,original,translated,state)
	Next
	If Not SaveText(output, outputPath, ETextStreamFormat.UTF8, False) Then Throw "Unable to write translation source: " + outputPath
	Return changed
End Function

Rem
bbdoc: Looks up a permanent message ID.
returns: Matching entry or Null if absent.
param: Entries to search.
param: Permanent ID.
End Rem
Function FindById:TSourceMessage(messages:TSourceMessage[], id:Int)
	For Local message:TSourceMessage = EachIn messages
		If message.id = id Then Return message
	Next
End Function

Rem
bbdoc: Compares argument declarations independently of their order.
returns: True when names and kinds match.
param: First set of declarations.
param: Second set of declarations.
End Rem
Function SamePlaceholders:Int(left:TSourcePlaceholder[], right:TSourcePlaceholder[])
	If left.length <> right.length Then Return False
	For Local value:TSourcePlaceholder = EachIn left
		Local found:Int
		For Local candidate:TSourcePlaceholder = EachIn right
			If value.name = candidate.name And value.kind = candidate.kind Then found = True; Exit
		Next
		If Not found Then Return False
	Next
	Return True
End Function

Rem
bbdoc: Checks the translation against the English registry and throws on incompatible entries.
param: English registry.
param: Translated catalogue.
about: This checks IDs, names, plural selectors and argument declarations. Use #ValidateTemplate
for the wording of an entry that has been edited in memory.
End Rem
Function ValidateTranslation(source:TMessageFile, translation:TMessageFile)
	If source.locale <> "en" Then Throw "The canonical registry must use the 'en' locale"
	If source.domain <> translation.domain Then Throw "Catalogue domain does not match the English registry"
	If translation.locale = "en" Then Throw "A translation catalogue must not use the 'en' locale"
	For Local message:TSourceMessage = EachIn translation.messages
		Local original:TSourceMessage = FindById(source.messages, message.id)
		If Not original Then Throw "Translation has unknown message ID " + message.id
		If original.name <> message.name Then Throw "Message ID " + message.id + " must retain the name '" + original.name + "'"
		If original.IsPlural() <> message.IsPlural() Then Throw "Message shape differs for '" + message.name + "'"
		If original.ordinal<>message.ordinal Then Throw "Plural rule differs for "+message.name
		If original.IsPlural() And original.pluralArgument <> message.pluralArgument Then Throw "Plural selector differs for '" + message.name + "'"
		If Not SamePlaceholders(original.placeholders, message.placeholders) Then Throw "Placeholder set differs for '" + message.name + "'"
	Next
End Function

Rem
bbdoc: Validates a translation and writes its binary runtime catalogue. Removed messages, drafts and translations with outdated source fingerprints are skipped.
param: English registry.
param: Translation to compile.
param: Destination .bmxcat file to create or replace.
End Rem
Function CompileCatalogue(source:TMessageFile, translation:TMessageFile, outputPath:String)
	ValidateTranslation(source, translation)
	Local maxId:Int
	For Local message:TSourceMessage = EachIn source.messages
		maxId = Max(maxId, message.id)
	Next
	Local translated:TSourceMessage[] = New TSourceMessage[maxId + 1]
	Local present:Byte[] = New Byte[maxId + 1]
	For Local message:TSourceMessage = EachIn translation.messages
		If message.translated Then translated[message.id] = message
	Next
	For Local original:TSourceMessage = EachIn source.messages
		Local entry:TSourceMessage = translated[original.id]
		If original.lifecycle<>"removed" And entry And Not SourceWordingChanged(original,entry) Then present[original.id] = True
	Next

	Local stream:TStream = WriteStream(outputPath)
	If Not stream Then Throw "Unable to write compiled catalogue: " + outputPath
	Local writer:TMPackWriter = New TMPackWriter(stream)
	writer.StartArray(5)
	writer.Write(BMX_LOCALE_CATALOGUE_MAGIC)
	writer.WriteInt(BMX_LOCALE_CATALOGUE_VERSION)
	writer.Write(source.domain)
	writer.Write(translation.locale)
	writer.StartArray(UInt(translated.length))
	For Local index:Int = 0 Until translated.length
		If Not present[index] Then
			writer.WriteNil()
		Else If translated[index].IsPlural() Then
			writer.StartArray(PLURAL_FORM_COUNT)
			For Local formIndex:Int = 0 Until PLURAL_FORM_COUNT
				If translated[index].forms[formIndex].length Then writer.Write(translated[index].forms[formIndex]) Else writer.WriteNil()
			Next
			writer.FinishArray()
		Else
			writer.Write(translated[index].text)
		End If
	Next
	writer.FinishArray()
	writer.FinishArray()
	Local result:EMPackError = writer.Free()
	stream.Close()
	If result <> EMPackError.ok Then Throw "Unable to encode catalogue (MessagePack error " + Int(result) + ")"
End Function

Rem
bbdoc: A snapshot of permanent ID assignments used to detect unintended registry changes.
End Rem
Type TRegistryLock
	Rem
	bbdoc: Registry domain recorded in the lock.
	End Rem
	Field domain:String
	Rem
	bbdoc: Next available ID recorded in the lock.
	End Rem
	Field nextId:Int
	Rem
	bbdoc: Message names indexed by decimal ID strings.
	End Rem
	Field names:TStringMap = New TStringMap

	Rem
	bbdoc: Reads a registry lock from TOML.
	returns: Parsed ID assignments.
	param: Path to the lock file.
	End Rem
	Function Load:TRegistryLock(path:String)
		Local root:TTomlTable = TToml.Load(path)
		If Not root Then Throw "Unable to open registry lock: " + path
		RequireInteger(root, "format", path, 1)
		Local result:TRegistryLock = New TRegistryLock
		result.domain = RequireString(root, "domain", path)
		result.nextId = Int(RequireInteger(root, "next_id", path))
		Local ids:ITomlNode = root["ids"]
		If Not ids Or Not ids.IsTable() Then Throw path + ": 'ids' must be a table"
		For Local key:String = EachIn ids.AsTable().Keys()
			Local node:ITomlNode = ids.AsTable()[key]
			If Not node.IsString() Then Throw path + ": locked ID names must be strings"
			result.names.Insert(key, node.AsString())
		Next
		Return result
	End Function
End Type

Rem
bbdoc: Escapes text for inclusion in generated BlitzMax source.
returns: Quoted BlitzMax string literal.
param: Unquoted text.
End Rem
Function LocaleSourceQuote:String(value:String)
	Return "~q" + value.Replace("~~", "~~~~").Replace("~q", "~~q").Replace("~r", "~~r").Replace("~n", "~~n").Replace("~t", "~~t") + "~q"
End Function

Rem
bbdoc: Generates typed message functions and ID constants with English fallback wording.
returns: BlitzMax source text ready to save.
param: Canonical English registry.
End Rem
Function GenerateLocaleBindings:String(source:TMessageFile)
	If source.locale<>"en" Then Throw "Generated APIs must use the canonical 'en' catalogue"
	Local output:String = "' Generated by bmxlocale from the canonical English catalogue.~n"
	output :+ "' Do not edit this file directly.~n~n"
	output :+ "SuperStrict~n~n"
	output :+ "Import BlitzMax.Locale~n"
	Local decimalUsed:Int, datesUsed:Int
	Local formatsUsed:TStringMap=New TStringMap
	For Local msg:TSourceMessage = EachIn source.messages
		If msg.lifecycle="removed" Then Continue
		For Local param:TSourcePlaceholder = EachIn msg.placeholders
			If param.kind="decimal" Then decimalUsed=True
			If param.kind="datetime" Then datesUsed=True
		Next
		' Plain integers (including plural selectors) and decimals need no
		' regional renderer. Use the template parser so escaped braces stay literal.
		If msg.placeholders.Length Then
			Local seen:TStringMap=New TStringMap
			If msg.IsPlural() Then
				For Local form:String=EachIn msg.forms
					If form.Contains(":") Then CollectTemplatePlaceholders(form,msg.name,"bindings",seen,Null,formatsUsed)
				Next
			Else If msg.text.Contains(":") Then
				CollectTemplatePlaceholders(msg.text,msg.name,"bindings",seen,Null,formatsUsed)
			End If
		End If
	Next
	If formatsUsed.Contains("decimal") Then output :+ "Import BlitzMax.LocaleNumbers~n"
	If formatsUsed.Contains("integer") Then output :+ "Import BlitzMax.LocaleRelativeTime~n"
	If datesUsed Then output :+ "Import BlitzMax.LocaleDates~n"
	If decimalUsed Then output :+ "Import Math.Decimal~n"
	output :+ "~n"
	For Local message:TSourceMessage = EachIn source.messages
		If message.lifecycle="removed" Then Continue
		output :+ "Const " + ConstantName(source.domain, message.name) + ":Int = " + message.id + "~n"
	Next
	output :+ "~nType " + TypeName(source.domain) + "~n"
	For Local message:TSourceMessage = EachIn source.messages
		If message.lifecycle="removed" Then Continue
		output :+ "~t"+MessageSignature(message)+"~n"
		If message.IsPlural() Then
			output :+ "~t~tReturn TLocalisedMessage.CreatePlural(" + LocaleSourceQuote(source.domain) + ", " + ConstantName(source.domain, message.name) + ", " + LocaleSourceQuote(message.pluralArgument) + ", ["
			For Local formIndex:Int = 0 Until PLURAL_FORM_COUNT
				If formIndex Then output :+ ", "
				output :+ LocaleSourceQuote(message.forms[formIndex])
			Next
			output :+ "]"
		Else
			output :+ "~t~tReturn TLocalisedMessage.Create(" + LocaleSourceQuote(source.domain) + ", " + ConstantName(source.domain, message.name) + ", " + LocaleSourceQuote(message.text)
		End If
		If message.placeholders.length Then
			output :+ ", ["
			For Local index:Int = 0 Until message.placeholders.length
				If index Then output :+ ", "
				Local placeholder:TSourcePlaceholder = message.placeholders[index]
				If placeholder.kind = "integer" Then
					output :+ "TMessageArg.CreateInt(" + LocaleSourceQuote(placeholder.name) + ", " + placeholder.name + ")"
				Else If placeholder.kind="datetime" Then
					output :+ "TMessageArg.CreateDateTime(" + LocaleSourceQuote(placeholder.name) + ", " + placeholder.name + ")"
				Else If placeholder.kind="decimal" Then
					output :+ "TMessageArg.CreateDecimal(" + LocaleSourceQuote(placeholder.name) + ", " + placeholder.name + ")"
				Else
					output :+ "TMessageArg.Create(" + LocaleSourceQuote(placeholder.name) + ", " + placeholder.name + ")"
				End If
			Next
			output :+ "]"
		Else If message.IsPlural() Then
			output :+ ", New TMessageArg[0]"
		End If
		If message.ordinal Then output :+ ", True"
		output :+ ")~n~tEnd Function~n"
	Next
	output :+ "End Type~n"
	Return output
End Function

Rem
bbdoc: Describes a generated message function without its implementation.
returns: Function declaration in placeholder order.
param: Message definition.
End Rem
Function MessageSignature:String(message:TSourceMessage)
	Local args:String[]
	For Local param:TSourcePlaceholder = EachIn message.placeholders
		Local kind:String = "String"
		If param.kind="integer" Then kind = "Long"
		If param.kind="decimal" Then kind = "TDecimal"
		If param.kind="datetime" Then kind = "SDateTime"
		args :+ [param.name+":"+kind]
	Next
	Return "Function "+PascalName(message.name)+":TLocalisedMessage("+", ".Join(args)+")"
End Function

Rem
bbdoc: Builds a generated message constant name.
returns: BlitzMax identifier.
param: Catalogue domain.
param: Symbolic message name.
End Rem
Function ConstantName:String(domain:String, name:String)
	Return domain.ToUpper() + "_MSG_" + name.Replace(".", "_").ToUpper()
End Function

Rem
bbdoc: Builds the type name for a domain's generated bindings.
returns: BlitzMax type identifier.
param: Catalogue domain.
End Rem
Function TypeName:String(domain:String)
	Return "T" + PascalName(domain) + "Messages"
End Function

Rem
bbdoc: Converts a catalogue name into a Pascal-style identifier.
returns: Name used in generated declarations.
param: Catalogue name.
End Rem
Function PascalName:String(name:String)
	Local result:String
	Local upperNext:Int = True
	For Local index:Int = 0 Until name.length
		Local code:Int = name[index]
		If (code >= 65 And code <= 90) Or (code >= 97 And code <= 122) Or (code >= 48 And code <= 57) Then
			Local part:String = Chr(code)
			If upperNext Then part = part.ToUpper()
			result :+ part
			upperNext = False
		Else
			upperNext = True
		End If
	Next
	Return result
End Function

Rem
bbdoc: Serialises the current permanent ID assignments.
returns: Registry lock in TOML form.
param: English registry.
End Rem
Function RegistryLockText:String(source:TMessageFile)
	Local output:String = "format = 1~n"
	output :+ "domain = " + TomlQuote(source.domain) + "~n"
	output :+ "next_id = " + source.nextId + "~n~n"
	output :+ "[ids]~n"
	For Local message:TSourceMessage = EachIn source.messages
		output :+ TomlQuote(String(message.id)) + " = " + TomlQuote(message.name) + "~n"
	Next
	Return output
End Function

Rem
bbdoc: Creates or replaces the registry lock after an intentional change to ID assignments.
param: English registry.
param: Destination lock file.
End Rem
Function WriteRegistryLock(source:TMessageFile, outputPath:String)
	If Not SaveText(RegistryLockText(source), outputPath) Then Throw "Unable to write registry lock: " + outputPath
End Function

Rem
bbdoc: Throws if the domain, next ID or ID-to-name assignments differ from the saved lock.
param: Registry to check.
param: Previously reviewed assignments.
End Rem
Function VerifyRegistryLock(source:TMessageFile, lock:TRegistryLock)
	If source.domain <> lock.domain Then Throw "Registry lock domain does not match"
	If source.nextId <> lock.nextId Then Throw "Registry next_id changed without updating its lock"
	Local lockedCount:Int
	For Local key:String = EachIn lock.names.Keys()
		lockedCount :+ 1
	Next
	If source.messages.length <> lockedCount Then Throw "Registry message set changed without updating its lock"
	For Local message:TSourceMessage = EachIn source.messages
		Local lockedName:String = String(lock.names.ValueForKey(String(message.id)))
		If Not lockedName.length Then Throw "Message ID " + message.id + " is not present in the registry lock"
		If lockedName <> message.name Then Throw "Message ID " + message.id + " changed from '" + lockedName + "' to '" + message.name + "'"
	Next
End Function

Include "branches.inc.bmx"
