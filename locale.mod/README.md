# BlitzMax.Locale

Use a message ID to look up translated wording and named arguments to fill in
values. The application keeps its English templates, so it can display a
message even when the translation file is missing. No UI framework is required.

## Render a message

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BlitzMax.Locale

Local ctx:TLocaleContext = New TLocaleContext("de-DE")
Local greeting:TLocalisedMessage = TLocalisedMessage.Create("demo", 1, "Hello, {name}!", [TMessageArg.Create("name", "Ada")])
Print greeting.Render(ctx)
ctx.LoadDomain("demo", "locales")
Print greeting.Render(ctx)
```

The first line prints `Hello, Ada!`. The second looks for message 1 in
`locales/de-de/demo.bmxcat` and then `locales/de/demo.bmxcat`. Without
either file it prints the same English greeting. Follow the
[authoring example](../localesource.mod/README.md) to make the second
line print `Hallo, Ada!`. Run both examples from the same directory.

Use one context per language when showing side-by-side previews. For an
application-wide language, call `TLocale.SetLocale("de-DE")`, load the
domains with `TLocale.LoadDomain` and call `greeting.Render()`. After
switching language, reload the domains and render the messages again.

## Choose a template

Use `{name}` for a named argument and `{{` and `}}` for literal braces.
Give translators a complete sentence so they can move arguments. For
quantities and ordinal positions, the language of the selected wording
determines the plural category. If an English fallback is used, it follows
English plural rules. Regional formatting of values uses the display context.

For a larger application use `bmxlocale generate` to create typed message
functions from the English catalogue. This keeps IDs, fallback wording
and argument declarations together. The [catalogue guide](CATALOGUES.md)
covers plural forms, select expressions, generated code and deployment.

## Optional formatting

Import only the renderers your application uses. Each registers itself on
import. The binding generator detects formats in the English source. If only a
translation uses a formatter, import its module explicitly.

| Example placeholder | Module |
| --- | --- |
| `{amount:currency:EUR}` | [LocaleNumbers](../localenumbers.mod/README.md) |
| `{start:datetime:full:24}` | [LocaleDates](../localedates.mod/README.md) |
| `{offset:relative:day}` | [LocaleRelativeTime](../localerelativetime.mod/README.md) |
