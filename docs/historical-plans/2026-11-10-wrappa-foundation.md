# Plan: wrappa foundation (spec, monorepo, lint/plan/fmt/build v1)

> *Post-implementation, 2026-12-20, Claude (moving it from `.local/plans/in-progress/`): its spec and layout were carried out; its phases were replaced by [the implementation strategy](2026-12-04-implementation-strategy.md), whose milestones M0–M7 are built.*

Date: 2026-11-10. Status: spec rewritten 2026-11-13 to match Second Chance,
awaiting review before any code.

## Goal

Rebuild Second Chance's `.wap` file → `.app` builder as a standalone project,
wrappa: a Swift package, a `wrappa` CLI on top of it, and a website documenting
both. **The spec's first draft is Second Chance's** (`~/repos/second-chance/docs/wrappfile.md`,
`wrapp-build.md`, `wrapp-launch.md`, `program-bundles.md`, `dev-cli.md`, and
its bundles' and modules' `.wap` files): wrappa differs only where Callum has
decided it should, and each such deviation is recorded in the affected doc
([second-chance.md](../second-chance.md)). Copying it is a known
starting point, not wrappa's source of truth: deliberate deviations come after.
**It is a fresh implementation**: Second Chance's code may be read to understand
a behaviour while writing the spec, but is not consulted or copied while
implementing.

## The spec

| Doc | Covers |
| --- | --- |
| [docs/goals-and-principles.md](../goals-and-principles.md) | Work on a standard macOS install without Xcode tools; borrow what's familiar where its assumptions hold; isolate where it can, to prevent accidents |
| [docs/second-chance.md](../second-chance.md) | Why the first draft copies Second Chance, and the rules for differing |
| [docs/wrapp/](../wrapp/overview.md) | The Wrapp language: overview and syntax, instructions, stores, states and signals, value expressions |
| [docs/building/](../building/planning.md) | Build planning, the layer cache, and the download cache |
| [docs/app-runtime.md](../app-runtime.md) | The person's files, the core's launch, stores and locks, isolation, deviations |
| [docs/modules/overview.md](../modules/overview.md) | Importing `.wap` files with `USE`, names and namespaces |
| [docs/second-chance-modules.md](../second-chance-modules.md) | Second Chance's module features, set aside |
| [docs/isolation.md](../isolation.md) | File system access outside the app, `RUN`'s sandbox, the network, store scope |
| [docs/cli.md](../cli.md) | `wrappa lint`, `plan`, `build`, `fmt`, `store`, `clean layers`, `hash` |
| [docs/documentation-tooling.md](../documentation-tooling.md) | Docs tooling review and decision |

Out of scope for v1: Second Chance's module features (engines, path types,
module instructions, options and watches), set aside in
[second-chance-modules.md](../second-chance-modules.md). wrappa's
modules, `.wap` files imported with `USE`, are in scope ([modules/overview.md](../modules/overview.md)).

## Repository layout

> **Targets replaced 2026-12-09** by implementation-notes.md § "The
> package's layers" ([the implementation strategy](2026-12-04-implementation-strategy.md),
> D2). The rest of the layout (`cli/`, `Tools/`, `assets/`, `website/`)
> stands.

```text
wrappa/
  Package.swift              # the core package, at the root so other projects can depend on it by URL
  Sources/
    WrappfileSyntax/         # lossless syntax tree, parser, values
    WrappfileFormat/         # the formatter
    WrappaBuild/             # checker, planner, runner, core instructions, mounts, stores and locks, layer cache, states and events
    WrappaLauncher/          # the executable laid into every app: the core's launch, its stores and locks, logs
    Wrappa/                  # umbrella library re-exporting the public API; holds the top-level DocC catalog
  Tests/…                    # one test target per source target
  Snippets/                  # DocC snippets, compiled with the package
  cli/
    Package.swift            # depends on the root package by path, and on swift-argument-parser
    Sources/wrappa/          # the CLI
    Tests/
  Tools/
    gen-cli-docs/            # dump-help JSON → Markdown pages (run by the website build)
  assets/
    GenericWrappIcon.icon    # the default app icon (Icon Composer), from Second Chance's template
  website/                   # Astro Starlight
  docs/                      # specs and contributor docs (the published ones are listed in documentation-tooling.md)
```

**Why `Package.swift` is at the root**: SwiftPM can only depend on a package by
URL when its manifest is at the repository root. Putting the CLI in its own
package under `cli/` keeps swift-argument-parser out of integrators' dependency
graphs.

**Why the launcher is in the core package**: an integrator building apps needs
the launcher, which the build lays into every app as Second Chance lays in its
template. How it's located and embedded is decided in phase 3.

## Phases

> **Replaced 2026-12-04** by the milestones in
> [the implementation strategy](2026-12-04-implementation-strategy.md),
> which build a walking skeleton first rather than one layer at a time.
> Kept for what each phase lists.

Each phase ends with its tests passing, its docs current, and `wrappa fmt
--check` clean over the test `.wap` files. Tests cite the doc section of each
requirement they test (`AGENTS.md § "Citing the documentation"`).

### Phase 0: scaffolding

- Root package and `cli/` package with empty targets, swift-format config and
  SwiftLint config. CI on macOS runners: build, test, lint, DocC
  `--warnings-as-errors`.
- Website skeleton (Starlight) that publishes the docs listed in
  documentation-tooling.md § "Single sources", the DocC output under `/api/`, and
  the generated pages.
- AGENTS.md: build/test commands, the layout above, and lint conventions.

### Phase 1: syntax, fmt

- `WrappfileSyntax`: the lossless tree (comments, blank lines, continued lines),
  words and quotes, options, blocks (`IF`, `REGISTER`, `LAYER-HINT`, `SIGNAL`),
  `${…}` with namespaces and brackets, `USE` and `:` names.
- `WrappfileFormat`: the style. Round-trip tests: formatting is
  idempotent and changes no plan.
- CLI `wrappa fmt`. A fixture set of `.wap` files, with modules, must
  format idempotently.

### Phase 2: checking, plans

- The checker (cli.md § "wrappa lint") and the planner (building/planning.md): values
  and scopes, states and whether a step may read one, the order of stages that
  set the same state, custom instructions, `IF`, signals and `ON`, stores and locks declared,
  allowed folders (`--allow-path`), the launch and `APP` recorded.
- CLI `wrappa lint` and `wrappa plan`.

### Phase 3: build and launch

- The runner: stage trees (clones), core instructions (`ADD` with the
  download cache, `EDIT --ini/--plist`, a shell `RUN` under
  `sandbox-exec`, and the checks on paths outside the app), `bind`/`fetch`/`store`
  mounts, store locks and declarations, `RUN --when-started`/`START` and the
  watcher, `ON` in a stage, state changes and the builder's events
  (wrapp/states-and-signals.md).
- The layer cache: keys, `LAYER-HINT`, restore and replaying state changes, pruning.
- Laying in the launcher, writing the launch and `Info.plist`, the app id, signing.
- `WrappaLauncher`: the core's launch, the stores it reads and their locks, the loading and error
  windows, quitting, logs.
- The folder checksum (`ADD --checksum` of a folder, its NAR hash), tested against hashes `nix-hash`
  gives for a fixture tree (executable files, symlinks, empty folders).
- CLI `wrappa build`, `wrappa store`, `wrappa clean layers`, `wrappa hash`.

### Phase 4: website

- The CLI page generator, the docs-example test, the spec/parser agreement
  tests, the `--help`/cli.md agreement test, and deployment.

## Open questions for the user

1. **Second Chance's engines.** v1 builds apps from copied and downloaded
   files and sandboxed shell `RUN`s, with a core launch (`LAUNCH MacOS/tool`),
   and modules are imported `.wap` files. Second Chance's bundles run Wine,
   ScummVM, DOSBox and Basilisk II through Swift engines, which are set aside
   (docs/second-chance-modules.md). When should those be decided: as
   `.wap` file modules that install and run an engine with `RUN`, or something
   more?
2. **The proposed deviations**, each marked in its doc: leaving out what is
   Second Chance the app's (its vocabulary, `sc` commands, reports,
   update check, file moves from former bundle ids), naming Second Chance's
   folders after wrappa (`~/Library/Caches/wrappa/`).
3. **Isolation for a core launch.** Isolation is best effort, against
   accidents ([isolation.md](../isolation.md)). A shell `RUN` now
   runs under `sandbox-exec`, as in Second Chance, but a program the core
   launches runs unsandboxed. Should a core launch be sandboxed too (a
   deviation)? Tried 2026-11-13: Wine runs under a deny-by-default
   profile once local sockets and `mach-register` are allowed, and the
   sandbox refuses writes Wine's drive hiding can't (`\\?\unix\`). Its one
   distributed notification (`WineAppWillActivateNotification`, for passing
   focus between Wine processes on macOS 14+) can only be allowed with every
   other one, as `distributed-notification-post` takes no name filter.
4. **Website hosting**: GitHub Pages or elsewhere, and the domain. *Answered 2026-12-11 (Callum): Cloudflare, deployed with `cf`, to `wrappa.cals.cafe`.*

Decided:

- **App id required. Decided 2026-11-13 (Callum).** As in Second Chance.
- **Stages are blocks, and the top level is the default build. Decided
  2026-11-14 (Callum).** `STAGE <name> [FROM <stage or path>]` … `END`. With
  no `--target`, the file's top-level steps are built; a file with none needs
  a target. Stages come in any order.
- **Two types of scope, by instruction. Decided 2026-11-14 (Callum).** Almost
  every declaration has inherited scope, like Docker's `ENV`: used below it in its
  stage, passed on through `FROM` (not `ADD stage://`), a top-level one every
  stage's, one in a `REGISTER` block made in the using stage. `PARAM`
  (`[--option] [--default=]`, `${param.…}`) has lexical scope, ending at its
  block's `END`. Tests: inheritance through `FROM` chains, none through
  `ADD stage://`, a body's `CONST` landing in the using stage and clashing on a
  second use, arguments by position and options by name.
- **`REGISTER` and extension points. Decided 2026-11-14 (Callum).**
  `REGISTER INSTRUCTION|UNPACKER|PATH-SCHEME`, a block or a program at a
  path on one line; no `INSTRUCTION` sugar. A path scheme declares a global
  name, written in full URL-style (`wine://C:\…`), with an optional short
  form (`--short`); declarative `--match`/`--to` (with `$1`)/`--separator`;
  `stage://<stage>/<path>` built in, no `ADD --from`. Unpackers (`--extension`,
  `--magic`) and short forms declare no
  name: the newest that matches wins, wrappa's own last; identical matchers
  are valid. Registrations in effect are fixed while planning; the handler
  is chosen once what it matches can be read, which for an uncached download
  is while building. Tests: an `INSTRUCTION` name clash, newest-first order
  across the stage, its `FROM` chain, the top level and two `USE`s, a
  registration below a step not applying, a deferred choice shown in the plan
  and reported, a handler's needs checked only when chosen, `${handler.…}`
  only in its block, full and short forms resolving wherever a path in the app is taken,
  `stage://` only where a path is read, a scheme name clash, a `RUN` handed
  to its handler, `fetch`'s
  `unpack=true`.
- **Executable handlers and the extension protocol. Decided 2026-11-14/15
  (Callum; three points Claude's, at his request).** A handler that's a
  program speaks `wrappa-extension/1`: a `hello` offering versions, then
  `request`/`response` with a provider, an action and a phase (`lint`,
  `plan`, `build`, `launch`). Each provider has its own actions
  (`describe`/`execute`; an unpacker's `match`; a path scheme's `resolve`
  and `download`). `describe` answers with steps (instructions, or execute
  steps with needs, calls and downloads) and may answer `sets`; a handler
  asks wrappa to `call` a declared instruction and `download` a declared
  path while it works. A path scheme can download its paths, and `http`/
  `https` are wrappa's own, replaceable. Docs in `docs/extensions/`
  (`executable-handlers.md`, `extension-protocol.md`); kit
  `WrappaExtensionKit`. Tests: the handshake picking a shared version and
  failing without one; `lint` asking every use, unknowns marked, `unchecked`
  reported without failing; a refusal for `used-in`; expansion of an
  all-instruction answer; an execute step's sandbox from its needs; an
  undeclared or out-of-order call failing the step, a declared one not made
  failing it at the end; a declared download skipped without error and one
  asked twice downloaded once; `sets` reaching a later `resolve`; resolve
  chains (to another scheme, to its own to download, a loop an error); a
  downloading scheme refused as a destination; a registered `https`
  replacing wrappa's; an unpacker chosen while building shown as decided
  when built; a launch answering only declared calls and downloads.
- **wrappa knows only `.wap` files. Decided 2026-11-13 (Callum).** Program
  bundles (manifests, editions, volumes, `allow-paths`, `updates`) stay Second
  Chance's; the caller gives the target, inputs and allowed folders.
- **`RUN` uses a shell. Decided 2026-11-13 (Callum).** As Docker's shell form
  does, and as Second Chance now does, sandboxed. It takes no `--env`: a
  command sets its environment with `env NAME=<value> …`.
- **Modules are imported `.wap` files. Decided 2026-11-13 (Callum).** `USE <path>
  [AS <name>]` or `USE <path> DIRECTLY` (a path starting `./`, `../` or `/`; a bare name is a core module), names as `<module>::<name>`, no values
  given to a module yet, module files held to the isolation rules
  (docs/modules/overview.md). Second Chance's module features are set aside
  (docs/second-chance-modules.md).
- **Updates are Second Chance's. Decided 2026-11-13 (Callum).** Moved to
  docs/second-chance.md; wrappa needs no notion of them.
- **Paths and access outside the app. Decided 2026-11-13 (Callum).** A relative
  path is in the app from `Contents/` (the `.wap` file's folder for a source),
  an absolute one is the Mac's; no translation. A build reads outside the app
  only what's allowed, pinned by a checksum, or inside an input's path
  (docs/isolation.md).
- **Mount target absent. Decided 2026-11-13 (Callum).** As in Second Chance.
- **Principles rewritten. Decided 2026-11-13 (Callum).** Two principles:
  borrow what's familiar where its assumptions hold (not only Docker), and
  isolate where it can, to prevent accidents (best effort, not security).
  Second Chance moved to its own doc as the first draft's origin, and "the
  library is the product" to AGENTS.md as a goal.
- **The first draft is Second Chance's. Decided 2026-11-13 (Callum).** The spec
  matches Second Chance exactly unless Callum specifically asks for a
  deviation, as a starting point rather than the source of truth. This
  replaced the earlier Docker-first spec (its `ARG`, `ENV`, `ENTRYPOINT`/`CMD`,
  `VOLUME`, `MOUNT`, `NETWORK`, containers and lint rules), and the questions
  that came with it.

## Checklist (from AGENTS.md)

- [ ] Full tests for all requirements, citing their doc sections
- [ ] This plan copied to `docs/historical-plans/2026-11-10-wrappa-foundation.md` when implemented
- [x] docs/*.md written for each feature area (principles, second-chance, second-chance-modules, isolation, modules, wrappfile, building, app-runtime, cli, documentation-tooling)
- [x] AGENTS.md docs table lists every file in `docs/`
