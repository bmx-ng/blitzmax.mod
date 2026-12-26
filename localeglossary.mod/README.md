# BlitzMax.LocaleGlossary

Preferred translations for English terms and phrases, independent of MaxUI.
Use a separate glossary for each project and target locale.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleGlossary

Local glossary:TLocaleGlossary = New TLocaleGlossary("de")
glossary.Put("file","Datei")
glossary.Put("file browser","Dateibrowser")
For Local hit:TGlossaryMatch = EachIn glossary.Match("Open File Browser for {file}")
    Print hit.term.preferred
Next
```

The example prints `Dateibrowser` once. The longer term takes priority
over `file` and the placeholder `{file}` is left alone. To flag a missing
preferred translation, pass the same glossary to
[LocaleQuality](../localequality.mod/README.md).

Matching uses Unicode word boundaries and case-insensitive literal wording.
At each position the longest phrase wins. Matches do not overlap. Offsets
are half-open ranges in the original string. Placeholder names are skipped
and doubled braces are treated as literal text.

Use `Entries()` or `Find(english)` to obtain a term, then pass it to
`Put(newEnglish, preferred, previous)` or `Remove(term)`. Blank values,
duplicate English terms, line breaks and placeholder braces are rejected.
`Encode()` and `TLocaleGlossary.Decode(json)` round-trip versioned JSON.
