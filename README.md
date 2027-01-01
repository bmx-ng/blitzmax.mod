# BlitzMax language tools

Reusable BlitzMax NG modules for parsing, analysing, compiling, and providing
editor tooling for the BlitzMax language.

## Modules

### BlitzMax.Language

Provides the shared source model, lexer, parser, immutable syntax tree,
semantic model, analysis passes, symbol catalogue, completion services,
interface readers, and compilation snapshots.

```blitzmax
Import BlitzMax.Language
```

### BlitzMax.Compiler

Builds on `BlitzMax.Language` with compiler options and diagnostics, typed
intermediate representation, lowering, generic specialization planning,
interface and build-artifact emission, and the native C backend.

```blitzmax
Import BlitzMax.Compiler
```

#### Compiler source guide

The public module import stays the same. Within `compiler.mod`, start with
`compiler_api.bmx` for the compilation pipeline.

- **Generic specialization** — `generic_specialization.bmx` imports the template
  builder and C emitter. The builder records semantic information in
  `generic_template_builder.bmx`. The specialization registry and intermediate
  representation live in `generic_specialization_model.bmx`, and
  `generic_specialization_lowering.bmx` constructs the specialized routines.
  `generic_c_unit.bmx` assembles each C unit using the other `generic_c_*.bmx`
  files. For example, look in `generic_c_expressions.bmx` for call emission.
- **IR lowering** — `ir_lowering.bmx` coordinates the passes and lowers statements.
  Its base types provide expression lowering (`ir_expression_lowering.bmx`),
  layout and routine declarations (`ir_layout_lowering.bmx`), and shared state
  and imported symbol resolution (`ir_lowering_context.bmx`).
- **C backend** — `c_backend.bmx` assembles modules and headers.
  `c_function_emitter.bmx` handles function bodies and statements, and
  `c_expression_emitter.bmx` handles expressions, C types and names.

The lowerer and backend each keep one instance throughout their passes. When
adding a helper, put it in the layer that needs it or a shared base layer.
Base layers must not import their subclasses.

### BlitzMax.Format

Formats BlitzMax source with parser-aware rules. It accepts source text and a
`TBlitzMaxFormatOptions` object, and returns either formatted text or edits
using source offsets. It does not require an LSP document or editor.

```blitzmax
Import BlitzMax.Format

Local options:TBlitzMaxFormatOptions = New TBlitzMaxFormatOptions
options.thenStyle = "add"
Local formatted:String = TBlitzMaxFormatter.FormatText(source, "example.bmx", options)
```

### BlitzMax.LSP

Builds on `BlitzMax.Language` and `BlitzMax.Format` with reusable Language Server Protocol support,
including diagnostics, completion, hover, navigation, rename, references,
semantic tokens, inlay hints, workspace symbols, and installed-module
discovery.

```blitzmax
Import BlitzMax.LSP
```

The dependency direction is intentionally one-way:

```text
BlitzMax.Compiler -> BlitzMax.Language
BlitzMax.Format   -> BlitzMax.Language
BlitzMax.LSP      -> BlitzMax.Format
BlitzMax.LSP      -> BlitzMax.Language
```

Compiler-only planning and code generation do not enter the LSP module.

## Localisation

Start with the [runtime example](locale.mod/README.md) and the
[English and German sample catalogues](localesource.mod/README.md).
The modules work in console and graphical applications. Choose the
formatters and authoring tools you need.

| Task | Modules |
| --- | --- |
| Load catalogues and render messages | [Locale](locale.mod/README.md) |
| Format values for a region | [LocaleNumbers](localenumbers.mod/README.md), [LocaleDates](localedates.mod/README.md), [LocaleRelativeTime](localerelativetime.mod/README.md) |
| Find strings and build catalogues | [LocaleExtract](localeextract.mod/README.md), [LocaleSource](localesource.mod/README.md) |
| Reuse translations and check wording | [LocaleMemory](localememory.mod/README.md), [LocaleGlossary](localeglossary.mod/README.md), [LocaleQuality](localequality.mod/README.md) |
| Exchange data with other tools | [LocaleGettext](localegettext.mod/README.md), [LocaleXLIFF](localexliff.mod/README.md), [LocaleTMX](localetmx.mod/README.md) |

See the [catalogue guide](locale.mod/CATALOGUES.md) for the file format,
permanent IDs and the `bmxlocale` command line.

## Installation

Clone this repository as `blitzmax.mod` beneath the `mod` directory of a
matching BlitzMax NG SDK:

```text
BlitzMax/
  mod/
    blitzmax.mod/
      language.mod/
      compiler.mod/
      format.mod/
      lsp.mod/
```

Build the modules with bmk2, for example:

```sh
bmk makemods -a -r BlitzMax.Language
bmk makemods -a -r BlitzMax.Compiler
bmk makemods -a -r BlitzMax.Format
bmk makemods -a -r BlitzMax.LSP
```

These modules are developed together with bmk2 and bcc2 and should be updated
as a matched toolchain. The runnable `bcc` compiler and `bls` language-server
applications are maintained in the separate `bcc2` repository.

## Documentation

Each module's `doc` directory contains source material used by the BlitzMax
documentation generator. Public APIs also carry bbdoc comments alongside their
declarations.
