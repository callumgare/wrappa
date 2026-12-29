# Architecture

How wrappa is put together: who uses it, the processes a build and a launch
start, the Swift targets and why they're split as they are, and where to start
when you change something. It's for you if you're new to working on wrappa.
[README.md](README.md) maps every folder and doc. This page explains how the
parts fit together.

## Who uses wrappa

Five kinds of people meet wrappa, and each meets a different part of it:

- **Someone running the CLI** writes a `.wap` file and runs `wrappa build`.
  The CLI parses its arguments, calls the library and prints what it returns
  ([cli.md](cli.md)).
- **A Swift caller** is an app that links the `Wrappa` library and builds
  apps itself, such as a game launcher with a window of its own
  ([swift-api.md](swift-api.md)).
- **A handler author** writes the code behind a custom instruction, an
  unpacker or another extension point. Their handler is a program that wrappa
  talks to, or a Swift type a caller answers with in-process
  ([extensions/executable-handlers.md](extensions/executable-handlers.md)).
- **A module author** writes `.wap` files that other `.wap` files `USE`
  ([modules/overview.md](modules/overview.md)).
- **The person opening an app** never sees wrappa. They see the app and its
  launcher, which runs what the build recorded ([app-runtime.md](app-runtime.md)).

Each of them depends on a contract the docs specify, so a contract is
documented before or with its code ([AGENTS.md](../AGENTS.md#docs-and-code)).

## The repository's parts

The repository is one monorepo. These are the parts you'll work in most:

| Part | Holds |
| --- | --- |
| [`Package.swift`](../Package.swift), [`Sources/`](../Sources/) | The core package: the library, the launcher and the core modules' Swift. It's at the root so another package can depend on it by URL |
| [`cli/`](../cli/) | The `wrappa` CLI and the language server `wrappa lsp` runs, in a package of their own so swift-argument-parser never reaches a caller |
| [`Modules/`](../Modules/) | The core modules' `.wap` files (`wine`, `rosetta`), from which `Scripts/regenerate` writes their Swift |
| [`editors/`](../editors/) | The TextMate grammar and the VS Code extension, one Node package that wrappa never ships |
| [`website/`](../website/) | The Astro Starlight site, built from `docs/` by `Scripts/build-website` |
| [`Tests/`](../Tests/) | Each target's tests, the fixture cases (a boundary's behaviour as data), and the test-only programs and handlers |
| [`Scripts/`](../Scripts/) | Development scripts. They may use the developer tools, which nothing wrappa ships may |

## The processes

A build or a launch is several processes. Knowing which one you're in tells
you what it may reach and what it may use:

```mermaid
flowchart LR
  subgraph building ["Building"]
    builder["The CLI or a caller<br/>(the builder)"]
    steps["Steps<br/>each in its own sandbox"]
    pool["Executable handlers"]
    watch["The build watcher<br/>wrappa-launcher --watch-build"]
  end
  subgraph app ["The built app, when it's opened"]
    launcher["The launcher"]
    program["The app's program<br/>and a launch's steps"]
    launchHandlers["Executable handlers<br/>the launch uses"]
  end
  builder -->|"starts, under sandbox-exec"| steps
  builder <-->|"JSON lines on fd 3"| pool
  builder -->|"a pipe only it holds"| watch
  builder -->|"stages, signs and installs"| app
  launcher -->|"starts, unsandboxed"| program
  launcher <-->|"JSON lines on fd 3"| launchHandlers
```

- **The builder** is the process that runs wrappa's library: the `wrappa`
  CLI, or a caller's own app. It parses and plans in-process, then runs the
  plan's steps. Nothing in it runs a `.wap` file's commands itself.
- **Each step runs in a sandbox of its own.** A `RUN`'s shell, and everything
  it starts, runs under `sandbox-exec` with a profile that denies by default
  ([isolation.md § "RUN's sandbox"](isolation.md#runs-sandbox)). That's why a
  caller that's sandboxed itself can't build: the sandbox can't be made
  inside another.
- **An executable handler is a program wrappa talks to** in JSON lines on its
  descriptor 3 ([extensions/protocol/messages.md](extensions/protocol/messages.md)).
  A handler is asked questions while planning, in a planning sandbox. A pool
  keeps each process between those requests: it sends a request to one that
  isn't busy, or starts another, and ends them all when the planning ends. A
  step's work gets a process of its own, ended with the step, in a sandbox
  built from what the handler said it needs. A core module's handlers run in
  the builder's own process instead. So do a caller's in-process ones while
  they're only asked questions: their work still goes to their program
  ([swift-api.md § "In-process handlers"](swift-api.md#in-process-handlers)).
- **The build watcher** is the launcher that the `Wrappa` library ships,
  started with `--watch-build` as each build starts. It reads a pipe that
  only the builder holds. When the pipe ends without the word `done`, the
  builder has gone, however it went, so the watcher stops what the build's
  steps left running and detaches its disk images. It has nothing to do with a
  signal's [watcher](glossary.md#watcher).
- **The launcher** is the executable of every app wrappa builds. It reads the
  launch the build recorded, takes the stores' locks, and runs the program or
  the launch's steps ([app-runtime.md](app-runtime.md)). A launch is
  unsandboxed, on purpose ([isolation.md § "At launch"](isolation.md#at-launch)).
  The launcher serves the core modules' handlers itself and starts any other
  executable handler from the app.

## The targets

wrappa's Swift is split into targets by who needs them. A built app carries
only what runs a launch, so the launcher never contains the parser or the
planner. This diagram is drawn from `Package.swift` by
`Scripts/regenerate architecture`, and a test fails when it's stale. An arrow
means "depends on", and an arrow that another path already implies is left
out.

<!-- generated: targets (Scripts/regenerate architecture) -->
```mermaid
flowchart TB
  subgraph builder ["The builder only"]
    Wrappa["Wrappa"]
    WrappaPlanner["WrappaPlanner"]
    WrappaSyntax["WrappaSyntax"]
  end
  subgraph both ["The builder and the launcher"]
    CWrappaSystem["CWrappaSystem"]
    DiskImages["DiskImages"]
    WrappaCoreInstructions["WrappaCoreInstructions"]
    WrappaExecutor["WrappaExecutor"]
    WrappaExtensionKit["WrappaExtensionKit"]
    WrappaLauncherRevision["WrappaLauncherRevision"]
    WrappaRuntime["WrappaRuntime"]
    WrappaValues["WrappaValues"]
  end
  subgraph launcher ["The launcher only"]
    RosettaKit["RosettaKit"]
    WineHostKit["WineHostKit"]
    WineHostProtocol["WineHostProtocol"]
    WineKit["WineKit"]
    WrappaCoreModules["WrappaCoreModules"]
    WrappaLaunch["WrappaLaunch"]
    WrappaRosettaHandlers["WrappaRosettaHandlers"]
    WrappaWineHandlers["WrappaWineHandlers"]
    wrappalauncher["wrappa-launcher"]
  end
  subgraph callers ["Libraries for callers"]
    WrappaRosetta["WrappaRosetta"]
    WrappaWine["WrappaWine"]
  end
  WineHostKit --> WineHostProtocol
  WineHostKit --> WineKit
  WineKit --> DiskImages
  Wrappa --> WrappaExecutor
  Wrappa --> WrappaLauncherRevision
  Wrappa --> WrappaPlanner
  WrappaCoreInstructions --> CWrappaSystem
  WrappaCoreInstructions --> DiskImages
  WrappaCoreInstructions --> WrappaExtensionKit
  WrappaCoreModules --> WrappaCoreInstructions
  WrappaCoreModules --> WrappaWineHandlers
  WrappaExecutor --> WrappaCoreInstructions
  WrappaExecutor --> WrappaRuntime
  WrappaExecutor --> WrappaValues
  WrappaLaunch --> WrappaExecutor
  WrappaPlanner --> WrappaCoreInstructions
  WrappaPlanner --> WrappaRuntime
  WrappaPlanner --> WrappaSyntax
  WrappaPlanner --> WrappaValues
  WrappaRosetta --> Wrappa
  WrappaRosetta --> WrappaRosettaHandlers
  WrappaRosettaHandlers --> RosettaKit
  WrappaRosettaHandlers --> WrappaExtensionKit
  WrappaValues --> WrappaExtensionKit
  WrappaWine --> WrappaRosetta
  WrappaWine --> WrappaWineHandlers
  WrappaWineHandlers --> WineKit
  WrappaWineHandlers --> WrappaRosettaHandlers
  WrappaWineHandlers --> WrappaRuntime
  wrappalauncher --> WineHostKit
  wrappalauncher --> WrappaCoreModules
  wrappalauncher --> WrappaLaunch
  wrappalauncher --> WrappaLauncherRevision
```
<!-- end generated: targets -->

### The builder only

[`WrappaSyntax`](../Sources/WrappaSyntax/) is the parser. It reads a `.wap`
file into a lossless tree of [nodes](#node), and knows no instruction's
meaning. [`WrappaPlanner`](../Sources/WrappaPlanner/) gives the tree its
meaning: it binds each word to its slot, resolves names across stages and
modules, expands custom instructions, decides `IF`s and writes the plan.
`lint`, `fmt` and highlighting live there too. [`Wrappa`](../Sources/Wrappa/) is the library a caller links. It
holds the builder, the layer cache, staging, signing and installing, and it
ships the compiled launcher and the generic icon as resources.

### The builder and the launcher

These are what a build and a running app must agree on, so both link the
same code:

- [`WrappaExtensionKit`](../Sources/WrappaExtensionKit/) holds the extension
  points' protocols, the extension protocol's messages, signatures and
  `JSONValue`. A third party's handler links it and nothing else, so it
  depends on Foundation alone.
- [`WrappaValues`](../Sources/WrappaValues/) computes operators and tagged
  values. A value the launch works out comes to what planning would have
  worked out, because both run this code.
- [`WrappaRuntime`](../Sources/WrappaRuntime/) finds stores' folders,
  checks their declarations and takes their locks. It's public, so a caller's
  own launcher agrees with wrappa's.
- [`WrappaCoreInstructions`](../Sources/WrappaCoreInstructions/) is the code
  of wrappa's own instructions (`ADD`, `RUN`, `EDIT`, unpacking and the
  rest).
- [`WrappaExecutor`](../Sources/WrappaExecutor/) runs steps: the sandbox
  profile, containing a step's processes, mounts, downloads, signals' watchers
  and the handler pool. The build watcher is here too.
- [`DiskImages`](../Sources/DiskImages/) attaches and detaches disk images
  through `hdiutil`, under one lock for the Mac.
  [`CWrappaSystem`](../Sources/CWrappaSystem/) is C for the few calls Swift
  can't make itself, and links libarchive.
- [`WrappaLauncherRevision`](../Sources/WrappaLauncherRevision/) holds the
  launcher's revision, a hash of its sources. A build refuses a launcher whose
  revision isn't the library's, so a stale launcher can't ship.

### The launcher only

[`wrappa-launcher`](../Sources/wrappa-launcher/) is the executable: its
`main.swift` and its windows, in AppKit.
[`WrappaLaunch`](../Sources/WrappaLaunch/) is a launch's logic, with no
AppKit, so tests run it in-process with fakes.
[`WrappaCoreModules`](../Sources/WrappaCoreModules/) is a generated table of
every core module's handlers, which the launcher serves a launch's core
handlers from.

The core modules' handlers ([`WrappaWineHandlers`](../Sources/WrappaWineHandlers/),
[`WrappaRosettaHandlers`](../Sources/WrappaRosettaHandlers/)) and the
libraries beneath them ([`WineKit`](../Sources/WineKit/),
[`RosettaKit`](../Sources/RosettaKit/)) are drawn here because `Wrappa`
doesn't link them. The launcher is built once for every caller, so it holds
every core module's launch code. The builder gets a module's handlers only
when a caller links that module's product.

### Libraries for callers

[`WrappaWine`](../Sources/WrappaWine/) and
[`WrappaRosetta`](../Sources/WrappaRosetta/) are the core modules as a caller
gives them, in `Configuration`'s `coreModules`. Each holds its module's
`.wap` file as text, written from `Modules/` by `Scripts/regenerate`, and its
handlers. [`WineHostKit`](../Sources/WineHostKit/) shows a Wine program's
windows as the app's own, for a caller's own launcher, and
[`WineHostProtocol`](../Sources/WineHostProtocol/) is the C header of what
Wine's Mac driver sends it.

### Two rules the tests keep

- **The launcher never depends on the parser or the planner.** An app
  carries its launcher, and a launch has nothing to parse: the build recorded
  it, worked out, in `launch.json`. Keeping them out keeps the launcher small,
  and keeps a launch from re-deciding what the build decided. Beside
  `WrappaExecutor` and core modules' instruction code, it links `WineHostKit`,
  to show a Wine program's windows as the app's own.
- **Only the launcher and `WineHostKit` may use AppKit.** Everything else
  runs in a CLI, a test or a caller's background work, where AppKit has no
  place. `WrappaLaunch` keeps the launch's logic apart from its windows for
  this reason.

`Tests/PackageTests/BoundaryTests.swift` checks both. The public products,
and what a caller links for each, are in
[swift-api.md § "Where it lives"](swift-api.md#where-it-lives).

> **The launcher ships compiled.** wrappa builds apps on Macs with no
> compiler, so the `Wrappa` product carries a universal launcher, checked in
> at `Sources/Wrappa/Resources/wrappa-launcher`. Any change under the
> launcher's targets, a comment included, changes its revision, and
> `Scripts/regenerate` rebuilds it.

## A build

A build goes through the [phases](execution-model.md#the-phases) in order. It
plans first, then runs the plan's steps, then makes, signs and installs the
app:

```mermaid
sequenceDiagram
  participant C as The CLI or a caller
  participant P as The parser and planner
  participant B as The builder
  participant H as Handlers
  participant S as Steps, sandboxed
  C->>B: build(request), with an event handler
  B-->>C: build-started
  B->>P: the .wap file, its modules and the inputs
  P->>H: signature, describe, resolve
  H-->>P: answers
  P-->>B: the plan
  B-->>C: build-planned, carrying the plan's JSON
  loop each run, in the run order
    B-->>C: statement-reached
    alt its layer is in the cache
      B->>B: restore the layer
    else
      B->>S: run the step
      B->>H: a code instruction's work
      S-->>B: output and exit
      B->>B: keep a layer
    end
    B-->>C: statement-ended
  end
  B->>B: place the launcher, launch.json and handlers
  B-->>C: signing-started, signing-finished
  B->>B: move the app into staging
  B-->>C: installing-started, installing-finished
  B-->>C: build-finished
```

- **Planning is deterministic, and runs nothing.** The planner works out
  everything that can be known before a step runs, asking handlers only
  questions. The plan holds every value each step reads, which is what a
  [layer](glossary.md#layer)'s key is made from
  ([building/planning.md](building/planning.md)).
- **A caller follows the build by its events.** Each event about a
  statement after `build-planned` names a run in the plan's run order, so a reader looks the
  statement up in the plan's JSON. The CLI's table and `--reporter json` both
  draw from these events (`wrappa-events/1`,
  [formats/events.md § "The builder's events"](formats/events.md)).
- **The app is finished in the build's work folder**, signed there, then
  moved into [staging](glossary.md#staging). A build given a destination
  installs it in one swap, so a failed build leaves the app that was there
  as it was ([swift-api.md § "Installing"](swift-api.md#installing)).
- **A launch is planned with the build.** `LAUNCH` is planned as the steps
  are, and what it can't know until the app runs is left for the launcher to
  work out as it reaches it.

The DocC article
[*Integrating wrappa into an app*](../Sources/Wrappa/Wrappa.docc/IntegratingWrappa.md) tells
the same story from a caller's side.

### The parser and the planner

The parser and the planner turn a file's text into the plan in four passes
(the spec is [execution-model.md](execution-model.md) and
[wrapp/syntax.md](wrapp/syntax.md)):

```text
text ──lex──▶ tokens ──parse──▶ syntax tree (lossless, generic nodes)
                                     │  fmt works here
                                     ▼
                     bind: look up each keyword's signature,
                     read each word as its slot's type, resolve names
                                     │  lint works here
                                     ▼
                     typed tree (what each statement means)
                                     │
                     plan: work out what's known when planned,
                     expand custom instructions, decide IFs, check body contexts
                                     ▼
                ┌────────── the plan ──────────┐
                ▼                              ▼
     build steps (straight-line)      launch program (launch.json)
     run by the builder               run by the launcher's interpreter
```

- **A syntax tree** is the file as a tree of [nodes](#node), each with its exact
  text and position. *Lossless* means printing it gives back the file
  byte for byte, comments and spacing included, which is what `fmt` and an
  editor need.
- **Binding** is where a keyword's signature is looked up and each [word](glossary.md#word) is
  read as what its slot takes. Most errors a person makes are found here,
  with a line and column.
- **Planning is partial evaluation**: it runs the parts of the program it
  can and writes out what's left. That's the formal name for what the spec
  already does.
- **A hand-written recursive-descent parser in Swift**, not a parser
  generator: the grammar is small, and good error messages and recovery
  (carrying on after a mistake to report the next) matter more than speed.
  Highlighting is built on it too ([Highlighting](internals/language-tools.md#highlighting)).
- **Nothing here needs a tool outside macOS**: a parser, a schema checker
  and an interpreter, in Swift, compiled when wrappa is.

## A launch

Each time someone opens the app, macOS runs its launcher, which runs the
launch the build recorded:

```mermaid
sequenceDiagram
  participant M as macOS
  participant L as The launcher
  participant R as Stores and locks
  participant H as Handlers
  participant P as The program or a step
  M->>L: open the app
  L->>L: read Contents/Resources/wrappa/launch.json
  L->>R: remove crashed sessions, make this one
  L->>R: make or check each store, take its lock
  R-->>L: held, after waiting for any holder
  L->>L: check the programs the launch is sure to use
  loop each step, or the one program
    L->>P: start it, with WRAPPA_LAUNCH set
    opt a code instruction
      L->>H: its work
      H-->>L: done
    end
    P-->>L: exit status
  end
  L->>R: let go of the locks, remove the session
  L-->>M: exit with the program's status
```

- **Every store's lock is taken before anything starts**, and held until the
  launch ends. A lock another launch or build holds is waited for without a
  time limit ([wrapp/stores.md § "At launch"](wrapp/stores.md#at-launch)).
- **The launch's values are known when reached.** A launch may loop and
  compute in ways a build may not, as it follows the person and the clock
  ([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)).
- **A failure shows the error window**, and a quit ends the running step
  and what it started ([app-runtime.md](app-runtime.md)).
- **A core module's handler is served from inside the launcher.** The plan
  records each one's revision, and a launcher whose revision differs fails
  the step that would run it. Any other executable handler was copied into
  the app by the build.

## What's on disk where

A build and an app keep things in a few places. Each row links the page
that specifies it:

| What | Where | Specified in |
| --- | --- | --- |
| The layer cache | `~/Library/Caches/wrappa/layers/` | [building/what-builds-keep.md](building/what-builds-keep.md#layers) |
| The download cache | `/Library/Caches/wrappa/downloads/`, shared by every account | [building/what-builds-keep.md § "The download cache"](building/what-builds-keep.md#the-download-cache) |
| A build's work, while it runs | `~/Library/Caches/wrappa/builds/<build id>/` | [internals/building.md § "Staging"](internals/building.md#staging) |
| A built app, before it's installed | Beside its destination, hidden, or `~/Library/Caches/wrappa/staging/` | [swift-api.md § "Staging"](swift-api.md#staging) |
| Stores | The app's `Application Support` or `Caches` folder, or wrappa's for one shared by key | [wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives) |
| Sessions | `$TMPDIR/wrappa/sessions/` for a build, `$TMPDIR/<app id>/sessions/` for a launch | [wrapp/stores.md § "Where each lives"](wrapp/stores.md#where-each-lives) |
| The app's launch | `Contents/Resources/wrappa/launch.json`, in the plan's JSON form | [formats/plan.md § "The plan as JSON"](formats/plan.md) |

A store's `store.json`, a lock's record and the caches' layouts aren't
contracts. Read them through the code, and don't let another program depend
on them.

## To change X, start in Y

| To change | Start in | Read first |
| --- | --- | --- |
| How a `.wap` file is read (quoting, a raw command, the one shape) | [`WrappaSyntax`](../Sources/WrappaSyntax/) | [wrapp/syntax.md](wrapp/syntax.md) |
| An instruction's options or checks | [`WrappaPlanner/Language/`](../Sources/WrappaPlanner/Language/) and the planner's `Planning+…` files | [wrapp/instructions.md](wrapp/instructions.md), [check-ids.md](check-ids.md) |
| What an instruction does in a step | [`WrappaCoreInstructions`](../Sources/WrappaCoreInstructions/) | [wrapp/instructions.md](wrapp/instructions.md) |
| `${…}` and its operators | [`WrappaValues`](../Sources/WrappaValues/), and the planner's `Values/` | [wrapp/value-expressions.md](wrapp/value-expressions.md) |
| `fmt` or highlighting | [`WrappaPlanner/Formatting/`](../Sources/WrappaPlanner/Formatting/), [`WrappaPlanner/Highlighting/`](../Sources/WrappaPlanner/Highlighting/) | [cli.md](cli.md), [language-support.md](language-support.md) |
| What a plan holds, or its JSON | [`WrappaPlanner`](../Sources/WrappaPlanner/) (`Plan+…`) | [building/planning.md](building/planning.md), [execution-model.md](execution-model.md) |
| Layers, their keys and pruning | [`Wrappa/Layers/`](../Sources/Wrappa/Layers/) | [building/what-builds-keep.md](building/what-builds-keep.md#layers) |
| The builder's events | [`Wrappa`](../Sources/Wrappa/) (`BuildEvent.swift`, `Builder+Events.swift`) | [formats/events.md § "The builder's events"](formats/events.md) |
| A step's sandbox | [`WrappaExecutor`](../Sources/WrappaExecutor/) (`SandboxProfile.swift`) | [isolation.md](isolation.md) |
| Processes, mounts or a step's containment | [`WrappaExecutor`](../Sources/WrappaExecutor/) (`Processes/`, `Mounts/`, `Containment/`) | [wrapp/processes-and-mounts.md](wrapp/processes-and-mounts.md) |
| Talking to executable handlers | [`WrappaExecutor/Handlers/`](../Sources/WrappaExecutor/Handlers/), [`WrappaExtensionKit`](../Sources/WrappaExtensionKit/) | [extensions/protocol/messages.md](extensions/protocol/messages.md), [extensions/executable-handlers.md](extensions/executable-handlers.md) |
| Stores and their locks | [`WrappaRuntime`](../Sources/WrappaRuntime/) | [wrapp/stores.md](wrapp/stores.md) |
| Signals and variables | [`Wrappa/Signals/`](../Sources/Wrappa/Signals/), [`WrappaExecutor/Signals/`](../Sources/WrappaExecutor/Signals/) | [wrapp/variables-and-signals.md](wrapp/variables-and-signals.md) |
| Staging, signing or installing | [`Wrappa`](../Sources/Wrappa/) (`Staging.swift`, `Signing.swift`, `Installing.swift`) | [swift-api.md § "Staging"](swift-api.md#staging), [cli.md](cli.md) |
| What an app does when it's opened | [`WrappaLaunch`](../Sources/WrappaLaunch/), and [`wrappa-launcher`](../Sources/wrappa-launcher/) for its windows | [app-runtime.md](app-runtime.md) |
| The public Swift API | [`Wrappa`](../Sources/Wrappa/), and the other public products | [swift-api.md](swift-api.md), the product's DocC |
| A core module | [`Modules/<name>/`](../Modules/), its handlers' target, and its library | [modules/wine.md](modules/wine.md), [modules/rosetta.md](modules/rosetta.md) |
| A CLI command, flag or the build's table | [`cli/Sources/wrappa/`](../cli/Sources/wrappa/) | [cli.md](cli.md) |
| `wrappa lsp` | [`cli/Sources/WrappaLanguageServer/`](../cli/Sources/WrappaLanguageServer/) | [language-support.md](language-support.md) |
| The grammar or the VS Code extension | [`editors/`](../editors/) | [language-support.md](language-support.md) |

Whatever you change, [goals-and-principles.md](goals-and-principles.md)
decides design questions, and [AGENTS.md](../AGENTS.md) says which part of
`Scripts/check` to run.

The public libraries document themselves in DocC:
[`Wrappa`](../Sources/Wrappa/Wrappa.docc/Wrappa.md),
[`WrappaRuntime`](../Sources/WrappaRuntime/WrappaRuntime.docc/WrappaRuntime.md),
[`WrappaExtensionKit`](../Sources/WrappaExtensionKit/WrappaExtensionKit.docc/WrappaExtensionKit.md),
[`WineKit`](../Sources/WineKit/WineKit.docc/WineKit.md),
[`WineHostKit`](../Sources/WineHostKit/WineHostKit.docc/WineHostKit.md),
[`RosettaKit`](../Sources/RosettaKit/RosettaKit.docc/RosettaKit.md),
[`WrappaWine`](../Sources/WrappaWine/WrappaWine.docc/WrappaWine.md) and
[`WrappaRosetta`](../Sources/WrappaRosetta/WrappaRosetta.docc/WrappaRosetta.md).

## Terms

These terms are used only in the architecture docs, except
[node](#node), which the plan's format has too ([formats/plan.md](formats/plan.md)). Every term in the
[glossary](glossary.md) means the same here.

### Node

A part of a `.wap` file matched to the one shape, `keyword item* [=
expression] [AS name] [body]`, with its body if it has one. It's matched
before wrappa knows which [instruction](glossary.md#instruction) it uses, or
whether it's a valid [statement](glossary.md#statement) where it's written.
For a correct file, the nodes and the statements are the same. A node is what
the parser and `fmt` work on, as neither needs a meaning. It's also what
`lint` reports when it isn't a valid statement (`unknown-instruction`,
`wrong-context`) ([wrapp/syntax.md](wrapp/syntax.md#lines)).
