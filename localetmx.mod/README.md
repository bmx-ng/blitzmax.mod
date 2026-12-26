# BlitzMax.LocaleTMX

An optional TMX 1.4 plain-text adapter for BlitzMax.LocaleMemory, using
Text.XML. No MaxUI dependency. The core memory module needs no XML parser.

Save the following small German translation memory as `incoming.tmx`.
The program below imports one pair and writes `outgoing.tmx` in the
working directory, replacing that file if it exists.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<tmx version="1.4">
  <header creationtool="Demo" creationtoolversion="1" segtype="sentence"
          o-tmf="plaintext" adminlang="en" srclang="en" datatype="plaintext"/>
  <body>
    <tu>
      <tuv xml:lang="en"><seg>Save file</seg></tuv>
      <tuv xml:lang="de"><seg>Datei speichern</seg></tuv>
    </tu>
  </body>
</tmx>
```

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BRL.TextStream
Import BlitzMax.LocaleTMX

Local memory:TTranslationMemory = New TTranslationMemory("de")
Local plan:TTMXImport = TLocaleTMX.Prepare(memory, LoadText("incoming.tmx"), "incoming.tmx")
Print plan.added + " new messages, " + plan.duplicates + " duplicates"
If plan.added Then memory = plan.memory
SaveText(TLocaleTMX.Encode(memory), "outgoing.tmx", ETextStreamFormat.UTF8, False)
```

`Prepare` takes a decoded XML string. It stages a separate merged memory,
leaving the input unchanged. Pass a display label such as a file's basename.
The import project is named `TMX · <label>`. New records receive local IDs.
Identical signatures and wording are skipped even across projects. Different
translations are retained as alternatives. Persist the returned memory with
its normal JSON `Encode()` only after accepting the merge.

The reader expects a TMX 1.x header and body. It finds English and the
memory language in each unit, accepting xml:lang or legacy lang. Exact tags
win. A single compatible less or more specific tag may be used. Ambiguous
pairs are skipped. The result counts unmatched units, unsupported inline
markup and invalid entries separately. `issue` contains the last entry
validation error. Malformed documents throw before publication.

The writer emits English and target segments as UTF-8 XML, omitting local
paths, index IDs and correction history. Each populated plural form gets a
separate translation unit. Optional x-bmx-* properties carry the name, typed
signature, group, category and English fallback details for round trips.
A foreign tool that drops these properties leaves ordinary individual pairs.
Without metadata, balanced {name} placeholders are inferred as strings and
validated against the target. Incompatible templates and incomplete plural
groups are skipped. Rich inline codes are outside this plain-text adapter.

[TMX 1.4b specification](https://www.ttt.org/oscarStandards/tmx/tmx14b.html)
