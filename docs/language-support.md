# Language support: highlighting and the language server

How [Wrapp](glossary.md#wrapp) is coloured and checked outside a build: in
the terminal, on this site, in VS Code and other code editors, and on
GitHub. wrappa colours a [`.wap` file](glossary.md#wap-file) itself wherever
it can, as it reads it; where wrappa can't run (this site, GitHub, a code
editor without wrappa installed) a TextMate grammar colours it instead.

| Where | Coloured by | Checked |
| --- | --- | --- |
| `wrappa build --reporter pretty` (in a terminal, the default) | wrappa | |
| A code editor with [`wrappa lsp`](#the-language-server) (VS Code's extension starts it) | wrappa | As you type, and fully on opening and saving |
| VS Code without `wrappa`, other code editors that read TextMate grammars | [The grammar](#the-grammar) | |
| A `wrapp` block in Markdown, in VS Code with the extension | The grammar | |
| This site's examples | The grammar | |
| GitHub | `.wap` files as a Dockerfile, for now ([GitHub](#github)) | |

## What's highlighted

Each part of a [statement](glossary.md#statement) has a TextMate scope name,
TextMate's convention for what a piece of text is, which every colour
theme knows, so a `.wap` file is coloured as the theme colours other
languages. The same names are wrappa's and the grammar's; the [language
server](#the-language-server) sends each as a semantic token, LSP's
equivalent, by its type.

| What | TextMate scope name | Semantic token |
| --- | --- | --- |
| A statement's [keyword](glossary.md#keyword), the [instruction](glossary.md#instruction) it uses: `RUN`, `PREFIX` in `WINE::PREFIX`, `REGISTER INSTRUCTION`, `ON BUILD END` | `keyword.other.instruction.wrapp` | `keyword` |
| `END`, the closing words `ELSE`, `ELSE IF` and `UNTIL`, and an `ON`'s `THEN` | `keyword.control.wrapp` | `keyword` |
| A [module](glossary.md#module)'s [namespace](glossary.md#namespace) before `::`: `WINE` in `WINE::PREFIX`, `wine` in `wine::const.bin` | `entity.name.namespace.wrapp` | `namespace` |
| `AS`, and the name it gives | `keyword.other.as.wrapp`, `entity.name.variable.wrapp` | `keyword`; `variable` with `declaration` |
| An [option](glossary.md#option): `--name`, and its `=` | `variable.parameter.option.wrapp` | `parameter` |
| A lone ` = `, and an [expression](glossary.md#expression)'s operators: `==`, `+`, `AND`, `OR`, `NOT`, `IN`, `HAS` | `keyword.operator.assignment.wrapp`, `keyword.operator.wrapp` | `operator` |
| A quoted word, or quoted text in an expression | `string.quoted.double.wrapp` | `string` |
| `""` in quotes, and `$$` | `constant.character.escape.wrapp` | `string` |
| `${` and `}` around a [value](glossary.md#value) read into a word | `punctuation.section.interpolation.begin.wrapp`, `….end.wrapp` | `operator` |
| A number, and `true`, `false` and `null` in any case | `constant.numeric.wrapp`, `constant.language.wrapp` | `number`; `keyword` |
| A namespace of values: `const`, `state`, `input`, `param` and the rest, before their `.` | `variable.language.wrapp` | `variable` with `defaultLibrary` |
| A name read in an expression: `attempt` in `state.attempt` | `variable.other.wrapp` | `variable` |
| An object's key: `width` in `{width: 800}` | `support.type.property-name.wrapp` | `property` |
| A `$` that starts no value, outside a raw command | `invalid.illegal.wrapp` | (a problem instead) |
| A `RUN`'s or `START`'s command, the shell's ([wrapp/syntax.md § "A raw command"](wrapp/syntax.md#a-raw-command)) | `meta.embedded.shell.wrapp` | (the grammar's colours) |
| A comment | `comment.line.number-sign.wrapp` | `comment` |
| A ` \` that continues a line on the next | `constant.character.escape.line-continuation.wrapp` | `operator` |

Words that are none of these, an instruction's [arguments](glossary.md#argument)
(a path, a stage's name, a `LAUNCH`'s program and its arguments), aren't
coloured. A value read into a word, or into a command, is coloured as an
expression, inside its `${…}`.

A statement's keyword is the first word of the statement, not of every line:
a line it continues onto with ` \`, or the next line of an expression whose
bracket is still open, has none. A statement is read in its
[body context](glossary.md#body-context), as the build reads it, so a
[custom instruction](glossary.md#custom-instruction) named like an
instruction of another context is coloured as the custom one: one statement
of words, its keyword first
([wrapp/blocks-and-scope.md § "Body contexts"](wrapp/blocks-and-scope.md#body-contexts)).
wrappa reads only the text to colour it: it never reads a module or asks a
[handler](glossary.md#handler), so colouring never runs a program a `.wap`
file names. A custom instruction a module brings in `DIRECTLY`, named like
another context's instruction, is the one case it can't see, and is coloured
as that instruction.

## The grammar

A TextMate grammar, `source.wrapp`, written for Wrapp in this repository
(`editors/grammar/wrapp.tmLanguage.json`), colours a `.wap` file where wrappa
can't run. It gives the same scope names as wrappa, and is tested against
wrappa's own colouring of the docs' examples, the core modules and a sample
of wrappa's tests, so the two agree. It differs where a grammar, which reads
one pattern at a time and knows no [signature](glossary.md#signature), can't
know what wrappa does:

- **A custom instruction named like a core one** of another body context (a
  custom `RUN` at the top level, a custom `TRY` in a stage) is coloured as
  the core one, the rest of its statement read as that one's (a command, an
  expression).
- **A raw command** is coloured by a small shell grammar of its own: quotes,
  `$VAR`, `$(…)`, operators and comments, on the command's own lines. A
  shell construct that spans lines (a heredoc, a `case`) isn't followed,
  and a command never colours the statements after it.
- **It doesn't indent.** Whether a statement opens a [body](glossary.md#body)
  depends on its form and its body context, which a grammar can't tell; `wrappa
  fmt`, or formatting in a code editor with the language server, indents
  instead.

Any code editor that reads TextMate grammars (Sublime Text, JetBrains'
IDEs, Nova) can use it as it is, for files ending `.wap`.

## VS Code

wrappa's extension for VS Code colours `.wap` files with the grammar and
starts the language server, so a file is coloured exactly, and its problems
shown, as you write it.

- **Installing it.** Its ID is `callumgare.wrapp`. Once it's published, it
  installs from the VS Code Marketplace in VS Code, and from Open VSX in
  VSCodium, Cursor and other editors. Each release's `.vsix` is also
  attached to a GitHub release. To build the `.vsix` yourself, run
  `Scripts/package-vscode-extension` in wrappa's repository, then in VS Code
  choose *Extensions*, *…*, *Install from VSIX…*.
- **Its files** are those ending `.wap`. A file of another name is Wrapp
  when you pick the language for it (*Change Language Mode*, *Wrapp*); its
  full check then warns that it doesn't end `.wap` (`not-a-wap-file`), as
  `wrappa lint` does.
- **In Markdown**, a block fenced as `wrapp` is coloured with the grammar,
  in the editor and in the Markdown preview. The preview colours it as the
  theme colours its other code blocks, by the nearest of highlight.js's
  classes, so its colours may differ a little from the editor's.
- **Finding `wrappa`.** The setting `wrappa.path` names the `wrappa` to
  start; without it, the one on the `PATH`. Without either, files are
  coloured by the grammar alone, and the extension says once how to install
  wrappa.
- **A folder VS Code doesn't trust** (*Restricted Mode*) gets the language
  server's [syntax-only mode](#in-a-folder-not-trusted): colours and the
  syntax's problems, but no full check and no formatting, as both may run the
  programs a `.wap` file names.

## The language server

`wrappa lsp` is a language server for Wrapp, speaking the Language Server
Protocol on its standard input and output, so any code editor with an LSP
client can use it ([cli/lsp.md § "wrappa lsp"](cli/lsp.md)). It gives:

- **Colours**, as semantic tokens, by [the table above](#whats-highlighted).
- **Problems as you type**: the syntax's, as `wrappa lint` reports them
  ([cli/lint.md § "What it checks"](cli/lint.md#what-it-checks)), a moment after each
  change. Reading the syntax runs nothing.
- **A full check on opening and saving**: `wrappa lint` of the file as it is
  in the editor, saved or not, whose problems and warnings replace the
  syntax's when it's done. It plans the file's
  [default build](glossary.md#default-build), with no inputs, as `wrappa
  lint <file>` does, so it may read the modules the file uses and ask its
  [code instructions](glossary.md#code-instruction)' programs. It may read
  the folders open in the editor, as if each were given with
  `--allow-path`. A newer save stops a check still running.
- **Formatting**, the whole file, as `wrappa fmt` writes it
  ([cli/fmt.md § "The style"](cli/fmt.md#the-style)). A file that doesn't parse
  isn't formatted; its problems are already shown.

Positions are sent in UTF-16 code units, LSP's default encoding. wrappa
converts each [place](glossary.md#place) from its column in Unicode scalars,
so an emoji, one scalar, is two units.

A problem is shown from where it's reported to the end of the word there,
with its check's id (`unknown-instruction`), which links to the id's
section of the website's check ids page
(`https://wrappa.cals.cafe/check-ids/#unknown-instruction`,
[check-ids.md](check-ids.md)): the diagnostic's `code` and its
`codeDescription`.

A module's `.wap` file opened alone is checked as `wrappa lint` checks it,
as the file given, not as a file that uses it would.

### In a folder not trusted

`wrappa lsp --syntax-only` colours and reports the syntax's problems, and
does nothing else: no full check and no formatting, as both may read modules
and ask code instructions' programs, which a `.wap` file names. VS Code's
extension starts it so in a folder VS Code doesn't trust, so opening
someone else's `.wap` file never runs its programs
([goals-and-principles.md](goals-and-principles.md)).

## This site

The site's examples are coloured by the grammar as the site is built. An
example in the docs is fenced as `wrapp`. The home page's `.wap` files are
coloured by the grammar too.

## GitHub

GitHub colours a language its own grammar library, Linguist, knows, and
takes a new one once enough repositories use it. Until then, this
repository's `.gitattributes` has GitHub colour `.wap` files as Dockerfiles,
which they resemble, and leave them out of its language statistics. A
`wrapp` block in Markdown, such as the docs' examples read in the
repository, isn't coloured there.

## In the terminal

`wrappa build --reporter pretty`, what `wrappa build` draws in a terminal,
colours each statement in its table by its parts, as this page says, and
dims one that's muted. What wrappa adds around them has colours of its own:
the values beneath a statement's `${…}`, its labels and notes in italic faint
cyan, warnings in italic yellow, and a failure in red
([cli/build.md § "Reporters"](cli/build.md#reporters)). Nothing is
coloured when `NO_COLOR` is set (not empty) or `TERM` is `dumb`.
