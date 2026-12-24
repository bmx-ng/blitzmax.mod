' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Framework BRL.StandardIO
Import BlitzMax.Locale

Local zero:TLocalisedMessage = Selection(0)
For Local tag:String = EachIn ["en", "fr", "fr_CA.UTF-8", "ru"]
	Local context:TLocaleContext = New TLocaleContext(tag)
	AssertEqual("0 files selected", zero.Render(context), tag + " zero")
	AssertEqual("1 file selected", Selection(1).Render(context), tag + " one")
	AssertEqual("2 files selected", Selection(2).Render(context), tag + " two")
	AssertEqual("21 files selected", Selection(21).Render(context), tag + " twenty-one")
Next

' A regional catalogue may have no entry for this ID.
Local french:TLocaleContext = New TLocaleContext("fr-CA")
Local regional:TLocaleCatalogue = New TLocaleCatalogue
regional.domain = "sample"
regional.locale = "fr-ca"
regional.messages = New TCompiledMessage[6]
regional.present = New Byte[6]
french.UseCatalogue(regional)
AssertEqual("0 files selected", zero.Render(french), "untranslated entry")

Local translated:TCompiledMessage = New TCompiledMessage
translated.plural = True
translated.forms = ["", "{count} fichier", "", "", "", "{count} fichiers"]
Local base:TLocaleCatalogue = New TLocaleCatalogue
base.domain = "sample"
base.locale = "fr"
base.messages = New TCompiledMessage[6]
base.present = New Byte[6]
base.messages[5] = translated
base.present[5] = True
french.UseCatalogue(base)
AssertEqual("0 fichier", zero.Render(french), "base French translation")
AssertEqual("2 fichiers", Selection(2).Render(french), "French other")
AssertEqual("0 files selected", Selection(0, 4).Render(french), "missing in both catalogues")

' UseCatalogue can also supply a translation directly to the default context.
TLocale.Clear()
TLocale.UseCatalogue(base)
AssertEqual("0 fichier", zero.Render(), "explicit catalogue language")
TLocale.SetLocale("fr")
AssertEqual("0 files selected", zero.Render(), "default context without translations")
TLocale.Clear()

Print "Locale plural fallback tests passed"

Function Selection:TLocalisedMessage(count:Long, id:Int = 5)
	Return TLocalisedMessage.CreatePlural("sample", id, "count", ["", "{count} file selected", "", "", "", "{count} files selected"], [TMessageArg.CreateInt("count", count)])
End Function

Function AssertEqual(expected:String, actual:String, label:String)
	If actual <> expected Then Throw label + ": expected '" + expected + "', got '" + actual + "'"
End Function
