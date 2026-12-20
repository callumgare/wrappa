# wrappa

wrappa builds macOS `.app` bundles from **`.wap` files**, written in
**Wrapp**, a Dockerfile-like language. wrappa is always the tool and library,
Wrapp the language, and what's built the app; a file alone is `app.wap` by
convention, and several are each named for what they are. This repo is a monorepo with the core Swift package (at the root, so
it can be depended on by URL), the `wrappa` CLI (`cli/`), and the website
(`website/`). The package's targets are in
[docs/implementation-notes.md § "The package's layers"](docs/implementation-notes.md#the-packages-layers),
and the order of the work was the implementation strategy plan, whose
milestones M0–M7 are built
([docs/historical-plans/2026-12-04-implementation-strategy.md](docs/historical-plans/2026-12-04-implementation-strategy.md)). The docs are the
contract for what others rely on, and the code is the truth for the rest
([Docs and code](#docs-and-code)).

## Working on wrappa

```sh
Scripts/check --record-signals # build and test both packages, then lint: what CI runs. Locally, ALWAYS with --record-signals
Scripts/check --record-signals --clean # the same, then remove both .build folders (disk space)
Scripts/check --record-signals --part root-unit # one part, as a CI job runs it: root-unit, root-build-fixtures, root-launch-fixtures, cli, lint (disk-images only when named)
Scripts/format           # format every Swift file in place, then write the core modules' Swift and the builder's revision
Scripts/rebuild-core-modules # write the core modules' generated Swift, and the list of their names, after a module's files or handlers change
Scripts/rebuild-revision # write the builder's revision (layer keys hold it) after Sources/ changes
Scripts/rebuild-launcher # rebuild the checked-in launcher after its sources change (format first)
Scripts/rebuild-icon     # recompile the generic app icon after assets/GenericWrappIcon.icon changes
Scripts/rebuild-rosetta-helper # rebuild the rosetta module's helper app after Modules/rosetta/helper/ changes (then format)
Scripts/check-launcher-gui --in-slot  # the launcher's windows, by hand: only in a Screen Slots login
Scripts/build-api-docs   # the Swift API reference with DocC: warnings as errors, coverage thresholds (Scripts/check runs it)
Scripts/check-docs       # the docs' forbidden text (fails) and long sentences (warns)
Scripts/build-website    # the whole website into website/dist/ (needs Node), then checks its pages and links (--no-demo-app without a Developer ID)
Scripts/build-demo-app <wrappa> # the home page's demo app, signed with a Developer ID and notarised (build-website runs it)
Scripts/deploy-website   # website/dist/ to wrappa.cals.cafe with cf (--dry-run to check first); CI deploys main
Scripts/build-release --out <folder> # the release's zip: wrappa universal and its bundle (--sign, --notarise: what the release workflow runs)
Scripts/set-version <version>        # write Wrappa.version and the builder's revision (the release workflow's version commit)
Scripts/rebuild-grammar  # write the grammar's JSON from its YAML, and wrappa's highlighting spans it's checked against
Scripts/check-grammar    # the grammar's checks and the VS Code extension's build (needs Node; a CI job of its own)
Scripts/package-vscode-extension # the VS Code extension's .vsix into editors/vscode/dist/
./wrappa <arguments>     # the CLI from this checkout, built first when its sources changed (from any folder)
swift test               # the root package's tests only
(cd cli && swift test)   # the CLI's
```

Development uses Xcode's toolchain (Swift Testing has failed under the
Command Line Tools alone); wrappa's users need neither.

| Path | Holds |
| --- | --- |
| `Package.swift`, `Sources/` | The core package, its targets its layers: `WrappaSyntax` (the parser), `WrappaExtensionKit` (public, on Foundation alone: `WrappaInstruction` and the other extension points' protocols, `StepContext`, signatures, `JSONValue`, the extension protocol's messages and the kit's server), `WrappaCoreInstructions` (`ADD`, `RUN`, `APP`, the folder checksum and wrappa's own unpackers, written against the kit), `WrappaValues` (what the planner and the launcher both compute: operators, values as text, the tagged expressions a plan keeps for a value known when reached), `WrappaPlanner` (and the highlighter, `Highlighting/`), `WrappaRuntime` (public), `WrappaExecutor` (sandboxed steps, downloads and the download cache, a launch's processes, executable handlers' processes and their pool), `CWrappaSystem` (macOS's C libraries the SDK has no headers for, such as libarchive, declared by hand; only `/usr/lib`, so the launcher may link it), `Wrappa` (public: the API and the builder), `WrappaLauncherRevision`, `WrappaLaunch` (a launch's logic with no AppKit: `launch.json`, its log, what its UI is asked to show), `WrappaCoreModules` (generated: the table of core modules' handlers a launcher serves), `RosettaKit` (public, plain Swift with no AppKit and no wrappa target: Rosetta's check, opening the helper, the wait), `DiskImages` (`hdiutil` under the Mac-wide attach lock, shared by the unpacker and `WineKit`, and `MacPath`, paths read as `WineKit` and `WineHostKit` read them; no product, no wrappa target), `WineKit` (public, plain Swift with no AppKit and no wrappa target: Wine's versions, environment and commands, the registry and its layers, the prefix's image and record, shutting Wine down, drives, links and a session's state on disk), `WineHostProtocol` (C: the app-embedded protocol's header, copied from wine-mac-builds unchanged, and one Mach message's send and receive), `WineHostKit` (public, AppKit, on `WineKit` and no wrappa target: Wine's host mode, its Mach service and the host that shows a program's windows as the app's own; wrappa's launcher doesn't link it), `WrappaRosettaHandlers` (the rosetta module's `ROSETTA::REQUIRE`, and its helper's files, generated), `WrappaRosetta` (public: the core module `Rosetta`, generated), `WrappaWineHandlers` (the wine module's handlers, an adapter over `WineKit`, and its data files, generated), `WrappaWine` (public: the core module `Wine`, generated), and `wrappa-launcher`, which may never depend on the parser or planner, and is, with `WineHostKit`, the one target that may use AppKit (tests enforce both) |
| `Sources/Wrappa/Resources/` | What ships with the library, checked in: the launcher, built universal by `Scripts/rebuild-launcher`, and the generic icon, compiled by `Scripts/rebuild-icon`. A test fails when either is stale |
| `cli/` | The `wrappa` CLI (module `WrappaCLI`), its own package so swift-argument-parser never reaches a caller, and the language server `wrappa lsp` runs (`WrappaLanguageServer`, a library, its JSON-RPC written by hand) |
| `editors/` | Wrapp's TextMate grammar (`grammar/`: its YAML source and the JSON built from it, checked in; its tests) and the VS Code extension (`vscode/`), one Node package; never part of wrappa ([docs/language-support.md](docs/language-support.md)) |
| `cli/Tools/gen-cli-docs/` | `gen-cli-docs` (target `GenCLIDocs`), a development tool in the `cli/` package, never part of wrappa: writes the website's CLI reference, a page per command, from `wrappa --experimental-dump-help`; its tests keep a snapshot of that JSON's shape |
| `website/` | The website, Astro Starlight: its configuration, its scripts (`sync-docs.mjs` copies the published docs in, `check-links.mjs` checks the built site), the home page (`src/pages/index.astro`, made of the components in `src/components/home/`), its demo app (`demo/`, built by `Scripts/build-demo-app`), and `deploy/` (the Cloudflare deploy's `cf` config, used by `Scripts/deploy-website`). Everything else in it is generated by `Scripts/build-website` and git-ignored ([docs/documentation-tooling.md](docs/documentation-tooling.md#building-the-site)) |
| `Sources/<Target>/<Target>.docc/` | Each public product's DocC catalog: its landing page and, in `Wrappa`'s, the articles *Architecture*, *The build pipeline* and *Integrating wrappa into an app*; in `WineHostKit`'s, *A program's windows in the app's own* (`HostMode.md`, host mode's whole contract); in `WineKit`'s, *A caller's own launcher* (`OwnLauncher.md`, what the library does for one). Tests cite these articles as they do `docs/`, and the articles cite `docs/` the same way. `Scripts/api-docs-coverage` holds each product's documentation-coverage threshold |
| `Tests/<Target>Tests/` | Each target's tests; `Tests/PackageTests/` checks the targets' boundaries and that every doc citation resolves |
| `Tests/WrappaTestHelper/` | `wrappa-test-helper`, a test-only C executable (never a product) that process fixtures and tests start: sleeps, writes lines, exits, daemonizes, holds a store's lock (`hold-lock`) ([Tests/Fixtures/README.md](Tests/Fixtures/README.md)) |
| `Tests/WineHostTestDriver/` | `wine-host-test-driver`, a test-only C executable (never a product): Wine's Mac driver played in a process of its own, so `WineHostKitTests` check the host's Mach rights across two rights spaces (forged notices, reply rights, descriptors); its commands are in its `main.c` |
| `Tests/WrappaTestHandler/`, `Tests/WrappaTestHandlerTypes/` | `wrappa-test-handler`, a test-only executable handler (never a product) that the `handlers/` fixtures register: it plays a transcript beside it, or serves its kit types, a library of their own so tests serve them in-process too ([Tests/Fixtures/README.md](Tests/Fixtures/README.md)) |
| `Modules/<name>/`, `Tests/CoreModules/testcore/` | A core module's `.wap` file and `module.json`, read by `Scripts/rebuild-core-modules`, which writes its Swift (checked in; a test fails when it's stale); `Modules/rosetta/` also holds its helper's sources (`helper/`) and the helper app built from them, checked in; `Modules/wine/data/` the wine module's version table (`versions.json`), embedded in its handlers; `testcore` is test-only, its handlers in `Tests/WrappaTestcoreHandlers/` (debug builds alone) and built as the program `wrappa-testcore-handler`, as the rosetta module's are as `wrappa-rosetta-handler` (`Tests/WrappaRosettaHandler/`) ([docs/implementation-notes.md](docs/implementation-notes.md#testing-core-modules)) |
| `Tests/WrappaTestSupport/` | Helpers for the root package's tests only, never a product: fixtures, JSON subset matching, citations, running programs, trees made from `tree.json`, and a local HTTP server (tests never reach the internet) |
| `examples/` | The examples gallery: an app each (`examples/<name>/app.wap`, its files, and a README whose `wrappa build` command gives its `--target` and `--allow-path`). `DocExampleTests` lints and plans each, and checks that a doc's `<!-- example: <path> -->` block equals its file |
| `Tests/LauncherGUI/` | The apps `Scripts/check-launcher-gui` builds and opens (a `.wap` file each), its window program and its probe, compiled by the script; never run by `swift test` |
| `Tests/WineHostCheck/` | A small host app (a package of its own, on `WineHostKit`) for checking a Wine program's windows in the app's own by hand, in a Screen Slots login only; `make-app.zsh` bundles it; never run by `swift test` |
| `Tests/Fixtures/<area>/<case>/` | Fixture cases, a boundary's behaviour as data ([Tests/Fixtures/README.md](Tests/Fixtures/README.md)) |
| `Scripts/` | Development scripts (zsh); they may use developer tools, wrappa never may |
| `cog.toml`, `.cog/` | cocogitto's configuration and the release notes' template ([Commit messages](#commit-messages)) |
| `.github/workflows/` | CI: `check.yml` runs `Scripts/check` on GitHub's macOS runners, a job for each part (`--part`) so they run at once, and `Scripts/check-grammar` on Linux, on each push to `main` and each pull request, and the real disk images' tests (`--part disk-images`) on each push to `main`, and as `release.yml`'s first job; `deploy-website.yml` builds the website on macOS and deploys it to wrappa.cals.cafe from Linux once `check.yml` passes on `main`, with the `website` environment's secrets ([docs/documentation-tooling.md](docs/documentation-tooling.md#deploying)); `publish-vscode-extension.yml` publishes the VS Code extension when a tag `wrapp-vscode-v<version>` is pushed ([Releasing the VS Code extension](#releasing-the-vs-code-extension)); `release.yml`, run by hand on `main`, releases wrappa: the version commit and its tag, the signed and notarised download on a GitHub release, and the Homebrew tap's bump, with the `release` environment's secrets ([docs/releasing.md](docs/releasing.md)); `retry-runner-shortage.yml` re-runs a `check` or `release` run's failed jobs, at most twice, when every one of them failed for want of a macOS runner |

- **Swift Testing**, not XCTest.
- **Formatting is `swift format`'s** (`.swift-format`); SwiftLint
  (`.swiftlint.yml`, `brew install swiftlint`) owns the rules beyond it,
  with the overlapping ones turned off. Both run in `--strict` mode in
  `Scripts/check`.
- **A test never blocks its thread**: Swift Testing runs tests on the
  cooperative pool's few threads (three on CI), so a test waits with
  `WrappaTestSupport`'s `waitForExit` and `runProgram`, or `Task.sleep`,
  never `usleep`, `Thread.sleep`, `waitUntilExit()` or
  `readDataToEndOfFile()`. A SwiftLint rule of `.swiftlint.yml`'s own
  (`tests_never_block_a_thread`) fails them in `Tests/` and `cli/Tests/`,
  except in the separate programs tests start.
- **Nor does wrappa's async code**: synchronous code that waits on a
  program, a lock or a pause (`DiskImages`, much of `WineKit`), reached
  from a step or a launch, runs through the kit's `offThePool`, a thread
  of its own; a program alone is waited for with its `terminationHandler`.
- **A path keeps `/private`**: Foundation's `standardizedFileURL`,
  `standardizingPath` and `resolvingSymlinksInPath()` take `/private` off a
  path under `/private/tmp` or `/private/var` only when it exists, so two
  paths in one folder stop comparing alike. `Sources/` uses the kit's
  `HostPath.normalized` (by its text) and `Access.realPath` (links
  followed), `DiskImages`' `MacPath` beneath `WineKit`, and the CLI its own;
  `.swiftlint.yml`'s `paths_keep_private` fails the three.
- **Locally, always run `Scripts/check --record-signals`**, never bare
  `Scripts/check` (CI runs it bare). The option records every `SIGKILL` and
  `SIGTERM` sent on the Mac while the tests run, with its sender
  (`eslogger`, as root through `sudo`; it needs `jq` and `gtimeout`,
  `brew install jq coreutils`), keeps them in `.build/signals/`, and ends by
  showing what was sent to each handler that exited before `hello`. It found
  why handlers were killed before `hello` (syspolicyd, through the tests'
  hard-linked executables: below); if such a failure shows up again, keep
  its record and report it (a handler's failure names its pid and when it
  ended, to look it up by). The hunt that found it:
  [docs/historical-plans/2026-12-17-handler-sigkill-before-hello.md](docs/historical-plans/2026-12-17-handler-sigkill-before-hello.md).
- **A built executable a test runs from a path of its own** (the test
  handler as a case's `bin/…`, the launcher in an app) is placed with
  `placeExecutable`, a hard link to the test process's own copy, and its folder removed with
  `FixtureTree.remove`, never `FileManager.removeItem`: a link deleted while
  a process of the same file starts gets that process killed by syspolicyd
  ([docs/implementation-notes.md § "Hard-linked executables in tests"](docs/implementation-notes.md#hard-linked-executables-in-tests)).
- **A warning is an error**: `Scripts/check`, and so CI, builds and tests
  both packages with `-Xswiftc -warnings-as-errors` (and the root package,
  which has C targets, with `-Xcc -Werror` too), so a change leaves no
  compiler warning behind.
- **Tests are written with the code**, in the same commit. Fixtures
  compare outputs as a subset (only what the case is about), and cite the
  requirement they test when the docs state one. A pass of fixtures of its
  own, before the code, is only for a new public format or a redesign
  ([Docs and code](#docs-and-code)).
- **A citation is one line**, `docs/<path>.md § "<heading>"` (or, for a
  library's contract kept in DocC, `Sources/<Target>/<Target>.docc/<Article>.md
  § "<heading>"`), the heading verbatim (backticks included), or the citation
  test fails.
- **Docs' Wrapp examples parse**: every fenced `wrapp` block in
  `docs/` is run through the parser, except one marked `<!-- expect: <check-id> -->`,
  which must fail `lint` with that check, and one marked `<!-- lint-clean -->`
  linted; a synopsis that isn't a `.wap` file is fenced as `text`.
- **An instruction is a kind, a statement one use of it**: `RUN` is an
  instruction; the `RUN …` on line 3 is a statement, and a `.wap` file is made
  of statements ([docs/glossary.md § "Statement"](docs/glossary.md#statement)).
  Docker's "instruction" covers both; wrappa's docs and code don't. Every
  statement uses an instruction of its context (`PARAM` is a signature's).
  "Node" (the parser's view, before it's known to be a statement) is said
  only in the Architecture topic's docs and the code, never in the Guide;
  nor is "line" used for a statement, which can span several.

### Commit messages

Commit messages are [conventional commits](https://www.conventionalcommits.org),
`type(scope): description`, checked by [cocogitto](https://docs.cocogitto.io)
(`cog.toml`). A release's version and its notes come from them alone: `feat`
bumps the minor, `fix` and `perf` the patch, and a breaking change (`feat!:`,
or a `BREAKING CHANGE:` footer) the minor while wrappa is 0.x. `docs`, `test`,
`refactor`, `style`, `build`, `ci` and `chore` bump nothing. The notes list
features, fixes, docs, performance and refactors, each under its scope, as
written; chores, CI, builds, style and tests are left out. So a message is
written for someone reading the release.

- **Run `cog install-hook --all` once per clone** (`brew install cocogitto`):
  its `commit-msg` hook refuses a message cog can't parse, which would
  otherwise vanish from the notes.
- **Scopes** name the area: `spec` (with `docs`, the spec's own changes),
  `syntax`, `lint`, `fmt`, `values`, `planner`, `builder`, `downloads`,
  `stores`, `signals`, `layers`, `install`, `launch`, `launcher` (the
  launcher binary and its rebuilds), `handlers` (executable handlers and the
  extension points), `kit`, `api`, `modules`, `rosetta`, `wine`, `winekit`,
  `winehost`, `cli`, `website`, `editors` (the grammar and the VS Code
  extension), `lsp` (the language server). Leave it out when a change spans many.
- **The description** is lower case after the colon, in the repo's usual
  style ("a launch's stores opened before its first step"), with no
  milestone prefix: a milestone goes in the body if it matters.
- Commits before 2026-12-13 were rewritten into this form. Each holds its old
  subject (`Original-subject:`) and hash (`Rewritten-from:`), so a hash a
  historical plan or handover quotes is found with
  `git log --grep <hash>`.

### Releasing the VS Code extension

The extension (`editors/vscode/`, ID `callumgare.wrapp`) is versioned apart
from wrappa, by `version` in `editors/vscode/package.json`.

1. Bump that version and commit.
2. Tag the commit `wrapp-vscode-v<version>`. The tag must match the version,
   or the workflow fails.
3. Push the tag, then approve the run in the `marketplaces` environment.

`publish-vscode-extension.yml` runs `Scripts/check-grammar`, builds with
`Scripts/package-vscode-extension`, and publishes to the VS Code Marketplace
(`vsce publish --oidc`) and, once the repository variable `PUBLISH_OPEN_VSX`
is `true`, Open VSX (`ovsx publish --trusted-publishing`).
It then makes a GitHub release with the `.vsix`, never marked latest, which
is for wrappa's own releases.

- **No tokens are stored**: both registries use trusted publishing (OIDC).
  Each has a policy naming the repository (`callumgare/wrappa`), the
  workflow (`publish-vscode-extension.yml`) and the environment
  (`marketplaces`): the Marketplace publisher's Trusted Publishing page, and
  Open VSX's trusted publishers settings.
- **The tag doesn't start with `v`**: `cog.toml`'s `tag_prefix` is `v`, so
  a `vscode-v…` tag would be read as one of wrappa's versions.

## What we're building

**The core product would be the wrappa swift library.** That library may be used by
third parties directly but our other products would also mostly be built around it. The
`wrappa` CLI parses arguments, calls the library and prints what
it returns.

## Updating the spec

The spec is a living document and updates to it should not read as a reaction to what the spec previously said. You
don't need to inplicitly or explicitly reference previous behaviour, just update so it reads as if it was always that
way. For example behaviour that is removed might simply just be able to be deleted without the spec specifically stating
that behaviour shouldn't occur (unless there's some ambiguity which requires us to specifically state that the behaviour
doesn't occur).


## Goals and principles

The goals, and the rules for design questions, are in
[docs/goals-and-principles.md](docs/goals-and-principles.md).

**Goal: works on a standard macOS install.** wrappa and the apps it builds
need neither Xcode nor the Command Line Tools, so nothing may depend on
`swiftc`, `clang`, `git`, `python3` or anything else they provide.

Principles:

1. **Adopt existing concepts/syntax/conventions where we can satisfy the
   assumptions that brings.** Docker first, but not only Docker. Something
   that only looks familiar gets a name of its own.
2. **Isolate where it can, to prevent accidents.** Best effort, not a security
   boundary. What reaches outside the app is written down in the `.wap` file.
3. **Keep simple cases simple, and add help as cases grow.** No boilerplate
   a simple app doesn't need; defaults for the common case; each feature
   adopted alone, when it's needed, without rewriting what's there.

## Documentation

`docs/` holds per-feature/area documentation. Read the one that covers what you are touching. The summaries are written to help indicate when it's likely useful for you to read. Reach for `AGENTS.md` when the material is more overview related, reach for `docs` when you want more in-depth info relating to a specific feature/area.

`docs/` is in two layers: the Guide (`docs/guide/`), which teaches in "you", and the Reference (every other published page, except the Architecture topic's notes and the tutorial that opens the Creating Modules & Extensions topic, `docs/extensions/first-handler.md`), the spec that tests cite. A rule is stated in the Reference first; the Guide never states one the Reference doesn't ([docs/documentation-tooling.md § "Single sources"](docs/documentation-tooling.md#single-sources)).

| Doc | Read it when |
| --- | --- |
| [docs/guide/](docs/guide) | Writing for beginners, or wanting the gentle version of a concept: the Guide layer, in "you" (install; tutorials: the first app, a game with saves, a Windows program; concepts: how wrappa works, syntax basics, for Docker users, app bundles and paths, stages (`STAGE` and `FROM`), values, stores, the sandbox, layers, signals, modules; how-tos: downloads, unpacking, settings, files from the Mac, saves, Windows installers, x86 programs, progress, a hanging installer, faster builds, signing, sharing steps with modules, your own instruction; troubleshooting a build and an app; the examples gallery). It says less than the Reference, links to it, and is never cited by tests |
| [docs/goals-and-principles.md](docs/goals-and-principles.md) | Before any design decision: the goal of working on a standard macOS install (no Xcode tools); adopt existing concepts, syntax and conventions where their assumptions hold; isolate where it can, to prevent accidents; keep simple cases simple, and add help as cases grow |
| [docs/execution-model.md](docs/execution-model.md) | Before touching the planner, the builder or the launcher, or deciding what a `.wap` file may compute where: how a `.wap` file is run, a build language first, the phases (`lint`, `plan`, `build`, `launch`) and which are deterministic, when a value is known (when planned, when reached), what may be computed when, the top level and the tree, following a build |
| [docs/glossary.md](docs/glossary.md) | Using a term the spec gives a meaning of its own (statement, context, handle, watcher, armed, trigger, store key, …), or adding one: a summary table by area, then a section per term to link to |
| [docs/architecture-glossary.md](docs/architecture-glossary.md) | Using a term only wrappa's architecture docs need (node), or adding one: it extends docs/glossary.md, for the Architecture topic's pages and any other page using such a term |
| [docs/wrapp/overview.md](docs/wrapp/overview.md) | Touching the parser or anything that reads `.wap` files, as a starting point: what a `.wap` file is, a summary of its syntax, and a map of the other `docs/wrapp/` pages |
| [docs/wrapp/syntax.md](docs/wrapp/syntax.md) | Touching the lexer, the parser or `fmt`, or anything about how a line is read: the one line shape (`keyword item* [= expression] [AS name] [body]`), what a signature tells the parser, words and quoting, options, what follows `=`, a raw command, names and `AS`, handles and values, case, how the syntax may change |
| [docs/wrapp/paths.md](docs/wrapp/paths.md) | Touching anything that reads or resolves a path, or adding a path scheme to a module: a path in the app or on the Mac, paths given to wrappa (links followed), paths with a scheme and where one can be written, wrappa's own schemes (`stage://`, `store://`, `http`, `https`), and a list of those core modules add |
| [docs/wrapp/instructions.md](docs/wrapp/instructions.md) | Touching any instruction's parsing, checking or running: every instruction, from `ADD` to `WHILE`, with its options, and the instructions of other contexts (`PARAM`, `FIELD`) |
| [docs/wrapp/input.md](docs/wrapp/input.md) | Touching `INPUT`, `--input` or anything that reads an input: declaring and giving one, its kinds of value, what an input's path or URL allows |
| [docs/extensions/first-handler.md](docs/extensions/first-handler.md) | Writing for extension authors new to handlers, or wanting the worked version of one: a tutorial, in "we", that writes a code instruction (`WRITE-SCRIPT`) with `WrappaExtensionKit` in a Swift package of its own, registers it, lints, plans and builds an app with it. Like the Guide, it says less than the Reference, links to it, and is never cited by tests |
| [docs/extensions/extension-points.md](docs/extensions/extension-points.md) | Touching `REGISTER`, custom instructions' lookup, unpacking, paths like `wine://C:\…` and `stage://…`, `EDIT`'s editors, how a `RUN`'s command is run, or what a watcher can watch: the extension points (`INSTRUCTION`, `UNPACKER`, `PATH-SCHEME`, `EDITOR`, `COMMAND-RUNNER`, `MOUNT-TYPE`, `TOOL`, `WATCHABLE`), a command runner's options, a mount type's settings and replacing its target, a module's tools, a handler as a block or a program, `${handler.…}`, which handler is used (newest first), resolving, running and downloading a scheme's paths, `http`/`https` as replaceable schemes, wrappa's own watchables |
| [docs/extensions/executable-handlers.md](docs/extensions/executable-handlers.md) | Touching a handler that's a program (an executable handler: `REGISTER INSTRUCTION <name> <path>`, an unpacker's, path scheme's, editor's, command runner's, mount type's, tool's or watchable's) or `WrappaExtensionKit`: what it's asked when (lint, plan, build, launch), a code instruction's signature and the handle it returns, its steps, declared calls and downloads, what it may reach and call, where it can be used, and running in a launch |
| [docs/extensions/extension-protocol.md](docs/extensions/extension-protocol.md) | Touching how wrappa talks to an executable handler, or writing one: the JSON messages (`hello`, `request`, `response`) on their own descriptor (fd 3), each provider's actions and phases, a watchable's `watch`, `signature` and its schemas, `describe`'s `returns`, the `lint` phase's unknowns, steps, resolving, the handler's own `call` and `download` requests, needs and sandboxes, processes |
| [docs/wrapp/blocks-and-scope.md](docs/wrapp/blocks-and-scope.md) | Touching blocks, contexts, the top level or how a name is looked up: contexts (what each kind of body holds, and what a node is in it), scope blocks (`STAGE`, `REGISTER`, `SIGNAL`) and plain blocks (`IF`, `FOR`, `LAUNCH`, `LAYER-HINT`, `ON`, …), the two types of scope (inherited scope, passed on through `FROM` like Docker's `ENV`; lexical, for `PARAM`), a returned handle's name, declaration order, the default build |
| [docs/wrapp/stores.md](docs/wrapp/stores.md) | Touching stores or locks: who shares one (`--shared-by=app-bundle-id`, or `key`), its store key (`--key`), two declarations of one store, its identity in a step's key and `rebuild-on-contents-change`, mounting, seeding, a returned store, where they live (`contents/`, `store.json`, the lock's link), how a lock is held (keyed locks, `flock`, its file, its holder) |
| [docs/wrapp/states-and-signals.md](docs/wrapp/states-and-signals.md) | Touching `STATE`/`SET`, `SIGNAL`, `ON`, `TRIGGER`, `--monitor-process`, watchers, or what's replayed from a layer: one state with one value along the run order, following a build by its signals' triggers, the run order, declaring a signal with parameters, arming it, a trigger's data, watching a process |
| [docs/wrapp/processes-and-mounts.md](docs/wrapp/processes-and-mounts.md) | Touching `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, a `RUN`'s leftover processes, or anything that runs beside a step: what's alive when, why no layer is kept while something is, `RUN --mount` as the one-step form, what ends a process or mount, ending one early (`--fail-when`, `--done-when`, `--timeout`), in a launch, a command runner's part |
| [docs/wrapp/value-expressions.md](docs/wrapp/value-expressions.md) | Touching `${…}` or an expression: namespaces, brackets, operators, scopes and what's an error |
| [docs/wrapp/types.md](docs/wrapp/types.md) | Touching `--kind` (`INPUT`, `PARAM`, `FIELD`, `RETURN`), `REGISTER KIND`, a signature's schemas or how a value is checked: values as JSON, records of values only, handles, text with a meaning, the schema language and its JSON form (a subset of JSON Schema), booleans given bare, a trigger's data |
| [docs/building/planning.md](docs/building/planning.md) | Touching the planner or `wrappa plan`'s output: what a plan holds, the disk space it estimates, the plan as JSON and its schema (`wrappa-plan/1`, what an app's `launch.json` holds) |
| [docs/building/layers.md](docs/building/layers.md) | Touching the layer cache: keys, when layers are kept and restored, pruning |
| [docs/building/caching.md](docs/building/caching.md) | Touching anything a build keeps between builds: the download cache, and where the layer cache and cache stores fit |
| [docs/app-runtime.md](docs/app-runtime.md) | Touching the launcher or anything about what a built app does when opened: the person's files, launching, what's done before the first step, the launch's processes (`WRAPPA_LAUNCH`, waiting for what a step started), the error window, quitting, exit statuses, the Dock, logs, another executable in the launcher's place (`APP --executable`), stores and locks |
| [docs/modules/overview.md](docs/modules/overview.md) | Touching `USE`, or anything that resolves a name across `.wap` files: importing a `.wap` file, module names and `::` namespacing, a module's params (`PARAM`, given on `USE`) and its one instance in a build, its stores, `DIRECTLY`, core modules |
| [docs/modules/wine.md](docs/modules/wine.md) | Touching the wine core module or its libraries (`WineKit`, and `WineHostKit` for host mode; host mode's and a caller's own launcher's contracts are DocC articles): `WINE::INSTALL` and its stages, named by wine-mac-builds build id (`wine::macfixes-11.23-build4`), versions and their features (`has`), `WINE::PREFIX` (`--create`, `--pack`, `--unpack`, `--delete`), the Windows user `wrappa`, running programs (its command runner and options, sharing a server with `START wineserver`, shutting Wine down), `wine://` paths at build and launch, `EDIT --registry`, `WINE::WINETRICKS`, Direct3D 10 and 11 (`WINE::DXMT`, `WINE::DXVK`, `WINE::BUILTIN-DIRECT3D`), drives (`WINE::DRIVE`, the `wine::drive` mount, discs and their labels, the `app` link), `wine::link`, registry layers (`wine::registry`), the prefix in a disk image, its record (`wine-prefix.json`) and its shadows, its stores, a caller's own launcher (`APP --executable`), its signals, its tools (`wrappa module wine audit`, `shadows`) |
| [docs/modules/rosetta.md](docs/modules/rosetta.md) | Touching the rosetta core module or anything that runs x86_64 code on Apple silicon: `ROSETTA::REQUIRE` at build and launch, the x86_64 helper app that has macOS offer Rosetta, and a caller's own launcher's part |
| [docs/isolation.md](docs/isolation.md) | Touching anything that reads or writes outside the app, `RUN`'s sandbox, allowed paths, the network, or who shares a store: what a build and an app may reach, and why (a launch is unsandboxed, for now) |
| [docs/cli.md](docs/cli.md) | Touching the `wrappa` CLI: every command (`wrappa module`, a module's tools, included), flag, output format and exit code, what `lint` checks and `fmt`'s style, `wrappa build`'s table (its reporters, detail levels and what each row shows) |
| [docs/check-ids.md](docs/check-ids.md) | Adding or changing a check id, or a problem `lint`, `plan` or `build` reports: a section per id, what it means, a `.wap` file with the mistake (`<!-- expect: <id> -->`, so `lint` must report it) and its fix, or when it's reported where one file can't show it |
| [docs/swift-api.md](docs/swift-api.md) | Touching the package's public API, or anything a caller (an app using wrappa) does: configuring, describing a build, checking and planning, building, the builder's events and their JSON (`wrappa-events/1`) and its JSON Schema (`docs/building/wrappa-events-1.schema.json`), staging and installing, reading an app, errors and their codes, `WrappaRuntime` for a caller's own launcher, in-process handlers, the public products |
| [docs/language-support.md](docs/language-support.md) | Touching Wrapp's highlighting, the TextMate grammar, the VS Code extension or `wrappa lsp`: what's highlighted (TextMate scope names and semantic tokens), the grammar's limits, the extension, the language server (what it checks when, syntax-only mode), the site's and GitHub's colouring, `wrappa build`'s colours |
| [docs/releasing.md](docs/releasing.md) | Cutting a release of wrappa, or touching `release.yml`, `Scripts/build-release` or `Scripts/set-version`: the version (cocogitto's, or given) and pre-releases, the version commit `main` holds, what the workflow does, what the download holds and how it's signed and notarised, the `release` environment's secrets, the Homebrew tap's bump, recovering from a failed run; unpublished |
| [docs/documentation-tooling.md](docs/documentation-tooling.md) | Touching the website, DocC catalogs or doc generators, or deciding where a piece of documentation belongs: which docs are published, the checks that keep docs current (doc examples parsed, spec–parser and `--help` agreement, DocC warnings and coverage), building the site and deploying it with `cf` |
| [docs/writing-docs.md](docs/writing-docs.md) | Writing or changing any page in `docs/`, the README or a DocC article: the two layers, what must not break (cited headings), what's kept out of published pages, sentences, words, callouts ("Not yet supported", "Familiar with Docker?", Errors tables), a Reference section's shape, examples and their markers; unpublished |
| [docs/implementation-notes.md](docs/implementation-notes.md) | Planning an implementation, or when an idea comes up about how something might be built: ideas not yet decided, such as the package's layers, code-backed instructions, core modules compiled in; what spikes found about macOS (containing a step's processes, a step's sandbox profile, hiding the developer tools in tests) |
| [docs/historical-plans/](docs/historical-plans) | Wanting to know why something was built the way it was; frozen at implementation time |

wrappa started as a copy of Second Chance's `.wap` file builder. That history (why, the deviations from it, and its set-aside module features) is kept out of `docs/`, in `.local/second-chance/` (git-ignored, so only in Callum's clone and git history).

### Linking terms

A doc links a term to its section in [docs/glossary.md](docs/glossary.md)
where it first uses it (`[trigger](glossary.md#trigger)`), so a reader
can look up any word the spec gives a meaning of its own. A new term gets a
row and a section there. A term only the architecture docs need (`node`) is
in [docs/architecture-glossary.md](docs/architecture-glossary.md) instead,
which extends the glossary; the site's six topics, and which docs are in
each, are in [docs/documentation-tooling.md § "Single sources"](docs/documentation-tooling.md#single-sources).

### Citing the documentation

If the docs provide some relevant and useful info about the behaviour or context of some code then you should cite the relevant section in a code comment. Citations should be in the form of `docs/<file>.md § "<heading>"` (or a DocC article's, `Sources/<Target>/<Target>.docc/<Article>.md § "<heading>"`), optionally followed by `- <the specific claim>` where the section covers several.

Citing docs is especially important for tests which should cite the requirement they are testing whenever such a requirement is listed in the docs. For example:

```ts
/** @see docs/terminal-output.md § "Defaults decide what happens in tests" */
it("takes the default when nothing can answer the prompt", () => {
```

A test name says what the code does; the citation
says _why anyone decided it should_, so someone who breaks the test can go and
read the reasoning instead of guessing at it from the assertion - and someone
changing the documented behaviour can find every test that depends on it with a
grep.

When a whole `describe` block covers one requirement, cite it once on the block rather than on every test inside it.

An agreed note in [docs/implementation-notes.md](docs/implementation-notes.md)
may be cited the same way, as it's a decision a test can enforce; cite the
spec instead wherever it covers the same thing, and never an idea or a
leaning.

Make sure you only cite a stated requirement. A test for something the docs do not claim needs no reference, and inventing one to fill the slot makes the docs look more prescriptive than they are.

### Docs and code

The docs are the contract for what people and programs outside the code rely
on; for everything else, the code is the truth and the docs only explain it.

- **Public contracts** are: the Wrapp language (syntax, every instruction and
  its options, values, types, paths, scope, modules, stores, signals,
  processes and mounts, what's known when); what a built app does that a
  person or a `.wap` author can see; the formats other programs read
  (`wrappa-plan/1`, `wrappa-events/1`, `launch.json`, the extension
  protocol); the CLI's commands, flags, exit codes and machine-readable
  output (`--reporter json`); the Swift API's public products, errors and
  codes; the check ids; core modules' instructions. Not contracts (yet):
  the pretty build output (described, not specified: a consumer uses
  `json`), `store.json`, a lock's record, `wine-prefix.json`, the caches'
  layouts.
- **A contract is documented before or with its code**, in the same
  commit. When the docs and the code disagree, it's a bug, and which one is
  wrong is decided, not assumed: the code doesn't win by default. A
  difference that looks accidental is fixed in the code, with a test; one
  that looks deliberate (a comment, a commit or a test saying why) is
  raised with Callum.
- **Internal behaviour** (how the builder schedules, the sandbox profile's
  text, process containment, the launcher's internals, caches' mechanics):
  the code is the truth. Explain it where that helps someone working on
  wrappa (a DocC article of the target, a code comment), not as spec text.
- **Tests are written with the code.** A separate spec-first pass (docs,
  then fixtures, then code) is for a new public format or a redesign, where
  writing it first catches design gaps.

### Maintenance

- A change should not be considered finished if there is wrong/out-of-date info about a contract in `docs/`.
- When code has to disagree with the docs about a contract (implementing it
  shows the doc is wrong, unclear or can't be done), the doc is fixed in the
  same commit as the code, never left for later.
- A change that adds a concept someone would need explained — a new dialect, a
  new attribute namespace, a new output style — gets it documented in the
  relevant doc, not only in code comments.
- A new doc gets a row in the table above, and a new term a section in
  `docs/glossary.md`.
- Each module wrappa ships (a core module, such as `wine`) is documented in
  its own file in `docs/modules/`, named after the module (`wine.md`), with
  a row in the table above. What's true of every module (importing,
  namespaces, core modules) stays in `docs/modules/overview.md`.
- The spec docs say what wrappa does, not how it's built. An idea about how
  to build something goes in `docs/implementation-notes.md`, dated and marked
  idea, leaning or agreed, not in the spec doc.
- You should create new plans under `.local/plans/in-progress/` and when the plan is implemented it should be moved to `docs/historical-plans/`
- `AGENTS.md` itself changes when a repo-wide convention or invariant does: a
  new lint rule, a new mocking boundary, a new directory with rules of its own.
- Frozen plans under `docs/historical-plans/` are exempt from all of the above.
  They are not updated as the code moves on. If one has to be edited because it
  is actively misleading someone, mark the edit inline as post-implementation,
  dated, with who changed it and why — never a silent rewrite.

## Additional Info

If the file `.local/AGENTS.md` exists please read that and follow any instructions there too.

## Creating Plans/Making Major Changes

Unless the user explicitly indicates otherwise the plan or major change should include:

- [ ] Adding full tests for all requirements, written with the code (a spec-first fixture pass only for a new public format or a redesign).
- [ ] The docs of any public contract it adds or changes, in the same commit as the code ([Docs and code](#docs-and-code)).
- [ ] The plan file created in (or an exact copy put into) the `docs/historical-plans` directory with the filename `YYYY-MM-DD-title.md`.
- [ ] A docs/*.md file should be added when working on a feature that isn't covered by the existing docs, or if there is already an existing relevant doc it should be updated. If adding new feature that is a superset of an existing feature with an existing doc file consider renaming the existing file under the new superset feature name and placing its existing contents into a new section dedicated to that subfeature.
- [ ] If the `docs/` file structure or any filenames in it have changed, AGENTS.md is updated so that every file is listed in the docs table and optionally if useful it's also linked in relevant sections elsewhere in the document (no more than 2 times).
