# wrappa

wrappa builds macOS `.app` bundles from **`.wap` files**, written in **Wrapp**, a
Dockerfile-like language. wrappa is the tool and library, Wrapp the language, and the
app what's built. The core product is the Swift library (the package at the root, so it
can be depended on by URL); the `wrappa` CLI (`cli/`) parses arguments, calls it and
prints what it returns. The website is `website/`, the editors' support `editors/`.

**Where things are:** [docs/README.md](docs/README.md) maps the repository and every doc,
with a row saying when to read each. Look up the rows for the area you're touching (no
need to read the whole page), then read those docs.

## The goal that constrains everything

wrappa and the apps it builds work on a standard macOS install: they need neither Xcode
nor the Command Line Tools, so nothing wrappa ships (`Sources/`, `cli/`, the apps it
builds) may depend on `swiftc`, `clang`, `git`, `python3` or anything else those provide. `Scripts/` may; wrappa never may. Design
questions go by [docs/goals-and-principles.md](docs/goals-and-principles.md).

## Commands

```sh
Scripts/check --part root-unit   # one part: root-unit, root-build-fixtures, root-launch-fixtures, cli, lint (disk-images only when named)
Scripts/check                    # every part, as CI runs it: before merging a branch and at a milestone's end
Scripts/check --record-signals   # also records every SIGKILL/SIGTERM and its sender (sudo eslogger): only when a handler is killed before hello
Scripts/check --clean            # then remove both .build folders (disk space)
Scripts/regenerate               # rewrite whichever checked-in generated files are stale, in order (--all for every one, or name one: grammar, cli-snapshot, …)
Scripts/format                   # format every Swift file, then write the core modules' Swift and the builder's revision
Scripts/check-docs               # the docs' forbidden text (fails) and long sentences (warns)
Scripts/check-grammar            # the grammar and the VS Code extension (needs Node): not part of Scripts/check, a CI job of its own
Scripts/build-website            # the site into website/dist/ (needs Node), then check its pages and links (--no-demo-app without a Developer ID)
./wrappa <arguments>             # the CLI from this checkout, built first when its sources changed
swift test --filter <name>       # some of the root package's tests; (cd cli && swift test) for the CLI's
```

The other scripts in `Scripts/` (releases, the launcher's GUI check, the VS Code extension,
the demo app, deploying) each say what they do at their top. Development uses Xcode's
toolchain: Swift Testing has failed under the Command Line Tools alone.

While working, run the part a change touches: `cli/` → `cli`; docs, DocC and formatting
→ `lint`; the builder, the launcher, stores and handlers → `root-build-fixtures` and
`root-launch-fixtures`; the rest of `Sources/` → `root-unit`; `editors/` →
`Scripts/check-grammar`. Run every part before merging and at a milestone's end. Prefer
`Scripts/check --part` to a bare `swift test` for fixture targets: it caps the tests'
parallel width, without which fixtures can hit their time limits. A check that fails on something a change didn't touch is rerun once; if
it fails again, it's reported, not ignored.

## Rules the code keeps

- **Swift Testing**, not XCTest. Formatting is `swift format`'s (`.swift-format`);
  SwiftLint (`.swiftlint.yml`) owns the rules beyond it; both run `--strict`.
- **A warning is an error**: both packages build with `-Xswiftc -warnings-as-errors`, the
  root package with `-Xcc -Werror` too.
- **A test never blocks its thread**: Swift Testing runs on the cooperative pool's few
  threads (three on CI). Wait with `WrappaTestSupport`'s `waitForExit` and `runProgram`,
  or `Task.sleep`; never `usleep`, `Thread.sleep`, `waitUntilExit()` or
  `readDataToEndOfFile()` (SwiftLint's `tests_never_block_a_thread`).
- **Nor does wrappa's async code**: synchronous code that waits on a program, a lock or a
  pause, reached from a step or a launch, runs through the kit's `offThePool`; a program
  alone is waited for with its `terminationHandler`.
- **A path keeps `/private`**: `standardizedFileURL`, `standardizingPath` and
  `resolvingSymlinksInPath()` drop `/private` only when the path exists, so two paths in
  one folder stop comparing alike. Use the kit's `HostPath.normalized` (by text) and
  `Access.realPath` (links followed), `MacPath` beneath `WineKit`, the CLI's own
  `normalized()`/`realPath()`, and in tests `WrappaTestSupport`'s `realPath`
  (SwiftLint's `paths_keep_private`, over `Sources/` and `Tests/`).
- **A built executable a test runs from a path of its own** is placed with
  `placeExecutable` (a hard link to the test process's copy) and its folder removed with
  `FixtureTree.remove`, never `FileManager.removeItem`: deleting a link while a process of
  the same file starts gets that process killed by syspolicyd
  ([docs/testing.md § "Hard-linked executables"](docs/testing.md#hard-linked-executables)).
- **Generated files are checked in**, each with a test that fails when it's stale
  (`Scripts/regenerate`'s header lists them). Run `Scripts/regenerate`, or the form a
  failing test names; it formats before rebuilding the launcher. Anything under the
  launcher's sources, comments included, changes its revision and needs it rebuilt.
- **The launcher never depends on the parser or planner**, and only it and `WineHostKit`
  may use AppKit (tests enforce both).

## Docs and code

The docs are the contract for what people and programs outside the code rely on; for
everything else, the code is the truth and the docs only explain it.

- **Public contracts** are: the Wrapp language (syntax, every instruction and its options,
  values, types, paths, scope, modules, stores, signals, processes and mounts, what's
  known when); what a built app does that a person or a `.wap` author can see; the formats
  other programs read (`wrappa-plan/1`, `wrappa-events/1`, `launch.json`, the extension
  protocol); the CLI's commands, flags, exit codes and machine-readable output
  (`--reporter json`); the Swift API's public products, errors and codes; the check ids;
  core modules' instructions. Not contracts (yet): the pretty build output (described,
  not specified: a consumer uses `json`), `store.json`, a lock's record,
  `wine-prefix.json`, the caches' layouts.
- **A contract is documented before or with its code**, in the same commit. When the docs
  and the code disagree, it's a bug, and which one is wrong is decided, not assumed. A
  difference that looks accidental is fixed in the code, with a test; one that looks
  deliberate (a comment, a commit or a test saying why) is raised with Callum.
- **Internal behaviour** (how the builder schedules, the sandbox profile's text, process
  containment, the launcher's internals, caches' mechanics): the code is the truth.
  Explain it where that helps someone working on wrappa, in a code comment or a
  contributor page, not as spec text.
- **Tests are written with the code**, in the same commit. A separate spec-first pass
  (docs, then fixtures, then code) is for a new public format or a redesign.
- **The spec reads as if it was always so**: no "now", "no longer" or "was changed to";
  removed behaviour is simply deleted.
- **A change isn't finished while a doc about a contract is wrong.** A new concept someone
  would need explained gets documented, not only commented; a new doc gets a row in
  [docs/README.md](docs/README.md), a new term a section in
  [docs/glossary.md](docs/glossary.md). Writing rules: [docs/writing-docs.md](docs/writing-docs.md).

### Citing the docs

A test cites the requirement it tests, when the docs state one; code cites the section
that explains why it does what it does. A citation is one line,
`docs/<path>.md § "<heading>"` (or `Sources/<Target>/<Target>.docc/<Article>.md §
"<heading>"`), the heading verbatim, backticks included, optionally followed by
`- <the claim>`; `CitationTests` fails one that doesn't resolve. Cite only a stated
requirement: a test of something the docs don't claim needs no citation. Code may cite a
contributor page (`docs/internals/`, `docs/testing.md`) for why it works as it does, never
`docs/ideas.md`, and cites the spec instead wherever it covers the same thing. A second heading of
the same page may follow the first (`§ "A", § "B"`). A block of tests on one requirement
cites it once.

```swift
/// docs/wrapp/stores.md § "How a lock is held" - a waiting build names the holder.
@Test func waitingBuildNamesTheHolder() async throws {
```

### Words

- **An instruction is a kind, a statement one use of it**: `RUN` is an instruction; the
  `RUN …` on line 3 is a statement. Docker's "instruction" covers both; wrappa's docs and
  code don't. A statement isn't a "line" (it can span several). "Node" (the parser's
  view) is said only in the code, the Architecture topic's docs, and the plan's format
  (`wrappa-plan/1`, whose fields name nodes), which links it to its definition.

## Commits

[Conventional commits](https://www.conventionalcommits.org), `type(scope): description`,
checked by cocogitto (`cog install-hook --all` once per clone; bump rules in `cog.toml`).
A release's notes list features, fixes, docs, performance and refactors under their
scopes, as written, so a message is written for someone reading the release.

- **Scopes**: `spec` (with `docs`, the spec's own changes), `syntax`, `lint`, `fmt`,
  `values`, `planner`, `builder`, `downloads`, `stores`, `signals`, `layers`, `install`,
  `launch`, `launcher` (the binary and its rebuilds), `handlers` (executable handlers and
  the extension points), `kit`, `api`, `modules`, `rosetta`, `wine`, `winekit`,
  `winehost`, `cli`, `website`, `editors` (the grammar and VS Code), `lsp`; none when a
  change spans many.
- **The description** is lower case, in the repo's style ("a launch's stores opened before
  its first step"), with no milestone prefix.
- Commits before 2026-12-13 were rewritten; each holds its old hash (`Rewritten-from:`),
  found with `git log --grep <hash>`.

Releasing wrappa and the VS Code extension: [docs/releasing.md](docs/releasing.md).

## Plans

- A plan or major change goes in `.local/plans/in-progress/`, and is copied to
  `docs/historical-plans/YYYY-MM-DD-title.md` when implemented. Historical plans are
  frozen: an edit that must be made is marked inline as post-implementation, dated, with
  who and why.
- Unless told otherwise, it includes: tests for every requirement, written with the code;
  the docs of any contract it adds or changes; `docs/README.md` updated when `docs/`'s
  files change.
- `AGENTS.md` changes when a repo-wide convention or invariant does.
- If `.local/AGENTS.md` exists, read it and follow it too.
