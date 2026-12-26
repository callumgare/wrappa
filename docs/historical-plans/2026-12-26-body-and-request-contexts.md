# "Context" becomes "body context" and "extension request context"

Status: implemented 2026-12-26.

Asked by Callum, 2026-12-26. "Context" named two concepts: the language's (a kind of
body: which instructions it takes, and when its values must be known) and the extension
protocol's (what a request tells a handler about the place it's asked about). Each gets
a name of its own.

## The names

| Concept | In full | Shortened |
| --- | --- | --- |
| The language's | **body context** (glossary heading, a page's first mention) | "context" where it's plain whose: "the body's context", "a launch's context" |
| The protocol's | **extension request context** (glossary heading, pages not about extensions) | **request context** on a page about extensions; "the request's context", or `context`, of one request |

Where both appear together, neither is shortened to "context": "body context", with
"request context" on a page about extensions and "extension request context" elsewhere.
The rule goes in `docs/writing-docs.md` § "Words".

## What doesn't change

- The protocol's JSON key `context`, so `wrappa-extension/1` stands.
- The plan's `registers.context` key (`wrappa-plan/1`).
- The check ids `wrong-context` and `name-of-another-context`.
- Error messages: none says "context" in either sense.
- The kit's public `RequestContext`, which already has the new name.
- Other meanings: Docker's build context, the shell contexts of a raw command,
  `StepContext` and Core Animation's.
- Historical plans, which are frozen.

## Steps

1. Docs: the glossary (`### Body context`, a new `### Extension request context`, each
   linking to the other), blocks-and-scope.md's `## Contexts` → `## Body contexts`,
   instructions.md's `## Instructions of other contexts` → `## Instructions of other
   body contexts`, every link and first mention, the protocol's definition of `context`
   (with `used-in` defined by body contexts), `docs/README.md`'s rows, writing-docs.md.
2. Code: `ContextKind` → `BodyContext` (`Contexts.swift` → `BodyContexts.swift`), its
   comments, and every citation of the two headings, in `Sources/` and `Tests/`.
3. `Scripts/regenerate`, then every part of `Scripts/check`, `Scripts/check-grammar` and
   `Scripts/build-website`.

No behaviour changes, so no new tests: `CitationTests` and `DocLinkTests` cover the
headings and links, and the existing tests the rename.

## Found on the way

- `used-in`'s `build` also covers a build's end, and `launch` a launch's `ON` bodies, as
  the code has it: the docs left both out.
- "An extension can add a body context" isn't built: it's a "Not yet supported" callout,
  until the ui module's plan (its C1) builds it.
