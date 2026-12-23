# Language tools

For people working on wrappa: how the editors' support (highlighting) is built from one
grammar.

## Highlighting

Wrapp is coloured in editors, on the website and on GitHub, each of which reads a different
kind of grammar. The spec is [language-support.md](../language-support.md); the plan that
designed it is
[historical-plans/2026-12-13-syntax-highlighting.md](../historical-plans/2026-12-13-syntax-highlighting.md).

What colours Wrapp where:

- **VS Code highlights with TextMate grammars.** Its tree-sitter mode is
  experimental and for its own languages. An extension colours exactly by
  semantic tokens, which a language server gives. VS Code takes one
  provider of them for each language.
- **The website's code blocks are Expressive Code, on Shiki**, which reads
  TextMate grammars only.
- **GitHub (Linguist), Sublime Text and JetBrains' IDEs** read TextMate
  grammars, and Zed, Neovim, Helix and Emacs read tree-sitter. A language
  server reaches all of them except GitHub and the website.
- **Tools that generate both kinds of grammar from one source** (Monogram,
  or a language's own scripts) are young, and not worth depending on.
- **A TextMate grammar needs Oniguruma** (in JavaScript or Rust) to run as
  editors run it. `NSRegularExpression` (ICU) differs enough to colour some
  lines differently. So wrappa colours from its parser, and the grammar is
  tested against it.

So there are three sources, checked against each other:

- **A highlighter in Swift** (`WrappaPlanner`'s `Highlighting/`), public as
  `Wrappa.highlight`. It parses as `fmt` does, by the core signatures and
  the file's own `REGISTER INSTRUCTION` blocks. Then it reads each part's span
  from the tree's locations and the expression lexer's tokens. It's the
  reference. `Tests/WrappaPlannerTests/HighlightSpansTests.swift` checks its
  spans over a corpus (the docs' examples, the core modules, a sample of
  fixtures) against `editors/grammar/tests/expected-spans.json`, which
  `Scripts/rebuild-grammar` writes. `GrammarAgreementTests` checks the
  grammar's keyword lists against the signatures.
- **The TextMate grammar** (`editors/grammar/`), written in YAML and
  compiled to JSON, checked in. `Scripts/check-grammar` (Node, a CI job of
  its own) runs its assertion files. It also compares the grammar's scopes
  with the spans, using `vscode-textmate` and `vscode-oniguruma`.
- **The language server** (`cli/Sources/WrappaLanguageServer/`, a library
  `wrappa lsp` runs). Its JSON-RPC and the few LSP messages it uses are
  written by hand, with no dependency: sourcekit-lsp's protocol package is
  larger than they are. It has full text sync and semantic tokens from the
  highlighter. It reports the syntax's problems on each change, and runs a
  full `lint` on open and save with the buffer as `BuildRequest.text`. It
  formats a document with the Swift API's `format`, as `wrappa fmt` does.
