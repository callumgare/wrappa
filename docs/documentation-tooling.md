# Documentation tooling

How wrappa's documentation is produced and kept current: the review of the
options and the decision. This covers the website's content, not contributor
docs under `docs/` (though some of those are also published; see
[Single sources](#single-sources)).

> **Status: decided, not implemented yet.** Versions were checked on 2026-11-10.

## What we need

1. **API reference for the Swift package**, generated from the source, for
   projects that integrate wrappa (Second Chance).
2. **System- and component-level docs for the package**: how a build flows from
   parse to plan to layers to export, what each module is for, and how to
   integrate wrappa into an app. This text is written by hand, but it should
   break visibly when the code it describes changes.
3. **CLI reference**, generated from the command definitions, so a new flag
   can't go undocumented.
4. **Language and concept docs**: the Wrappfile reference, the app runtime, the
   checks and the principles. These are for Wrappfile authors, who may never
   read Swift.
5. **One website** that holds all of these, with search.
6. **Automatic freshness**: CI fails when the docs and the code disagree, rather
   than relying on someone remembering.

## Options reviewed

### Swift API documentation

| Tool | Generates from source | Hand-written articles | Checks links to symbols | Output | Notes |
| --- | --- | --- | --- | --- | --- |
| **Swift-DocC** (via `swift-docc-plugin`) | ✓ `///` comments, symbol graphs | ✓ articles and tutorials in a `.docc` catalog beside the code | ✓ ``` ``Symbol`` ``` links are resolved at build time. `--warnings-as-errors` fails on a broken one. | Static site (`--transform-for-static-hosting`) or `.doccarchive` | Swift's official tool. Snippets (`Snippets/*.swift`) are compiled with the package, so examples can't rot. Multi-target "combined documentation" exists but is still experimental (`--enable-experimental-combined-documentation`, plugin 1.4+), and package-level landing pages were limited in it. Swift Package Index hosts it for free. |
| **Jazzy** | ✓ via SourceKitten | ✓ Markdown guides | Partial | Static HTML (Apple-docs look) | A Ruby toolchain. It predates DocC and is maintained mostly for Objective-C and mixed projects. It offers nothing DocC lacks for a pure Swift package. |
| **SourceDocs** and similar | ✓ to Markdown | ✗ | ✗ | Markdown files | Gives Markdown for any site generator, but is lightly maintained and loses DocC's link checking and article model. |
| Apple's `swift-doc` | — | — | — | — | Archived; listed only to rule it out. |

### CLI documentation

| Approach | Notes |
| --- | --- |
| **swift-argument-parser `generate-docc-reference` plugin** (1.6+) | Emits a DocC reference for the CLI. Currently produces one Markdown page for the whole tool, without per-command pages or `--help`'s option groups. That's being worked on (GSoC 2026, [argument-parser#752](https://github.com/apple/swift-argument-parser/issues/752)). Worth revisiting once per-command pages land. |
| **swift-argument-parser `generate-manual` plugin** | Emits `mdoc` man pages from the same definitions. Good for shipping with releases (`man wrappa-build`); not for the web. |
| **`--experimental-dump-help`** (built into every ArgumentParser tool) | Prints the whole command tree as JSON: commands, abstracts, discussions, arguments, options, defaults, aliases. A small renderer can turn that into any page layout. The JSON is marked experimental, so pin the ArgumentParser version and keep a snapshot test of the shape. |
| Hand-written | Goes out of date. Ruled out for the reference, but kept for narrative: the examples and exit codes in [cli.md](cli.md). |

### The website

| Option | Fit |
| --- | --- |
| **DocC alone** (everything as DocC articles) | One toolchain, all Swift. But DocC has no full-text search, and its navigation is shaped around symbols. Package-level landing pages in combined mode were still limited. Wrappfile authors would be reading docs dressed as Swift API. |
| **Astro Starlight** | Markdown-first documentation framework: sidebar from file layout, built-in full-text search (Pagefind), dark mode, versioning through plugins, and accessible output. Content is plain Markdown/MDX, so `docs/*.md` can be pulled in as-is. Needs Node in CI. |
| VitePress | Similar fit and lighter. Local search via MiniSearch. Slightly less structure for large reference sections. |
| MkDocs Material | Strong, but it's a Python toolchain, and the project has moved to maintenance in favour of a successor. Not a good time to adopt it. |
| Docusaurus | Capable but heavier (React) than this site needs. |
| Swift site generators (Ignite, Publish) | Keeps the repo Swift-only, but they lack documentation-site features (search, sidebar, versioning) that we'd have to build. |

## Decision

| Layer | Tool | Where its source lives |
| --- | --- | --- |
| Swift API reference | **DocC**, from `///` comments | the Swift sources |
| Package system/component docs | **DocC articles** in each library target's `.docc` catalog: *Architecture*, *The build pipeline*, *Integrating wrappa into an app*, *Writing an engine* (if Second Chance's engines come back) | `Sources/<Target>/<Target>.docc/` |
| CLI reference | **`wrappa --experimental-dump-help` → `Tools/gen-cli-docs`**, a small Swift executable that writes one Markdown page per command into the website at build time. Man pages from **`generate-manual`** for releases. | ArgumentParser definitions in `cli/` |
| Wrappfile reference, runtime, principles | **Hand-written Markdown** in `docs/`, the single source, published by the site as is | `docs/*.md` |
| Website | **Astro Starlight**, with the DocC static output published under `/api/` and linked from the sidebar | `website/` |
| Hosting | **Cloudflare**, deployed with the `cf` CLI (`cf build`, `cf deploy`) to **`wrappa.cals.cafe`** (decided 2026-12-11, Callum) | `website/` |

Why this split: the API reference and the article text that names symbols stay
in DocC, where a renamed type breaks the build. Everything a Wrappfile author
reads goes on a site built for reading, with search. Anything enumerable
(commands, flags) is generated, never typed twice.

## Keeping it current

CI runs all of these, and any failure fails the pull request:

- **DocC builds with `--warnings-as-errors`**, so a broken ``` ``Symbol`` ``` link in an
  article, or a parameter documented under the wrong name, fails.
- **Every public symbol is documented**: DocC's documentation-coverage report
  (`--experimental-documentation-coverage`), checked by a script against a
  threshold of 100% for public API.
- **Generated pages are never committed.** CLI pages are generated
  during the site build, so they can't be stale.
- **Spec–parser agreement tests**: a test lists the instructions and flags the
  parser accepts and checks that each has a section in
  [wrappfile/instructions.md](wrappfile/instructions.md), and the reverse. A similar test compares
  `--help` with [cli.md](cli.md). Second Chance's grammar test
  (`WrappfileGrammarTests`) is the precedent.
- **Doc examples are tested**: every fenced `dockerfile` block in `docs/*.md` is
  extracted and run through the parser. A block marked `<!-- lint-clean -->`
  must also lint clean. DocC snippets are compiled with the package.
- **Citations**: tests cite the doc section that states the requirement
  (`AGENTS.md § "Citing the documentation"`), so changing a stated behaviour
  shows which tests depend on it.

## Single sources

Hand-written Markdown in `docs/` serves two audiences: contributors (and agents,
via `AGENTS.md`) and the website. To keep it in one place:

- `docs/wrappfile/*.md`, `docs/building/*.md`, `docs/extensions/*.md`,
  `docs/execution-model.md`, `docs/glossary.md`, `docs/app-runtime.md`,
  `docs/cli.md`, `docs/swift-api.md`, `docs/goals-and-principles.md`, `docs/isolation.md`,
  `docs/modules/overview.md` and `docs/second-chance.md` are published on the
  site. The site build copies them
  into Starlight's content folder and rewrites relative links between them.
  Their "Status" notes are removed once the feature ships.
- Everything else in `docs/` (this file, plans, internal design) is
  contributor-only and not published.
- Published pages use only Markdown that renders correctly both on GitHub and
  in Starlight (no MDX components), so `docs/` stays readable in the repo.
