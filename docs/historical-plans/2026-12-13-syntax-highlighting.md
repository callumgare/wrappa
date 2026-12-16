# Editor support for Wrapp: syntax highlighting and a language server

*Started 2026-12-13; revised the same day after a review, when the feature
freeze was lifted, and to follow two plans this one assumes are done:*

- *`2026-12-13-statement-events.md`: every statement reached has
  `statement-started`/`statement-finished` events carrying `written`, the
  statement as written, and the CLI's progress shows `written` for each.*
- *`2026-12-13-wrapp-language.md`: the language is **Wrapp**, its files
  **`.wap`**; every command but `fmt` takes one file by its path, `fmt` a
  folder too (searched for `*.wap`); a file of another extension is read
  with a `not-a-wap-file` warning; the spec is under `docs/wrapp/`;
  `BuildRequest.file`; fixtures and examples are `app.wap` or named for what
  they are, modules `Modules/<name>/<name>.wap`. Its step 8 (updating this
  plan) is this revision.*
- *`docs/historical-plans/2026-12-13-statements-model.md`: every keyword names
  an instruction that belongs to the contexts that take it, and the name is
  free outside them (a custom instruction named like another context's is
  a `name-of-another-context` warning); `PARAM`, `RETURN`, `END`, `ELSE` and
  `UNTIL` are reserved. The Guide's docs say "statement" for every use of
  an instruction; "node" is the parser's word, said only in the
  Architecture docs (docs/architecture-glossary.md) and the code.*

Wrapp highlighted and checked in editors, on the website and in the
terminal, from sources checked against each other:

- **A highlighter in Swift**, on the parser, public in `Wrappa`. It colours
  the statements `wrappa build --progress tty` prints, gives the language
  server its semantic tokens, and is the reference the grammar is tested
  against.
- **A TextMate grammar**, for what can't run Swift: the website's code
  blocks, the VS Code extension before (or without) the language server, and
  later GitHub and other editors.
- **A language server, `wrappa lsp`**: exact highlighting by semantic tokens,
  lint's problems as diagnostics, `fmt` as formatting. The VS Code extension
  starts it.

## Why these three

Research, 2026-12-13 (sources in the conversation that started this plan);
this goes into docs/implementation-notes.md, dated, replacing its idea of a
tree-sitter grammar (§ "A hand-written recursive-descent parser…"):

- **VS Code's highlighting is TextMate grammars.** Its tree-sitter mode is
  experimental and for its built-in languages only. An extension adds exact
  highlighting through semantic tokens, which a language server gives; VS
  Code takes one semantic-token provider a language.
- **The website's code blocks are Expressive Code, on Shiki**, which reads
  TextMate grammars only (`starlight({ expressiveCode: { shiki: { langs } } })`,
  typed in @astrojs/starlight 0.43.3).
- **GitHub (Linguist), Sublime Text and JetBrains** read TextMate grammars;
  Zed, Neovim, Helix and Emacs read tree-sitter. A language server reaches
  all of them except GitHub and the website.
- **Generators of both grammar kinds from one source** (Monogram,
  per-language scripts) are young; not worth depending on.
- **A TextMate grammar needs an Oniguruma engine** (JavaScript or Rust), so
  the CLI can't run it on a standard Mac, and `NSRegularExpression` (ICU)
  differs enough to colour some lines unlike VS Code. The CLI has the real
  parser, so it highlights from that, and the grammar is tested against it
  over a corpus.
- **`.wap` is unclaimed**: Linguist's `languages.yml` has no `.wap`
  extension and no VS Code language extension claims it (checked
  2026-12-13), so the extension, and later Linguist, can take it.

## Decisions

Callum's, 2026-12-13: highlighting goes ahead; the CLI colours statements
with the Swift highlighter; `wrappa lsp` is built in this plan; the docs'
fence label stays `dockerfile` (the Wrapp plan's Q9).

Defaults taken in writing this plan (Claude's, 2026-12-13; say if any is wrong):

| # | Question | Default | Why |
| --- | --- | --- | --- |
| H2 | The fence label in `docs/` | **`dockerfile`** (Callum, the Wrapp plan's Q9); the website maps it with `shiki.langAlias: { dockerfile: 'wrapp' }`. Renamed to `wrapp` once Linguist knows the language. `DocExampleTests` keeps reading `dockerfile` blocks. | GitHub keeps its Dockerfile highlighting of the docs, and so does Markdown in VS Code (which a rename would lose without an injection grammar); the site shows no label. No doc holds a real Dockerfile block (every one must parse), so the alias colours nothing wrongly. |
| H3 | Where the grammar and extension live | **`editors/`**: `editors/grammar/`, `editors/vscode/`, one `package.json` and lock for both; `node_modules` ignored. A row in AGENTS.md's table; commit scopes `editors` (grammar, extension) and `lsp` (the server). | Neither Swift package nor the website owns them. |
| H4 | The grammar's source and form | **YAML** (`wrapp.tmLanguage.yaml`) **compiled to JSON** (`wrapp.tmLanguage.json`) by Node in `Scripts/rebuild-grammar`, **the JSON checked in**; `Scripts/check-grammar` fails when it's stale. | Regexes in JSON need every `\` doubled; checked in like the launcher, so the Swift tests and the website read it with no build step. |
| H5 | Scope name, language and files | **`source.wrapp`**, language id `wrapp`, shown as "Wrapp"; files ending **`.wap`** (`extensions: [".wap"]`), no file names. A file of another extension is Wrapp only when the person picks the language for it, and the server's full lint then warns `not-a-wap-file`, as `wrappa lint` would. | The Wrapp plan's D2 and Q2. |
| H6 | A raw command's shell, in the grammar | **A small shell subset written in the grammar** (quoted strings, `$VAR`, `$(…)` on one line, operators, a line-of-its-own comment), confined to the command's lines, **not** `include: source.shell`. | An embedded shell grammar's multi-line rules (a heredoc, an unclosed quote, `case`) swallow every line of the file after them; `${…}` inside the shell's strings would need injections; `START … AS name` needs the region to end before an unquoted `AS`. Shiki's own `dockerfile` grammar doesn't embed a shell either. |
| H7 | Indentation rules | **None** in the language configuration: comments, brackets and auto-closing quotes only. | Whether a line opens a body depends on its form and context (`SIGNAL x` does, `SIGNAL x ON …` doesn't; `ON` in a `SIGNAL` doesn't; `REPEAT` closes with `UNTIL`). Formatting through the server (`fmt`) indents correctly instead. |
| H8 | The highlighter's place | **`WrappaPlanner`** (it needs the signatures), public in **`Wrappa`**: `Wrappa.highlight(_ text: String, as: .file \| .statement) -> [HighlightSpan]`, a span a range and its TextMate scope name. `.statement` reads one statement's `written` out of context: continuation lines already joined, a block's first line alone with no body or `END` (not an error here), or its keyword alone where its file's text wasn't to hand, and a code instruction's step's generated line. `.file` reads a whole `.wap` file, with its own `REGISTER INSTRUCTION` signatures. Text that doesn't parse is highlighted as far as it does. | The CLI links `Wrappa` alone; a caller (Second Chance) can show a `.wap` file coloured the same way. Public additions, so docs/swift-api.md and DocC (100% coverage for them). |
| H9 | What `tty` colours | **Every statement's `written`**, wherever the view shows it: a running step's or `MOUNT`'s line (`=> #5 [game 3/7] RUN ./x.sh`), and the lines left above the view, a finished step's and an instant statement's (`=> #- [game -/7] IF ${input.edition} == "standard"  taken`). **Not** the label (`#5 [game 3/7]`), what was decided or came to (`taken`, a `result`), the outcome, the time, or a step's output lines. From `written`, not `planned`: it's the statement as written, `${…}` intact. Only with `--progress tty` (and `auto` in a terminal), never `plain` or `json`; **off when `NO_COLOR` is set** or `TERM=dumb`. The terminal's 16 ANSI colours. | `plain` is for logs and pipes. The view's parts are separate fields of the event, so only `written` is parsed. |
| H10 | The grammar's tests | **Assertion files** (`vscode-tmgrammar-test`) for hand-written cases, each citing its section; **an agreement run** (Node, on `vscode-textmate` and `vscode-oniguruma`) checking the grammar's scopes against the Swift highlighter's spans over a corpus; **a Swift agreement test** of its keyword lists against the signatures. | |
| H11 | The corpus | **Every `dockerfile` block in `docs/`** (not the frozen plans), **`Modules/*/*.wap`**, `Tests/LauncherGUI/**/*.wap`, and **a fixed sample of ~100 fixtures' `*.wap`** (`error-*` cases excluded, as they're broken on purpose). | 1,100+ fixtures is slow for little more coverage. |
| H12 | CI | **A second job in `check.yml` on `ubuntu-latest`** running `Scripts/check-grammar` (Node only; the Swift spans are checked in, H13). | `Scripts/check` stays free of Node. |
| H13 | How the Node run gets the Swift spans | **A Swift test writes them** to `editors/grammar/tests/expected-spans.json`, checked in, failing when stale (`WRAPPA_UPDATE_SPANS=1` rewrites it, wrapped by `Scripts/rebuild-grammar`). | The Node job needs no Swift build. |
| H14 | The extension's release | **A `.vsix` from `Scripts/package-vscode-extension`** (`@vscode/vsce package --skip-license`, a placeholder `publisher`, the client bundled with esbuild), attached to wrappa's GitHub release once the release workflow exists. **Publishing to the Marketplace and Open VSX, and a LICENSE file, are later decisions.** Icon: a PNG exported from `assets/GenericWrappIcon.icon`, checked in. | vsce needs a publisher even for a local package, and asks interactively without a LICENSE. |
| H15 | GitHub | **`.gitattributes`**: `*.wap linguist-language=Dockerfile linguist-detectable=false`, until Linguist takes Wrapp as a language of its own (it wants it used in a couple of hundred repositories; `.wap` is free there). | Dockerfile highlighting on GitHub, without the fixtures filling the language bar. |
| L1 | What the server does | **Text sync (full), semantic tokens (full), diagnostics, formatting.** Hover, completion, go-to-definition, document symbols, code actions: later. | The smallest server that replaces what the grammar can't do and shows `lint` as you type. |
| L2 | When it checks | **On every change** (debounced ~200 ms): the syntax's problems, in-process, no handlers. **On open and save** (debounced, the previous run cancelled): a full `lint` of the document's file, as `wrappa lint <file>` does, which plans the target and may ask the file's handlers. Diagnostics from both, the full lint's replacing the syntax ones when it ends. | `lint` plans and may start handler programs: too slow and too much to run on each keystroke. |
| L3 | Untrusted folders | **`wrappa lsp --syntax-only`**: highlighting and the syntax's problems only; **no full `lint` and no formatting**, as both ask the file's code instructions (`format` reads their signatures: docs/swift-api.md § "Checking and planning"), so no program a `.wap` file names is run. The extension passes it in a workspace VS Code doesn't trust (`capabilities.untrustedWorkspaces: { supported: "limited" }`). The highlighter never runs a program in either mode: it reads only the text, and a code instruction's line is words (a code instruction has no raw rest or body: docs/wrapp/syntax.md § "What a signature tells the parser"). | Opening someone's `.wap` file mustn't run its programs (docs/goals-and-principles.md, principle 2). |
| L4 | Linting unsaved text | **`BuildRequest.text`**: the file's text in place of what's on disk, its path still `file` (for `USE` paths, locations and `not-a-wap-file`), as `format(_:file:access:)` already takes text. | The editor's buffer is what's checked. A public addition. |
| L5 | A problem's range | **From its `SourceLocation` to the end of the word there** (the highlighter's span that starts at it), or to the line's end when none does. | Problems have a start, not a range; LSP needs a range. |
| L6 | Where the server lives | **The `cli/` package**: a target `WrappaLanguageServer` (a library, for tests) on `Wrappa`'s public API, and `wrappa lsp` in the CLI. **JSON-RPC and the LSP messages it uses hand-written** (Content-Length framing, a dozen `Codable` types), no new dependency. | A caller of the library has no use for it. The messages used are few; a dependency (sourcekit-lsp's protocol package) would be larger than they are. |
| L7 | The extension finding `wrappa` | **A setting `wrappa.path`**, else `wrappa` on the `PATH`; without one, the grammar alone, and a message once saying how to install wrappa. **`vscode-languageclient`** starts it over stdio. | The CLI comes from Homebrew or a download (the releasing plan). |
| L8 | Semantic tokens' types | **LSP's standard types**, mapped from the TextMate scope names (`keyword`, `namespace`, `variable`, `parameter`, `string`, `number`, `operator`, `comment`, `type`, `property`), with modifiers `declaration` (an `AS` name) and `defaultLibrary` (wrappa's own namespaces). The table goes in docs/language-support.md. | Every theme colours the standard types. |
| L9 | A module's file, opened alone | **Linted as `wrappa lint` lints it** (every command takes one file, the Wrapp plan's D4), with no special case. Step 5 checks what `lint` reports for `Modules/wine/wine.wap` and a fixture module given alone; if it reports problems that only exist because nothing `USE`s it (a `PARAM` with no value, no default build), that's a `lint` question for the spec, raised then, not worked around in the server. | The server shows what the CLI would; a difference would confuse more than a false problem. |

## What's highlighted

TextMate scope names (always called that in the docs, as "scope" is a
glossary term of wrappa's own), shared by the grammar and the Swift
highlighter; the server sends their semantic-token types (L8):

| What | TextMate scope name | Notes |
| --- | --- | --- |
| A statement's instruction (its keyword) | `keyword.other.instruction.wrapp` | The first word of a **statement** (a node, to the parser), not of every line: a continued line (` \`) and a line inside an open bracket have none. Case-insensitive. Core multi-word keywords (`ELSE IF`, `ON BUILD END`, `ON CONDITION`, `REGISTER INSTRUCTION`, `STATE CHANGE`, …) matched before `END`. `RETURN [--kind=…] <node>`: the node's keyword follows `RETURN` and its options. |
| A module's prefix | `entity.name.namespace.wrapp` | `WINE::` in `WINE::PREFIX`, `wine::` in `wine::const.bin` |
| `END`, `ELSE`, `ELSE IF`, `UNTIL` | `keyword.control.wrapp` | `ELSE IF` and `UNTIL` take an expression |
| `AS` and its name; `=` alone | `keyword.other.as.wrapp`, `entity.name.variable.wrapp`; `keyword.operator.assignment.wrapp` | `=` only with a space each side |
| An option | `variable.parameter.option.wrapp` | `--name`, its `=`; a `[`/`{` value is an expression |
| A quoted word, `""` in it | `string.quoted.double.wrapp`, `constant.character.escape.wrapp` | Ends at the line's end if unclosed; `\` is ordinary |
| `${…}`, `$$` | `meta.interpolation.wrapp` with `punctuation.section.interpolation.begin/end`; `constant.character.escape.wrapp` | Ends at the line's end if unclosed |
| A lone `$` outside a raw command | `invalid.illegal.wrapp` | An error (docs/wrapp/syntax.md § "Words and quoting") |
| An expression | `constant.numeric`, `constant.language` (`true`/`false`/`null`, any case), `keyword.operator` (`==`, `AND`, `OR`, `NOT`, `IN`, `HAS`, …), `variable.language` (`const.`, `state.`, `input.`, `param.`, …), `support.type.property-name` (object keys) | After `=`, and the rests of `IF`, `ELSE IF`, `WHILE`, `UNTIL`, `ON CONDITION`, and `FOR <name> IN`'s list; continues across lines while a bracket is open |
| A raw command (`RUN`, `START`) | `meta.embedded.shell.wrapp`, with the shell subset (H6) | Leading options first; `${…}` still Wrapp's (in the shell's quotes too); `$${` and `$$` escapes; `#` a comment only on a line of its own; ends before `START`'s unquoted trailing `AS <name>` |
| A program's arguments (`LAUNCH <program> …`) | plain words | From the program on, no options, ` = ` or `AS` (`RestKind.arguments`) |
| A comment | `comment.line.number-sign.wrapp` | At the start of a word, outside quotes |
| ` \` at a line's end | `constant.character.escape.line-continuation.wrapp` | After a space or tab only |

**The grammar's known limits** (in docs/language-support.md; the Swift
highlighter, and so the server, reads each statement in its context, as the
parser does; its one limit is a custom instruction a module brings in
`DIRECTLY` named like another context's): a custom instruction named like a
core instruction of another context (a custom `RUN` at the top level, a
custom `TRY` in a stage) is highlighted as the core one, its rest read as
the core one's (a command, an expression); connecting words
other than the core's (`FROM`, `MATCHES`, `IN`, `DIRECTLY`, …) are words; the
shell is a subset (H6); no indentation (H7).

## Decided without Callum (while implementing)

Claude's, 2026-12-16; also in `.local/autonomous-run-log.md`:

1. **The doc is `docs/language-support.md`**, not `editor-support.md`: the
   glossary's "Editor" is `EDIT`'s handler. Prose says "code editor"; the
   `editors/` directory and the `editors` scope stay.
2. **No "file's own instruction with a raw command" limit**: only core `RUN`
   and `START` take a raw command (`Signature.takesRawCommand`, the slot role
   `.rawCommand`); a code instruction or block instruction never does.
3. **The highlighter reads a file as `Formatter` and `Program` do**: parse,
   `CustomInstruction.registered(in:)` plus `Signatures.sharingKeywords`,
   reparse with `Signatures(custom:)`. It never reads a module or runs a
   handler, so it's static. Its one limit: a custom instruction a module
   brings in `DIRECTLY`, named like another context's instruction.
4. **No row for a stage's name or `FROM`'s base**: they're arguments, and no
   signature names them. Of a signature's words, only `AS` and its name are
   coloured.
5. **Spans**: `HighlightSpan { line, column, length, scope }` (1-based,
   characters), single-line and flat, which suits semantic tokens;
   `HighlightScope`'s raw value is the TextMate scope name. `invalid` and the
   shell command's text are sent as no token.
6. **The server's full lint**: no inputs, the default build, the workspace's
   folders as allowed paths, the buffer as `BuildRequest.text` (the
   top-level file's only). `NO_COLOR` counts when set and non-empty.
7. **The doc is in the Guide topic**, a sidebar group of its own, in
   `sync-docs.mjs`'s `published` and documentation-tooling.md's list.
8. **`Wrappa.lintSyntax(_:file:)` is public**: the server's syntax check is
   the parser's problems as `lint` reports them, with no planning.
9. **`HighlightScope.valueNamespace`** (`variable.language.wrapp`) names
   `const`, `state`, `input`, … before their `.`.
10. **`editors/` is one npm workspace**: the grammar's packages at its root,
    the extension a workspace (`vscode/`), one lockfile.
11. **A raw command's options are a region of their own** in the grammar, on
    any of its continued lines, each option's value a word (quoted parts,
    `${…}`) or an expression in brackets, so the grammar agrees with every
    span of the corpus (4063 in 289 cases).
12. **The client starts `wrappa lsp` without naming a transport**:
    `vscode-languageclient` adds `--stdio` when it's named, which `wrappa lsp`
    doesn't take. Found checking the extension by hand.
13. **The language server refuses a second `initialize`** (-32600) and drops
    notifications before `initialize` and after `shutdown`, as the LSP spec
    says; `DocumentLines` splits on scalars, so CRLF files are lines as the
    parser reads them. From the code review.
14. **Messages are handled one at a time**, a slow `formatting` holding later
    ones: kept, as `wrappa fmt` is quick and ordering is simpler. From the
    code review; not changed.
15. **`Scripts/build-api-docs` gives a re-exported symbol its own module's
    doc comment**: the symbol graph left them out, so the new public
    highlighting types dropped `Wrappa`'s coverage below 30%. With them,
    it's 65%, its new threshold.
16. **The CI job installs zsh** on `ubuntu-latest`, as the scripts are zsh's.

### Found while implementing, for Callum

- **L9: `wrappa lint` of an ordinary module alone fails** ("the top level
  has no steps to build: give a --target, one of its stages") only because
  nothing `USE`s it, so the language server shows that problem on every
  module file. A lint/spec question, not worked around.
- **There's no LICENSE**: `vsce` packages with `--skip-license`; publishing
  the extension is Callum's call (H14).

## Steps

1. **Docs first.**
   - New `docs/language-support.md`, a Guide page (so "statement" and
     "instruction", never "node": AGENTS.md's terms bullet): what's highlighted, the TextMate scope
     names and semantic-token types (for theme authors), the grammar's known
     limits, the VS Code extension (installing its `.vsix`, `.wap` files,
     `wrappa.path`, untrusted folders), the website, GitHub, other editors
     (the TextMate grammar, or `wrappa lsp` for any LSP client), and the
     language server: what it does (L1), when it checks (L2), `--syntax-only`
     (L3), that highlighting never runs a file's programs, and that a module
     opened alone is linted as `wrappa lint` lints it (L9). Published: added
     to `published` in `website/scripts/sync-docs.mjs` and a Guide group of
     `website/astro.config.mjs`'s sidebar.
   - `docs/cli.md`: `## wrappa lsp` (stdio, `--syntax-only`, exit codes),
     pointing at language-support.md; § "Progress": what `tty` colours,
     `NO_COLOR`.
   - `docs/swift-api.md`: `Wrappa.highlight`, `HighlightSpan`,
     `BuildRequest.text`.
   - `docs/implementation-notes.md`: the research above, dated, agreed,
     replacing the tree-sitter idea; the server's shape (L6).
   - `docs/documentation-tooling.md` § "Keeping it current": the grammar's
     checks; the site's alias.
   - `docs/glossary.md`: no new terms expected; "semantic token" and
     "TextMate scope name" if the doc's use needs them.
   - AGENTS.md: the docs row, the `editors/` row, `WrappaLanguageServer` in
     the `cli/` row, `WrappaPlanner`'s highlighter in the targets row, the
     three new scripts, the `editors` and `lsp` commit scopes.
2. **The Swift highlighter** (`Sources/WrappaPlanner/Highlighting/`): spans
   from the syntax tree's locations, with ends computed from each word's,
   option's and expression's text, and an expression's tokens from the
   expression lexer (`Sources/WrappaSyntax/Expressions.swift`); a file's own
   instruction signatures for `.file`; `Wrappa.highlight` over it. It reads
   a file through `Parser.parse` with the planner's context-aware
   signatures, so a custom instruction named like another context's is
   highlighted by its own signature. Tests in `WrappaPlannerTests`, one per
   row of the table and one for such a custom instruction, citing
   docs/language-support.md and docs/wrapp/syntax.md, and for `.statement`
   the shapes `written` takes (docs/wrapp/states-and-signals.md, as the
   statement-events plan writes it): a block's first line with no `END`, a
   keyword alone, continuation lines joined, a code instruction's generated
   line.
3. **`BuildRequest.text`** (L4), with tests that `lint` reads it in place of
   what's on disk, still resolves `USE` paths from the file's folder, and
   still warns `not-a-wap-file` by the file's path.
4. **Coloured `tty` lines** (`cli/Sources/wrappa/TTYProgress.swift`, as the
   statement-events plan leaves it): the view keeps each line's label,
   `written` and suffix (decision, outcome, time) apart, highlights
   `written` alone (H9), cuts to the width by visible characters (`cut`
   counts characters, which escapes would break), then colours; `NO_COLOR`
   and `TERM=dumb` turn it off. Tests in the `cli/` package's `wrappaTests`:
   a running step, a finished step, an instant statement with its decision,
   a `MOUNT`, a cut through a coloured span, and no escapes with `NO_COLOR`.
5. **The language server** (`cli/Sources/WrappaLanguageServer/`, L6):
   framing, `initialize`/`initialized`/`shutdown`/`exit`, full text sync,
   `textDocument/semanticTokens/full` (L8), `textDocument/publishDiagnostics`
   (L2, L5), `textDocument/formatting` (`format`'s text as one edit, the
   document's path as `file`; a file that doesn't parse gives no edit, its
   problems already shown), `--syntax-only` (L3: no full lint, formatting
   not offered); `wrappa lsp` in the CLI. Tests
   (`cli/Tests/WrappaLanguageServerTests/`), driving the server in-process
   with framed messages: each request's answer, diagnostics after a change
   and after a save, a full lint cancelled by a newer save, `not-a-wap-file`
   for a document whose path doesn't end `.wap`, no handler run with
   `--syntax-only` by highlighting, checking or a formatting request (a
   fixture whose handler records being started), a malformed message
   answered with an error and not ending the server, and L9's check of a
   module opened alone.
6. **The grammar** (`editors/grammar/`): the YAML, `Scripts/rebuild-grammar`
   writing the JSON (and the spans, H13), the language configuration
   (comments, brackets, auto-closing quotes; H7).
7. **Its tests.**
   - `editors/grammar/tests/*.wap`: assertion cases
     (`# SYNTAX TEST "source.wrapp"`), one per row of the table and per known
     limit, each citing its section; `Tests/PackageTests/CitationTests.swift`'s
     `citingFiles()` extended to `editors/`.
   - `Tests/WrappaPlannerTests/HighlightSpansTests.swift`: writes or checks
     `expected-spans.json` over the corpus (H11, H13).
   - `Tests/WrappaPlannerTests/GrammarAgreementTests.swift`
     (`@testable import WrappaPlanner`, as `SpecAgreementTests` does; the
     JSON read through `Repo.root`): its raw, expression and arguments
     keyword lists are exactly the core instructions' forms with that rest,
     in any context,
     every form of every keyword walked (`LAUNCH`, `SIGNAL`, `REGISTER` have
     several), closing lines' rests and `RETURN`'s shape included; every core
     multi-word keyword is in its list.
   - `Scripts/check-grammar` (zsh, Node): `npm ci` in `editors/`, the JSON's
     staleness, the assertion tests, and the agreement run: every corpus file
     tokenised without error, the grammar's scope at each span's start
     matching the Swift highlighter's (the shell subset's own scopes not
     compared).
8. **The website**: `astro.config.mjs` passes the JSON in
   `expressiveCode.shiki.langs` and `langAlias: { dockerfile: 'wrapp' }`;
   `Scripts/build-website` fails when the Astro build's log has Expressive
   Code's "Error while highlighting".
9. **The VS Code extension** (`editors/vscode/`): `package.json`
   (`contributes.languages`: id `wrapp`, alias "Wrapp", `extensions:
   [".wap"]`; `contributes.grammars`; the `wrappa.path` setting;
   `untrustedWorkspaces`), the language configuration, the client
   (TypeScript, `vscode-languageclient`, L7) bundled with esbuild, a README,
   the PNG icon; `Scripts/package-vscode-extension` builds the `.vsix` and
   type-checks the client (also run by `Scripts/check-grammar`). Checked by
   hand in a Screen Slots login, with screenshots: a fixture's `app.wap`
   open, with the server (semantic colours, a lint problem shown,
   formatting), without `wrappa` (the grammar alone, the message), and in an
   untrusted folder.
10. **CI and GitHub**: `check.yml`'s second job (H12); `.gitattributes`
    (H15).
11. **Close**: this plan moved to `docs/historical-plans/`; then
    `git grep -i wrappfile` still finds only `docs/historical-plans/`.

## Not in this plan

- Colouring `wrappa plan`'s text output, which shows statements as written
  too: the same highlighter would do it, later.
- Hover, completion, go-to-definition, document symbols, code actions (L1).
- A tree-sitter grammar (Zed, Neovim, Helix), which `wrappa lsp` covers for
  diagnostics and semantic tokens where the editor supports them.
- Renaming the docs' fences to `wrapp` (H2), and a Markdown injection
  grammar for the extension, which a rename would need.
- Publishing the extension, and a LICENSE (H14); submitting Wrapp to
  Linguist (H15).
