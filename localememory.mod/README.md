# BlitzMax.LocaleMemory

A local translation memory for English source catalogues and one target locale.
It depends on BlitzMax.LocaleSource and Text.JSON and can run in a console tool.

Pass three paths in order. The first two are a project's English registry
and German translation. The third is a second English registry whose first
message needs a suggestion. Try `en.toml de.toml en.toml` using the
[sample catalogues](../localesource.mod/README.md) to see an exact match.
Use distinct project names to allow a match with the same numeric ID.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.LocaleMemory

Local memory:TTranslationMemory = New TTranslationMemory("de")
Local english:TMessageFile = TMessageFile.Load(AppArgs[1])
Local german:TMessageFile = TMessageFile.Load(AppArgs[2],True)
memory.IndexCatalogue("editor",english,german)
Local other:TMessageFile = TMessageFile.Load(AppArgs[3])
For Local hit:TTranslationMatch = EachIn memory.Search(other.messages[0],PLURAL_OTHER,"browser")
    Print hit.score+"%  "+hit.source+" -> "+hit.translation
Next
```

Use stable project keys. Reindexing replaces that project's entries. For live edits,
`Update(project, original, translation)` snapshots a confirmed pair, or drops it
if missing, invalid, stale, unconfirmed or inactive. Pass messages from the same
target locale as the memory. Use `Forget(project, id)` for deletion.

`Search(message, category, project, limit, minimum)` excludes the current
project and ID pair. It returns up to five distinct target strings by default.
Literal matches score 100. Other scores use the Dice coefficient of distinct
lowercase character trigrams with word boundaries at the ends of the string,
capped at 99. The default minimum is 55. Scores measure wording overlap,
not translation quality. Placeholder names and types, plural selector and
target form must agree. English can fall back to its other form. A missing
target form is never supplied from a different category.

For independent fragments such as select branches, create a
`TTranslationSegmentIndex` per compatible context. Add confirmed pairs with
`Add(source, translation, project, id, name)`. Call
`Search(text, project, id, limit, minimum)` to rank distinct translations
using the same scoring and current-message exclusion as catalogue search.
The index is transient. The caller checks compatibility and validates the
assembled translation because fragments can contain local tokens.

`Encode()` produces versioned JSON containing source and target wording,
project identifiers and message metadata. Store this as private user data.
`TTranslationMemory.Decode(json, skipProject)` reconstructs the index and
optionally omits the project being refreshed. Access an instance on one
thread at a time. The index stores search counters temporarily during queries.

## Managing saved pairs

`Entries()` returns detached bilingual snapshots in stable project/key order.
Each populated target form has its own result. The `category` is -1 for a
singular message. The source field uses English **other** when the requested
category has no separate source wording. Unlike suggestion search, enumeration
preserves duplicates and includes the current project.

Use `EditTranslation(entry, value)` to correct one remembered target form.
The complete target template must remain valid. `RemoveEntry(entry)` removes
the whole remembered message including all plural forms. Both operations check
the supplied snapshot before changing the index. Neither changes a catalogue.

The first correction or removal switches JSON output to LocaleMemory/2.
Decode accepts versions 1 and 2. Older readers cannot open version 2.
Changes are keyed by project and permanent ID, with a fingerprint of the
original signature, English wording and confirmed translation. A removal
stores the key and fingerprint only. Reindexing the same confirmed pair
respects that decision, including when decoding with `skipProject`. Indexing
a different confirmed pair supersedes it. The lower-level `Forget` operation
only evicts an indexed unit and does not record a new removal decision.
