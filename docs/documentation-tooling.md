# Documentation tooling

How wrappa's documentation is produced and kept current: the review of the
options and the decision. This covers the website's content, not contributor
docs under `docs/` (though some of those are also published; see
[Single sources](#single-sources)).

[Building the site](#building-the-site) says how it's built and deployed, and
[Gaps](#gaps) what's still missing.

## What we need

1. **API reference for the Swift package**, generated from the source, for
   projects that integrate wrappa.
2. **System- and component-level docs for the package**: how a build flows from
   parse to plan to layers to export, what each module is for, and how to
   integrate wrappa into an app. This text is written by hand, but it should
   break visibly when the code it describes changes.
3. **CLI reference**, generated from the command definitions, so a new flag
   can't go undocumented.
4. **Language and concept docs**: the Wrapp reference, the app runtime, the
   checks and the principles. These are for `.wap` file authors, who may never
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
| Hand-written | Goes out of date. Ruled out for the reference, but kept for narrative: the examples and exit codes in [cli.md](cli.md) and the pages in `docs/cli/`. |

### The website

| Option | Fit |
| --- | --- |
| **DocC alone** (everything as DocC articles) | One toolchain, all Swift. But DocC has no full-text search, and its navigation is shaped around symbols. Package-level landing pages in combined mode were still limited. `.wap` file authors would be reading docs dressed as Swift API. |
| **Astro Starlight** | Markdown-first documentation framework: sidebar from file layout, built-in full-text search (Pagefind), dark mode, versioning through plugins, and accessible output. Content is plain Markdown/MDX, so `docs/*.md` can be pulled in as-is. Needs Node in CI. |
| VitePress | Similar fit and lighter. Local search via MiniSearch. Slightly less structure for large reference sections. |
| MkDocs Material | Strong, but it's a Python toolchain, and the project has moved to maintenance in favour of a successor. Not a good time to adopt it. |
| Docusaurus | Capable but heavier (React) than this site needs. |
| Swift site generators (Ignite, Publish) | Keeps the repo Swift-only, but they lack documentation-site features (search, sidebar, versioning) that we'd have to build. |

## Decision

| Layer | Tool | Where its source lives |
| --- | --- | --- |
| Swift API reference | **DocC**, from `///` comments | the Swift sources |
| Package system/component docs | **Hand-written Markdown**: [architecture.md](architecture.md) and `docs/internals/` | `docs/` |
| A library's articles for its callers | **DocC articles** in the target's `.docc` catalog: *Integrating wrappa into an app* (`Wrappa`'s); *A program's windows in the app's own* (`WineHostKit`'s); *A caller's own launcher* (`WineKit`'s) | `Sources/<Target>/<Target>.docc/` |
| CLI reference | **`wrappa --experimental-dump-help` → `gen-cli-docs`**, a small Swift executable in the `cli/` package (`cli/Tools/gen-cli-docs/`) that writes one Markdown page per command into the website at build time. Man pages from **`generate-manual`** for releases. | ArgumentParser definitions in `cli/` |
| Wrapp reference, runtime, principles | **Hand-written Markdown** in `docs/`, the single source, published by the site as is | `docs/*.md` |
| Website | **Astro Starlight**, with the DocC static output published under `/api/` and linked from the sidebar | `website/` |
| Hosting | **Cloudflare**, deployed with the `cf` CLI (`cf build`, `cf deploy`) to **`wrappa.cals.cafe`** | `website/` |

Why this split: the API reference and the article text that names symbols stay
in DocC, where a renamed type breaks the build. Everything a `.wap` file author
reads goes on a site built for reading, with search. Anything enumerable
(commands, flags) is generated, never typed twice.

## Keeping it current

`Scripts/check` (what CI runs) runs all of these but the site's own check,
and any failure fails the pull request. CI runs it as a job for each of its
parts (`--part`: the root package's unit tests, its build fixtures, its
launch, store and handler fixtures, the CLI's tests, and the docs and lint),
so they run at once; plain `Scripts/check` runs every part. When hunting a handler
killed before `hello`, run it as `Scripts/check --record-signals`, which also records every `SIGKILL` and
`SIGTERM` sent while the tests run, with its sender, and every program
started, file deleted and file renamed on the tests' paths, to track down a
handler now and then killed before it answers `hello`:

- **DocC builds with `--warnings-as-errors`**, so a broken ``` ``Symbol`` ``` link in an
  article, or a parameter documented under the wrong name, fails
  (`Scripts/build-api-docs`).
- **Every public symbol is documented**: DocC's documentation-coverage report
  (`--experimental-documentation-coverage`), checked by a script against a
  threshold of 100% for public API. Each product's threshold is in
  `Scripts/api-docs-coverage`, which `Scripts/build-api-docs` checks; until
  every product reaches 100%, each is held at what it had, so coverage only
  rises ([Gaps](#gaps)).
- **Generated pages are never committed.** CLI pages are generated
  during the site build, so they can't be stale.
- **Spec–parser agreement tests**: a test lists the instructions and flags the
  parser accepts and checks that each has a section in
  [wrapp/instructions.md](wrapp/instructions.md), and the reverse
  (`KeywordTableTests`, `SpecAgreementTests`). Each keyword's options are in
  its section (a kind's companions, `--of` and the rest, in
  [wrapp/types.md](wrapp/types.md)), and each option a section's
  synopsis gives is one the parser takes. A similar test compares
  `--help` with the pages in `docs/cli/`, both ways (`CLIDocAgreementTests`, in the
  `cli/` package).
- **The dump-help JSON's shape** is kept as a snapshot
  (`cli/Tests/GenCLIDocsTests/dump-help-shape.json`), so an ArgumentParser
  update that changes it shows.
- **Doc examples are tested**: every fenced `wrapp` block in `docs/*.md` is
  extracted and run through the parser (`DocExampleTests`). A block marked `<!-- lint-clean -->`
  must also lint clean. A block marked `<!-- expect: <check-id> -->` shows a
  mistake: it isn't parsed alone, and `lint` must report that check in it, so
  each example in [check-ids.md](check-ids.md) shows the mistake it names. A block marked `<!-- example: <path> -->` quotes a
  file in the repository, and must equal it. The Swift API's quick start, the
  block marked `<!-- quick-start -->` in [swift-api.md](swift-api.md), is
  `Tests/WrappaTests/QuickStart.swift`, which a test runs (`QuickStartTests`),
  and must equal that whole file.
  A synopsis (`REGISTER <extension point> [<options>]…`) isn't a
  `.wap` file, so it's fenced as `text`.
- **The examples gallery is tested**: every app in `examples/` lints with no
  problem and no warning, and plans (`DocExampleTests`), given the
  `--target` and `--allow-path` its README's `wrappa build` command gives.
- **The grammar agrees with wrappa's highlighting**
  ([language-support.md](language-support.md)): `GrammarAgreementTests`
  checks its keyword lists against the instructions' signatures, and
  `HighlightSpansTests` that `editors/grammar/tests/expected-spans.json`,
  wrappa's own colouring of the docs' examples, the core modules and a
  sample of fixtures, is current. A doc's example is named by the heading
  it's under, not its line, and a fixture is in the sample by its path's
  hash, so editing a doc elsewhere or adding a fixture rarely makes it
  stale; when it is, the failure names the cases. `Scripts/check-grammar`, which needs Node
  and so is a CI job of its own, checks that the grammar's JSON is built
  from its YAML, runs its assertion files (`editors/grammar/tests/*.wap`),
  compares its scopes with those spans, checks that its Markdown injection
  colours a `wrapp` block and nothing else, and builds the VS Code extension
  and tests its colouring of a `wrapp` block in the Markdown preview.
- **Citations**: tests cite the doc section that states the requirement
  (`AGENTS.md § "Citing the docs"`), so changing a stated behaviour
  shows which tests depend on it. A library's contract that only a caller of
  its Swift API needs (host mode's, a caller's own launcher's) is a DocC
  article, cited the same way (`Sources/<Target>/<Target>.docc/<Article>.md
  § "<heading>"`); its citations of `docs/` are checked too. A doc's link to
  such an article is, on the site, a link to its page under `/api/`.
- **The docs' links and check ids**: `DocLinkTests` follows every link between
  the docs, AGENTS.md's and the contributors' pages' included, and fails one
  whose text names another page than it goes to. `CheckIdAgreementTests` fails
  when a page's Errors table and `check-ids.md`'s "Raised by" lines don't name
  each other.
- **The docs' prose**: `Scripts/check-docs`, part of `Scripts/check`, fails
  on what a published page never holds ([writing-docs.md § "Kept out of
  published pages"](writing-docs.md#kept-out-of-published-pages)), and on
  the same markers and comparisons in `Sources/` (a comment, a message, a
  DocC article), and
  warns on a sentence over its layer's limit
  ([writing-docs.md § "Sentences"](writing-docs.md#sentences)).
- **The site's pages and links**: `Scripts/build-website` ends by checking
  that every published doc has its page, that the CLI reference, the API
  reference (every public product) and the search index are there, and that
  every internal link in the site, and the heading it names, resolves. It
  fails, too, when an example couldn't be coloured, or a published JSON
  Schema isn't served at its path. It needs Node, so it
  isn't part of `Scripts/check`.

### Gaps

- **Documentation coverage is below 100%** for most products (when the
  check was added: `Wrappa` 30%, `WrappaRuntime` 85%, `WrappaExtensionKit`
  55%, `WineKit` 90%, `WineHostKit` 13%; `RosettaKit`, `WrappaWine` and
  `WrappaRosetta` 100%). Reaching it is a pass of `///` comments over the
  public API.
- **Few doc examples lint clean alone**: most are part of a `.wap` file (a
  line of `ON`, a stage that needs a module), so only whole ones are marked.
- **There are no DocC snippets** (`Snippets/*.swift`): `Scripts/build-api-docs`
  builds symbol graphs without the DocC plugin, which extracts them. Nor are
  there man pages from `generate-manual`, which are for releases.

## Single sources

Hand-written Markdown in `docs/` serves two audiences: contributors (and agents,
via `AGENTS.md` and [README.md](README.md), the map of the repository and its docs) and
the website. To keep it in one place:

- `docs/guide/` (every page in it, and its pictures), `docs/wrapp/`,
  `docs/building/`, `docs/extensions/`, `docs/modules/`, `docs/cli/`,
  `docs/formats/` and `docs/internals/` (each with its subfolders),
  `docs/execution-model.md`, `docs/glossary.md`,
  `docs/architecture.md`, `docs/app-runtime.md`, `docs/cli.md`,
  `docs/check-ids.md`, `docs/swift-api.md`, `docs/own-launcher.md`,
  `docs/language-support.md`,
  `docs/goals-and-principles.md`, `docs/isolation.md`,
  `docs/testing.md` and this file are published on the
  site; `docs/ideas.md` isn't.
  The site build copies them into Starlight's content folder, each page's
  title its `# ` heading, and rewrites relative links between them. A JSON
  Schema in a published folder (`docs/building/wrappa-events-1.schema.json`)
  is served as it is, at its path (`/building/wrappa-events-1.schema.json`),
  and a link to it leads there. A link
  to anything else in the repository is made a link to it in the
  repository, [github.com/callumgare/wrappa](https://github.com/callumgare/wrappa)
  (`Scripts/build-website` gives the build its URL as `WRAPPA_REPO_URL`, which
  may be set to another; without it, such a link is kept as its text), and
  each page links to its source there.
- Everything else in `docs/` (plans, [README.md](README.md), [writing-docs.md](writing-docs.md),
  the rules for writing the docs, and [releasing.md](releasing.md), how a
  release is cut) is contributor-only and not published.
  So is `examples/`, the gallery's apps: the Guide's gallery page quotes
  each app's `.wap` file, and a link to one of the apps' folders is made a
  link to it in the repository.
- **The docs are in two layers.** The Guide (`docs/guide/`) teaches, in
  "you": getting started, concepts, how-tos and troubleshooting. It says less
  than the Reference and links to it, and tests never cite it. Every other
  published page is Reference, the spec of wrappa's public contracts, in
  the third person, and what tests cite. The exceptions are the pages of the Architecture topic and the tutorial
  that opens the Creating Modules & Extensions topic
  (`docs/extensions/first-handler.md`), which teaches as the Guide does.
- **The site is in six topics**, each with a sidebar of its own and a
  switcher between them (the `starlight-sidebar-topics` plugin), by whom a
  page is for:
  - **Guide**, for people new to wrappa: `docs/guide/`, and, under "Code
    editors", `docs/language-support.md`, a Reference page that beginners
    look for early.
  - **Reference**, for people writing `.wap` files who want an exact rule:
    the language, building, isolation, the app runtime, the core modules,
    the check ids and the glossary.
  - **CLI Reference**, for people running `wrappa`: `docs/cli.md`, a page
    per command (`docs/cli/`), the formats it prints (`docs/formats/`), and a
    page per command generated from the CLI's own help.
  - **Creating Modules & Extensions**, for module and extension authors:
    `docs/modules/overview.md`, then `docs/extensions/`, the tutorial
    `docs/extensions/first-handler.md` before the Reference pages.
  - **Library API Reference**, for apps that embed wrappa's Swift library:
    `docs/swift-api.md`, a launcher of a caller's own (`docs/own-launcher.md`)
    and the DocC reference.
  - **Architecture**, for people working on wrappa itself: the overview
    (`docs/architecture.md`), the goals and principles, planning
    (`docs/building/planning.md`), a page per part (`docs/internals/`), and
    under "Contributing" testing and this file. A page elsewhere that uses one
    of its terms links to architecture.md § "Terms"; the Guide never says
    "node".
- Published pages use only Markdown that renders correctly both on GitHub and
  in Starlight (no MDX components), so `docs/` stays readable in the repo.
- **A Reference section collapses its precise rules** in `<details>`, which
  renders on GitHub and in Starlight alike. Its visible part is what the
  instruction does, its synopsis (the section's first fenced block, which
  `SpecAgreementTests` reads), examples, an options table, "Good to know"
  and any "Familiar with Docker?" callout. Collapsed after that are "Full
  rules" and "Errors", the section's check ids. A `<details>` is never
  nested in another, its summary says what's inside, and a default that
  would surprise someone stays visible. A heading inside one keeps its
  anchor, and the site opens the `<details>` that a link's `#…` points into.

## Building the site

`Scripts/build-website` builds the whole site into `website/dist/`, needing
Node (22 or later) and Xcode's toolchain:

1. `npm ci` in `website/`, from its committed lockfile.
2. `website/scripts/sync-docs.mjs` copies the published docs in.
3. `gen-cli-docs` writes the CLI reference
   (`website/src/content/docs/cli-reference/`) from the built `wrappa`'s
   `--experimental-dump-help`.
4. `Scripts/build-api-docs --site website/public/api` builds each public
   product's DocC archive from `swift package dump-symbol-graph` (no
   dependency is added to the package), merges them (`docc merge`) and
   writes them for static hosting under `/api/`
   (`/api/documentation/<module>/`).
5. `Scripts/build-demo-app` builds the home page's demo app
   ([The demo app](#the-demo-app)) into
   `website/public/downloads/Demo.app.zip`. `--no-demo-app` leaves it out,
   for a build with no Developer ID, and the site then has no download.
6. The demo's build is recorded for the home page's terminal
   ([The demo's build](#the-demos-build)).
7. `astro build`, with Starlight's search index (Pagefind). Examples are
   coloured by Wrapp's TextMate grammar
   (`editors/grammar/wrapp.tmLanguage.json`), which the site's Expressive
   Code is given as the language `wrapp`, the docs' fence.
8. `website/scripts/check-links.mjs` checks the result
   ([Keeping it current](#keeping-it-current)).

What steps 2 to 6 write is git-ignored. `website/` holds by hand only its
configuration, its scripts, the home page and the home page's demo app
(`website/demo/`). The home page is an Astro page,
`website/src/pages/index.astro`, made of the components in
`website/src/components/home/`. It's a Starlight page with no sidebar, so it
has the site's header and search. Every page's header is the site's own
(`website/src/components/Header.astro`, in place of Starlight's), and its
theme follows the system's light or dark setting, with no picker.

### The demo app

The home page's editor shows a three-line `.wap` file and the script it adds.
They're `website/demo/`'s two files, read as the site is built, and the page
offers the app they build as a download (`/downloads/Demo.app.zip`). A site
built without the download (`--no-demo-app`) leaves the download out of the
page. `Scripts/build-demo-app`
builds it with the `wrappa` CLI just built, signs it with a Developer ID
(`--sign`), has Apple notarise it (`notarytool`), staples the ticket to it and
zips it with `ditto`, so it opens on another Mac without Gatekeeper's warning.

It needs a `Developer ID Application` identity in the keychain (named by
`WRAPPA_SIGN_IDENTITY`, or else the keychain's only one), `notarytool`'s
credentials stored once as a keychain profile (named by
`WRAPPA_NOTARY_PROFILE`, by default `notary`), and the network. Both are in the login keychain,
which opens only in the person's logged-in session: run from elsewhere (over SSH, or an
agent's shell), the script runs itself again there as a launchd job (in the
`gui/<uid>` domain), shows its output and ends with its status. The profile is
looked up in the keychain search list, or in the keychain file
`WRAPPA_NOTARY_KEYCHAIN` names, and a script given that file needs neither the
login keychain nor the session.
Notarising takes minutes, so the notarised zip is kept in `.build/demo-app/`
and reused while the demo's files, the launcher, the builder's revision and
the identity are unchanged.

### The demo's build

The home page's terminal plays a recording of a real build of
`website/demo/`, which `Scripts/build-website` makes:

1. It builds `website/demo/` with the `wrappa` CLI just built and
   `--reporter json`, in a temporary folder with a fresh layer cache and
   download cache (the debug build's `WRAPPA_TEST_ROOT`), so the recording
   is always of a first build. The app is
   signed ad hoc, as every build is, and never notarised, so it needs no
   Developer ID: the recording is made with `--no-demo-app` too, and never
   waits for notarising. A build that fails fails the script.
2. The temporary folder is rewritten in the events to `~/site-demo`: a
   folder in a stand-in home, which `wrappa replay` is given as `HOME`. So
   the page shows the demo's own paths.
3. `wrappa replay --cast` turns the events into an asciicast recording of
   what `--reporter pretty` draws, colours and links included
   ([testing.md § "`wrappa replay`"](testing.md#wrappa-replay)).
   It's `website/src/generated/demo-build.cast`, 64 columns wide, generated
   and git-ignored as the site's other generated files are.

The events are replayed with the times they were recorded at. The page's
player (`website/src/components/home/desktop/terminal.ts`, reading the
recording with `cast.ts`) draws the SGR
colours, OSC 8 links and the redrawing of the live rows, and nothing more.
It holds each row for at least the page's own pace, and honours reduced
motion and *Build again*. The prompt and the typed command are the page's
own. A check, `website/scripts/terminal.test.mjs` (Node's test runner, run
by `Scripts/build-website`), plays known recordings and compares what it
draws with what a terminal would, and fails on anything in the new
recording the player can't draw.

### Deploying

The site is deployed to Cloudflare with the `cf` CLI, as an assets-only Worker
(`wrappa-website`) on the custom domain `wrappa.cals.cafe`:

```text
Scripts/build-website                  # builds website/dist/
Scripts/deploy-website --dry-run       # cf build, then checks without uploading
Scripts/deploy-website                 # cf build, then uploads
```

The site deploys from CI. `.github/workflows/deploy-website.yml` runs for each
push to `main` once `check.yml` has passed for that commit, and can also be
run by hand on `main`. It has two jobs:

- `build` runs `Scripts/build-website` on a macOS runner, with Xcode and
  Node 22, and keeps `website/dist/` as an artifact. The CLI reference, the
  API reference and the demo app all need Xcode.
- `deploy` runs `Scripts/deploy-website` on a Linux runner, with Node 22, on
  that artifact. Re-running it alone deploys the same site again without
  building it.

Deploys run one at a time. A run whose commit is no longer `main`'s newest,
when either job starts, skips the deploy and leaves it to the newer commit's
run. The run caches npm's downloads and `.build/demo-app/`, so the demo app
is notarised again only when what made it changes.

The workflow's secrets are those of the GitHub environment `website`, which
only `main` may deploy from. Each job is given only its own: `build` the
certificate and the API key, `deploy` the Cloudflare token and account.

| Name | Kind | Holds |
| --- | --- | --- |
| `DEVELOPER_ID_P12` | Secret | The `Developer ID Application` certificate and its private key, as a `.p12` file in base64 |
| `DEVELOPER_ID_P12_PASSWORD` | Secret | The `.p12` file's password |
| `NOTARY_API_KEY` | Secret | An App Store Connect team API key with the Developer role, its `.p8` file in base64, with which `notarytool` notarises |
| `NOTARY_API_KEY_ID` | Secret | That key's ID |
| `NOTARY_API_ISSUER` | Secret | Its issuer ID |
| `CLOUDFLARE_API_TOKEN` | Secret | A token with Workers Scripts Edit on the account, and Workers Routes Edit and Zone Read on the zone `cals.cafe` |
| `CLOUDFLARE_ACCOUNT_ID` | Variable | The Cloudflare account's ID, so the token needn't list the account's memberships |

The `build` job imports the certificate into a keychain of its own and stores
`notarytool`'s profile there (`WRAPPA_NOTARY_KEYCHAIN`), then deletes that
keychain when it ends. A run without every one of them fails before it builds
anything, rather than deploy a site without the demo app's download. A fork
never runs the workflow.

`website/deploy/` holds the deploy's own `cf` and `wrangler` (pinned, with a
lockfile) and its config: `cloudflare.config.ts` names the Worker, its domain
and the 404 page, and `wrangler.config.ts` points its assets at `../dist`. It's
a folder of its own because `cf`, run in `website/`, takes the Astro project
for an app to serve and rewrites it with the Cloudflare adapter. The script
deploys `cf build`'s output with `--prebuilt`, since a plain `cf deploy` (1.1.0)
looks for an older format of that output than `cf build` writes (at the first deploy). `cf` reads its credentials from
`CLOUDFLARE_API_TOKEN` or a profile (`cf auth login`). The copied docs, the CLI
pages and `/api/` aren't committed, so `Scripts/build-website` comes first.
