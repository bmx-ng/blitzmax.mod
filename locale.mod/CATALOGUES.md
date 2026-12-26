# BlitzMax toolchain message catalogues

`BlitzMax.Locale` localises user-facing toolchain errors from `bcc`, `bmk`,
`bls`, and `BlitzMax.Language`. Status and progress output is deliberately out
of scope for the first migration so existing scripts keep their current text.
JSON-RPC and LSP protocol errors also remain stable protocol strings.

## Source layout

Each domain owns one permanent ID registry and one canonical English source:

```text
language.mod/locales/
    language.ids.lock.toml
    en/language.bmxloc.toml
    de-de/language.bmxloc.toml
```

The corresponding source locations are `compiler.mod/locales` for the `bcc`
domain, `lsp.mod/locales` for BLS-only messages, and `src/bmk/locales` for
`bmk`. Directory and locale names are lowercase. BCC and BLS share
language-domain messages instead of copying them into their own catalogues.

Compiled catalogues are build artifacts and are not stored in `blitzmax.mod`
or the tool source repositories. They use the opaque `.bmxcat` extension even
though their current internal representation is MessagePack. A distribution
ships them in one SDK-owned tree:

```text
<sdk>/bin/locales/de-de/
    language.bmxcat
    bcc.bmxcat
    bls.bmxcat
    bmk.bmxcat
```

The canonical English text is generated into the programs as their fallback,
so an installed `en` catalogue is neither generated nor required.

## Canonical English format

```toml
format = 1
domain = "language"
locale = "en"
next_id = 11

[[contributor]]
name = "Example Translator"
role = "translator"

[[message]]
id = 3
name = "parser.unexpected_token_in_expression"
text = "Unexpected token '{token}' in expression."
description = "Reported when the parser cannot accept the next token."
diagnostic_codes = ["BMX2102"]
placeholders = [{ name = "token", type = "string" }]
```

`id` is the compact, permanent storage identity. `name` generates the readable
domain-prefixed constant and wrapper function used by source code. IDs and names
must never be reused; `next_id` is the next available ID and the lock file makes
accidental reassignment fail validation. An explicit rename in MaxUI keeps the
same ID and updates the lock and discovered translations together. Regenerate
bindings and update callers after a rename or signature change. Keep catalogue
versions compatible with the applications that use them.

### Message lifecycle

An English `[[message]]` with no `lifecycle` field is active. The optional
`lifecycle = "archived"` hides it from MaxUI translation work while keeping
the generated API and compiled translations. With `lifecycle = "removed"`,
`generate` omits its constant and function and `compile` leaves its ID slot
empty. Both states retain the full definition, permanent lock entry and
translations during sync. Remove the field to reactivate the message.
Lifecycle changes alone do not change source fingerprints or `next_id`.
Rebuild affected outputs with an updated tool. Older tools ignore the field.

### Translation history

When a definition change would lose translation text, MaxUI stores it in
`migration_reference` for translator guidance. This string survives sync and
draft saves until confirmation and never enters the compiled catalogue.

`[[contributor]]` entries recognise people who worked on a catalogue. `name` is
required and may be a preferred display name; `role` is optional. Contributor
order is preserved by `sync`. This source-only acknowledgement is not included
in generated BlitzMax code or compiled MessagePack catalogues.

`description` and `diagnostic_codes` are optional translator and maintenance
metadata. They are not stored in the MessagePack catalogue. Placeholder names
are part of the message contract and may be reordered by a translation.

Plural messages use a typed integer or decimal selector and the standard six slots:

```toml
[[message]]
id = 10
name = "type.expected_type_arguments"
plural = "expected"
forms = { one = "Type '{typeName}' expects one type argument, but {supplied} were supplied.", other = "Type '{typeName}' expects {expected} type arguments, but {supplied} were supplied." }
placeholders = [{ name = "typeName", type = "string" }, { name = "expected", type = "integer" }, { name = "supplied", type = "integer" }]
```

`other` is required. The runtime selects `zero`, `one`, `two`, `few`, `many`,
or `other` using the locale of the catalogue that supplied the message.
If no translation is available, the embedded English forms use English plural
rules. If the selected slot is absent, the runtime uses `other` from the
same set of forms.

### Plural rules

The runtime uses generated CLDR 47 rules. Regional overrides take priority
over the base language. For example, zero selects `one` in `pt-BR` and
`other` in `pt-PT`. Unknown languages use the root rule (`other`).

Declare the selector placeholder as `decimal` to generate a `TDecimal`
argument. Selection uses the exact input before display formatting, including
visible fractional digits. English `1` selects `one` and `1.0` selects `other`.
Use invariant decimal text with a period and no grouping for direct calls.

```blitzmax
Local context:TLocaleContext = New TLocaleContext("en")
Print context.CardinalCategory("1.0") = PLURAL_OTHER
Print context.OrdinalCategory(22) = PLURAL_TWO
```

Catalogue messages default to `plural_rule = "cardinal"` for quantities.
Use `plural_rule = "ordinal"` for positions. Each language supplies its own
wording for each category. For instance, English places 11, 12 and 13 in
`other` even though 21, 22 and 23 use `one`, `two` and `few`.

```toml
[[message]]
id = 11
name = "position"
plural = "n"
plural_rule = "ordinal"
forms = { one = "{n}st", two = "{n}nd", few = "{n}rd", other = "{n}th" }
placeholders = [{ name = "n", type = "integer" }]
```

Keep the rule identical in the source and translation files. After changing
it, regenerate bindings and recompile translations. Generated functions keep
the same parameters and pass the rule to `TLocalisedMessage.CreatePlural`
as its optional final `ordinal` flag. The six-slot binary format is unchanged.
Keep the BlitzMax metadata in PO, TMX and XLIFF files during exchange.
Gettext uses one plural formula per file, so external PO tools may preview
ordinal slots as cardinal forms.

For direct queries use `CardinalCategory` or `OrdinalCategory`.
Both methods accept a Long or a decimal string. For tooling,
`TLocalePluralRules.Samples(locale, decimals, ordinal)` returns one example
per reachable category and an empty string for each remaining slot.

The generated rules are checked in. Only maintainers regenerating them need
Python and ICU 77. Run `python3 tools/plural_rules.py /path/to/libicuuc.dylib`
from this directory and run `tests/plural_rules.bmx` after regeneration.
See `UNICODE-LICENSE.txt` for the data licence.

### Named variants and select expressions

A string argument can choose a phrase inside ordinary text or a plural form.
For example, in a catalogue with domain `variants` you can declare this message.

```toml
[[message]]
id = 1
name = "greet"
text = "{formality:select}{:formal}Welcome, {name}.{:other}Hi {name}!{:end}"
placeholders = ["formality", "name"]
```

```blitzmax
Local greeting:TLocalisedMessage = TVariantsMessages.Greet("formal", "Ada")
Print greeting.Render()
```

The English result is `Welcome, Ada.`. A different value selects `Hi Ada!`.
Selectors compare strings exactly, including case. The caller supplies the
value, for instance a gender, grammatical case or application role. Each
language supplies the actual wording and can reorder branches.

* Start with `{argument:select}` immediately followed by a branch marker.
  Argument names start with an ASCII letter or underscore and can also contain
  digits after the first character. Branch keys additionally permit hyphens
  after the first character.
* Introduce each distinct branch with `{:key}`, include exactly one
  `{:other}` fallback and close with `{:end}`. The fallback handles unknown
  and missing selectors. Whitespace inside a branch is part of its output.
* The runtime chooses the plural form first. Select expressions can nest
  up to 16 levels. Only chosen branches are formatted. Argument values
  remain literal. Use doubled braces for literal template markers.
* Catalogue validation checks the structure and arguments in every branch.
  The selector uses a normal String parameter in generated bindings. No
  additional formatting module is needed for selection alone. Rebuild
  applications with the select-aware runtime before deploying these messages.

The optional translation field `variant_fallbacks` records which omitted
branches a translator explicitly chose to handle with `other`. It contains
space-separated paths such as `5/#role/admin`. Each starts with the zero-based
plural slot (5 for ordinary messages), followed by selector and branch pairs.
Repeated selectors in the same scope use `#role.2`, `#role.3`, and so on.
Sync preserves this metadata. It has no effect on compiled output. Omitting
a branch is what selects the live fallback at runtime.

### Optional regional formatting

`Import BlitzMax.Locale` supports translated catalogues, plain arguments and
plural selection without regional formatting tables. Add any
of these imports to enable regional formatting for all locale contexts.

| Import | Adds |
| --- | --- |
| `BlitzMax.LocaleNumbers` | Numbers, percentages, currencies and digit grouping |
| `BlitzMax.LocaleDates` | Dates, clocks and combined date/time patterns |
| `BlitzMax.LocaleRelativeTime` | Localised past and future expressions |

Regenerate existing bindings with `bmxlocale generate`. It includes LocaleNumbers
for numeric format expressions in the canonical English text or plural forms,
LocaleRelativeTime for relative expressions and LocaleDates for any `datetime` parameter. Plain integer and decimal
substitutions need no regional tables. Decimal parameters still import
Math.Decimal for their type. If a translation alone introduces a format,
import the corresponding module explicitly in the application.

For handwritten code, use the same imports for direct formatting and template
expressions. The modules register themselves on import. Applications can check
`TLocaleNumberFormat.Available()`, `TLocaleDateFormat.Available()` and
`TLocaleRelativeTimeFormat.Available()`. A direct
formatting call without its module throws an error naming the missing import.
An unavailable expression in a template remains visible as a placeholder.
The catalogue compiler validates formatting expressions without linking
their regional data. All three modules are independent of MaxUI.

### Regional numbers, percentages and money

Use an integer for whole values and a decimal for an exact quantity. Generated
decimal parameters use `Math.Decimal.TDecimal`. Only bindings with decimal
parameters import Math.Decimal. The locale runtime captures the decimal text
when the message is created and applies the active locale when it renders.

```toml
[[message]]
id = 42
name = "invoice.total"
text = "Total {total:currency:EUR} including {tax:percent:1} tax on {count:number} items"
placeholders = [{ name = "total", type = "decimal" }, { name = "tax", type = "decimal" }, { name = "count", type = "integer" }]
```

| Expression | Behaviour |
| --- | --- |
| `{count}` | Plain substitution, unchanged for existing messages |
| `{count:number}` | Local digits, separators and regional grouping |
| `{amount:number:2}` | Exactly two fractional digits |
| `{amount:number:2:nogroup}` | Two fractional digits without digit grouping |
| `{tax:percent:1}` | Multiply by 100, then round to one fractional digit |
| `{total:currency:EUR}` | Currency symbol, placement and default precision for EUR |
| `{total:currency:JPY:2:nogroup}` | Override the default for JPY and suppress grouping |

Grouping defaults to the locale's normal pattern and minimum digit threshold.
Append `group` or `nogroup` as the last option with or without precision.
Number and percent preserve the available fractional digits after scaling.
Currency uses minor-unit precision (e.g. JPY 0, EUR 2, KWD 3). Unknown
three-letter codes display as codes with two fractional digits. Formatting
does not perform currency conversion. Precision can be 0 through 100, with
ties rounded away from zero. Plural selection always uses the original integer.

For direct use, import BlitzMax.LocaleNumbers and optionally Math.Decimal. Use finite invariant decimal input with a dot and no grouping.

```blitzmax
Import BlitzMax.LocaleNumbers
Import Math.Decimal

Local context:TLocaleContext = New TLocaleContext("de-DE")
Local amount:TDecimal = New TDecimal("1234567890123456.005")
Print context.FormatCurrency(amount, "EUR")
Print context.FormatNumber(amount, 2, False)
Print context.FormatPercent("0.125", 1)
Local arg:TMessageArg = TMessageArg.CreateDecimal("amount", amount)
Print context.FormatTemplate("{amount:number:2}", [arg])
```

The formatter uses a generated subset of CLDR 47 via ICU 77.1 (see
`UNICODE-LICENSE.txt`). Regional lookup tries progressively shorter tags
and finally English. Regeneration instructions are in `../localenumbers.mod/tools/number_profiles.mjs`.
Applications need no external locale libraries. Rebuild the runtime and
bmxlocale before distributing catalogues with the new expressions.

### Regional dates and times

Use a single `datetime` parameter for a Gregorian date, a clock time or both.
Generated bindings accept `Pub.Time.SDateTime`. The message captures its value
and formats it using the context's locale at render time. The same argument
can appear more than once, with different formats.

```toml
[[message]]
id = 43
name = "agenda.start"
text = "Starts on {stamp:date:full} at {stamp:time:short}"
placeholders = [{ name = "stamp", type = "datetime" }]
```

| Expression | Result for 5 March 2026 at 15:04:09 in en-US |
| --- | --- |
| `{stamp:date:short}` | 3/5/26 |
| `{stamp:date}` | Mar 5, 2026 |
| `{stamp:date:long}` | March 5, 2026 |
| `{stamp:date:full}` | Thursday, March 5, 2026 |
| `{stamp:time:short}` | 3:04 PM |
| `{stamp:time:medium:24}` | 15:04:09 |
| `{stamp:datetime:full:12}` | Thursday, March 5, 2026 at 3:04:09 PM |

Use `datetime` when the locale should also choose the order and connecting
words between date and time. The default style is medium. Short times omit
seconds. Combined long and full styles use medium time. An unformatted
`{stamp}` uses the regional medium date and time. Clock selection defaults to
the region. Append `12` or `24` to a time or combined expression to override it.

```blitzmax
Import BlitzMax.LocaleDates

Local context:TLocaleContext = New TLocaleContext("de-DE")
Local stamp:SDateTime = New SDateTime(2026, 3, 5, 15, 4, 9)
Print context.FormatDate(stamp, "full")
Print context.FormatTime(stamp, "short", 24)
Print context.FormatDateTime(stamp, "long")
Print context.FormatTemplate("{stamp:time:12}", [TMessageArg.CreateDateTime("stamp", stamp)])
```

The formatter uses the supplied wall-clock fields. Convert time zones before
formatting if required. Years 1–9999 are supported. There is no implicit
conversion to non-Gregorian calendars. The bundled CLDR 47 patterns include
date-specific grammatical forms, localised digits and day periods. See
`../localedates.mod/tools/date_profiles.mjs` for regeneration and `UNICODE-LICENSE.txt` for the licence.

### Relative time

`BlitzMax.LocaleRelativeTime` formats a signed whole number of seconds, minutes,
hours, days, weeks, months, quarters or years. Negative offsets refer to the past.
Supply the unit explicitly. The application decides how to measure the interval,
which unit to display and when to update it.

```blitzmax
Import BlitzMax.LocaleRelativeTime

Local context:TLocaleContext = New TLocaleContext("en-US")
Print context.FormatRelativeTime(-1, "day")       ' yesterday
Print context.FormatRelativeTime(-3, "minute")    ' 3 minutes ago
Print context.FormatRelativeTime(2, "week")       ' in 2 weeks
Print context.FormatRelativeTime(-1, "day", True) ' 1 day ago
```

The default mode uses expressions such as “today” or “last week” when the
locale has one. Set the third argument to True for the counted form. Some
languages express a count without a visible numeral, particularly for one or two.

```toml
[[message]]
id = 44
name = "activity.updated"
text = "Updated {age:relative:minute}"
placeholders = [{ name = "age", type = "integer" }]
```

Use `{age:relative:day}` or `{age:relative:day:auto}` for natural wording and
`{age:relative:day:numeric}` for a count. The expression includes the unit and
direction. Translators can move the entire phrase without having to translate
“ago” separately. The generated parameter is a signed Long. One offset can
also appear as `{age:number}` in the same message.

This module includes its own grammatical forms, digits and grouping data.
It requires neither LocaleNumbers nor LocaleDates. See
`../localerelativetime.mod/tools/relative_profiles.mjs` for data regeneration
and the module's `UNICODE-LICENSE.txt` for the licence.

## Source calls

Generated wrappers keep numeric IDs out of hand-written code:

```blitzmax
AddDiagnostic(
    "BMX2102",
    TLanguageMessages.ParserUnexpectedTokenInExpression(token.text),
    token.span
)
```

Diagnostics retain the structured message until the output boundary. An
explicit `TLocaleContext` can render another locale without changing the
process default, so a server can produce different locales concurrently.

## Workflow

Build `locale.mod/tools/bmxlocale.bmx`, then use:

```text
bmxlocale extract <domain> <source-path> <report.toml>
bmxlocale check <english.toml> [translation.toml]
bmxlocale generate <english.toml> <output.bmx>
bmxlocale lock <english.toml> <output.lock.toml>
bmxlocale verify-lock <english.toml> <lock.toml>
bmxlocale init <english.toml> <locale> <output.toml>
bmxlocale sync <english.toml> <translation.toml> <output.toml>
bmxlocale compile <english.toml> <translation.toml> <output.bmxcat>
bmxlocale verify <catalogue.bmxcat>
bmxlocale install <sdk-path> <catalogue.bmxcat> [catalogue.bmxcat ...]
```

`extract` is intentionally report-only. It records hard-coded candidate error
expressions, diagnostic codes where available, and source locations. A person
then chooses the stable name, assigns `next_id`, identifies placeholders, and
adds any useful description. Re-running extraction omits already migrated calls.

`init` creates a lowercase locale skeleton with `translated = false`. It omits
contributors until a real name is added. `sync` preserves contributors in their
existing order and keeps translations, drafts and pending reviews. It refreshes
missing English templates. Untranslated entries fall back through a regional
locale, its base language and finally embedded English.

### Tracking English wording

`init`, `sync` and MaxUI write a `source_fingerprint` string on each translation
message. Sync older translations against the last English version they were
reviewed against before changing English. Entries without a fingerprint keep
their current approval and adopt the supplied English as their baseline.

When a confirmed entry's fingerprint differs, `sync` keeps its wording, sets
`translated = false` and `maxui_state = "review"`, and records the current
fingerprint. It reports the number of newly flagged entries. Repeating the
command keeps those flags. Reconfirm in MaxUI or, after reviewing the synced
file by hand, set `translated = true` and remove the review marker. The other
editor states are `draft` and `review-empty`. They distinguish intentional
drafts and empty reviews from generated English templates. Compile omits
outdated translations even before sync. Fingerprints and review metadata
never enter the compiled catalogue or the ID lock.

The same tools store the current English as `source_text` or `source_forms`.
When the wording changes, `previous_text` or `previous_forms` retains the
English used for the translation. Subsequent syncs preserve this comparison
until confirmation. Only one earlier version is kept. Older files containing
just a fingerprint can detect changes but cannot supply the earlier text.
Sync once before editing English to populate snapshots. These fields are
source metadata and do not change the compiled catalogue format.

Version 1 uses `v1:` followed by the unsigned decimal FNV-1a 64-bit hash of
UTF-16LE bytes without a BOM. The input for a single message is `s` followed
by the parsed text. For a plural message it is `p` followed by zero, one, two,
few, many and other in that order. Each form starts with its decimal UTF-16
code unit count and a colon. Absent forms contribute `0:`. Changes to notes,
TOML formatting and diagnostic codes have no effect. Placeholder contracts
are checked separately.

`install` reads each compiled catalogue's domain and locale and copies it to
the canonical `<sdk>/bin/locales/<locale>/<domain>.bmxcat` path. It accepts
multiple catalogues so a developer can install a complete locale in one call.
`verify` proves that a compiled catalogue can be loaded and that its embedded
domain and locale are valid. Release assembly builds a host-native `bmxlocale`,
checks the canonical registry locks and translations, compiles directly into
the SDK's `bin/locales` tree, and verifies every output. The separately built
target `bin/bmxlocale` executable ships as part of binary releases. The macOS
source distribution builds it locally as part of `build_dist.sh`, alongside
the other toolchain applications.

## Locale selection

The command-line tools accept `--locale <name>` (`bcc`) or `-locale <name>`
(`bmk`). BLS uses the standard `locale` member of the LSP `initialize` request.
Without an explicit value, selection checks `BMX_LOCALE`, `LC_ALL`,
`LC_MESSAGES`, and `LANG`, in that order. Values such as `de_DE.UTF-8` normalize
to `de-de`.

Installed catalogues are discovered below `<sdk>/bin/locales`. Each executable
loads only the domains it can emit: bcc loads `language` and `bcc`, BLS loads
`language` and `bls`, and bmk loads only `bmk`.

During development, `BMX_LOCALE_PATH` may point at an override root containing
`<locale>/<domain>.bmxcat` files. For each locale candidate, this root is
searched before the installed SDK root. Regional catalogues are still preferred
to base-language catalogues, so `de-de` precedes `de` regardless of root.

## Authoring tools

`BlitzMax.LocaleSource` contains the TOML parser, validation, translation
writer, binding generator and compiler shared by `bmxlocale` and the MaxUI localisation editor.
Use `GenerateLocaleBindings(source)` for the BlitzMax source string and
`CompileCatalogue(source, translation, outputPath)` for a compiled language file.
Applications loading compiled catalogues only need `BlitzMax.Locale`.

Use `TMessageFile.Load(path)` for strict loading. In a repair UI,
`TMessageFile.Load(path, True)` permits broken templates and incomplete
plural forms. Validate each edited message with `ValidateTemplate` and
check its registry contract with `ValidateTranslation` before publishing.
