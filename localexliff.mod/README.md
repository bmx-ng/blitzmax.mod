# BlitzMax.LocaleXLIFF

Exchange one English source catalogue and one target language using
[XLIFF 2.0](https://docs.oasis-open.org/xliff/xliff-core/v2.0/os/xliff-core-v2.0-os.html).
This optional module depends on BlitzMax.LocaleSource and Text.XML and runs independently of MaxUI.

Run this round trip in a scratch directory containing the
[example en.toml and de.toml](../localesource.mod/README.md). It writes
`profile-de.xlf`, replacing any existing files with those names. To import
work returned by a translator, skip the export steps and read their file
with `Prepare`.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BRL.TextStream
Import BlitzMax.LocaleXLIFF

Local source:TMessageFile = TMessageFile.Load("en.toml")
Local target:TMessageFile = TMessageFile.Load("de.toml",True)
Local xml:String = TLocaleXLIFF.Encode(source,target)
SaveText(xml,"profile-de.xlf",ETextStreamFormat.UTF8,False)
Local report:TXLIFFImport = TLocaleXLIFF.Prepare(source,"de",LoadText("profile-de.xlf"))
Print report.entries.Length + " candidate(s), " + report.missing + " missing"
For Local problem:String = EachIn report.issues
    Print problem
Next
```

Prepare leaves the project untouched. Match report.entries to local rows by permanent ID.
Each entry carries its effective translation state. report.missing counts untranslated
units left alone. report.issues describes skipped units. Invalid XML, duplicate unit IDs,
wrong language pairs or mismatched domains throw before returning a plan.

## Exchange profile

* Preserve the default XLIFF namespace, file original (domain), numeric unit IDs,
  message names, segment IDs and inline ph IDs. The bmx extension records a typed
  placeholder signature, English fingerprint and the exported plural segment list.
  Keep these attributes for the strongest checks. Notes carry translator guidance.
* The text segment contains a singular message. Plurals use named segments for
  English and target forms plus categories used by the target locale. English
  other supplies the source for additional categories. Empty categories stay empty.
  Template validation follows the catalogue rules across all forms of a message.
* Initial without a target means missing. A nonempty initial or translated target
  is a draft. Reviewed and final mean confirmed. A draft overrides confirmation
  across populated forms. The bmx:review subState takes precedence and can flag
  an empty translation. Clear that subState on all segments to finish review.
* This reader handles returned project exports with plain text and ph codes.
  Grouping, resegmentation, arbitrary inline formatting and XLIFF 1.x are outside
  this profile. Tools that discard extensions may lose review flags.

Run the standalone tests from this module directory with
`../../../bin/bmk makeapp -r -t console -o /tmp/xlf-check tests/checks.bmx`
and `/tmp/xlf-check`. Optionally pass an output .xlf path followed by absolute
English and target catalogue paths for a real project round trip.

## Selection expressions

Within one unit, each branch has its own segment, such as
`text.gender.female.formality.formal`. Plurals use the category in place of
`text`. Keep the shared segments and their inline choice links. A bracketed
source label represents empty or target-only wording. Keep `bmx:variants`
on the unit for branch ordering, inherited plural forms and deliberate
fallbacks. Notes identify branches that should stay empty to follow
`other`. Supplying translated wording for one overrides its fallback.
Prepare reassembles segments by ID and validates the whole message. Missing
segments, stale English or broken links are reported against the unit.
