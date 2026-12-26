# Writing wrappa's docs

How to write and change the pages in `docs/`, the README and the DocC articles.
This page is for people working on wrappa, and isn't published.
[documentation-tooling.md](documentation-tooling.md) covers the tools, which
pages are published and the checks that keep them current.

## The two layers

| | Guide (`docs/guide/`) | Reference (the other published pages) |
| --- | --- | --- |
| Reader | Someone new to wrappa, maybe new to Docker too | Someone looking up an exact rule |
| Kinds of page | Tutorials, how-tos, concepts, troubleshooting | Reference |
| Voice | "you" | Plain third person |
| Says | Less than the Reference, and links to it | Every public contract: it's the spec for them |
| Tests cite it | Never | Yes |

- **The Reference specifies public contracts**: the language, what a built
  app does, the formats other programs read, the CLI, the Swift API and the
  check ids (AGENTS.md § "Docs and code"). How wrappa does something
  internally isn't spec: the code is the truth for it, and it's explained,
  where that helps, in a contributor page ([internals/](internals/)) or a code comment.
- **A rule is stated in the Reference first.** A Guide page never states one the
  Reference doesn't. When you find one, add it to the Reference.
- **Each page is one kind** ([Diátaxis](https://diataxis.fr)): a tutorial teaches
  by doing, a how-to reaches one goal, a concept page explains, a Reference page
  describes. Link to another kind of page rather than mixing it in.
- **The extension tutorial** ([extensions/first-handler.md](extensions/first-handler.md))
  is a Guide-kind page in the Creating Modules & Extensions topic. Its rules
  are the Guide's.
- **The Architecture topic's pages** (architecture.md, goals-and-principles.md,
  internals/, testing.md, documentation-tooling.md) are for people working on
  wrappa. They're published but aren't the spec: they explain how it's built,
  and code may cite them for why.

## What must not break

- **Reference headings stay as they are**, backticks included. Tests and code
  cite them (`docs/<file>.md § "<heading>"`), and `CitationTests` fails when a
  citation stops resolving. To restructure a section, change what's inside it.
  Before renaming a heading, find every citation of it and change them in the
  same commit.
- **Pages render on GitHub and on the site.** Use plain Markdown and HTML, never
  MDX components. Collapse with `<details>` and `<summary>`, one level deep.
- **Every `wrapp` block parses** (`DocExampleTests`). A synopsis that isn't a
  `.wap` file is fenced as `text`. A DocC article fences an example as
  `dockerfile`, as DocC refuses a language it doesn't know.
- **The spec reads as if it was always so** (AGENTS.md § "Docs and code"):
  no "now", "no longer" or "was changed to".
- **Each module wrappa ships** (a core module, such as `wine`) has a page of its own in
  `docs/modules/`, named after it; what's true of every module stays in
  `docs/modules/overview.md`.
- **A new page** gets a row in [README.md](README.md)'s docs table, a place in
  [documentation-tooling.md § "Single sources"](documentation-tooling.md#single-sources),
  and, if it's published, an entry in `website/scripts/sync-docs.mjs` and
  `website/astro.config.mjs`.

## Kept out of published pages

`Scripts/check-docs` fails on the first four of these:

- "(clarified …)" markers, and names or dates of who decided what;
- comparisons with Second Chance, whose history is in `.local/second-chance/`;
- paths in someone's own home folder (`/Users/<name>/…`, `~/repos/…`); an
  example uses `/Users/you`, `/Users/me` or `/Users/someone`;
- invented or commercial titles in examples (see [Examples](#examples));
- milestone status and test-run dates.

`Scripts/check-docs` also fails on a decision's status left in a published page
("Agreed.", "Idea.", "Leaning") or a person's name. How something is built goes
in a contributor page ([internals/](internals/), [testing.md](testing.md)), as
it is, with no dates; an idea not yet decided goes in [ideas.md](ideas.md),
which isn't published.

## Sentences

- **One idea per sentence.** Guide pages average 20 words or fewer, with none over
  35. Reference pages average 25 or fewer, with none over 50 outside tables.
  `Scripts/check-docs` warns on a sentence over the limit.
- **Subject and verb first.** A condition comes before the rule it governs, and
  the common case before the exception.
- **Name the noun.** Write "the stage that copies from it", not "the one adding
  from it". Don't stack explanations of a noun in commas before the sentence goes
  on: split them into sentences.
- **"except", not "but"**, for an exception.
- **The everyday answer first.** If most readers' question is answered in the
  seventh bullet, move it up.

## Words

- **wrappa** is the tool and library, **Wrapp** the language, a **`.wap` file**
  the file, and the **app** what's built.
- **An instruction is a kind, a statement one use of it**: `RUN` is an
  instruction, and the `RUN …` on line 3 is a statement. A statement isn't a
  "line", as it can span several.
- **"Node"** is said only in the Architecture topic's pages and the plan's format page, which
  links it to [its definition](architecture.md#node).
- **"Context" says whose it is.** A **body context** is the language's: which
  instructions a body takes, and when its values are known. An **extension
  request context** is what a request tells a handler about the place it's
  asked about; a page about extensions says "request context". A page's first
  mention uses the whole term. After it, "context" alone is fine where it's
  plain whose it is ("a launch's context", "the request's context"). Where both
  appear together, neither is shortened to "context".
- **Glossary links:** in the Reference, link a term's first use in each section
  (`[trigger](glossary.md#trigger)`), never several in one sentence. In the
  Guide, link a term only where the page hasn't explained it.
- **Bold** marks the one fact per section a reader must not miss, such as `RUN`
  having no network. It isn't a label for every bullet.

## Callouts

Three things always take the same form:

- **A limit** is a "Not yet supported" callout:
  `> **Not yet supported:** a custom instruction returning a value.`
- **A Docker comparison** is a "Familiar with Docker?" callout, only where it helps.
- **A check id** goes in the section's "Errors" table, not mid-sentence. The
  table lists check ids only. A `WrappaError` code such as `step-failed` is
  described in [swift-api.md](swift-api.md), and named in prose where it helps.

## A Reference section's shape

Every instruction, and with small changes every Reference section, follows this
order:

1. One or two sentences: what it does, in everyday words.
2. The synopsis, fenced as `text`, as the section's first block.
3. Examples, the simplest common use first, each line commented with what it
   does or gives.
4. An options table, one line per option.
5. **Good to know**: defaults that would surprise someone, never collapsed.
6. A "Familiar with Docker?" callout, if one applies.
7. `<details><summary>Full rules: …</summary>`: the precise rules.
8. `<details><summary>Errors</summary>`: a `| Check id | When |` table, each id
   one that [check-ids.md](check-ids.md) gives a section of its own.

A summary says what's inside ("Full rules: sources, destinations and
checksums"), never "More" or "Details". A heading inside `<details>` keeps its
anchor, so citations of it still resolve.

## Examples

- **Every Reference section has an example, and every Guide page a complete one.**
- **The simplest common use comes first.** A core page's first example uses no
  module; a Wine example comes after a neutral one.
- **Real programs only**, the gallery's (`examples/`): Stay Awake (a script),
  ScummVM with Beneath a Steel Sky, DOSBox Staging, PuTTY, Notepad++ and OpenTTD.
  Never an invented program, nor a commercial title. A placeholder for the
  reader's own program says so.
- **Show results.** A comment says what a statement gives
  (`# "b", built with --target=s`). A CLI example shows its real output. Each
  concept page shows one mistake and the error it gives.

`DocExampleTests` reads these markers, each an HTML comment on the line before
a block:

| Marker | The block |
| --- | --- |
| `<!-- lint-clean -->` | Is a whole `.wap` file that lints clean alone |
| `<!-- expect: <check-id> -->` | Is a whole `.wap` file that `lint` reports that check in; it isn't parsed alone |
| `<!-- example: <path> -->` | Equals that file of the repository |
| `<!-- quick-start -->` | In [swift-api.md](swift-api.md) only: equals `Tests/WrappaTests/QuickStart.swift`, which a test runs |

A marked block is linted alone, as `app.wap` in an empty folder, with the core
modules, no inputs, no allowed paths and no `--target`. So a block that adds a
file from the Mac can't be `lint-clean`. Check a block with `./wrappa lint` on a
file holding it before marking it.

## Diagrams

Draw a diagram where a picture teaches more than prose: a sequence of steps between
parts, what nests in what, or how a value moves. Don't draw one to decorate a page, or
to repeat a list or a table beside it.

- **Mermaid only**, in a ```` ```mermaid ```` block. GitHub draws it, and the site
  draws it in the page's light or dark theme. DocC doesn't, so a DocC article links
  to the page with the diagram instead.
- **Small trees and file layouts stay `text`**: a folder tree reads better as text.
- **Label edges and nodes in the page's words**: a diagram uses the terms its page
  does, never the code's names unless the page is about them.
- **A generated diagram isn't edited by hand.** docs/architecture.md's target
  diagram is drawn from `Package.swift` (`Scripts/regenerate architecture`).
- `Scripts/build-website` parses every block (`website/scripts/check-mermaid.mjs`),
  so a diagram that doesn't parse fails the build.

## Before you commit

1. Read the page as its reader would. Would a beginner on a Guide page meet a
   word they haven't been given?
2. Read it again for padding: a sentence that repeats the paragraph, a staged
   opener, a list of three where two would do.
3. Run `swift test --filter 'CitationTests|DocExampleTests'` after changing a
   heading or an example, and `Scripts/check-docs`.
4. Run `Scripts/rebuild-grammar` last, as its spans name each block's line.
5. Commit as `docs: …` or `docs(<scope>): …` (AGENTS.md § "Commits").
