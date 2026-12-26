# BlitzMax.LocaleGettext

Read and write UTF-8 gettext PO translations and POT templates in BlitzMax.
The only module dependencies are BlitzMax.LocaleSource and BRL.StringBuilder.
There is no gettext executable, native gettext library or MaxUI dependency.

Run this round trip in a scratch directory containing the
[example en.toml and de.toml](../localesource.mod/README.md). It writes
`profile.pot` and `profile-de.po`, replacing any existing files with those names. To import
work returned by a translator, skip the export steps and read their file
with `Prepare`.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BRL.TextStream
Import BlitzMax.LocaleGettext

Local en:TMessageFile = TMessageFile.Load("en.toml")
Local de:TMessageFile = TMessageFile.Load("de.toml",True)
SaveText(TLocaleGettext.Encode(en),"profile.pot",ETextStreamFormat.UTF8,False)
SaveText(TLocaleGettext.Encode(en,de),"profile-de.po",ETextStreamFormat.UTF8,False)
Local changes:TGettextImport = TLocaleGettext.Prepare(en,"de",LoadText("profile-de.po"))
Local definitions:TGettextImport = TLocaleGettext.Prepare(en,"",LoadText("profile.pot"))
Print changes.entries.Length + " candidate(s), " + changes.missing + " missing"
For Local problem:String = EachIn changes.issues
    Print problem
Next
```

`TLocaleGettext.Inspect(text, True)` reads a POT without an existing registry.
Use `Inspect(text)` for PO files when starting a project from translations.

`Prepare` reads a complete document without changing any project files. It returns candidate
entries, a missing count and issues for skipped messages. Syntax and header errors and
duplicate resolved IDs throw. A nonempty language imports translations against existing
English. An empty language imports English definitions. Review proposed changes before
writing. Keep IDs stable, update next_id and the lock for additions, and flag existing
translations for review when English changes.

## Exchange conventions

* msgctxt holds bmx:ID:name. A plain message name or an unambiguous context-free English
  match also works. POT can propose new messages using available IDs. Unknown context-free
  strings receive generated names. Reuse the exported contexts to track later wording edits.
* Keep named {arguments} in the text and the bmx- comments intact. Extracted comments carry
  typed definitions, English fingerprints and extra English categories. Without this metadata
  new POT arguments default to strings, with {count} or {n} as an integer plural selector.
* PO and POT imports without a bmx-definition convert simple printf strings (%s) and
  integers (%d, %i) to typed placeholders by position. For example, %2$s followed by
  %1$s becomes {arg2} followed by {arg1}. In plural messages the first integer by
  argument position becomes {count} unless a named selector already exists. A form
  may omit the number. Use numbered positions when reordering or skipping arguments.
  In formatted entries %% gives a literal percent. Use the no-c-format flag to keep
  literal directives. Convert widths, precision and other formats manually before
  import. Export writes named placeholders.
* Nonempty translations without fuzzy are confirmed. Fuzzy means review unless a bmx-state
  comment records a draft. An explicit empty review round-trips. Ordinary untranslated
  entries leave local translations alone. Obsolete entries are ignored.
* Indexed translations use conventional locale order. Arabic uses zero/one/two/few/many/other,
  Slovenian one/two/few/other, Czech, Slovak and Romanian one/few/other, and Polish,
  Russian, Ukrainian and Belarusian one/few/many. Chinese, Japanese, Korean, Thai, Vietnamese,
  Indonesian, Malay, Burmese, Lao and Khmer use other. Remaining locales use one/other.
  The French and Portuguese two-slot headers follow the regional rule for zero.
  For example, pt-BR groups zero with one and pt-PT groups zero with other.
  Additional categories survive in bmx-target comments. Keep the comments for lossless
  exchange. The reader checks slot counts and assumes conventional ordering. It does
  not execute arbitrary Plural-Forms expressions. Check the mapping for other languages.
* The parser supports UTF-8, quoted continuations, common backslash escapes, previous
  wording comments and fuzzy flags. Numeric backslash escapes and binary MO files are
  outside this profile.

Run the tests with `../../../bin/bmk makeapp -r -t console -o /tmp/po-check tests/checks.bmx`
and `/tmp/po-check`. Supply absolute English and translation paths for an additional
catalogue round trip.

For new projects use `TLocaleGettext.Inspect(text, isTemplate)`. It returns a
detached document containing the context, description, definition signature,
English and target forms and inferred status of each entry, without requiring
an existing registry. Validate the editable definitions before creating files.
When the language is absent or its usual plural order does not match the file,
the inspector suggests categories by slot count. Review them before saving.

## Selection expressions

PO exports split messages with selectors into ordinary singular entries with
contexts such as `bmx:7:welcome:one.gender.female`. The plural form and nested
keys identify each branch. The shared text has the form ID alone. Preserve
`{#selector}` links and extracted `bmx-variants` metadata, which records the
ordered source and target paths, inherited forms, blank sources and explicit
fallback decisions. Leave a fallback empty to retain it or translate it to
override it. A bracketed source label identifies empty or target-only wording.
PO entries may be sorted. Keep all branches together in the returned file.
The importer reassembles and validates each message before offering it.
Inspect also returns the reassembled forms and fallback choices for project
creation. POT retains complete English templates. Older whole-message PO
entries still use the regular importer.

The cross-format checks in `tests/variants.bmx` also import BlitzMax.LocaleXLIFF.
An optional output prefix writes PO and XLIFF fixtures. An optional second
argument checks a reordered copy of that PO against the original translation.
