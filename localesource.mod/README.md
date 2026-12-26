# BlitzMax.LocaleSource

Build tools that read and validate editable TOML catalogues, generate typed
BlitzMax bindings or compile translations. Applications that only display
messages can import [BlitzMax.Locale](../locale.mod/README.md) on its own.

## Compile a translation

Save this registry as `en.toml` in a working directory.

```toml
format = 1
domain = "demo"
locale = "en"
next_id = 2

[[message]]
id = 1
name = "greeting"
text = "Hello, {name}!"
placeholders = [{ name = "name", type = "string" }]
```

Save the corresponding translation as `de.toml`. The ID and argument name
stay the same even if the translator changes the order of the words.

```toml
format = 1
domain = "demo"
locale = "de"

[[message]]
id = 1
name = "greeting"
text = "Hallo, {name}!"
placeholders = [{ name = "name", type = "string" }]
translated = true
```

Run this program from that directory. It creates the output directory,
writes or replaces `locales/de/demo.bmxcat` and prints the generated
BlitzMax bindings to standard output.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BRL.FileSystem
Import BlitzMax.LocaleSource

Local english:TMessageFile = TMessageFile.Load("en.toml")
Local german:TMessageFile = TMessageFile.Load("de.toml")
CreateDir("locales/de", True)
CompileCatalogue(english, german, "locales/de/demo.bmxcat")
Print GenerateLocaleBindings(english)
```

Try the [runtime example](../locale.mod/README.md) to load the result.
With generated bindings the equivalent message is `TDemoMessages.Greeting("Ada")`.

## Maintain a project

* Allocate IDs from `next_id` and increment it after each addition. Keep
  the registry and its lock under version control. Use `VerifyRegistryLock`
  before building and `WriteRegistryLock` after reviewing intentional changes.
* Call `SyncTranslation(english, "de", Null, "new-de.toml")` to start a
  translation. Pass the existing German catalogue instead of `Null` to
  update it. Write to a separate file to review changes before replacing
  the original. A changed source fingerprint sends confirmed text to review.
* Use `TMessageFile.Load(path, True)` when opening unfinished work in an
  editor. Call `ValidateTemplate` on edited entries and reload in strict
  mode before compiling. Mark drafts with `translated = false` so that
  the application falls back to English.

For the same operations from a build script, see the
[bmxlocale command reference](../locale.mod/CATALOGUES.md).
