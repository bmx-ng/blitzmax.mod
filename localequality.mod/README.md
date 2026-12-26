# BlitzMax.LocaleQuality

Advisory translation checks for English source catalogues. There is no GUI
dependency. Pass the glossary for the current project and language, or omit
it for punctuation, spacing and untranslated wording checks only.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleQuality

Local glossary:TLocaleGlossary = New TLocaleGlossary("fr")
glossary.Put("file","fichier")
For Local warning:TLocaleWarning = EachIn TLocaleQuality.CheckText("Open file!","Ouvrir  document",glossary)
    Print warning.message
Next
```

The example flags the missing preferred term, the extra space and the
missing exclamation mark. Show these findings for review before accepting
a translation. Use [LocaleSource](../localesource.mod/README.md) to validate
the placeholder syntax separately.

Use `TLocaleQuality.Check(original, translation, glossary)` for a pair of
`TSourceMessage` objects. Each result has a `kind` from `ELocaleQuality`,
a plural `category` (other for singular messages), and a human-readable
`message`. Inactive sources and empty translations are skipped. Each populated
plural form uses its English counterpart or the English other form.

For plural coverage, create one `TLocalePluralRequirements` per target locale
and reuse it for a whole catalogue on the same thread. Pass it as the fifth
argument to `TLocaleQuality.Check(original, translation, glossary, rules, requirements)`.
Each missing required category in a started translation produces a
`MissingPlural` warning. Without a target locale the check is skipped.
`requirements.Incomplete(original, translation)` returns a bit mask by
plural category independently of warning settings. A zero mask also applies
to inactive, singular and completely untranslated messages.

The wording checks are heuristics. Preferred terminology uses case-insensitive whole
words or phrases, without stemming. A translated form needs only one occurrence
of each preferred phrase. The punctuation check compares endings. Spacing
reports the first difference per form. The unchanged wording check ignores
case, placeholder names, whitespace variations and final punctuation. Numbers,
symbols and glossary-approved unchanged names alone do not trigger it.
Structural placeholder validation remains the responsibility of LocaleSource.

## Rules and exceptions

All five rules default to enabled. Supply a `TLocaleQualityRules` instance as
the last argument of `Check(original, translation, glossary, rules)` or
`CheckText(source, target, glossary, category, rules)` to disable individual
checks. Its fields are `missingPlurals`, `terminology`, `punctuation`, `whitespace` and
`untranslated`. Disabling terminology warnings still allows the glossary
to identify approved unchanged names.

For a warning returned by `Check`, call
`warning.ExceptionKey(original, translation)` to identify the specific
finding. Scope stored keys to one source project and target locale. The
key covers permanent ID, plural selector and category, rule, effective
English and translated form, and the specific glossary recommendation for
terminology warnings. Callers own persistence and decide which matches to hide.
