# Implementation notes

The other docs say what wrappa does, and deliberately not how it's built.
While writing them, ideas come up about how something might be built. They're
collected here, so whoever plans the implementation starts from them rather
than from nothing.

> **Status: ideas, not decisions.** Nothing here binds the implementation, and
> nothing here is spec: where a note and a spec doc disagree, the spec doc
> wins. A note says when it was written, by whom, and how settled it is:
> **idea** (worth considering), **leaning** (the likely choice, not yet
> weighed against alternatives in a plan) or **agreed** (Callum agreed it in
> discussion; a plan still decides it).

When an implementation plan takes a note up, the plan decides it, and the
note is removed from here or points at the plan. A note made wrong by the
spec is removed.

## The package's layers

*Agreed, Callum, 2026-12-09*, as the targets the implementation starts
with (the implementation strategy plan, decision D2, kept locally until
it's moved to `historical-plans/`); first written by Callum and Claude,
2026-11-14.

The package splits into targets by who needs them, so a built [app](glossary.md#app) carries
only what runs a [launch](glossary.md#launch), not the parser or planner:

```text
WrappaSyntax    the parser                                ┐
WrappaPlanner   values, IF, scopes, checks, the plan      ├─ the builder (the CLI, the library's build API)
WrappaValues    operators, tagged expressions             ┤
WrappaExecutor  RUN's sandbox, mounts,                    ┤
                running executable handlers (both ways)   ├─ the launcher, in every app
WrappaRuntime   stores' folders, declarations, locks      ┤  (public: a caller's own launcher links it too)
core modules' instruction code                            ┤
WrappaLaunch    a launch's logic, no AppKit               ┘
core modules' .wap files, embedded                        ── the builder only
```

*The public surface is agreed, 2026-11-21* ([swift-api.md](swift-api.md)):
`Wrappa`, `WrappaRuntime` and a product for each core module; the targets
above `WrappaRuntime` stay internal. *Widened by the M5 run, 2026-12-10,
pending Callum's look*: `WrappaExtensionKit` is a library product too
([swift-api.md § "Where it lives"](swift-api.md#where-it-lives)).

- **`WrappaExtensionKit` sits beneath every other target**: the protocol's
  messages, `WrappaInstruction`, `StepContext`, signatures, `Schema` and
  `JSONValue`, depending on no other target of the package and on
  Foundation alone, as a third party's handler links it and nothing else.
  Its public API is the kit's
  ([extensions/executable-handlers.md § "WrappaExtensionKit"](extensions/executable-handlers.md#wrappaextensionkit));
  what's wrappa's alone (`CoreStepContext`, for its own instructions'
  downloads, programs, processes, mounts and stores) stays out of its
  public API (*agreed, M5 plan, 2026-12-10*).

- **The [launcher](glossary.md#launcher) links `WrappaExecutor` and
  [core modules](glossary.md#core-module)'
  [instruction](glossary.md#instruction) code only**, with `WrappaLaunch`
  and `WrappaValues`.
  `WrappaLaunch` is its logic, with no AppKit, so it's tested in-process
  with fakes. `WrappaValues` is what the planner and the launcher both
  compute, so a value known when reached comes to what planning would have
  worked out; it carries its own place in a `.wap` file, not the syntax
  tree's (*agreed, M4 plan D2 and D3, 2026-12-10*). AppKit stays in the launcher's own target. It reads the launch
  the build recorded, in the [plan](glossary.md#plan)'s JSON form
  ([building/planning.md § "The plan as JSON"](building/planning.md#the-plan-as-json)),
  fills in what's known only at launch (the person's home, the [stores](glossary.md#store)'
  folders) and runs it.
- **Each core module is its own SwiftPM product** (`WrappaWine`, …), so
  a caller links only the [modules](glossary.md#module) it uses. The CLI links them all.
- **`WrappaRuntime` is public**, and needs no planner or AppKit: the part of
  running an app that must match what builds do, so wrappa's launcher and a
  caller's own (`APP --executable`) share one implementation
  ([app-runtime.md § "Another executable"](app-runtime.md#another-executable)).
- **The launcher ships compiled, in the `Wrappa` product** (*agreed,
  Callum, 2026-11-21*): an app is built on a Mac with no compiler, so a
  launcher already built is copied into each. It's a universal binary,
  checked into the repo as a resource of the product; a caller adds
  nothing to its own build. The launcher and the library report the same
  revision, and a build refuses a launcher whose revision isn't its own,
  so a stale binary can't ship; working on wrappa, a script rebuilds it
  when its source changes, and wrappa's release checks the checked-in one
  is current. Each app re-signs it. It holds every core module's launch
  code, as it's built once for every caller; a core module whose launch
  code grows large ships it as an executable handler instead, which only
  the apps using it carry.

  *How, from a spike, 2026-12-09* (reworded above to match: the revision
  can't be a git commit, as a checked-in binary can't hold the hash of the
  commit holding it, and nothing has git at run time). Code:
  `.local/spikes/2026-12-09-launcher-resource/`.
  - **Where**: `Sources/Wrappa/Resources/wrappa-launcher`, mode 755,
    declared `.copy`. About 100 KB with no Foundation, 420 KB with it (as
    built in M1), as the Swift runtime is the OS's. It keeps its universal
    slices, mode and ad-hoc signature through SwiftPM. Swift Build makes
    the resource bundle a macOS one, the binary in
    `wrappa_Wrappa.bundle/Contents/Resources/`; the native build system a
    flat one, so wrappa looks in both.
  - **The revision is a hash of the launcher's sources** (its target's,
    its dependencies' and `Package.swift`). The rebuild script writes it
    into a generated `LauncherRevision` in a small target of its own, builds
    with `swift build -c release --arch arm64 --arch x86_64` (works with
    the Command Line Tools alone; path from `--show-bin-path`), and
    installs the binary with `install -m 755`, as `cp` onto an existing
    file keeps its old mode. The launcher prints its revision for
    `--revision`.
  - **Two tests keep them in step**: the sources' hash equals the recorded
    revision (catches sources changed without a rebuild), and the bundled
    binary reports the library's revision (catches a mismatched binary).
    Both are needed.
  - **The builder's revision is separate** (agreed, 2026-12-10). A layer key
    holds the builder's revision
    ([building/layers.md § "Build layers"](building/layers.md#build-layers)),
    which must change with any of wrappa's code, the builder's and the
    planner's included, or a fixed bug's layers would still be restored.
    `Scripts/rebuild-revision` writes a hash of `Package.swift` and
    everything under `Sources/` into `Sources/Wrappa/BuilderRevision.swift`,
    and a test fails while it's stale. It's kept apart from the launcher's,
    so a builder change doesn't need the launcher rebuilt; `Scripts/format`
    and `Scripts/rebuild-launcher` run it. It's one revision for all of
    wrappa, not one for each instruction: coarser than the spec allows, so
    any change to wrappa makes every old layer unrestorable.
  - **wrappa finds the resource bundle itself**, rather than through
    `Bundle.module`, which looks only beside the main executable and calls
    `fatalError` when it's missing. A caller adds nothing to its build,
    but its packaging must ship `<package>_Wrappa.bundle` beside its
    binary (or in an app's `Contents/Resources`); wrappa throws a typed
    error when it can't find it, and takes a path to look in instead.
  - **A build never needs `lipo`**, a Command Line Tools stub; re-signing
    uses `/usr/bin/codesign`, which is macOS's own.
  - **Not chosen**: a build-tool plugin compiling the launcher in the
    caller's build (its architectures then follow the caller's build
    flags, so a plain `swift build` makes an arm64-only launcher). Also not
    chosen: a `binaryTarget` downloaded from a release (it needs a plugin to copy it
    in, and a checksum updated each release; worth it only if repo size
    comes to matter).

## Testing the CLI

*Agreed, 2026-12-10.* The CLI's tests run the built `wrappa`, which must never
touch the account's caches, stores or downloads, nor `/Library/Caches`. A
debug build of the CLI (what `swift test` builds) reads `WRAPPA_TEST_ROOT`,
which only its tests set, and a release build ignores it (*2026-12-10*). It
puts everything wrappa keeps under that folder (`Configuration.isolate(under:)`, an
`@_spi(Testing)` call): a home, whose `Library/Caches/wrappa/` the caches
follow, a shared download cache and a temporary folder. It's a test hook, not
a feature, so the CLI's reference doesn't document it.

## Code instructions

*Agreed. Callum and Claude, 2026-11-14.* The behaviour is specced in
[extensions/executable-handlers.md](extensions/executable-handlers.md) and
[extensions/extension-protocol.md](extensions/extension-protocol.md), core modules in [modules/overview.md § "Core modules"](modules/overview.md#core-modules), and
`LAUNCH`'s [block](glossary.md#block) form in
[wrapp/instructions.md § "The block form"](wrapp/instructions.md#the-block-form).
What's here is how they might be built.

- **Two transports, one protocol type.** A `WrappaInstruction` is driven
  either in-process (a core module's) or over the JSON protocol (anything
  else), both through one internal interface, so planned calls, the call
  check and expansion behave the same either way.
- **wrappa's own instructions that do work are `WrappaInstruction`s too**:
  `ADD`, `RUN` and `EDIT`, and (*agreed, Callum, 2026-11-16*) `START`,
  `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, `TRIGGER` and `APP`. They're written
  against the same public `StepContext` a third party gets, run in-process
  as core modules' are, and declare their needs as anyone's do (`ADD` of a
  pinned path declares a pinned `fs-access`, and of a URL a
  `network-access`; `RUN` declares its [mounts](glossary.md#mount)). They're the bottom layer:
  they make no calls. One model for every [step](glossary.md#step). If the context can't
  express what a core instruction needs, it's the context that grows,
  publicly: so `StepContext` grows to cover [processes](glossary.md#process) (starting, stopping
  and waiting for one, and arming the [signals](glossary.md#signal) given it) and mounts.
- **Where [signatures](glossary.md#signature) come from** (*agreed, Callum, 2026-11-16*). The
  language's own [keywords](glossary.md#keyword) (blocks, declarations, control flow, `USE`,
  `REGISTER`, `RETURN`) are declared as data, in the planner. An
  instruction that does work, core or not, is a [code instruction](glossary.md#code-instruction), and its
  signature comes from its declarations: a third party's through the
  protocol's `signature` action
  ([extensions/extension-protocol.md § "Signatures"](extensions/extension-protocol.md#signatures)),
  a core one's read in-process the same way. A block [custom instruction](glossary.md#custom-instruction)'s
  comes from its `PARAM`s and [body](glossary.md#body). The parser, `lint`, `fmt` and the
  generated reference pages read all of them alike.
- **Why a third party's is never loaded into wrappa**: loading would bypass
  the sandbox; Swift has no stable binary interface for it without library
  evolution; the hardened runtime refuses a library another team signed; and
  a crash or hang would take the build with it.
- **In-process running is now spec**, for a caller's own handlers and only
  their asking actions ([swift-api.md § "In-process handlers"](swift-api.md#in-process-handlers),
  2026-11-21); for core modules it stays internal.
- **Rules for in-process code**, as nothing sandboxes it: files outside the
  [tree](glossary.md#tree), declared URLs and programs are reached only
  through `StepContext`, which refuses what the instruction didn't declare,
  so it's held to its needs by code, as a third party's is by its sandbox.
  Programs it starts run under `sandbox-exec` with the profile its needs
  make, as a third party's whole process does. Each step gets a fresh
  instruction value, with no static state (Swift 6's strict concurrency
  catches most). It cooperates with `Task` cancellation in long loops, as
  it can't be killed. *The one
  exception, agreed as built in M6d–M6g, 2026-12-12* (the M6 plan's Q9):
  a core module's code may run what can't run in a step's sandbox from
  wrappa itself, outside any sandbox. Each is done through a capability of
  its own, never a need: `hdiutil` (the attach lock's, through `DiskImages`),
  and Wine's shutdown (`wineserver -k` and signals to its own Wine
  processes), as
  [isolation.md § "Executable handlers' sandbox"](isolation.md#executable-handlers-sandbox)
  says.
- **What a core module's code gets beyond a third party's** (*agreed, as
  built in M6b and M6c, 2026-12-11*; the M6 plan's D3): a context of its own,
  `CoreModuleStepContext`, package access, never the kit's public API.
  Each part is a named capability: `startProgram` (a process started into
  the step's sandbox), `log`, `environment` (what a program handler would
  have been given: the launch's, or at build its `PATH`), and
  `waiting(for:)`. `waiting(for:)` says in the launch's log what a launch waits for, or that it no
  longer does (`nil`), and does nothing outside a launch
  ([app-runtime.md § "The error window"](app-runtime.md#the-error-window); until
  2026-12-13 it said so in the loading window).
  Its code may also throw `CoreRefusal(check, message)`, answered as an
  `error` with `check` beside it, which wrappa reads of a core module's
  handlers alone, so a core module's problems have ids of their own
  ([`rosetta-helper-missing`](check-ids.md#rosetta-helper-missing)); a
  third party's refusals stay `refused`.
- **Tests run each core instruction both ways**, in-process and built as an
  executable from the same source, comparing the results, so the two
  transports can't drift. A test also lints every embedded [`.wap` file](glossary.md#wap-file).
- **A debug build shortens a handler's time limits**
  ([extensions/extension-protocol.md § "Processes"](extensions/extension-protocol.md#processes))
  to `WRAPPA_TEST_HANDLER_TIMEOUT` seconds, so a test of one that doesn't
  answer is quick, as `WRAPPA_TEST_QUIT_GRACE` shortens the launcher's
  ([Running the launcher headless](#running-the-launcher-headless));
  a release build ignores it (*agreed, M5 plan G7, 2026-12-10*).
- **Processes**: the protocol lets wrappa reuse an instruction's process
  across requests, or restart it between any two
  ([extensions/extension-protocol.md § "Processes"](extensions/extension-protocol.md#processes)).
  To start with: one process per implementation for the whole plan, as
  Bazel's persistent workers do, and one per step when building. As built
  for planning (M5a, *agreed, 2026-12-10*): a `Wrappa` keeps a pool of
  processes for each implementation and sandbox. A request goes to one
  that's waiting, or a new one, so two asked at once never share a
  process. One that's gone when a request is sent to it is replaced
  and the request sent again, once. A process that fails or breaks the
  protocol is ended. `endHandlers` ends them all. The planner asks through
  a `HandlerAsking` protocol of its own, which `Wrappa` gives it, so it
  never depends on the executor. Later, as
  performance asks, keep one per implementation for a launch (where a
  launch block could run an instruction many times, with no sandbox to
  match), and for a build, one per sandbox profile, reused while the steps'
  needs are the same.

## A handler's socket

*Agreed; found by a spike, 2026-12-10 (`.local/spikes/2026-12-10-handler-fd3/`).*
A `socketpair` end handed to a handler as descriptor 3 (`posix_spawn`'s
`adddup2`) works both ways under `sandbox-exec`, with wrappa's step profile
and the planning profile, for a Swift program and `/bin/sh` and `/bin/zsh`
scripts, with no extra sandbox rules: 1 MiB messages, and both sides
writing at once.

- **The handler's exit ends it, not end-of-file.** A handler's children
  inherit descriptor 3 unless it closes it in them, and wrappa can't stop
  that (the descriptor has to survive the handler's own `exec`). A
  grandchild holding it delays end-of-file until it exits. So when the
  handler exits (`waitpid`, or a process dispatch source), wrappa reads
  what's buffered, `shutdown(SHUT_RDWR)`s its own end and ignores anything
  later; the step's containment ends the grandchild. As built (M5a,
  *agreed, 2026-12-10*): one `kqueue` per process watches the socket, both
  output pipes and the process's exit (`EVFILT_PROC`/`NOTE_EXIT`); each
  time, the pipes are read before the socket, so what a handler wrote
  before answering is logged, and among its last lines, by the time its
  answer is handled. At its exit both are drained, wrappa's end is closed,
  and the process reaped.
- **wrappa's end** is made close-on-exec with `fcntl` straight after
  `socketpair` (macOS has no `SOCK_CLOEXEC`) and has `SO_NOSIGPIPE`, so
  writing to an exited handler is `EPIPE`, not a signal.
- **The handler is spawned with `POSIX_SPAWN_SETSIGDEF`**, as steps are, so
  one writing after wrappa has closed gets `SIGPIPE` rather than inheriting
  wrappa's ignored one.
- **One reader thread for each process.** The socket's buffer is 8 KiB, so
  wrappa always reads while it writes.
- **The kit sets `FD_CLOEXEC` on descriptor 3 at startup**, and a script
  starts its children with `3>&-` ([extension-protocol.md](extensions/extension-protocol.md) says so).
- **As built (M5a, *agreed, 2026-12-10*)**: the handler is spawned with
  `POSIX_SPAWN_CLOEXEC_DEFAULT` (only 0–3 reach it), `SETSIGMASK` (none
  blocked) and `SETSID`, so ending it signals its session. Its `HOME`,
  `TMPDIR` and working folder are a temporary folder of its own, removed
  when it exits; its `PATH` is its interpreter's folder, if `env` found
  one, then macOS's. wrappa's end is non-blocking, and closed only under
  the lock every read and write holds, so a descriptor number is never
  reused under one. A line over 64 MiB, either way, is a protocol error.
  Ending one: close wrappa's end, two seconds to exit by itself, then
  `SIGTERM`, then `SIGKILL` after the grace (ten seconds).
- **After M5a's review (*agreed, 2026-12-10*)**:
  - **Lines are written by a queue of the process's own**, never on the
    caller's thread nor the pool's actor, and a request's time limit counts
    from before it's written, so a handler that stops reading still times
    out (and is ended) and blocks nothing else. Cancelling a request ends
    its process: it can't be left half done.
  - **At end-of-file on the socket** it's taken out of the `kqueue` and
    closed (a socket at its end is always readable), a request not yet
    written fails as "not running" (sent to another process), and one it
    was sent fails if the handler hasn't exited two seconds later.
  - **A request not wholly written when the handler exits** is sent to
    another process, as the spec's "exits between requests" asks; one
    written and unanswered fails.
  - **What's left of its session is ended before it's reaped**: its exit
    is read with `waitid(WNOWAIT)`, so its pid, the session's id, can't be
    reused while the session's members (found by `getsid` over the process
    table) are sent `SIGTERM`, then `SIGKILL` after the grace; then it's
    reaped. This runs whether wrappa ended it or it exited by itself.
  - **A pool for each operation.** `HandlerHost` (one per `Wrappa`) keeps
    the signature cache; each lint, plan, inspect or build runs in
    `handlers.operation { … }` with a `HandlerPool` of its own, closed as it
    ends, so no handler outlives the operation that started it, however
    long the `Wrappa` lives. A closed pool starts
    no more, and one started while it closed is ended at once. The internal
    hooks (`handlerAsking`, `endHandlers`) share one pool, ended by
    `endHandlers` and, as a backstop, when the `Wrappa` is let go of. The
    launcher's pool lives as long as its launch.
  - **A pinned handler runs from a checked copy** in a private folder
    (`$TMPDIR/wrappa-handlers-<pid>-<uuid>`, 0700, copies read-only), one for each
    `Wrappa`, kept by checksum and name (`<hex>/<name>`) and removed with it,
    once its hooks' pool has closed.
- **After M5a's second review (*agreed, 2026-12-10*)**:
  - **A copy is made in a folder of its own**, checked, then moved into
    place with `renamex_np(RENAME_EXCL)`, so two operations copying one
    handler at once both succeed (the first's copy is kept), and only then
    made read-only (a folder needs write permission to be moved). No lock
    is held while it's hashed.
  - **A folder left by a wrappa that crashed** is removed by the next copy
    made in the same parent: one of this account's, a real folder, last
    changed over a day ago, whose pid is no process. One whose pid is
    alive, even another program's, is left.
  - **Waiting for a handler's exit is on an event the reader thread
    signals**, never a sleep: a sleep in a cancelled task returns at once,
    so ending a handler from one (a time limit, a cancelled `hello`) spun
    for the whole close wait.
  - **Closing a pool returns once nothing is starting or ending**, a
    process that was starting as it closed included.
  - **A request is marked written under the process's lock, with the write
    that finishes it**, so its exit, seen at any moment, finds it wholly
    written (it fails) or not (it goes to another process).
- **One server, two transports** (*agreed, M5 plan D5, 2026-12-10*): the
  kit's `HandlerServer` answers a request from kit types; its
  `HandlerConnection` turns lines into requests and responses, driven by
  the kit's `main` over descriptor 3 and directly in-process, so both give
  the same JSON.

## The compiled forms

*Leaning. Callum and Claude, 2026-11-14.* Two forms, as they're made at
different times and read by different things: core modules when wrappa is
built, a launch when each app is.

### Core modules: generated Swift

*Reversed, 2026-12-11* (the M6 plan's Q1,
[historical-plans/2026-12-11-m6-core-modules.md](historical-plans/2026-12-11-m6-core-modules.md)): **not a build-tool plugin but a script,
`Scripts/rebuild-core-modules`, whose Swift is checked in**, with a test
that fails while it's stale, as the launcher, its revision and the
builder's revision already are. A build-tool plugin in a package depended
on by URL makes Xcode ask the person to trust it (a caller may build in
Xcode), and would run in every caller's build; a checked-in file is what
wrappa's release checks anyway. *As built, M6b, 2026-12-11:*

- **Each core module is a folder, `Modules/<name>/`**, holding its
  `.wap` file, `<name>.wap`, and `module.json`, which names the
  folders its handlers' revision covers (`module.json`'s `handlers`, its
  handler target's folder, and `revision-sources`). Its handler code is
  one ordinary target, `Sources/Wrappa<Name>Handlers/` (a test checks the
  name for each module under `Modules/`; testcore's is
  `Tests/WrappaTestcoreHandlers/`), whose `<Name>Handlers` is a
  `WrappaHandlerProgram` listing every kit type the module registers. The
  module registers them all at one folder, `./Handlers/` (the M6 plan's Q3
  and D2), so one table entry serves every registration, told apart by
  `provider` and `name` as one program's are.
- **The script writes**, checked in, each module's `CoreModule` type and
  the table of core modules. A module's type is in its own product's
  target (`Sources/Wrappa<Name>/`), and its `source` is its name (which
  messages also show as its file: `wine:12`). It holds the module's
  `.wap` file, embedded as a raw string with more `#`s than any run of `#`
  after a `"` or a `\` in the file, so nothing in it ends the string or is
  an escape there. It also holds its revision, its handlers' kit types and
  the core modules its `USE`s name. The table,
  `Sources/WrappaCoreModules/CoreModuleTable.swift`, holds every module's
  handler folder with its kit types and revision. The launcher serves
  `.core` handlers from it and checks a plan's revision against it (the
  builder serves them from the `CoreModule`s it's given). A generated file
  no module writes any more (a removed or renamed module's) is removed,
  and `--check` fails while it's there.
- **`revision` is a hash of `Package.swift`, the module's folder, its
  handler target's folder and what it compiles against** (the kit, the
  module's library: `module.json`'s `revision-sources`), so a change to
  `WineKit`, or to a target's dependencies or settings, changes it. A
  package test checks `revision-sources` holds every target in the
  handler target's dependencies within the package. A layer's key holds
  it, as well as the builder's revision, which changes with any of
  wrappa: coarser than the spec allows, so nothing goes stale either way.
  The builder's revision (`Scripts/rebuild-revision`) hashes
  `Package.swift` and `Sources/` alone, not `Modules/`: a module's
  `.wap` file and revision reach it through the generated Swift under
  `Sources/`.
- **Files a module's handlers carry** (*M6c*): `module.json`'s `embed`,
  `{"folder", "into", "type"}`, has the script write each file of the
  folder as the enum `type` in the file `into`, in the handlers' folder.
  Each is written by its path, its mode and its bytes (base64, as a string
  compiles quickly where an array of bytes doesn't). The file `into` is left
  out of the revision's hash, as it's made from the module's folder.
  The rosetta module embeds its helper app,
  `Modules/rosetta/Install Rosetta.app`, which
  `Scripts/rebuild-rosetta-helper` builds from `Modules/rosetta/helper/`
  with Xcode's tools and checks in, recording the hash of what it was built
  from in `helper/built-from`, which a test checks
  ([modules/rosetta.md § "The helper"](modules/rosetta.md#the-helper)).
- **The script checks each `REGISTER` path** in a module's `.wap` file is
  `./Handlers/` and its target is there. It can't run the parser, so
  linting the `.wap` file is a test's.
- **A test-only core module**, `testcore`, lives in `Tests/CoreModules/`
  ([Testing core modules](#testing-core-modules)); the script writes its
  `CoreModule` into `Wrappa` and its table entry under `#if DEBUG`, so a
  release build, the launcher's included, carries none of it.

What the note said first (*leaning, 2026-11-14*): a SwiftPM build-tool
plugin reading `Modules/*/` and generating one Swift file in the builder's
target, each instruction's Swift an ordinary target with a revision of its
own. Not chosen, for the reasons above; and one revision per module, not
per instruction, as every core module's code compiles against its library.

### Testing core modules

*Agreed, M6b, 2026-12-11.* `testcore` is a core module that only tests
have, so the machinery is tested without Wine. It has an instruction usable
at build and launch, a command runner whose command runs as a process, a path
scheme, an editor, a mount type, a watchable and a tool
(`Tests/CoreModules/testcore/`, its handlers in
`Tests/WrappaTestcoreHandlers/`, described in
[Tests/Fixtures/README.md](../Tests/Fixtures/README.md)). It's a test hook,
never a product, and never spec:

- **`Testcore`** is an `@_spi(Testing)` `CoreModule`, compiled only into a
  debug build; a test gives it in `coreModules:`.
- **A debug launcher's table has it**, as a launch case's app runs the
  debug-built launcher; a release launcher's doesn't.
- **A debug CLI gives it** while `WRAPPA_TEST_ROOT` is set, as only its
  tests set that, so `wrappa module testcore …` is tested.
- **`wrappa-testcore-handler`** is its handlers built as a program
  (test-only, never a product), so a test asks them both ways, in-process
  and over descriptor 3, and compares the answers
  ([Code instructions](#code-instructions): "Tests run each core
  instruction both ways"). **`wrappa-rosetta-handler`** is the rosetta
  module's, for the same (M6c).

A module wrappa ships is tested with stand-ins for the Mac (*agreed, M6c,
2026-12-11*; the M6 plan's D10), each read by a debug build alone, never
spec:

- **`WRAPPA_TEST_ROSETTA`** (`present`, `missing`, `declined`,
  `installs-after=<n>`, `intel`) stands in for whether the Mac has Rosetta
  and what opening the helper does, so no test opens an app or depends on
  the Mac it runs on ([Tests/Fixtures/README.md](../Tests/Fixtures/README.md),
  under "The rosetta module"). The rosetta module's handlers read it from
  their `environment`, or, built as a program, their own.
- **The wine module's** (*agreed, M6e, 2026-12-11*; the M6 plan's D9, D10
  and Q8), read the same way:
  - **`WRAPPA_TEST_WINE_VERSIONS`**, a JSON list of versions as
    `versions.json` writes them, added to the module's table (an id the
    table has is replaced). With it, a test lays in a Wine its own server
    serves:
    a fake one, a tiny archive whose `bin/wine` and `bin/wineserver` are
    `/bin/sh` scripts, or a local real build
    (`WRAPPA_TEST_WINE_ARCHIVE`, below). It's the seam
    [Testing Wine](#testing-wine) asks for: `WINE::INSTALL`'s path is the
    real one either way. A version it adds has no stage of the module's,
    whose stages are its file's, so a test installs it with
    `WINE::INSTALL --version=<id>` in a stage of its own.
  - **`WRAPPA_TEST_WINE_GRAPHICS=null`**: `WINE::PREFIX --create` seeds
    `HKCU\Software\Wine\Drivers` `Graphics`=`"null"` in the prefix's
    `user.reg` before `wineboot`, which keeps it, so no Wine program a
    test runs opens a window.
  - **`WRAPPA_TEST_WINE_IMAGES=folder`**: packing and unpacking use
    `FolderImaging`, not `hdiutil`.
  - **`WRAPPA_TEST_WINE_WAIT=<seconds>`**: the runner's leftover wait's
    own limit, in place of 5 minutes, so a test reaches it (added in
    M6e's review, 2026-12-12).
  - **`WRAPPA_TEST_WINE_DOWNLOADS`**, a JSON object of the module's pins
    by name (`winetricks`, `cabextract`, `dxmt`, `dxvk`), each `{"url",
    "sha256"}`, in place of the module's own, so a test's server serves
    them (M6f, 2026-12-12). A pin keeps its headers (`cabextract`'s
    `Authorization`), so a test sees them sent.

  The real-Wine tests (`RealWineTests`, one serialized suite) run only
  with `WRAPPA_TEST_WINE_ARCHIVE` naming a local `wine-mac-builds` archive
  and on a Mac with Rosetta, skipped otherwise, saying so; they share one
  download cache and layer cache, and must run in a Screen Slots login.
- **What a core module's handlers are told and given beyond a third
  party's** (*agreed, M6e, 2026-12-11*; the M6 plan's D3), package access
  only. A core module's `describe` context also has `at`, the line the
  outermost use was written on (`app.wap:7`), so a step's failure can
  name the line that made a state what it is. Its body, as it's planned,
  reads the request's whole `context` (`alive` among it) and may carry
  values into its execute step's input, read back in the work, so the
  plan's facts (a version's features, a server alive) reach the build. The
  body may also warn, shown as `handler-warning` at that outermost use
  (M6f, 2026-12-12). An editor's and a mount type's body is told the
  states and the request's context as an instruction's is (M6f). A body's
  programs may be started with the sandbox rules a capability names (Wine's
  server, the window server) and with a copy of their output in a file of
  its own. A command runner's `stop`, given no step, runs what it
  runs itself, outside any sandbox (Wine's `wineserver -k`). A refusal
  its body gives as it's planned is reported at that outermost use, not
  at the line in the module's file that used it.
- **A launch's** core module work is given the launch's environment, so
  the debug launcher passes it on as it is; **a build's** is given its
  `PATH` alone, so `Configuration.coreModuleEnvironment` (package access)
  adds a test's stand-ins to it, in a debug build only. At launch (*M6g,
  2026-12-12*) the wine module reads `WRAPPA_TEST_WINE_IMAGES` and
  `WRAPPA_TEST_WINE_GRAPHICS` from that environment, and leaves every
  `WRAPPA_TEST_*` out of the environment Wine's programs are given, so a
  game never sees a test's hooks.
- **What a core module's launch work is given** (*M6g, 2026-12-12*),
  package access only (`CoreLaunchHooks`). `atLaunchEnd(key, body)` has
  `body` run once the launch has ended, after its processes have been
  stopped and its mounts removed, newest first, once for each key (the
  wine module's session, closed whichever of its steps opened it). The
  programs it starts are told to the launch as its step's
  ([Finding a launch's processes](#finding-a-launchs-processes)).
- **A command runner's and a mount type's `describe` at launch**
  (*M6g, 2026-12-12*): a module's registration is given the module's
  states, as its instruction's is, so `wine` at launch knows the prefix
  was made. A mount type at launch sends no `writes`, as a launch has
  no tree to write. A runner's body's warnings at `describe` are
  shown as `handler-warning`, as an instruction's are.

### A launch: the plan's JSON, in the app

Now spec: [building/planning.md § "Its schema"](building/planning.md#its-schema)
(2026-11-21), which took this note's shape (an execute step recorded as its
`describe` answered it; a value known only at launch kept structured; a
core implementation named by module, path and revision, a third party's by
its hash).

## The default app icon

*Leaning. Callum and Claude, 2026-11-15.*

- **`assets/GenericWrappIcon.icon` is the source**, an Icon Composer
  document. An app wrappa builds can't use it
  as it is: compiling one (`actool`) needs Xcode, which the Mac building an
  app needn't have
  ([goals-and-principles.md § "Works on a standard macOS install"](goals-and-principles.md#works-on-a-standard-macos-install)).
- **So it's compiled when wrappa itself is built**, where Xcode is there,
  into what the launcher ships with (an `.icns`, and an `Assets.car` for the
  newer icon styles), and a build copies those into an app with no icon of
  its own. A test checks the compiled files are current with the source.
  *Built in M1, 2026-12-09*: `Scripts/rebuild-icon` compiles it with
  `actool` into `Sources/Wrappa/Resources/GenericWrappIcon/`, with a hash
  of the source; the app's `Info.plist` names it as both
  `CFBundleIconFile` and `CFBundleIconName`.
- **Its shapes are drawn in `assets/GenericWrappIcon.af`** (Affinity 3.3 or
  later), a layer per Icon Composer group. *2026-12-16*:
  `assets/export-icon-layers.js`, run in Affinity's Script Editor, exports
  each layer as an SVG on the whole canvas into the `.icon`'s `Assets/` and
  updates its `icon.json`, keeping each group's settings; how to set it up is
  in its header comment.

## The folder checksum

*Leaning. Claude, 2026-11-14.* *Taken up by the M3 plan, 2026-12-09
(autonomous run)*: its part M3a decides it
([historical-plans/2026-12-09-m3-building.md](historical-plans/2026-12-09-m3-building.md)).

- **NAR is written by wrappa itself**, not by running Nix: it's a short
  format ([Nix Archive (NAR) format](https://nix.dev/manual/nix/latest/protocols/nix-archive)).
- **Two things to confirm against Nix while writing it**: that folder
  entries are sorted by their names' bytes (the format page says only "by
  their names"), and that `nix-hash --type sha256 <path>` prints hex by
  default. The tests the foundation plan lists, comparing with `nix-hash` on
  a fixture tree, settle both.
- *Built in M3a, 2026-12-09*: `WrappaCoreInstructions/Checksum/NAR.swift`
  streams the serialisation into SHA-256, entries sorted by their names'
  bytes, the executable bit the owner's (`S_IXUSR`), as Nix reads it. The
  `Tests/Fixtures/hash/` vectors are checked against a second NAR written out
  byte by byte in the tests; the `nix-hash` cross-check runs where Nix is
  installed, and was skipped on the Mac it was built on, so the byte order
  and hex output are still to confirm against Nix itself.

## Attaching disk images

*Agreed, from M3a. Claude, 2026-12-09.* *Agreed as built, M3a and
M6d, 2026-12-12*: as below, in `DiskImages`.

- **`hdiutil attach`, never `diskutil image attach`**: a stuck `diskutil
  image attach` hangs for good, its disk served by `diskimagesiod` (running
  as `_diskimagesiod`, which only root can stop), wedging every later
  attach on the Mac. A stuck `hdiutil attach` gives up after about two
  minutes and lets the disk go. wrappa gives it 150 s.
- **One image at a time on the Mac**, across processes, under `flock` on
  `/tmp/wrappa-disk-image-attach.lock`, held from before the attach until
  the detach has finished (the copy from the volume included). Three
  attaches at once have made diskarbitration lose a disk, and a detach whose
  unmount stalls, with an attach in that window, has latched diskarbitration
  for 120 s. A lock that covered only the attach wouldn't stop that latch.
  The lock is opened without following a link and made
  writable by everyone only by its owner; another image is waited for for
  30 minutes at most. *Agreed, the M6 plan's Q26, 2026-12-11*: the name
  stays wrappa's. Another app that attaches images with a lock of its own
  may attach at the same time, each serialised only against itself (a
  known risk), until it moves onto `WineKit`.
- **The code is the `DiskImages` target** (*agreed, the M6 plan's D5,
  2026-12-11*): `hdiutil`'s `attach`, `create`, `convert` and the escalating
  detach under the lock, named without wrappa and depending on no other
  target, so `WrappaCoreInstructions` (unpacking) and `WineKit` (the
  prefix's image) share one lock and one detach. It's no product.
- **An image attached for a session** (the wine module's prefix, attached
  for a whole launch) can't hold the lock for as long as it's attached.
  The lock is held across its attach, and again across its detach, and
  across `hdiutil create -srcfolder`, which attaches an image of its own
  while it copies (*M6d, 2026-12-11*). An unpack's attach, copy and detach
  still hold it throughout.
- **Detaching is always deferred**, each try with a deadline: `hdiutil
  detach`, then `-force`, then `diskutil unmountDisk force` and `diskutil
  eject`. An attach given up on at its deadline has any disk `hdiutil info`
  lists from its image detached too. *M6d's review, 2026-12-11*, three
  rules:
  - A try that succeeds counts only once `hdiutil info` no longer lists
    the device (an unmount alone leaves it attached).
  - `hdiutil info` failing is "can't tell", an error, never "detached".
  - An image attached for a session is found by its image's path as well
    as its mount point, so one whose volume isn't at the mount point any
    more is still detached.
- **A disk image's licence agreement isn't accepted for anyone**: `hdiutil`
  reads no answer, so its attach fails, saying so where `hdiutil`'s output
  mentions the agreement. (Not yet tried on such an image.)
- **Tests that make or attach real images are opt-in**
  (`WRAPPA_TEST_DISK_IMAGES=1`; *agreed, the M6 plan's Q27, 2026-12-11*),
  run in each part's done pass, and by CI on each push to `main`, on a
  fresh runner of its own (`Scripts/check --part disk-images`), as a stuck
  attach wedges every later attach on the Mac; `WineKit`'s folder stand-in
  ([Testing Wine](#testing-wine)) covers the logic by default. They run
  `hdiutil` with a deadline, `-nobrowse`, mount points inside the test's
  own folder, under the attach lock, and detach everything they attached.
- **The dmg fixture (`build/unpack-dmg`) is skipped by default**: on the
  Mac M3a was built on, disk images couldn't be made or attached reliably
  (diskarbitration stalled on an earlier image), and a test attaching
  images held up other work on the Mac. It's for checking by hand.

## Testing Wine

*Agreed, as built in M6d–M6g, 2026-12-12* (the M6 plan's D6, D9 and
D11), *from a spike, 2026-12-11 (macOS 27.2, a heavily loaded Mac).*
What M6's tests can do with a real Wine, within the strategy's "no large
downloads", and what the wine module's disk image needs. Code and every
measurement: `.local/spikes/2026-12-11-testing-wine/`. Times varied up to
3x with the Mac's load.

- **A test's Wine is a local build, through one seam**: a test-only
  override of the module's [version table](modules/wine.md#versions-and-their-features)
  adding an entry whose URL is the test HTTP server's and whose checksum is
  the archive's. The archive comes from a variable naming a local build
  (`wine-mac-builds/out/*.tar.xz`); with none, the real-Wine tests are
  skipped, saying so (`.enabled(if:)`, as the `nix-hash` check is). The
  same seam serves a fake Wine (a tiny archive with a `bin/wine` script),
  so the module's `WINE::INSTALL` path is the same in both.
- **One Wine costs** 15 s to unpack (276 MB `.tar.xz` to 960 MB; 432 MB
  of it Mono and Gecko), 0.2 s to hash. A clone of the unpacked tree is
  1.2 s and ~25 MB, so layers off it are cheap. **But Rosetta translates
  again at every new path**: the first Wine process from a fresh clone (or
  a moved copy) took 6-16 s rather than 2 s. Every build's tree pays it
  once. So the real-Wine tests are few, run one at a time, and share one
  download cache and layer cache for the run, so `WINE::INSTALL` and
  `WINE::PREFIX --create` are each done once.
- **A prefix is ~330 MB of real disk** and 7-25 s of `wineboot`: it copies
  Wine's PE DLLs into `system32` and `syswow64` byte for byte, not as
  clones. A clone of a made prefix is ~1 MB. A run of real-Wine tests
  peaks near 1.5 GB (Wine, a prefix, its image of 115 MB, a shadow of
  150 MB).
- **Headless is Wine's null display driver**, chosen by
  `HKCU\Software\Wine\Drivers\Graphics=null` in a `user.reg` written into
  the prefix folder before `wineboot`, which keeps it. No window, explorer
  starts, and it works in a step's sandbox. With the mac driver, `wineboot`
  showed its "The Wine configuration is being updated" dialog for 5-18 s,
  even with `WINEMAC_ACTIVATION_POLICY=accessory`; console programs
  (`cmd /c echo`, `reg query`, `hostname`) never opened a window in any
  mode, and their output reads from standard output. Disabling the driver
  (`winemac.drv=d`) also shows nothing, but explorer fails to start and
  `wineboot` is slower. The null driver is
  a test setting the module has to take from its tests, not a spec
  behaviour.
- **Mono and Gecko never prompt**: they're in the build, and `wineboot`
  installs them from `share/wine` in place (+6 MB). `WINEDLLOVERRIDES=mscoree,mshtml=`
  skips them.
- **Each step**: a warm `cmd` or `reg` 0.3-1 s, a cold one (starting the
  server) 1.4-2.9 s.
- **Under a [step's profile](#a-steps-sandbox-profile)**, Wine's server
  needs five rules more, for `/private/tmp/.wine-<uid>`: reading and
  writing it, `system-socket` for `AF_UNIX`, `network-bind` and
  `network-outbound` of a unix socket in it, and `mach-register` and
  `mach-lookup` of names starting `/tmp/.wine-<uid>/` (wineserver registers
  its server folder's path as a bootstrap name). With those and the null
  driver it works. **The mac driver needs WindowServer's services**: denied
  them, `wineboot` exits 53 in under 2 s and the next program **hangs**
  ("boot event wait timed out") until killed; with every `mach-lookup`,
  `iokit-open` and `ipc-posix-shm` allowed it works. M6e narrowed
  `iokit-open` and `ipc-posix-shm`, but not `mach-lookup`
  ([modules/wine.md § "Wine and the window server"](modules/wine.md#wine-and-the-window-server)).
  Msync's Mach names (`wine-<hash>-msync`) are allowed too.
- **Shutting down**: `wineserver -k` ended all nine of a fresh prefix's
  processes in 0.2-0.4 s; left alone, the server ends 3.1-3.2 s after its
  last program. A Wine command killed by a timeout leaves the server and
  its programs running. Wine's programs show in `ps` as
  `C:\windows\system32\…`, not by a path, and `ps` showed no environments,
  so a test's teardown finds its own by the files they map from its Wine
  folder (`lsof -d txt`), as well as by working folder
  ([the shutdown notes](#shutting-wine-down)).
- **Wine leaves `/tmp/.wine-<uid>/server-<dev>-<ino>/`** (a lock file) per
  prefix, forever; a test removes its own.
- **Unsandboxed, `wineboot` gives drive letters to the Mac's mounted
  disks**, other accounts' disc images included; sandboxed it gave only
  `z:`. `hostname` gives the Mac's real name. Both are what `--create` and
  [packing](modules/wine.md#packing) remove, so tests can check them.
- **The disk image works, quickly**, with `hdiutil` under the
  [attach lock](#attaching-disk-images) (another app's, as another
  session was attaching), `-nobrowse` with a mount point inside the
  test's folder. It took: create sparse 5.8 s, attach 0.6-1.3 s (6.8 s
  with a new shadow), copy a 337 MB prefix in 1.7 s, detach 0.7-3 s,
  convert to ULFO 6.1 s (115 MB). A value written through the shadow survived detaching
  and re-attaching twice. No attach hung.
- **`.fseventsd/no_log` can't be written into the attached volume**:
  `fseventsd` has made `.fseventsd` already, root's and mode 700. Made in
  the source folder first and the image created from it
  (`hdiutil create -srcfolder`), it's kept.
- **A shadow is 45 MB once attached, ~150 MB after the first Wine
  program** (though only the `.reg` files changed, 3.4 MB), then grows by
  what's written (3.5 MB a launch, `system.reg`).
- **Detaching with Wine still running** fails at once ("Resource busy",
  wineserver holding 73 files); `-force` detaches in 1 s, Wine's programs
  carry on, and `wineserver -k` can no longer find its server, its prefix
  gone. Re-attaching at the same mount point let `-k` reach it again (the
  server's folder is named by the volume's device and the root's inode).
  So Wine is shut down before the detach, and leftovers are found by
  process, not through the server.
- **`hdiutil` can't run in a step's sandbox** ("Device not configured" at
  once, for `create` and `attach`): packing and attaching are wrappa's own
  unsandboxed code.
- **Every `hdiutil` verb now prints a deprecation warning** (`create`,
  `attach`, `convert`, `detach`) naming `diskutil image …`. They still
  work; the hang above is why wrappa keeps `hdiutil`.
- **What a fake `wine` can test** (no Wine, no Rosetta, seconds): the
  version table and its stages, `WINE::INSTALL`'s steps and the feature
  checks when planning, the runner's reading of a command (`start /wait
  /unix`, Windows paths) and the environment it gives, and `WINE::PREFIX`'s
  states and its `ON BUILD END`. It can also test the shutdown sequence
  against a fake
  `wineserver` (`-k`, `-k9`, `-w`) and `wrappa-test-helper` processes in a
  folder, packing's registry clean-up on fixture `.reg` text, the record's
  JSON and the shadow's name. Packing, attaching and detaching need no
  Wine either: a small folder, under the attach lock, in seconds.
  **What needs real Wine**: what `wineboot` makes (`--create`'s links
  removed, C: only, the `app` link), running a program and reading its
  output, the sandbox's Wine rules, the shutdown against Wine's own
  services, registry edits through Wine, and a launch from the image.

*Agreed, as built in M6d, 2026-12-11* (the M6 plan's D4, D6 and D7):

- **`WineKit` runs nothing without being told how**: Wine's programs
  through a `WineProgramRunner` the caller gives (the step's sandboxed
  programs at build, plainly at launch and in a caller's own launcher,
  `PlainWineProgramRunner`), and `hdiutil` through a `DiskImaging`.
- **Disk images behind `DiskImaging`**: `HDIUtilImaging`, the real one
  (on `DiskImages`), and `FolderImaging`, a stand-in for tests
  (`@_spi(Testing)`). Packing copies the folder to
  `wine-prefix.dmg.folder` beside an image file of a few random bytes (so
  each packing has a new hash, as `hdiutil` gives each image new ids).
  Attaching clones the folder, or the shadow's when there is one, to the
  mount point. Detaching moves the mount point's contents into the
  shadow, a folder at the shadow's path. It's a test hook, never spec.
- **A Wine session's state is on disk** (`WineSession`), in a folder the
  caller gives (beside the mount point at launch, the tree's session folder
  at build), as `session.json` under an `flock` on `session.lock`.
  `session.json` holds what's attached, the links placed and what each set aside, the drives at a path
  of the Mac's, and what came from where in the registry. Each request
  stands alone (extensions/extension-protocol.md § "Processes"), so a
  `WineSession` read from the same folder by another process, or by the
  next launch after a crash, carries on or cleans up.
- **The shutdown's tests** (M6d's review, 2026-12-11) use a fake `wineserver` (a `/bin/sh` script
  answering `-k`, `-k9` and `-w`, logging each call) and copies of
  `wrappa-test-helper` in a fake Wine folder, started with a Windows name
  as their `argv[0]`, so the process list finds them as it finds Wine's.
  A running server is such a copy too, daemonized, named `wineserver`.

### Checks on real Macs

*Open; moved here from the wine module's spec.*

To check on real Macs, any of which could change the design:

- **The image**: random reads on a large game, and attach time with a
  shadow (under a second); that a `--sign` build with a nested `.dmg`
  notarizes and staples; that a quarantined app's image attaches. Also
  that files on the volume appear owned by the person; that Wine's writes
  through links on the mounted image behave as on a folder; that a
  translocated or read-only copy of the app works.
- **Wine's own DLLs in each image**: whether the prefix can hold Wine's
  small placeholder DLLs instead of `wineboot`'s copies, Wine loading its
  own builtins from `SharedSupport/wine`; or else relative links to them
  through the `app` link beside the mount point ([modules/wine.md § "Drives"](modules/wine.md#drives)).
- **Disc labels**: that each Wine version reads `.windows-label` and
  `.windows-serial` at a drive's root.
- **Discs in the image or beside it**: whether a 650 MB disc copy is
  better compressed into the image, or cloned in `SharedSupport/discs`.
- **The Windows user**: that `wine-mac-builds`' builds, with CrossOver's
  fixes, take the name from `USER`, as upstream does.
- **`cabextract`**: that `wine-mac-builds`' x86_64 standalone build, run
  under Rosetta, extracts every `.cab` the verbs we use ask for (decided
  2026-12-12, in place of a stand-in on macOS's `tar`).

Checked so far in a Screen Slots login, with one Wine build
(`macfixes-11.23`, a local quick build):

- **Attach time with a shadow**: 0.70 s with a new shadow, 0.45 s with
  one kept, for a 112 MB image.
- **Files on the volume** appear owned by the person: it's mounted
  `noowners`.
- **Wine's writes through links** on the mounted image reach the store,
  as on a folder.
- **A read-only copy of the app** (on a read-only volume) opens Wine and
  ends cleanly.
- **Disc labels**: `vol d:` shows the drive's `.windows-label` and
  `.windows-serial`.
- **The Windows user** is `wrappa`, from `USER`.

Still open: notarizing with the nested image, and a quarantined or
translocated copy (Gatekeeper refuses an ad hoc signed one before it
runs); random reads on a large game; Wine's own DLLs; discs in the image
or beside it; `cabextract`; and the labels and `USER` on the other
versions.

## Shutting Wine down

*Agreed. Callum and Claude, 2026-11-15.*

- **Wine's server lingers a few seconds** after its last program ends, so a
  program that ends and starts another doesn't take the server down in
  between. That's right while Wine is in use. When wrappa knows it's done
  with it (a person quitting an app, a build step whose session ends), it
  shouldn't wait the linger out.
- **So it shuts Wine down on purpose, more forcefully at each stage**, and
  watches for it to end. First it waits a grace period for its programs
  to end, telling "only Wine's own system programs are left" (`services`,
  `winedevice`, `plugplay`, `svchost`, `rpcss`, `explorer`, `lsass`) from a
  program still running. Then `wineserver -k`; then `wineserver -k9`; then
  it kills any
  process still in the prefix, found by its working folder, as `-k9` kills
  only the server. (*M6d's review, 2026-12-11*: found by their executable
  being the app's own Wine instead, wherever they work, as one app has one
  prefix; [wine.md § "Sharing a Wine server"](modules/wine.md#sharing-a-wine-server).)
- **A caller can name leftovers** (*agreed, Callum, 2026-12-09*): programs that outlive the one that matters and never
  end by themselves, such as Steam's overlay and web helper. `WineKit`
  takes their exe names, and a session counts as done once only system
  programs and named leftovers remain, then shuts down as above. The wine
  module names none ([modules/wine.md § "Sharing a Wine server"](modules/wine.md#sharing-a-wine-server)).
- **Getting it right takes tuning**: its periods, stretched on a heavily
  loaded Mac; the race between `wineserver -w` and the system-programs
  check; leftovers from a killed session cleared before the next starts.

## Sandboxing Wine

*Idea, from a spike on 2026-11-13 with Wine 11.0.* Nothing in wrappa sandboxes
Wine yet ([isolation.md § "At launch"](isolation.md#at-launch)). What was found:

- **A prefix can show its program only its own world.** A prefix with a C:
  drive and no other (Z: removed too), and its user folders not linked to the
  person's, keeps a program from the Mac's files by accident. A Windows
  program can still name a Mac path through Wine (`\\?\unix\`), so this only
  guards against accidents.
- **A sandbox can refuse what Wine's drives can't.** Wine runs under a
  deny-by-default `sandbox-exec` profile once it may use local sockets
  (`network-bind`, `network-inbound` and `network-outbound` for Unix
  sockets, for `wineserver`) and `mach-register`, as well as `mach-lookup`,
  `ipc-posix-shm`, `iokit-open` and `file-ioctl`.
- **A write through `Z:` to the home folder was refused** ("Access denied"),
  and a ping failed.
- **Its one distributed notification is refused.**
  `WineAppWillActivateNotification`, posted with its PID, prefix and config
  folder, asks other Wine processes of the prefix to give up the front on
  macOS 14 and later. A sandboxed process may post only a bare name, so it's
  dropped: one program is unaffected, but Wine programs passing focus to each
  other may not. `distributed-notification-post` can be allowed, but takes no
  name filter: allowing it allows every notification, to any listener.
- **Not tried**: a program with a window, audio, controllers, or the network.

## The ui module

*Idea, from the ui module's plan (`.local/plans/in-progress/2026-11-16-ui-module.md`).*
Nothing of it is specified yet.

- **UI controls when the app runs.** A control is a watchable, watched by
  `ON` like any other (`ON UI::CLICK disc.continue`), and triggers nothing
  itself; its value is a state. Choosing a value and the value changing
  differ: `ON UI::SELECT …` triggers on every pick, the same item again
  included (as AppKit's `NSPopUpButton` does), and `ON STATE CHANGE <name>`
  only when it differs.
- **A third point at which a value is known**, besides when planned and
  when reached: worked out again whenever what it reads changes, for a
  window's contents
  ([execution-model.md § "When a value is known"](execution-model.md#when-a-value-is-known)).

## Risks the spec review found

*Idea. Callum and Claude, 2026-11-21*, from the spec review. Things the
spec asks for that macOS makes hard, to weigh when each is planned.

- **Containing a step's processes.** A `RUN` stops what its command started
  when it exits ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes)),
  but macOS has nothing like Linux's cgroups to find them: a daemon such as
  `wineserver` leaves its process group, and a process can leave its
  session.
  *Taken up by the M3 plan, 2026-12-09 (autonomous run)*: its part M3c
  decides containment in a build, with `sandbox_check`, and M4 the
  fallbacks for a launch
  ([historical-plans/2026-12-09-m3-building.md](historical-plans/2026-12-09-m3-building.md)).
  *Leaning, from a spike, 2026-12-04 (macOS 27.2):*
  - **Sandboxed, the sandbox finds them.** Each step's profile denies
    reading a marker file of its own and allows a control file beside it.
    When the command exits, wrappa checks every process of the person's
    with `sandbox_check`, and a process denied the marker but allowed the
    control is the step's. This found every escape tried (a background
    child, a double fork with `setsid`, a daemon that closes its files,
    changes folder and re-runs itself with an empty environment), with no
    false positives. Both files must exist: a missing marker reads as
    denied for every process, and without the control every App Sandboxed
    app on the Mac matches.
  - **A session and process group per step** (`POSIX_SPAWN_SETSID`) still
    come first, as they catch ordinary children cheaply.
  - **Unsandboxed** (a launch), the fallbacks are the session, an
    environment variable naming the step (read with `KERN_PROCARGS2`) and
    a lock file held open by the step (`PROC_PIDLISTFDS`; also a cheap
    "is anything left?" test). A daemon that closes its files and clears
    its environment escapes all three.
  - **What doesn't work**: walking the tree by parent (a reparented
    process's parent is `launchd`), the responsible pid (always the
    process's own; but under a launcher opened as an app, it's the
    launcher's: see [§ "The launcher's windows"](#the-launchers-windows)), audit sessions (need root) and `kqueue`'s
    `NOTE_TRACK` (removed: `ENOTSUP`).
  - **`sandbox_check` takes variable arguments**, which Swift can't call
    portably, so it needs a small C target.
  *Built in M3c, 2026-12-09*, as the leaning says: the marker and control
  are kept in a folder the step can't write, and the profile's last rules
  deny the one and allow the other. A check that finds wrappa's own process
  (never sandboxed) is taken as broken and finds nothing, so a missing
  marker can never make every process the step's. `sandbox_check` is asked
  with `SANDBOX_CHECK_NO_REPORT`, so a denial isn't logged.
- **App Sandbox can't replace `sandbox-exec`**: its entitlements are fixed
  when the program is signed, so it can't give each step a profile of its
  own, made from what the step may reach
  ([isolation.md § "RUN's sandbox"](isolation.md#runs-sandbox)). An XPC
  service per kind of step would only approximate it.
- **`sandbox-exec` can't run inside a sandbox**, so a sandboxed app using
  the library can't build: its builds would need a helper outside its
  sandbox, or the library says plainly that building needs an unsandboxed
  caller. *Confirmed by a spike, 2026-12-04*: `sandbox_apply` fails with
  "Operation not permitted" inside a deny-default profile and inside an
  app signed with the App Sandbox entitlement.

## A step's sandbox profile

*Leaning, from a spike, 2026-12-04 (macOS 27.2).* What a working
deny-default profile for a `RUN` needed, beyond what
[isolation.md § "RUN's sandbox"](isolation.md#runs-sandbox) says it may
reach:

- **Fixed rules**: `process-fork`, `sysctl-read`; `file-read*` on
  `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db/dyld`,
  `/private/etc` and `/private/var/select` (`/bin/sh` reads
  `/private/var/select/sh`); `/dev/null` and the tty; `process-exec` on
  the system folders. `/` needs `file-read-data` on the literal path, not
  only metadata, or every program aborts silently (exit 134).
- **The network** (`--network=default`) needs `network-outbound`,
  `system-socket` and these Mach services: `dnssd`, `configd`, `trustd` and
  `com.apple.TrustEvaluationAgent`. Without the last, HTTPS fails
  certificate checks.
- **Mach lookups deny by default**, with an explicit list. A system tool
  needing more (`security`, `ditto` with extended attributes) would add
  its own; not yet tried.
- **Give a step pipes, not files, for its output**: a program checks the
  file it writes to (`cat: stdout: Operation not permitted`) when it's
  outside what the step may reach.
- **User names can't be looked up** (`id -un` prints the uid). Harmless
  so far.
- **Rosetta needs nothing extra**: an x86_64 program ran under the same
  profile.
- **Pass the profile with `-f`, or with `-D` parameters for its paths.**
  About 6,000 paths compile; tens are what a step has. Rule order
  matters: a later `allow file-read*` doesn't undo an earlier
  `deny file-read-data`, as the allow must name the same operation.
- **`sandbox-exec` still prints no deprecation warning**; only its manual
  says it's deprecated.

### Hiding the developer tools in tests

*Idea, from the same spike; not used for now (Callum, 2026-12-09).* A
build can't run inside this profile, as each `RUN`'s own sandbox can't
nest in it, and a step's deny-default profile already refuses the tools.
The no-Xcode goal is tested on a Mac without them instead. If it's taken
up for lint, plan or launch tests: the child also needs `DEVELOPER_DIR`,
`SDKROOT` and `TOOLCHAINS` cleared, or the stubs fail with another error
(`swift test` passes `SDKROOT` on).

Tests that check wrappa and its apps work
without Xcode or the Command Line Tools
([goals-and-principles.md](goals-and-principles.md)) run under a profile
that denies reading, checking and running `/Library/Developer/CommandLineTools`
and `^/Applications/Xcode[^/]*\.app`, **and** the Mach service
`com.apple.dt.CommandLineTools.installondemand`. The `/usr/bin` stubs
(`git`, `python3`, `swiftc`, `clang`, `make`, `xcrun`) then fail as on a
Mac without the tools ("xcode-select: error: No developer tools were
found…"). Without the Mach rule a stub opens macOS's install dialog. Don't
deny `/var/db/xcode_select_link`, which gives a different error.

## The launcher's windows

*Changed 2026-12-13 (Callum): the launcher has no loading window, and
nothing waits for the launch's first window
([app-runtime.md § "Launching"](app-runtime.md#launching)). What follows
is kept for the window list, still read for the Dock, and the error
window; where it speaks of the loading window or of the first window
being handed the front, it says what M4 built, since taken out.*

*Leaning, from a spike, 2026-12-10 (macOS 27.2.1)*, for M4: how the
[launcher](glossary.md#launcher) finds the program's first window and hands
it the front ([app-runtime.md § "Launching"](app-runtime.md#launching)).
Tried in a Screen Slots login with an AppKit launcher in a bundle, opened
with `open`, and a bare AppKit executable (no bundle) as the program, some
runs with its window in a grandchild that left the session
(`POSIX_SPAWN_SETSID`, reparented to `launchd`, and once with an empty
environment). Code: `.local/spikes/2026-12-10-launcher-windows/`.

- **Finding the window: poll `CGWindowListCopyWindowInfo`**
  (`.optionOnScreenOnly`, `.excludeDesktopElements`) every 100 ms for a
  layer-0 window whose owner is the program's. **No permission is
  needed, and none was asked for**: without Screen Recording each window
  still has its owner's pid and name, bounds, layer, alpha and number;
  only `kCGWindowName` (the title) is left out. The window was seen
  within one poll of being ordered front (about 40 ms).
- **Agreed, Callum, 2026-12-10: the responsible pid is used**, with the
  fallbacks below kept. It's found with `dlsym`, and a missing symbol is
  skipped with no error. It's trusted only when the launcher is
  responsible for itself (`responsible(getpid()) == getpid()`, as when
  LaunchServices opened it): run from a terminal or a test, every process
  is the terminal's, so a match would mean nothing. It identifies the
  launch, not a step, so it serves the window's owner, quitting and the
  launch's end; what one step started (to wait for it,
  [wrapp/processes-and-mounts.md § "In a `LAUNCH` block"](wrapp/processes-and-mounts.md#in-a-launch-block))
  is found by the step's own `WRAPPA_LAUNCH` value, its session and its
  parent chain. It's never needed for correctness, only for reach.
- **Whose window it is**, best first:
  - **the responsible pid** (`responsibility_get_pid_responsible_for_pid`,
    in `/usr/lib/system/libquarantine.dylib`): every process descended
    from an app opened through LaunchServices has that app as its
    responsible process, and it held through a double spawn, `setsid` and
    an emptied environment. It's private SPI (no header; found with
    `dlsym`), so the launcher must cope with it missing. A program that
    spawns with responsibility disclaimed would escape it; none tried did.
    The 2026-12-04 spike's "always the process's own" was under a parent
    that wasn't an app.
  - **the environment variable naming the launch**
    (`KERN_PROCARGS2`), which a grandchild keeps unless it clears its
    environment;
  - **the parent chain**, which a reparented grandchild loses.

  The same tests serve quitting: the launcher's `SIGTERM` by marker missed
  the grandchild with an emptied environment, which the responsible pid
  would have caught.
- **Not usable**: Accessibility (`AXObserver`'s window-created
  notifications) asks for a permission, so it's out. `NSWorkspace`'s
  `didLaunchApplication` fires when any AppKit process checks in, the
  grandchild included, long before its window, so it can only say when to
  start polling.
- **Handing it the front works while the launcher is active.**
  `NSRunningApplication(processIdentifier:)` finds the window's owner even
  as a bare executable (its `bundleURL` is the executable), and
  `activate(from: .current, options: [])` makes it active and its window
  key within 15 ms, for a child or a reparented grandchild.
  `yieldActivation(to:)` then the child's own `activate()`, and the
  deprecated `.activateIgnoringOtherApps`, did the same. A child that calls
  `NSApp.activate()` itself while the launcher is still active is let in
  with no yield. `NSApp.hide(nil)` gives the front to Finder, not the
  program.
- **Not when the person has gone elsewhere**: switched to Finder while
  loading, the launcher isn't active, `activate(from:)` returns `false`,
  and the program's window opens behind Finder's. That's macOS's
  cooperative activation doing what it's meant to, and the spec now says
  the program comes to the front only if the app is still in front.
- **The Dock and ⌘-Tab**: clicking the launcher's Dock icon after the
  program had the front calls `applicationShouldHandleReopen`, and
  activating it without a click (as ⌘-Tab does) calls
  `applicationDidBecomeActive`; in both the launcher is active, so
  `activate(from:)` hands the front straight back to the program.
- **Two Dock icons**: a bare executable using AppKit with the regular
  policy gets a Dock icon of its own, a generic `exec` icon named after
  the file, beside the launcher's, as Wine's does. The launcher can't
  change another process's activation policy. A program of the
  launcher's own (or one a module builds) can use `.accessory`: then it
  has no Dock icon, still becomes active with key windows, but the menu
  bar stays the launcher's. So the spec's "the launcher stays in the Dock
  beside the program" is what happens for Wine; hiding the program's icon
  is up to the program.
- **⌘Q goes to the active app.** Once the program has the front, ⌘Q
  is the program's own (Wine's quit, for instance). The launcher's quit is
  its Dock menu's Quit, the quit Apple event (tried: it reaches
  `applicationShouldTerminate`), or ⌘Q while it's in front.
- **The launcher's windows are plain AppKit**, built in code (no nib):
  an `NSWindow` with a spinner as the loading window, and an `NSAlert`
  as the error window, shown when the program ends before any window
  (tried; it's no longer run modally, *M4b review, 2026-12-10*, below).
  AppKit is in `/System`, so the launcher still links only
  `/System` and `/usr/lib` (checked with `otool -L`). What M4 changes:
  the launcher becomes an `NSApplication` with the main thread running
  its run loop, so the blocking `waitpid` moves to a
  `DispatchSource.makeProcessSource` and the signal sources to the main
  queue. It needs a main menu made in code for ⌘Q. `WrappaRuntime`
  stays free of AppKit, as it must, with the windows in the launcher's
  own target.

*Agreed, 2026-12-10, as M4b built it (the M4 plan's M4b):*

- **The window list is read through a `WindowSource`**: the window
  server's in an app, a list a test gives in `WrappaLaunchTests`, none
  headless. `LaunchWindows` (`WrappaExecutor/Signals/`) reads it when the
  Dock asks for the launch's newest window (until 2026-12-13, every
  100 ms from the program's start until the launch's first window), keeping
  layer-0 windows whose owner is the launch's. Whether an owner is the
  launch's is worked out once for each process (its pid and when it
  started), from that process and its parents alone
  (`LaunchProcesses.isMember`), never a read of the whole process table,
  as a process is the launch's, or not, from when it starts.
- **An XPC service or a system helper is never the launch's by the
  responsible pid alone.** As soon as the launcher shows a window, AppKit
  has launchd start XPC services for it (ViewBridge, WebKit's, the open and
  save panels), and macOS holds the launcher responsible for them, as it
  does for those a program of the launch causes. macOS's other helpers are
  held the same way: `diskimages-helper` (in a private framework's
  `Resources/`, its parent launchd) runs under the responsible pid of
  whoever attached a disk image. So a launch that attaches one (a Wine
  prefix in a disk image) would never end, and a quit would signal it
  (observed, *M4b review, 2026-12-10*). Counted, they'd keep the launch
  from ending and a quit would signal them. So a process found only by the
  responsible pid is left out when its executable is an XPC service's
  (`<name>.xpc/Contents/MacOS/`) or the system's: under `/System/` (except
  `/System/Volumes/`, the data volume), `/usr/libexec/` or
  `/usr/sbin/`. launchd ends them when it sees fit. One found otherwise
  (it has the launch's `WRAPPA_LAUNCH`, or is in a session or under a
  parent of the launch's) is still the launch's.
- **`AppKitUI`**, in the launcher's target, is `@MainActor` and implements
  `LaunchUI`. `applicationShouldTerminate` asks the session to quit and
  returns `.terminateLater`, never replying: the launcher exits by itself,
  with the launch's status, once the launch has ended. The error window is
  an `NSAlert`'s window, laid out (`layout()`) and shown as an ordinary
  window, its buttons' targets the launcher's own: never `runModal`. As
  first built, it ran `runModal` from a block on the main queue, and in a
  Screen Slots login a quit Apple event while it was up didn't dismiss it,
  as seen (*M4b review, 2026-12-10*).
  A modal loop entered from a main-queue block never drains the main
  queue, so the quitting signals' sources, the main actor's work and
  `showError`'s continuation all wait for it. AppKit doesn't act on
  the quit Apple event while an app-modal loop runs. Shown modelessly, the app's own run loop
  goes on: ⌘Q, the Dock menu's Quit and the quit Apple event reach
  `applicationShouldTerminate`, and a quit, or Quit, takes the window
  down and lets `showError` return. Its Show Log leaves the alert up; only
  Quit, or a quit, dismisses it. A Dock click while it's up brings it
  forward. A quit that reaches the UI before the alert is shown shows
  nothing, and `showError` returns false, so the session counts the
  launch as a quit (exit 0), its quit possibly not having reached the
  session yet. A quit while it's up keeps the status the launch ended
  with ([app-runtime.md § "When a launch ends"](app-runtime.md#when-a-launch-ends)).
- **A Dock click (`applicationShouldHandleReopen`) and becoming active
  (`applicationDidBecomeActive`)** ask the session for the newest process
  of the launch with a window on screen (by start time), and hand it the
  front with `activate(from:)` while the launcher is active. With none, a
  Dock click brings the error window forward, if it's showing.
- **The GUI checks** are `Scripts/check-launcher-gui`, run in a Screen
  Slots login only, with the apps in `Tests/LauncherGUI/`.

## Hard-linked executables in tests

*Agreed, Callum, 2026-12-18 (found by the test review, 2026-12-17)*: how the
tests place a built executable they run from a path of their own (the test
handler as a case's `bin/patcher`, the launcher in an app's
`Contents/MacOS`), and why a test never deletes one while it runs.

- **Placed as hard links** to a copy of the build's file the test process
  made (`placeExecutable` in
  `Tests/WrappaTestSupport/PlacedExecutables.swift`). A program's first run
  from a new file waits while macOS checks it, a second or more for the
  launcher and far longer under load; a link is the file already checked.
  The launch fixtures, run one at a time, took 518 s with copies and 162 s
  with links, and a handler case's one-second limits failed with copies.
- **macOS names a process by the link its file was last run through.** Every
  link is one vnode, so a process started from one case's link can be named,
  a moment later, by another case's (checked by hand: run `b/h`, then its
  hard link `a/h`, and `proc_pidpath` of the first process says `a/h`).
- **syspolicyd kills a process whose file it can't read.** It checks each new
  process by reading the file at the path macOS names it by. If that's
  another case's link, deleted with its folder just then, the read fails
  (`ENOENT`) and syspolicyd sends `SIGKILL`, logging "Unable (errno: 2) to
  read file … for pid: N" and "Terminating process due to Malware rejection:
  N". The test sees a handler that "exited (signal 9) before it answered
  hello" a few milliseconds after it started, or a launcher that never wrote
  `started`. Load widens the window; it isn't the cause. A rename is the
  same as a delete here.
- **So a placed link outlives its folder until the test process ends.**
  `FixtureTree.remove` keeps every placed link in the tree, and the folders
  on its path, deletes the rest, and lists the folder in the process's record
  (`$TMPDIR/wrappa-placed-executables/<pid>-<start time>`). The next test
  process's first `placeExecutable` removes what processes that have ended
  kept: no process runs through those links any more, so none is named by
  one. A folder holding a placed link is removed with `FixtureTree.remove`,
  never `FileManager.removeItem`.
- **Each test process links to its own copy**, made the first time it places
  that file (under `$TMPDIR/wrappa-placed-executables/<pid>-<start time>/`),
  never to the build's file. Linked to the build's file, the links an ended
  process kept would be one vnode with the file every process runs: a test
  running `.build/debug/wrappa-test-handler` directly, or another test
  process, could start a process named by an old link just as the sweep
  deleted it. A copy only one process links to is run by nothing once that
  process has ended. The first fix, links to the build's file kept until the
  process ended, failed this way within a few runs.
- **How it was found**: `eslogger signal` (as `Scripts/check
  --record-signals` runs it) named `/usr/libexec/syspolicyd` as the sender,
  with a target path in another case's folder, while
  `swift test --skip-build --filter LintFixtureTests` ran in a loop (about one
  run in 40 to 100 failed). The hunt's notes are in
  `docs/historical-plans/2026-12-17-handler-sigkill-before-hello.md`.
- **If it happens again**, `Scripts/check --record-signals` has the rest:
  besides the signals, it keeps every program started, file deleted and file
  renamed on a test's paths (a `wrappa-…` name, `Tests/Fixtures/`), each with
  its inode (`.build/signals/<time>-files.jsonl.gz`), and for each handler that
  ended before `hello` it shows the path it was started from and every link
  to that file deleted or replaced during the run. syspolicyd's own log hides
  the path it couldn't read; the deletion just before the kill names it.

## What a test run leaves running

*Agreed, Callum, 2026-12-20*: how the tests make sure that what a test
process started can't run on for days after the process dies partway (an
interrupted `swift test`, a tool's timeout killing it).

- **Why it can.** wrappa starts a step's processes in sessions of their own
  and stops them itself
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes)), so
  a signal sent to the test process's group never reaches them, and nothing
  stops them once the test process is gone: they run on under launchd. On
  2026-12-20 a Mac had 14 left from runs a week old: handlers waiting for a
  `hello` that never came, lock holders, headless launchers, and two
  `START until [ -e Resources/go ]; do sleep 0.05; done` loops. Each loop
  started a `sleep` 20 times a second; under load one waited for the CPU
  partway through `execve`, and the kernel's process lookup waited on it,
  so `ps`, and everything else that lists processes, took up to 33 s.
  A build's are now stopped by its watcher
  ([§ "When wrappa ends mid-build"](#when-wrappa-ends-mid-build)); a
  launch's, and what the tests start themselves, aren't.
- **Each test process makes its files in a folder of its own**,
  `$TMPDIR/wrappa-test-run-<pid>-<start time>` (`testTemporaryDirectory` in
  `Tests/WrappaTestSupport/TestRun.swift`), never in `$TMPDIR` itself:
  SwiftLint's `tests_use_their_runs_folder` keeps it so. A folder every run
  shares (the real-Wine tests' caches, the placed executables' records) is
  made in `$TMPDIR`, saying why.
- **A test process's first use of that folder stops what ended ones left
  running**: every process of this account whose program, working folder or
  an argument is in the folder of a test process that has ended (no running
  process has its pid and start time). Each is stopped, then all are
  killed. A test process running now, this checkout's or another's, is never
  touched, nor is anything outside the tests' folders, such as a real app's
  `$TMPDIR/wrappa-<id>`. It doesn't delete those folders, as one may hold a
  mounted disk image; macOS clears `$TMPDIR` of what's old.
- **And what the tests start ends by itself**, for the time until another
  test process runs: `wrappa-test-helper` exits after 15 minutes whatever it
  was doing; the test handler's `{"hang": true}` exits once wrappa, its
  parent, is gone; and a fixture's shell loop that waits for a file gives up
  after 12,000 tries (ten minutes or more), as
  `for i in $(seq 12000); do [ -e … ] && break; sleep 0.05; done`.
  No test runs that long.

## When wrappa ends mid-build

*Agreed, Callum, 2026-12-20*: how a build's processes are stopped, and its
disk images detached, when the process running wrappa ends without
cancelling the build
([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes)).
The code: `BuildWatch` in `Sources/WrappaExecutor/Containment/`.

- **A watcher per build.** As a build starts, wrappa starts the launcher it
  ships as `wrappa-launcher --watch-build <work folder> <session folder>`,
  in a session of its own, its input a pipe whose other end only wrappa
  holds (close-on-exec, so no program the build starts holds it open). As
  the build ends, having stopped everything itself, wrappa writes `done`
  and closes it, and the watcher exits. If the pipe ends without `done`,
  wrappa has gone, however it went: the watcher stops what's in each of the
  build's containers as `STOP` does, then detaches each disk image whose
  file, or a volume's mount point, is in the build's folders, then exits.
- **Why a pipe**: its end is the kernel's word that every copy of the write
  end is closed, which happens however wrappa ends, and can't be fooled by
  a pid used again, as watching wrappa's pid could.
- **Why the launcher**: it's the one program wrappa ships that a library
  user has too (a resource of the `Wrappa` library), and it already links
  the containment code (`WrappaExecutor`) and `DiskImages`, but never the
  parser or planner.
- **Finding what the build left** needs nothing from wrappa. Its steps'
  containers are `<work>/containment/*`, its started processes'
  `<session>/processes/<n>/containment`, each found by its marker and
  control files (`Container(existing:)`). The images it attaches are in
  those folders, or mounted in them: the unpacker mounts a `.dmg` in a
  step's temporary folder, and the wine module's prefix image is in the
  stage's tree.
- **The next `Wrappa.init` does the same** for a build whose lock is free,
  in case the watcher was killed too. It does so before it moves the
  build's work folder aside: once moved, the containers' markers aren't at
  the paths the processes' sandboxes name, and nothing could be told to be
  in them.
- **What it doesn't do**: a `MOUNT` placed in the tree, a session folder or
  a lock isn't its business: the tree goes with the work folder, the next
  `Wrappa.init` removes the folders, and the kernel lets go of the locks.
  A launch has no watcher: its processes are found best effort, and the
  launcher is itself the process that would end.

## Running the launcher headless

*Agreed, 2026-12-10, for M4 (the M4 plan's D6, written down by the M4a
fixture pass)*: how wrappa tests its [launcher](glossary.md#launcher)
without a window reaching the screen of whoever runs the tests. Neither
flag is something an app does: LaunchServices never passes them, and the
spec doesn't mention them.

- **`--headless`** runs the launch with no `NSApplication`, on
  `dispatchMain()`: no Dock icon, no window. No window source is used.
  A launch that fails gets the error window, recorded and dismissed at
  once. What depends on windows (the Dock) is tested with fakes, and by
  hand.
- **`--record-ui=<file>`** appends one JSON object a line for each thing
  the launch asks its UI to do, after `{"kind": "started"}`, written first
  thing in the launcher's `main`:
  `{"kind": "error-shown", "message": "…", "log": "<the log's path>"}`
  (dismissed at once when headless) and
  `{"kind": "finished", "exit-status": <n>}`. Until 2026-12-13 it also
  recorded `loading-shown`, `window-appeared` and `waiting`, for the
  loading window since taken out. It records outside
  headless mode too, beside the windows, for `Scripts/check-launcher-gui`.
  `started` lets a test count its time limits from when the launcher runs,
  not from when it was spawned. macOS checks a new executable, the whole
  file, before its first run, and the checks queue. So with many new apps
  at once (a full test run) a launcher has been seen to start a minute
  after it was spawned (2026-12-13), and nothing reports when a check ends.
- **`WRAPPA_TEST_QUIT_GRACE`** (seconds), read by a debug launcher only
  (`#if DEBUG`, as the CLI's `WRAPPA_TEST_ROOT` is), replaces a quit's ten
  seconds before SIGKILL, so a test of it runs quickly. It replaces every
  ten seconds the launcher waits before ending something harder: the ten
  an `ON` body's step is given at a quit, and the ten between SIGTERM and
  SIGKILL of a `STOP`, a `--timeout`, a `--done-when` or `--fail-when`, and
  a failed launch (M4e).
- **`WRAPPA_TEST_HELLO_LIMIT`** (seconds), read by a debug launcher only
  (`#if DEBUG`), replaces the minute a handler the launch starts has to
  answer `hello`, as the library's own tests do (`withHelloTimeLimit`): the
  tests give three minutes (`testHelloTimeLimit`), as a full run starts so
  many new programs at once that one can take over a minute to start.
- **`WRAPPA_TEST_SHARED_DOWNLOADS`** (a folder), read by a debug launcher
  only (`#if DEBUG`), replaces `/Library/Caches/wrappa/downloads` as the
  Mac's download cache a launch's code instruction keeps a pinned download
  in (M5c), so a test never reaches the real one.
- The `launch/` fixtures run the launcher this way
  ([Tests/Fixtures/README.md](../Tests/Fixtures/README.md)).

## One signal core for the build and the launch

*Agreed, 2026-12-10, for M4e (the M4 plan's "one signal bus pulled out for
both build and launch")*: `SignalWatchers` (in `WrappaExecutor`) holds what
a build's and a launch's signals share. These are the watchers armed and
read each poll, each `QUIET`, the steps waiting for a trigger, and a watcher's data
converted by its signal's `FIELD`s. Each side keeps its own bus around it,
an actor. The build's `SignalBus` works its `ON`s out at once and follows
stages. The launch's `LaunchSession` runs its `ON` bodies beside the steps,
one trigger at a time, on a strand of their own (a task-local), with their
own constants, `FOR` names and failures, the states shared. A watcher armed
until its first trigger (`--ready-when`, `--fail-when`) gives no more than
one moment a read, however many lines a stalled read finds.

## Finding a launch's processes

*Agreed, 2026-12-10, for M4 (the M4 plan's D5, as M4a built it)*: how the
[launcher](glossary.md#launcher) finds what a launch started, to wait for
it and to quit it
([app-runtime.md § "The launch's processes"](app-runtime.md#the-launchs-processes)).
`LaunchProcesses`, in `WrappaExecutor/Containment/`, reads the process
table only when it's needed (at the program's end, while it waits for what
the program left, and at a quit), and keeps this account's processes
started no earlier than the launcher. One is the launch's when, best first:

- **the responsible pid** is the launcher's, where that can be trusted
  ([The launcher's windows](#the-launchers-windows)); for the whole launch
  only, never a step, and never for an XPC service or a system helper,
  which macOS starts on the launcher's behalf (*M4b, 2026-12-10*; system
  helpers, *M4b review*);
- **its `WRAPPA_LAUNCH`** (`<launch id>:<step>`, the one program being
  step 1), read from the environment it was started with
  (`KERN_PROCARGS2`), names the launch, or the step;
- **its session** is one a program of the launch was started in: each is
  started with `POSIX_SPAWN_SETSID`;
- **a parent**, as far up as the table knows, is such a program, still
  running. Once one has exited and been reaped its pid may be another
  process's, so only its session is matched, and that only while no live
  process has the pid. macOS won't reuse a pid still in use as a session's
  id, so a live one means the session has gone and the id is another's
  (*post-review, 2026-12-10*). The launcher's other
  children aren't the launch's: run in a test, the launcher is the test
  runner, whose children are other tests' (*post-review, 2026-12-10*).
- **a core module's programs are roots** (*M6g, 2026-12-12*): its work
  is served in the launcher, so it has no handler's process for its
  programs to descend from. macOS shows no other process the
  environment of one of its own programs (`/bin/sh` running a script, as
  the fake Wine's `wineserver` is): `KERN_PROCARGS2` returns only their
  arguments. So `CoreHandlerSession` tells the launch each program it
  starts, and its end (`CoreProgramRoots`, in `CoreLaunchHooks`), and
  `LaunchHanded` counts them as its step's roots beside a handler's
  process, an ended one matched by its session alone. The launch keeps
  every step's as roots of its own processes too, for its windows, the
  Dock and a quit. Real Wine overwrites its programs' environment, so
  `notepad.exe`'s `WRAPPA_LAUNCH` can't be read either, and its parent is
  `launchd` once `start.exe` has gone; its session is still the root's.
  Found by hand in a Screen Slots login, where the loading window (since
  taken out) stayed up in front of Notepad's window (*M6g, 2026-12-12*).

A launch's wait for what its program left ends when two looks in a row
find nothing, as a process that's forking may be between its parent and
its child. One look may list the processes before the child is made and
read the parent after it has exited, but the child is made before the
parent exits, so a second look starting after the first has ended finds
it. They're 10 ms apart, not 100 ms (*M4d review, 2026-12-10*: two looks
100 ms apart, then another 100 ms, cost every step a quarter of a
second). While something is left, it's looked for again after 20 ms,
doubling to 250 ms. The plan's inherited marker descriptor
(`PROC_PIDLISTFDS`) waits for M4e, with the rest of a launch's processes;
the launch's session folder it would be open on is made from M4c. The
program's output and error output are the log's descriptor itself, opened
to append, not a pipe the launcher relays, so they're in the log as
written whatever becomes of the launcher.

## Programs a handler names

*Agreed, 2026-12-11, in M5e's review*: how wrappa checks, and keeps track
of, the processes a command runner's work names, in `started` and
`belongs-to`
([extensions/extension-protocol.md § "`started`: the process's program"](extensions/extension-protocol.md#started-the-processs-program)),
as wrappa, unsandboxed, later signals them.

- **A named pid must be the step's.** In a build, a process in the work's
  sandbox (its `Container`'s members, the marker and control files); at
  launch, one of the step's (its `WRAPPA_LAUNCH`, or its handler's session
  or children, as `LaunchProcesses` finds them). Anything else is refused,
  and the work is ended at once, rather than left to answer: a refusal it
  ignored would leave the step waiting.
- **A pid is remembered with its start time** (`ProcessIdentity`,
  `proc_pidinfo`'s `pbi_start_tvsec`/`usec`), and signalled only while a
  process with that pid started then: never another process that has the
  pid since. The identity is read before the pid is checked to be the
  step's and confirmed after, so what's kept is the process that was
  checked (*M5e's second review, 2026-12-11*).
- **Programs handed over are tracked by a lineage for each started
  process** (`Lineages`, one for each process programs were handed to, so
  `STOP` of one never ends what was handed to another; *M5e's second
  review, 2026-12-11*). A lineage holds the programs named, what has them
  as a parent, and anything in a process group or session of their own
  (one no other of the step's processes, those handed to another process included, was in when
  they were handed over). A process two lineages could claim goes by its
  parent first, then to the first handed programs. What's found is
  remembered each time it's looked for (every 250 ms while the `RUN` runs,
  and at each of its clean-up's looks), so a child stays found once its
  parent ends. Once the `RUN`'s own has ended (sealed), everything left of
  its step is the started processes': in a build, the rest of its sandbox
  was ended by then, and nothing else can join it; at launch, the rest was
  waited for, and a step that fails first isn't sealed. What no lineage
  finds once it's sealed is each of them's, as it can only have come from
  what was handed over; while more than one shares the step, it's still
  looked at every 250 ms. The started process's stop, the launch's quit
  and the build's end then end all of it, and only then are the `RUN`'s
  marker and control files removed. A descendant that leaves its session
  through a parent that ends before it's ever looked at is counted as the
  `RUN`'s own while the `RUN` runs: best effort, as containment is
  ([isolation.md](isolation.md)).
- **A process is handed programs only while it can't be stopping**: the
  hand-over happens under the started process's own lock, after checking
  it isn't being stopped, so a refused `belongs-to` leaves its pids the
  `RUN`'s, ended by its clean-up, never held by no one (*M5e's second
  review, 2026-12-11*).
- **Looking every 250 ms costs little** (*M5e's second review,
  2026-12-11*): a launch remembers each process's `WRAPPA_LAUNCH` by its
  pid and start, so a scan reads the environment (`KERN_PROCARGS2`) only of
  processes it hasn't seen, into one buffer kept between scans. What's
  handed over, which ending a handler's session spares, is looked for once
  for each signal, and only when the session has someone left. A process
  that replaces itself with an empty environment after it was first seen
  keeps the marker it was seen with.
- **A handled `RUN`'s `--timeout` never signals what it handed over**: at
  launch, what each step handed is taken before its work is cancelled,
  and its own processes get `SIGTERM` and the full grace (the timer isn't
  cut short) before `SIGKILL` (*M5e's second review, 2026-12-11*).
- **The handler's own session is spared what it handed over**: ending a
  handler's process signals its group and session
  ([extensions/extension-protocol.md § "Processes"](extensions/extension-protocol.md#processes)),
  and a program its work started without leaving them would end with it.
  Once anything is handed over, its session's members are signalled one by
  one, those handed over left.
- **A runner's process's exit status is its work's**: its program isn't
  wrappa's child, so its own status can't be read; a watcher's `PROCESS
  … --end` gets 0 once the program has ended and its work answered, 1 when
  the work failed.

## The parser and the planner

*Idea. Callum and Claude, 2026-11-16*, from the language review
(§ "P9. How it's built"; the review is kept locally, not in the repo).
The spec is [execution-model.md](execution-model.md) and
[wrapp/syntax.md](wrapp/syntax.md); this is how they might be
built.

```text
text ──lex──▶ tokens ──parse──▶ syntax tree (lossless, generic nodes)
                                     │  fmt works here
                                     ▼
                     bind: look up each keyword's signature,
                     read each word as its slot's type, resolve names
                                     │  lint works here
                                     ▼
                     typed tree (what each line means)
                                     │
                     plan: work out what's known when planned,
                     expand macros, decide IFs, check contexts
                                     ▼
                ┌────────── the plan ──────────┐
                ▼                              ▼
     build steps (straight-line)      launch program (launch.json)
     run by the builder               run by the launcher's interpreter
```

- **A syntax tree** is the file as a tree of [nodes](architecture-glossary.md#node), each with its exact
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
  Highlighting is built on it too ([Highlighting](#highlighting)).
- **Nothing here needs a tool outside macOS**: a parser, a schema checker
  and an interpreter, in Swift, compiled when wrappa is.

## Highlighting

*Agreed. Callum and Claude, 2026-12-13*, in the syntax highlighting plan
([historical-plans/2026-12-13-syntax-highlighting.md](historical-plans/2026-12-13-syntax-highlighting.md));
the spec is [language-support.md](language-support.md).

What colours Wrapp where, as found on 2026-12-13:

- **VS Code highlights with TextMate grammars.** Its tree-sitter mode is
  experimental and for its own languages. An extension colours exactly by
  semantic tokens, which a language server gives; VS Code takes one
  provider of them a language.
- **The website's code blocks are Expressive Code, on Shiki**, which reads
  TextMate grammars only.
- **GitHub (Linguist), Sublime Text and JetBrains' IDEs** read TextMate
  grammars; Zed, Neovim, Helix and Emacs read tree-sitter. A language
  server reaches all of them but GitHub and the website.
- **Generating both kinds of grammar from one source** (Monogram, scripts
  of a language's own) is young; not worth depending on.
- **A TextMate grammar needs Oniguruma** (in JavaScript or Rust) to run as
  editors run it; `NSRegularExpression` (ICU) differs enough to colour some
  lines otherwise. So wrappa colours from its parser, and the grammar is
  tested against it.

So three sources, checked against each other:

- **A highlighter in Swift** (`WrappaPlanner`'s `Highlighting/`), public as
  `Wrappa.highlight`: it parses as `fmt` does, by the core signatures and
  the file's own `REGISTER INSTRUCTION` blocks, then reads each part's span
  from the tree's locations and the expression lexer's tokens. It's the
  reference: `Tests/WrappaPlannerTests/HighlightSpansTests.swift` writes its
  spans over a corpus (the docs' examples, the core modules, a sample of
  fixtures) to `editors/grammar/tests/expected-spans.json`, and
  `GrammarAgreementTests` checks the grammar's keyword lists against the
  signatures.
- **The TextMate grammar** (`editors/grammar/`), written in YAML and
  compiled to JSON, checked in. `Scripts/check-grammar` (Node, a CI job of
  its own) runs its assertion files and compares its scopes with the
  spans, with `vscode-textmate` and `vscode-oniguruma`.
- **The language server** (`cli/Sources/WrappaLanguageServer/`, a library
  `wrappa lsp` runs): JSON-RPC and the few LSP messages it uses written by
  hand (no dependency, sourcekit-lsp's protocol package being larger than
  they are). It has full text sync, semantic tokens from the highlighter, the
  syntax's problems on each change, a full `lint` on open and save with the
  buffer as `BuildRequest.text`, and `format` as formatting.

## Launch hooks

*Idea. Callum and Claude, 2026-11-15; parked 2026-11-22.* From the wine
module's plan, for a module whose set-up belongs to every launch.

- **`ON LAUNCH START` and `ON LAUNCH END`**, written where a step can be
  (a `REGISTER INSTRUCTION` block included) and inherited through `FROM`,
  so a module's instruction adds them and the `.wap` file never sees them.
- **Recorded with the app**, and run by the launcher around whichever
  launch it has: start bodies first-registered first, end bodies
  last-registered first, end bodies also when the launch fails or the
  person quits.
- **Why parked**: nothing needs them. The wine module deliberately doesn't,
  as a launch that never runs Wine mustn't ask for Rosetta, and an app
  with `APP --executable` has no launch of wrappa's to hook into.

## Launch logic in an embedded language

*Idea. Callum and Claude, 2026-11-16.* Set aside by the language review and
[the language core plan](historical-plans/2026-11-16-language-core.md)
that followed it (decisions 9 and 11: a build language first), which let a
launch loop and compute in the `.wap` file itself instead
([execution-model.md § "What may be computed when"](execution-model.md#what-may-be-computed-when)). Kept here in case
that ever proves too little.

- **The idea**: a launch's logic written in an existing language, run by
  the launcher, rather than grown in the `.wap` file: a `SCRIPT` step, say,
  with bindings to states, signals and the launch's instructions.
- **The candidate is JavaScriptCore**: a system framework on every Mac, so
  the launcher can embed it with nothing installed, as the goal of working
  on a standard install needs. It has no file or network access unless
  the launcher gives it some, which fits isolation's rules, and it's a
  language people know. `osascript -l JavaScript` (JXA) is there too, but
  as a separate process. Lua would have to be compiled into the launcher
  (allowed, as that's done when wrappa is built, not for each app). Python
  isn't on a standard install.
- **Why not now**:
  - A launch is mostly the same instructions as a build (`RUN`, `START`,
    `EDIT`, code instructions, stores), so a script would need bindings to
    all of them, and would lose the plan's checks: every value resolved,
    every [context](glossary.md#context) checked, isolation decided when the app is built.
  - One file in one language is what keeps a simple `.wap` file simple.
  - Code instructions are already the way to compute in another language,
    sandboxed.
- **When to reconsider**: when `.wap` files' launches start to read like
  programs written around the language's limits (long chains of `SET`s,
  `REPEAT`s and states standing in for data structures), or when someone
  needs a library that only a real language has.
- **What others found**: Gradle's move from Groovy to Kotlin gave better
  tools at the cost of start-up time, and WezTerm's Lua configuration must
  be written to run more than once without harm. Both are worth reading
  before a binding is designed.

## A dialog for a launch waiting on a lock

*Idea. Callum and Claude, 2026-12-06.* From
[the store sharing plan](historical-plans/2026-12-06-store-sharing-and-module-params.md).
*Parked for v1 by Callum, 2026-12-10*: v1.x at the earliest. Until then
the wait and its holder go to the launch's log, with nothing on screen but
the launcher's Dock icon (no loading window since 2026-12-13)
([app-runtime.md § "Before the first step"](app-runtime.md#before-the-first-step)).

- **What happens now**: a launch that needs a store whose
  [lock](glossary.md#lock) another app holds waits until the lock is freed
  ([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)),
  with nothing on screen to say why it hasn't opened. A store locked with
  one key, such as a platform's sign-in for one account, lets only one app
  using it run at a time.
- **The idea**: after a short wait, the launcher shows a dialog saying what
  it's waiting for: the store, and what holds its lock (the holder recorded
  in the lock's file, an app and its process). The dialog has a way to
  bring that app forward or quit it, and to stop waiting.
- **Open questions**: whether it's the launcher's or the caller's to show
  (a caller may have its own progress screen, and a caller's own launcher
  waits through `WrappaRuntime`), so the runtime may only need to report the
  wait and its holder as an event. Also: how long to wait before showing
  it.

## A store's link to its lock

*Known limitation, noted 2026-12-10 (M4c review).* A store reaches its
lock through `<store>/lock`, a relative link
([wrapp/stores.md § "How a lock is held"](wrapp/stores.md#how-a-lock-is-held)).
`StoreLocation.relativePath` works the link out from the two paths as
written, `.` and `..` resolved by their text alone, never by the disk (the
disk would drop `/private` only from a path that exists). So where a
folder on either path is itself a symlink (a home, or `$TMPDIR`, reached
through a link to elsewhere), the `..`s climb the link's own parent rather
than its target's, and the link points at the wrong file. That fails
loudly, not silently: the lock's file is checked to be the lock's (its
device and inode) when it's taken, and a mismatch refuses it. Resolving
both paths' existing folders with `realpath` first would fix it, if a Mac
set up that way is found.

## The build's output, drawn from its events

*Agreed. Callum and Claude, 2026-12-20*, in the build output plan; the spec
is [cli.md § "Progress"](cli.md#progress) and
[swift-api.md § "The builder's events"](swift-api.md#the-builders-events).

- **The CLI draws only what the builder's events say.** `wrappa build`'s
  table (`--reporter pretty` and `plain`) is a function of the events and
  the time alone: the CLI never reads the builder's state, the plan's Swift
  types or the `.wap` file to draw it. So a caller of the Swift API, or a
  program reading `--reporter json`, can draw the same table, and the table
  is the test of whether the events say enough.
- **The plan carries what drawing needs**: each statement's display text
  (`fmt`'s layout, comments removed) and the spans its values go in, so no
  reader needs a formatter or the instructions' signatures.
- **The drawing is tested by golden files**: event streams, each a
  scenario (nothing changed, a step that fails, a cancelled build, …),
  drawn at each detail level, plain and coloured, narrow and ASCII,
  through `wrappa replay`'s code (below). The scenarios a test can build
  are built for real, from a copy of the example that builds with no
  network (`cli/Tests/wrappaTests/RealBuilds/`), with a fixed clock: each
  tells the story its hand-written stream does, and draws what its
  checked-in copy (`real-<scenario>`) does. The hand-written streams stay
  beside them, as the spec's own build of the example, with the downloads,
  other volumes and other builds' locks a test doesn't make.

## Run keys

*Agreed. Callum and Claude, 2026-12-20*, in the build output plan; the spec
is [building/layers.md § "Statements unchanged since an earlier build"](building/layers.md#statements-unchanged-since-an-earlier-build).

- **A statement worked out while planning has no layer key**, so it gets a
  run key. That's a hash of the key of the last step before it in its chain
  (its stage's base for the first), and of the planned forms, in order, of
  every statement worked out while planning since that step, its own last. A
  planned form is the statement's display text with its run's values, the
  branch an `IF` took, a `FOR`'s rounds' values and its result.
- **Worked out beside the step keys** (`KeyWorker`, with `StageKeys`), and
  recorded in `LayerStore`. `unchanged` and `cache-miss-reason` are set in
  the builder's statement and stage walk: the restore point `openStage`
  chooses decides what's restored before the stage starts, and a deeper
  restore only turns a step that would run into one restored, so a
  statement's `unchanged` is known when it's reported.
- **No extra rule for which statements change later ones**: a statement
  whose change reaches a step's key makes that step run, and the steps'
  keys carry it on.
- *Leaning*: each record a file named by its hash, its modification time
  when a build last reached it, pruned by that time as the records that
  explain misses are.

## `wrappa replay`

*Agreed. Callum and Claude, 2026-12-20*, in the build output plan.

- **A hidden command, `wrappa replay <events.jsonl>`**, draws a recorded
  `--reporter json` log as `--reporter`, `-v` and `--width` say, at the
  events' own times. It isn't in `--help` or the CLI reference.
- **`--cast <file>` writes an asciicast v2 recording instead**: what
  `pretty` writes, with its colours, and when.
- **For a bug report's log, the golden tests and the website**: the home
  page's terminal plays a cast of a real build of `website/demo/`
  ([documentation-tooling.md § "The demo's build"](documentation-tooling.md#the-demos-build)).

## A secret input kind

*Idea. Callum and Claude, 2026-12-20*, from the build output plan.

- **What happens now**: the build's output shows each value beneath its
  `${…}`, and the plan and the events hold every input's value. An input
  that holds a secret, such as a token for a download's headers, is
  printed with the rest.
- **The idea**: an input kind for a secret, whose value is shown as `***`
  wherever wrappa shows values: the table, the events, the plan and
  `launch.json`.
- **Open questions**: whether its value may reach a step's key (only as a
  hash), the layers log and the record that explains a miss, and how a
  value derived from it is marked.

## Stages built at once

*Idea. Callum and Claude, 2026-12-20*, from the build output plan.

- **What happens now**: a build runs one step at a time, so the table has
  one live group: the running step.
- **The idea**: stages that don't depend on each other built at once, the
  table drawing a live group for each running stage. The plan's flat
  `run-order`, each run nested by its `in` and never by its place in the
  list, already allows it, as do events that name their run.
- **Open questions**: the order finished rows are written in (as they
  finish, so the table stays append-only, or held back so a stage's rows
  stay together), and how `plain` interleaves two steps' output.

## `plain` for screen readers

*Idea. Callum and Claude, 2026-12-20*, from the build output plan.

- **What happens now**: `--reporter plain` is the table without redrawing,
  with the same gutter, rules and box-drawing characters as `pretty`.
- **The idea**: a form for screen readers, without the gutter's rules and
  with a status said in words, as a screen reader reads each `│` and `╰─`
  aloud.
- **When to reconsider**: when someone using one reports it. `plain` was
  kept to the same layout so it could change later for media that can't be
  redrawn.
