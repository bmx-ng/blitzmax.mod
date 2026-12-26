' Copyright (c) 2026 Bruce A Henderson and contributors
' SPDX-License-Identifier: Zlib

SuperStrict

Rem
bbdoc: Load compiled translation catalogues and render messages with named arguments.
about: Use #TLocale for an application-wide language or create a #TLocaleContext for each
independent language. Generated bindings supply stable IDs and English fallback text. Import
BlitzMax.LocaleNumbers, BlitzMax.LocaleDates or BlitzMax.LocaleRelativeTime only when you need their
regional formatters.
End Rem
Module BlitzMax.Locale

ModuleInfo "Version: 0.12.0"
ModuleInfo "History: Support inline string selectors with named variants in ordinary and plural messages."
ModuleInfo "History: Support ordinal catalogue messages and generated bindings."
ModuleInfo "History: Generate CLDR cardinal and ordinal rules with regional and exact decimal selection."
ModuleInfo "History: Support signed integer offsets with optional LocaleRelativeTime formatting."
ModuleInfo "History: Move regional rendering and CLDR tables into optional LocaleNumbers and LocaleDates modules."
ModuleInfo "History: Add localised Gregorian dates, clocks and SDateTime placeholders."
ModuleInfo "History: Add regional number, currency and percentage formatting with exact decimal arguments."
ModuleInfo "History: Generate and verify release catalogues while keeping compiled files out of module sources."
ModuleInfo "History: Install .bmxcat catalogues centrally and load only requested domains."
ModuleInfo "History: Exclude localisation wrappers and quoted marker words from extraction reports."
ModuleInfo "History: Preserve source-only contributor acknowledgements in translation catalogues."
ModuleInfo "History: Add report-only source extraction and document the catalogue workflow."
ModuleInfo "History: Add catalogue discovery, locale fallback, translation sync, and registry locks."
ModuleInfo "History: Add typed placeholders, plural forms, and explicit locale contexts."
ModuleInfo "History: Initial locale runtime and compiled catalogue support."
ModuleInfo "Author: Bruce A Henderson and contributors"
ModuleInfo "License: zlib/libpng"
ModuleInfo "Copyright: 2026 Bruce A Henderson and contributors"

Import "runtime.bmx"
