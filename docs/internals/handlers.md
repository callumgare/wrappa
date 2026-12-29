# Handlers inside wrappa

For people working on wrappa: how instructions written in code reach wrappa, and how the core
modules are compiled in. The protocol a handler speaks is specified in
[extensions/protocol/messages.md](../extensions/protocol/messages.md); this page explains the
machinery around it.

## Two transports, one protocol

Every instruction that does work is a `WrappaInstruction`, whoever wrote it. wrappa reaches
one either in-process or over the JSON protocol, and treats both the same way.

- **Two transports, one protocol type.** A `WrappaInstruction` is driven
  either in-process (a core module's) or over the JSON protocol (anything
  else), both through one internal interface, so planned calls, the call
  check and expansion behave the same either way.
- **One server for both.** The kit's `HandlerServer` answers a request from kit
  types. Its `HandlerConnection` turns lines into requests and responses. The kit's
  `main` drives it over descriptor 3, and wrappa drives it directly in-process, so
  both give the same JSON.
- **wrappa's own instructions that do work are `WrappaInstruction`s too**:
  `ADD`, `RUN`, `EDIT`, `START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`, `TRIGGER`
  and `APP`. They're written against the public `StepContext` a third party
  gets, and run in-process as core modules' are. What only they may do
  (starting, stopping and waiting for [processes](../glossary.md#process),
  placing [mounts](../glossary.md#mount), reaching the network, downloading,
  reading a store) is in `CoreStepContext`, a package-access refinement of it.
  They declare their needs as anyone's do: `ADD` of a pinned path declares a
  pinned `fs-access`, `ADD` of a URL a `network-access`, and `RUN` its mounts.
  They're the bottom layer: they make no calls. So every
  [step](../glossary.md#step) follows one model.
- **Where [signatures](../glossary.md#signature) come from.** The
  language's own [keywords](../glossary.md#keyword) (blocks, declarations, control flow, `USE`,
  `REGISTER`, `RETURN`) are declared as data, in the planner. An
  instruction that does work, core or not, is a [code instruction](../glossary.md#code-instruction), and its
  signature comes from its declarations. A third party's comes through the
  protocol's `signature` action
  ([extensions/protocol/actions.md § "Signatures"](../extensions/protocol/actions.md#signatures)),
  and a core one's is read in-process the same way. A block [custom instruction](../glossary.md#custom-instruction)'s
  comes from its `PARAM`s and [body](../glossary.md#body). The parser, `lint`, `fmt` and the
  generated reference pages read all of them alike.
- **Why a third party's is never loaded into wrappa**: loading would bypass
  the sandbox; Swift has no stable binary interface for it without library
  evolution; the hardened runtime refuses a library another team signed; and
  a crash or hang would take the build with it.
- **Rules for in-process code**, as nothing sandboxes it. Files outside the
  [tree](../glossary.md#tree), declared URLs and programs are reached only
  through `StepContext`, which refuses what the instruction didn't declare.
  So code holds it to its needs, as a sandbox holds a third party's.
  Programs it starts run under `sandbox-exec` with the profile its needs
  make, as a third party's whole process does. Each step gets a fresh
  instruction value, with no static state (Swift 6's strict concurrency
  catches most). It cooperates with `Task` cancellation in long loops, as
  it can't be killed.
- **Tests ask testcore's and the rosetta module's handlers both ways**,
  in-process and built as a program from the same source, comparing the
  answers, so the two transports can't drift
  ([testing.md § "testcore and the modules' stand-ins"](../testing.md#testcore-and-the-modules-stand-ins)). A test also lints every embedded [`.wap` file](../glossary.md#wap-file).
- **Processes**: the protocol lets wrappa reuse an instruction's process
  across requests, or restart it between any two
  ([extensions/protocol/messages.md § "Processes"](../extensions/protocol/messages.md#processes)).
  While planning, processes are kept in a pool
  ([Pools and copies](#pools-and-copies)). A request goes to one that's waiting, or a new one, so two asked at once
  never share a process. One that's gone when a request is sent to it is replaced,
  and the request sent again, once. A process that fails or breaks the protocol is
  ended. A build's and a launch's work start a process for each step, and end it
  when the step is done. The planner asks through a
  `HandlerAsking` protocol of its own, which `Wrappa` gives it, so it never depends
  on the executor.

## A handler's socket

A handler and wrappa talk over a `socketpair`, one end of which the handler is given
as descriptor 3 (`posix_spawn`'s `adddup2`). It works both ways under `sandbox-exec`,
with no extra sandbox rules, under wrappa's step profile and the planning profile. That
holds for a Swift program and for `/bin/sh` and `/bin/zsh` scripts, with 1 MiB messages
and both sides writing at once.

### How the socket is set up

- **wrappa's end** is made close-on-exec with `fcntl` straight after
  `socketpair` (macOS has no `SOCK_CLOEXEC`) and has `SO_NOSIGPIPE`, so
  writing to an exited handler is `EPIPE`, not a signal. It's non-blocking, and
  closed only under the lock every read and write holds, so a descriptor number
  is never reused under one.
- **The handler is spawned with `POSIX_SPAWN_SETSIGDEF`**, as steps are, so
  one writing after wrappa has closed gets `SIGPIPE` rather than inheriting
  wrappa's ignored one. It's also spawned with `POSIX_SPAWN_CLOEXEC_DEFAULT`
  (only descriptors 0–3 reach it), `SETSIGMASK` (no signal blocked) and
  `SETSID`, so ending it signals its session.
- **Its own folders.** Its `HOME`, `TMPDIR` and working folder are a temporary
  folder of its own, removed when it exits. Its `PATH` is its interpreter's
  folder, if `env` found one, then macOS's.
- **The kit sets `FD_CLOEXEC` on descriptor 3 at startup**, and a script
  starts its children with `3>&-` ([extensions/protocol/messages.md](../extensions/protocol/messages.md) says so).
- **A line over 64 MiB**, either way, is a protocol error.

### Reading and writing

- **The handler's exit ends it, not end-of-file.** A handler's children
  inherit descriptor 3 unless it closes it in them. wrappa can't stop
  that, as the descriptor has to survive the handler's own `exec`. A
  grandchild holding it delays end-of-file until it exits. So when the
  handler exits, wrappa reads what's buffered, `shutdown(SHUT_RDWR)`s its own
  end and ignores anything later. The step's containment ends the grandchild.
- **One reader thread for each process.** The socket's buffer is 8 KiB, so
  wrappa always reads while it writes. The thread's `kqueue` watches the socket,
  both output pipes and the process's exit (`EVFILT_PROC`/`NOTE_EXIT`). Each time,
  the pipes are read before the socket. So by the time a handler's answer is
  handled, what it wrote before answering is logged, among its last lines. At its
  exit both are drained, wrappa's end is closed, and the process reaped.
- **Lines are written by a queue of the process's own**, never on the
  caller's thread nor the pool's actor. A request's time limit counts
  from before it's written, so a handler that stops reading still times
  out (and is ended) and blocks nothing else. Cancelling a request ends
  its process: it can't be left half done.
- **At end-of-file on the socket** it's taken out of the `kqueue` and
  closed, as a socket at its end is always readable. A request not yet
  written fails as "not running" and is sent to another process. One it
  was sent fails if the handler hasn't exited two seconds later.
- **A request is marked written under the process's lock, with the write
  that finishes it**, so its exit, seen at any moment, finds it wholly
  written or not. A request not wholly written when the handler exits is sent
  to another process, as the spec's "exits between requests" asks. One
  written and unanswered fails.

### Ending a handler

- **The steps.** wrappa closes its end and gives the handler two seconds to exit by
  itself. Then it sends `SIGTERM`, then `SIGKILL` after the grace (ten seconds).
- **What's left of its session is ended before it's reaped.** Its exit
  is read with `waitid(WNOWAIT)`, so its pid, the session's id, can't be
  reused while the session's members are ended. They're found by `getsid` over
  the process table, and sent `SIGTERM`, then `SIGKILL` after the grace. Then the
  handler is reaped. This runs whether wrappa ended it or it exited by itself.
- **Waiting for a handler's exit is on an event the reader thread
  signals**, never a sleep. A sleep in a cancelled task returns at once, so
  ending a handler from one (a time limit, a cancelled `hello`) would spin for
  the whole close wait.

### Pools and copies

- **A pool for each operation.** `HandlerHost` (one per `Wrappa`) keeps
  the signature cache. Each lint, plan, inspect or format, a build's
  planning, and each choice of an unpacker while building, runs in
  `handlers.operation { … }` with a `HandlerPool` of its own, closed as it
  ends. So no handler outlives the operation that started it, however
  long the `Wrappa` lives. A closed pool starts no more, and one started while
  it closed is ended at once. Closing a pool returns once nothing is starting or
  ending, including a process that was starting as it closed. The internal
  hooks (`handlerAsking`, `endHandlers`) share one pool. `endHandlers` ends it,
  and so, as a backstop, does letting go of the `Wrappa`.
- **A pinned handler runs from a checked copy** in a private folder
  (`$TMPDIR/wrappa-handlers-<pid>-<uuid>`, 0700, copies read-only). There's one
  for each `Wrappa`, keeping copies by checksum and name (`<hex>/<name>`). It's
  removed with the `Wrappa`, once its hooks' pool has closed.
- **A copy is made in a folder of its own**, checked, then moved into
  place with `renamex_np(RENAME_EXCL)`. So two operations copying one
  handler at once both succeed, and the first's copy is kept. Only then is it
  made read-only, as a folder needs write permission to be moved. No lock
  is held while it's hashed.
- **A folder left by a wrappa that crashed** is removed by the next copy
  made in the same parent. It must be this account's, a real folder, last
  changed over a day ago, and named with a pid that is no process. One whose
  pid is alive, even another program's, is left.

## Core modules, compiled in

**A core module's Swift is written by a script, `Scripts/rebuild-core-modules`, and
checked in**, with a test that fails while it's stale, as are the launcher and the
builder's revision. A SwiftPM build-tool plugin would do the same job at build time.
A build-tool plugin in a package depended on by URL makes Xcode ask the person to
trust it (a caller may build in Xcode), and would run in every caller's build. A
checked-in file is what wrappa's release checks anyway.

- **Each core module is a folder, `Modules/<name>/`**, holding its
  `.wap` file, `<name>.wap`, and `module.json`. `module.json` names the
  folders its handlers' revision covers: its `handlers`, the handler
  target's folder, and its `revision-sources`. Its handler code is
  one ordinary target, `Sources/Wrappa<Name>Handlers/` (a test checks the
  name for each module under `Modules/`; testcore's is
  `Tests/WrappaTestcoreHandlers/`). That target's `<Name>Handlers` is a
  `WrappaHandlerProgram` listing every kit type the module registers. The
  module registers them all at one folder, `./Handlers/`, so one table entry
  serves every registration, told apart by `provider` and `name` as one
  program's are.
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
  `.core` handlers from it and checks a plan's revision against it. The
  builder serves them from the `CoreModule`s it's given. A generated file
  that no module writes (a removed or renamed module's) is removed,
  and `--check` fails while it's there.
- **`revision` is a hash of `Package.swift`, the module's folder, its
  handler target's folder and what it compiles against** (the kit, the
  module's library: `module.json`'s `revision-sources`). So a change to
  `WineKit`, or to a target's dependencies or settings, changes it. A
  package test checks `revision-sources` holds every target in the
  handler target's dependencies within the package. There's one revision per
  module, not per instruction, as every core module's code compiles against its
  library. A layer's key holds it, as well as the builder's revision, which
  changes with any of wrappa. That's coarser than the spec allows, so nothing
  goes stale either way. The builder's revision (`Scripts/rebuild-revision`)
  hashes `Package.swift` and `Sources/` alone, not `Modules/`. A module's
  `.wap` file and revision reach it through the generated Swift under
  `Sources/`.
- **Files a module's handlers carry**: `module.json`'s `embed`,
  `{"folder", "into", "type"}`, has the script write each file of the
  folder as the enum `type` in the file `into`, in the handlers' folder.
  Each is written by its path, its mode and its bytes. The bytes are base64,
  as a string compiles quickly where an array of bytes doesn't. The file `into`
  is left out of the revision's hash, as it's made from the module's folder.
  The rosetta module embeds its helper app,
  `Modules/rosetta/Install Rosetta.app`. `Scripts/rebuild-rosetta-helper` builds
  it from `Modules/rosetta/helper/` with Xcode's tools and checks it in. It
  records the hash of what it was built from in `helper/built-from`, which a
  test checks. Its program isn't a slice of a system one such as `/usr/bin/true`, as
  that's Apple's to distribute ([modules/rosetta.md § "The helper"](../modules/rosetta.md#the-helper)).
- **The script checks each `REGISTER` path** in a module's `.wap` file is
  `./Handlers/` and its target is there. It can't run the parser, so
  linting the `.wap` file is a test's job.
- **A test-only core module**, `testcore`, lives in `Tests/CoreModules/`
  ([Testing core modules](../testing.md#testcore-and-the-modules-stand-ins)). The
  script writes its `CoreModule` into `Wrappa` and its table entry under
  `#if DEBUG`, so a release build, the launcher's included, carries none of it.

## What a core module is given

A core module's code gets more than a third party's, always with package access, never
through the kit's public API.

- **A step context of its own**, `CoreModuleStepContext`. Each part is a named
  capability:
  - `startProgram`: a process started into the step's sandbox.
  - `log`.
  - `environment`: what a program handler would have been given, which is the
    launch's environment, or at build its `PATH`.
  - `waiting(for:)`: says in the launch's log what a launch waits for, or that it
    has stopped waiting (`nil`). It does nothing outside a launch
    ([app-runtime.md § "The error window"](../app-runtime.md#the-error-window)).
- **Refusals with ids of their own.** Its code may throw `CoreRefusal(check, message)`,
  answered as an `error` with `check` beside it. wrappa reads `check` only from a
  core module's handlers, so a core module's problems have ids of their own
  ([`rosetta-helper-missing`](../check-ids.md#rosetta-helper-missing)). A
  third party's refusals stay `refused`.
- **What its handlers are told as they're planned.** A core module's `describe`
  request's context also has `at`, the line the outermost use was written on (`app.wap:7`),
  so a step's failure can name the line that made a variable what it is. Its body, as
  it's planned, reads the request's whole `context` (`alive` among it). It may carry
  values into its execute step's input, read back in the work, so the plan's facts
  (a version's features, a server alive) reach the build. The body may also warn,
  shown as `handler-warning` at that outermost use. A refusal its body gives as
  it's planned is reported at that outermost use, not at the line in the module's
  file that used it.
- **Editors, mount types and command runners.** An editor's and a mount type's body
  is told the variables and the request's context as an instruction's is. A body's
  programs may be started with the sandbox rules a capability names (Wine's
  server, the window server), and with a copy of their output in a file of
  its own. A command runner's `stop`, given no step, runs what it
  runs itself, outside any sandbox (Wine's `wineserver -k`).
- **A command runner's and a mount type's `describe` at launch.** A module's
  registration is given the module's variables, as its instruction's is, so `wine`
  at launch knows the prefix was made. A mount type at launch sends no `writes`,
  as a launch has no tree to write. A runner's body's warnings at `describe` are
  shown as `handler-warning`, as an instruction's are.
- **Its environment.** A launch's core module work is given the launch's
  environment, so the debug launcher passes it on as it is. A build's is given its
  `PATH` alone, so `Configuration.coreModuleEnvironment` (package access) adds a
  test's stand-ins to it, in a debug build only. At launch the wine module reads
  `WRAPPA_TEST_WINE_IMAGES` and `WRAPPA_TEST_WINE_GRAPHICS` from that environment.
  It leaves every `WRAPPA_TEST_*` out of the environment Wine's programs are given,
  so a game never sees a test's hooks.
- **Its launch work's hooks** (`CoreLaunchHooks`). `atLaunchEnd(key, body)` has
  `body` run once the launch has ended, after its processes have been stopped and
  its mounts removed. The bodies run newest first, once for each key: the wine
  module's session, for example, is closed whichever of its steps opened it. The
  programs it starts are told to the launch as its step's
  ([Finding a launch's processes](sandbox-and-processes.md#finding-a-launchs-processes)).
