# Plan: M0, scaffolding

Date: 2026-12-09. Status: implemented 2026-12-09.

Milestone M0 of [the implementation strategy](2026-12-04-implementation-strategy.md).

## Goal

The packages, targets and test machinery every later milestone builds on,
with no wrappa behaviour yet. M0 is done when `Scripts/check` builds,
tests and lints both packages cleanly, and the test helpers below have
tests of their own.

## What M0 doesn't do

- **No behaviour**: no parsing, planning or building. M1 is the first
  milestone that does anything.
- **No fixtures for wrappa's behaviour**: M1 writes the first ones. M0
  delivers the runner, tested on cases of its own.
- **No CI**: there's no remote yet. `Scripts/check` is what CI will run
  once there is one.
- **No website** (D6), no DocC catalogs.
- **Only the targets M1 needs.** The core modules' products
  (`WrappaWine`, `WrappaRosetta`, `WineKit`, `WineHostKit`) and
  `WrappaExtensionKit` are added in the milestones that fill them (M5, M6).
- **No `sandbox_check` C target**: it's for containing a step's processes,
  in M3.
- **No harness hiding the developer tools** (strategy plan § "Agreed so
  far").
- **Not the launcher as a resource**: shipping it in the `Wrappa` product
  with its revision is M1's, as the spike found
  (implementation-notes.md § "The package's layers"). In M0 it's a plain
  executable target.
- **Toolchain**: development uses Xcode's toolchain. The spike found
  `swift test` with Swift Testing failing on a clean build under the
  Command Line Tools alone ("plugin for module 'TestingMacros' not
  found"); `Scripts/check` says which toolchain it uses.

## The root package

`Package.swift` at the repository root, so it can be depended on by URL.
Swift tools version 6.0 (Swift 6 language mode, strict concurrency), no
dependencies. Platform: macOS 15 (Q1).

| Target | Kind | Depends on | Product |
| --- | --- | --- | --- |
| `WrappaSyntax` | library | — | (internal) |
| `WrappaPlanner` | library | `WrappaSyntax` | (internal) |
| `WrappaRuntime` | library | — | `WrappaRuntime` (public) |
| `WrappaExecutor` | library | `WrappaRuntime` | (internal) |
| `Wrappa` | library | all four | `Wrappa` (public) |
| `wrappa-launcher` | executable | `WrappaExecutor`, `WrappaRuntime` | (none until M1 embeds it) |
| `WrappaTestSupport` | library, tests only | — | none |

Per implementation-notes.md § "The package's layers". Checked by review:
a package depending on this one by path builds neither the executable
nor the test-support target, so neither reaches integrators.

Each library target holds one placeholder file, with a doc comment naming
its layer, so the package builds. Test targets are one per library
(`WrappaSyntaxTests`, …), each with a placeholder test, plus
`WrappaTestSupportTests` and `PackageTests` (the boundary tests below).

### The boundary tests

- **The launcher carries no parser or planner**: `wrappa-launcher`'s
  transitive dependencies include neither `WrappaSyntax` nor
  `WrappaPlanner`.
- **`WrappaRuntime` needs no planner and no AppKit**
  (swift-api.md § "WrappaRuntime"): its transitive dependencies include
  none of wrappa's other targets, and none of its sources import AppKit.

Both read `swift package describe --type json`, run with its own
`--scratch-path` in a temporary folder. Without that it waits forever on
the `.build` lock `swift test` holds. They use `product_memberships`, as
`target_dependencies` lists only direct dependencies.

> *Post-implementation, 2026-12-09, Claude (from the M0 review): the tests
> work out each target's dependencies, direct or not, from
> `target_dependencies` themselves, rather than reading `product_memberships`,
> which says which products a target is in, not what it depends on.*

## The CLI package

- `cli/Package.swift` depends on the root package by path, and on
  swift-argument-parser pinned to an exact version, so integrators never
  pull argument-parser in (foundation plan § "Repository layout").
  `cli/Package.resolved` is committed.
- One executable target, `wrappa`, with the command tree from cli.md
  (`lint`, `plan`, `build`, `fmt`, `store`, `clean layers`, `hash`,
  `module`). `module` passes through arguments it doesn't know
  (`--<param>=…` and a tool's own) from the start.
- **Exit codes as cli.md says** (0, 1, 2): each subcommand prints
  `error: not implemented` and exits 1. A custom entry point maps
  argument-parser's usage errors (its own default is 64) to 2.
- `cli/` compiles the root package again in its own `.build`, which costs
  disk space; `Scripts/check` can clean it with `--clean`.

## Test support

`WrappaTestSupport` is a library only the root package's test targets
depend on. Swift Testing throughout. It can't serve `cli/`, which isn't
allowed to depend on a target that isn't a product, so `cli/Tests` has its
own small helper for running the built `wrappa` and reading its exit
code and output.

### Finding the repo

Tests locate the repo by `#filePath` (absolute under `swift test`;
`#file` is short in Swift 6 mode), not by resources: SwiftPM won't copy
resources from outside a target's folder, and `docs/` is outside.

### The fixture runner

- **Layout**: `Tests/Fixtures/<area>/<case>/`, each with a `case.json`:
  `{"cites": ["docs/<file>.md § \"<heading>\""], "about": "…", "mac": {…}}`.
  `cites` may be empty only for a case testing something the docs don't
  state (AGENTS.md § "Citing the documentation"). `mac` gives the Mac's
  facts a case is planned for (architecture, macOS version, home folder),
  for the planner to be given from M1.
- **Discovery**: `FixtureCase.all(in: "<area>")` lists the cases in an area,
  for a parameterised `@Test(arguments:)`. An empty or missing area is an
  error, as Swift Testing would otherwise pass with no cases. Each
  boundary writes its own small test that calls the code and compares.
- **Placeholders**: `$CASE_DIR` (the case's folder) and `$HOME` (the
  case's `mac.home`) in an expected file are replaced before comparing.
- **Subset matching** (D4): `JSONSubset.check(expected:actual:)` passes
  when every key in `expected` is in `actual` with a matching value,
  recursively. Arrays match element by element and by length. `null`
  means present and null; `{"$absent": true}` means the key mustn't be
  there. A failure names the JSON path of the first difference
  (`$.steps[2].network`). `{"$inOrder": […]}` is left for M3.
- **Self-tests**: an area `Tests/Fixtures/_runner/` with cases that
  exercise discovery and placeholders, plus unit tests for subset
  matching (extra keys ignored, missing key fails, array length differs
  fails, `null` against a missing key fails, `$absent`, nested paths
  reported).

### Citations that resolve

A test finds every citation in `Sources/`, `Tests/` (fixtures' `case.json`
parsed as JSON) and `cli/`, and checks the file exists and has that
heading. A heading renamed in a doc then breaks what cites it, rather
than leaving a dangling reference. This enforces AGENTS.md § "Citing the
documentation" mechanically.

- **A citation** is `docs/<path>.md § "<heading>"` on one line, the
  `docs/` prefix required. A `§ "` with no closing quote on its line is a
  failure, not skipped.
- **Headings match verbatim**, backticks and all
  (`` § "`START`: a process that outlives its line" ``), against the
  file's `#` to `######` lines with the hashes and surrounding spaces
  removed. A heading containing `"` can't be cited; none in the spec has
  one.
- **Not in M0**: the docs' own links between each other (about 600, in
  `[text](file.md#anchor)` form). Worth a check of their own later.

### What a binary links

`linkedLibraries(of:)` lists a binary's dependent libraries with
`otool -L`, for M1's check that the launcher links only `/System` and
`/usr/lib`. Self-test against `/bin/ls`. Tests may use the developer
tools; only wrappa and its apps may not.

## Formatting and linting

- **`swift format`**, built into the toolchain (the Command Line Tools
  have it too), with a `.swift-format` config at the root, owns
  formatting. `Scripts/check` runs `swift format lint --strict`, which
  fails on warnings (without `--strict` it exits 0).
- **SwiftLint** (Q2, decided: both) owns the rules beyond formatting, with
  a `.swiftlint.yml` at the root that turns off its rules overlapping
  `swift format`'s (line length, trailing commas, spacing, …), so the two
  never disagree. `Scripts/check` runs `swiftlint --strict`, and stops
  with a clear message (`brew install swiftlint`) when it isn't
  installed. A development tool, so the no-Xcode goal doesn't apply.
- Neither runs as a SwiftPM plugin, so nothing enters an integrator's
  dependency graph.

## Scripts and housekeeping

- `Scripts/check`: builds and tests both packages, then lints. Exits
  non-zero on the first failure. What CI runs later.
- `Scripts/format`: formats in place.
- Shell scripts (`/bin/zsh`): they're for working on wrappa, not for its
  users. `Scripts/` holds development scripts; the foundation plan's
  `Tools/` stays for the website's generators (M7).
- `.gitignore`: `.build/`, `cli/.build/`, `.swiftpm/`.

## Docs and AGENTS.md

- **AGENTS.md**: build and test commands (`Scripts/check`), the layout
  (both packages and their targets, `Tests/Fixtures/`, `Scripts/`), the
  fixture format, the citation rules above, and the formatting
  and lint conventions, as the strategy plan's checklist asks. Its
  opening paragraph drops "No code exists yet".
- **swift-api.md § "Where it lives"**: the minimum macOS (Q1). Done
  2026-12-09.
- **implementation-notes.md § "Hiding the developer tools in tests"**:
  noted as not used for now, and why (a build can't run inside it).

## Tests (the requirements M0 itself has)

| Test | Cites |
| --- | --- |
| The launcher depends on neither `WrappaSyntax` nor `WrappaPlanner` | implementation-notes.md § "The package's layers" (agreed; Q3) |
| `WrappaRuntime` depends on none of wrappa's other targets and imports no AppKit | swift-api.md § "WrappaRuntime" |
| Fixture discovery finds every case in an area, reads its `case.json`, and fails on an empty area | — |
| Placeholders are replaced before comparing | — |
| Subset matching, as listed above | — |
| Every doc citation in the repo resolves to a real heading | AGENTS.md § "Citing the documentation" |
| `linkedLibraries(of:)` lists `/bin/ls`'s libraries | — |
| Each `wrappa` subcommand exists and exits 1 saying it isn't implemented | cli.md (exit codes) |
| An unknown command or bad option exits 2 | cli.md (exit codes) |

## Open questions

- **Q1. The minimum macOS.** *Decided, Callum, 2026-12-09: macOS 15*, as
  Second Chance targets it, and the launcher's minimum is every built
  app's. Raised later if a compelling API turns up that 15 lacks.
- **Q2. Linting.** *Decided, Callum, 2026-12-09*: `swift format` and
  SwiftLint, as above.
- **Q3. Citing implementation-notes.md in tests.** *Decided, Callum,
  2026-12-09*: agreed notes may be cited, the spec preferred where it
  covers the same thing, never ideas or leanings. Already in AGENTS.md
  § "Citing the documentation".

## Checklist (from AGENTS.md)

- [x] Tests for every requirement above, citing their doc sections
- [x] AGENTS.md: commands, layout, conventions
- [x] This plan copied to `docs/historical-plans/2026-12-09-m0-scaffolding.md`
  when done
