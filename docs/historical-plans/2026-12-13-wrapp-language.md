# The language is Wrapp, its files `.wap`

*Started 2026-12-13.* "Wrappfile" played on "Dockerfile", but wrappa has grown
apart from Docker, and an extension-less, capitalised filename was always
awkward (no editor or macOS file type can claim it). The language gets a name
of its own, **Wrapp**, and its files an extension, **`.wap`**.

## Decided (Callum, 2026-12-13)

| # | Decision |
| --- | --- |
| D1 | **The language is Wrapp**, capitalised in prose as languages are (Swift, Python). A file is "written in Wrapp". wrappa is the tool and library; Wrapp is what it reads. |
| D2 | **A file of statements is a `.wap` file** (the short form of Wrapp, as `.py` is Python's). |
| D3 | **What wrappa builds is "the app"**, as the spec already says; "wrapp" is never a name for it. |
| D4 | **Every command, and every `USE` of a file, takes a path to a specific file.** No folder is searched for a default name; there's no default name. |
| D5 | **A clean rename, no fallback**: nothing reads `Wrappfile` or `.wrappfile` any more (wrappa is unreleased). |

## Settled after the first pass (Callum, 2026-12-13)

| # | Question | Decision |
| --- | --- | --- |
| Q1 | A folder given to a command | **A command that takes several files takes a folder too**, searched (with the folders inside it, hidden ones left out) for `*.wap`: today `fmt`. **A command that takes one file never takes a folder**: `build`, `plan`, `lint`, `module <path>`, and `USE`. A folder given to one is an error naming it. |
| Q2 | Must a file end in `.wap`? | **Any file is read; only `lint` warns otherwise** (`not-a-wap-file`, a warning). `plan` and `build` never show it, unlike lint's other warnings. For the file given, once, with no line (`game.txt: warning: doesn't end in .wap`); for a file a `USE` imports, at that `USE`'s line, judged by the path as written (`game.wap:3: warning: ./helpers.txt doesn't end in .wap`). `fmt` doesn't check it. |
| Q3 | A file module's name | **Its filename less `.wap`** (`./wine.wap` → `wine`), any case, **or the whole filename when it doesn't end in `.wap`** (`./wine` → `wine`; `./x.txt` → `x.txt`, a valid name, as stage names allow `.`; a name breaking the rule, such as `./2d.wap`'s, needs `AS`, and the error says so); a name that breaks the stage-name rule, or is `app`, needs `AS` or `DIRECTLY`. The special case for a file named `Wrappfile` goes. |
| Q4 | Swift API | **`BuildRequest.file`**, `init(file:)`, `inspect(_ file:)`; `format(_:file:)`'s default `app.wap`. |
| Q5 | The `"wrappfile"` slot in a layer key's base (`Builder+Layers.swift`) | **`"file"`** (the revision changes anyway, so every layer key does). |
| Q6 | `docs/wrappfile/` | **`docs/wrapp/`**; the website's section "Wrapp". No redirects (unreleased). |
| Q7 | Names of `.wap` files | **`app.wap` is the conventional default** for a lone file: the docs say so, and a single-file example or fixture uses it. **Where several files are in play, each gets a name saying what it is**: a docs example's importer named for its app (`game.wap` using `./wine.wap`), and a fixture's later versions (`Wrappfile-2`, `-3`) named by what changed (`app-renamed-stage.wap`), chosen case by case, with `case.json`'s copies following. Modules keep their names (`wine.wap`). |
| Q8 | Docs' example header comments (`# Wrappfile`) and locations (`"file": "Wrappfile"`) | **`# app.wap`**, `"file": "app.wap"`, or Q7's meaningful name where an example has several files. |
| Q10 | "wrapp" for the app, where it's already used | **Renamed**, per D3: the kind `wrapp-relative-path` → **`app-relative-path`** (with `wrappa:app-relative-path` in the extension protocol's schemas, `Schema.swift`'s case, the kit, fixtures and docs), and the launcher's `wrapp-settings/` → **`app-settings/`**. "wrapp" stays only where the docs name Second Chance's own apps. |
| Q11 | Where a folder is refused | **In the library**, so a Swift caller and the CLI see the same thing: a folder given as `BuildRequest.file`, to `inspect`, or to `USE` fails with a new check, **`not-a-file`** (an error; exit 1), in docs/cli.md's check ids. The CLI's `fmt` alone takes folders, as it takes many files. |
| Q9 | The docs' fence label | **Stays `dockerfile`** (as the syntax-highlighting plan's H2 has it); separate from the rename. |

## From the plan's review (2026-12-13)

A read-only review against the code found what the steps below now cover:
citations of `docs/wrappfile/` in code and fixtures (~2,000 in Swift, ~680
`cites` in `case.json`), which `CitationTests` resolves; the launcher binary
embedding the old name and the core modules' revisions; exact-match warnings
in lint fixtures and the CLI's end-to-end tests; the fixture runner's
hard-coded names; `Scripts/check-launcher-gui` and `Tests/LauncherGUI/`; and
other in-progress plans that say "Wrappfile".

## The work

1. **Wait for the statement-events work to land**: the working tree holds its
   uncommitted docs and fixtures, which this rename touches.
2. **Spec first** (docs/, not historical plans):
   - `git mv docs/wrappfile docs/wrapp`; every link to it, **and every
     citation of it** in Sources/, Tests/, cli/, Modules/ and fixtures'
     `case.json` `cites`, by one mechanical rewrite. Then the headings that
     change (§ "Wrappfile deviations", the glossary's `#wrappfile`, the
     README's "Handlers in a Wrappfile") and every citation quoting them,
     checked by `CitationTests`.
   - "Wrappfile" → "Wrapp" (the language) or "`.wap` file" (a file) by
     sense, not by sed: "a Wrappfile's statements" → "a `.wap` file's
     statements"; "Wrappfile language" in the glossary's area column →
     "Wrapp language".
   - The glossary: a section **Wrapp** (the language, and that wrappa is the
     tool) and **`.wap` file**, each with a row.
   - docs/goals-and-principles.md § 1: the paragraph on mimicking
     "Dockerfile" says instead what's taken from Docker (instructions,
     `STAGE … FROM`, the layer cache) without the filename.
   - docs/cli.md: `build`/`plan`/`lint`/`module` take `<file>`; `fmt`
     `<file or folder>…` searching for `*.wap` (Q1); the `not-a-wap-file`
     check in the checks table (Q2); the Second Chance deviation row (line ~732) says a `.wap` file
     is given by its path.
   - docs/modules/overview.md: module names from `.wap` filenames (Q3); drop
     "a file named `Wrappfile` can be imported this way".
   - docs/swift-api.md and the DocC catalogs: Q4's names.
   - docs/second-chance.md and docs/implementation-notes.md: their mentions.
   - docs/documentation-tooling.md: its `docs/wrappfile/*.md` list, and
     `WrappfileGrammarTests` (renamed in step 3).
   - docs/swift-api.md: `BuildRequest`'s JSON key `wrappfile` → `file`.
3. **Code**:
   - `Program.swift` (`fileModuleName`, the `unknown-module` hint),
     `CoreModule.swift`, `CoreHandlers.swift` (`\(name).wrappfile` →
     `.wap`), `Builder+Layers.swift` (Q5), `BuildRequest`, `Wrappa.swift`.
   - The CLI: argument names and help (`<file>`, "Builds macOS apps from
     `.wap` files"), `files(_:)` searching for `*.wap` (Q1), a folder
     refused where one file is taken, `Progress.swift`'s doc
     comment.
   - Identifiers and test names with `Wrappfile` in them, including
     `PlanningRequest.wrappfile`, `CoreModuleText.wrappfile` and
     `BuildRequest`'s `CodingKeys`.
   - **Every file a test writes** (`Wrappfile`, `m.wrappfile`,
     `tools.wrappfile`, …) becomes `app.wap` or `<name>.wap`: `FlowTests`,
     `ExpansionEdgeTests`, `BuildEventsTests`, `CoreModuleTests`,
     `DocExampleTests`, the CLI's `EndToEndTests` (its exact
     `Wrappfile:2: warning:` output), `ModuleCommandTests`, `FmtTests`;
     `GenCLIDocsTests`' sample text.
   - `Scripts/rebuild-core-modules` emits `file:` labels, with
     `CoreModule.swift`.
   - `Scripts/check-launcher-gui` (`build Wrappfile`) and
     `Tests/LauncherGUI/*/Wrappfile` → `app.wap`.
   - `git mv Modules/*/*.wrappfile` → `*.wap`; `Scripts/rebuild-core-modules`
     reads the new names.
4. **Fixtures**: a script renames every `Wrappfile`/`Wrappfile-N`/`*.wrappfile`
   (Q7: a case's top `Wrappfile` → `app.wap`; `Wrappfile-N` → a name per
   case, by hand; a `modules/Wrappfile` gets a module's name, never
   `app.wap`; fmt cases' `input.wrappfile`/`expected.wrappfile` →
   `input.wap`/`expected.wap`) and rewrites references in `case.json`,
   expected outputs, and **`USE ./…wrappfile` lines inside the cases'
   files**. The runner's hard-coded names follow: `FixtureTests`,
   `LaunchFixtureTests`, `LaunchFixtureTests+Checks`, `HandlerUseFixtures`,
   `DownloadFixtures` (its `Wrappfile-` prefix rule → `*.wap`),
   `FmtFixtureTests`, `_runner/placeholders/expected.json`.
   Tests/Fixtures/README.md gets a pass of its own. `fmt` cases walking a
   folder now find `*.wap`.
5. **New tests** for what changed (spec-first fixtures, citing the new
   sections): a folder given to `build`/`plan`/`lint`/`module` or to `USE`
   is an error naming it; `fmt` given a folder finds `*.wap` only; a file
   module's name from `x.wap`, `./wine`, and `./2d.wap` needing `AS` (Q3); a
   file of another extension is read, `lint` warning `not-a-wap-file` for it
   and for a `USE`d one, `plan` and `build` saying nothing (Q2).
6. **Website**: `astro.config.mjs` (description, sidebar), `sync-docs.mjs`,
   the home page.
7. **AGENTS.md**: the intro ("from `.wap` files, written in Wrapp"), the docs
   table's `docs/wrapp/` rows, the statement/instruction bullet,
   `Modules/<name>/`'s row.
8. **Other in-progress plans** (`.local/plans/in-progress/`):
   syntax-highlighting's H5 becomes `source.wrapp`, language id `wrapp`,
   files `*.wap`, and H15's `.gitattributes` names `*.wap`; releasing's
   Homebrew `desc`; every other "Wrappfile" in them.
9. **Rebuild in order**: `Scripts/rebuild-core-modules` (after the module
   files' rename and the generator's change), `Scripts/format`,
   `Scripts/rebuild-revision`, `Scripts/rebuild-launcher` (the launcher
   embeds the old name, and a test fails while it's stale), then
   `Scripts/check`. Then `git grep -i wrappfile` finds only
   `docs/historical-plans/`.
10. **Tell the session "Wrappa syntax highlighting"** that the rename is in
    and its plan can begin.
11. Copy this plan into `docs/historical-plans/`.

One commit, `feat!: the language is Wrapp, its files .wap`, its body naming
D4 (a folder is no longer accepted) as the breaking part.

## Outcome (2026-12-13)

Done as planned, in one commit, with these found along the way:

- **A file name with a `.` makes a module name** (`helpers.txt` is one, as
  stage names allow `.`), so the docs' example of a name needing `AS` is
  `2d.wap`, which starts with a digit.
- **Renaming the root file collided** where a test's module was named
  `app.wrappfile` beside its `Wrappfile`: the module moved to
  `modules/app.wap`.
- **Fixtures named for `wrapp-settings`** were renamed with it
  (`launch/app-settings-made`, `stores/store-launch-app-settings-beside-stores`).
- **The syntax-highlighting plan** had already been updated by its own
  session, so step 8 touched only the other in-progress plans.
- **Second Chance's own names stay**: its `docs/wrappfile.md` and its
  `WrappfileGrammarTests`, where our docs cite them.
