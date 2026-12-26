# BlitzMax.LocaleExtract

Find likely user-facing strings in BlitzMax source without compiling or
executing it. This authoring module uses the lexer and literal decoder in
BlitzMax.Language and has no MaxUI dependency.

Pass a .bmx path as the first command-line argument. For example, a line
containing `MyCaption(42, "Open file")` produces the candidate `Open file`.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BRL.TextStream
Import BlitzMax.LocaleExtract

Local scanner:TLocaleExtractor = New TLocaleExtractor
scanner.Register("MyCaption", [1]) ' The second argument is displayed.
For Local hit:TLocaleOccurrence = EachIn scanner.Scan(LoadText(AppArgs[1]),AppArgs[1])
    Print hit.Location()+"  "+hit.wording
    For Local i:Int = 0 Until hit.arguments.Length
        Print "  "+hit.arguments[i]+" <- "+hit.expressions[i]
    Next
Next
```

`Register` replaces the zero-based argument positions for a case-insensitive
function or method name. An empty array disables that call. File paths are
for reporting only. Lines and columns are one-based. The result includes the
original expression, call or field name, proposed English template, suggested
placeholder names, corresponding source expressions and likely integer names.

The built-in rules cover common MaxUI and MaxGUI calls, dialog captions,
some presentation fields, simple mapped label callbacks, Print and DrawText.
The scanner ignores comments and treats literal braces as escaped text.
It considers all conditional compilation branches. It does not resolve
symbols, evaluate constants, infer arbitrary variable types or follow includes.
Pass included source files separately. Review results for false positives,
especially common names like SetText and text.

Build `tests/checks.bmx` as a console application. Optional absolute source
paths print the detected strings after the assertions.

## Source edits

Each occurrence exposes `first` and `finish` as zero-based BlitzMax string
offsets in the exact input supplied to Scan. The original expression is
`text[hit.first..hit.finish]`. Use the unchanged source snapshot and apply
non-overlapping edits in offset order. The `repeats` flag indicates that an
expression contributed more than once to the proposed template.

`New TLocaleSourceHeader(text)` gives an insertion offset after ordinary
header declarations, the newline convention, and the quoted import paths.
It leaves file access and edit transactions to the caller.

## Generated message references

Pass the source path as before. For a different project, replace the
generated type and constant prefix with those from its bindings. For the
[sample registry](../localesource.mod/README.md), use `TDemoMessages`
and `DEMO_MSG_`.

```blitzmax
SuperStrict
Framework BRL.StandardIO
Import BRL.TextStream
Import BlitzMax.LocaleExtract

Local path:String = AppArgs[1]
Local text:String = LoadText(path)
Local scanner:TLocaleReferenceScanner = New TLocaleReferenceScanner("TProfileMessages","PROFILE_MSG_")
For Local hit:TLocaleUsage = EachIn scanner.References(text,path)
    Print hit.Location()+" "+hit.symbol
Next
```

References recognises qualified generated members and message constants
case-insensitively. Each result has the exact expression and source offsets
as well as a symbol without intervening whitespace. Arity counts top-level
arguments for ordinary calls. A value of -1 indicates a non-call reference
or an unknown count. The scanner skips generated binding files, comments and
quoted strings. It does not resolve symbols or conditional compilation.

Definitions reads a generated binding file into a map keyed by lowercase
symbol. Compare the values from the expected and actual files to check
declarations, IDs and generated wording while ignoring whitespace and
comments. The signatures are for comparison within the same scanner version.

For a recognised call, `text[hit.opening..hit.callEnd]` includes both
parentheses. The member span `text[hit.first..hit.finish]` still ends
before the argument list. `hit.expressions` contains the trimmed source
for each argument, preserving nested calls, strings and indexing.
`LocaleSourceArgument(value)` checks a single-line expression with the
BlitzMax parser. Name resolution and type checking require the project.
