# Plan: M5, extensions

Date: 2026-12-10. Status: draft. The D and G recommendations below are to be
adopted as written in the autonomous run, as M3's and M4's were, except the
ones under "For Callum", which go ahead on the recommendation and are logged
for his review (he's away). The G rulings go into the spec before each
part's fixtures are written.

Milestone M5 of [the implementation strategy](2026-12-04-implementation-strategy.md):
"The remaining extension points, executable handlers and `wrappa-extension/1`,
`WrappaExtensionKit`, in-process handlers and their transport, lint and fmt
asking handlers, unpacker candidates, `wrappa module`". Done when the
handler-message fixtures pass. It's split into M5a–M5g, which work the way
M3's and M4's parts did: spec gaps settled first, then a fixture pass (a
separate agent, writing from the spec), then the code, then a review against
the spec, then fixes.

## Goal

Everything docs/extensions/ says works, for a handler written as a block, as
a declarative registration, or as a program in any language:

- `REGISTER` for all eight extension points, in each of its forms, found
  newest first as extension-points.md § "Which one is used" says.
- Executable handlers spoken to over `wrappa-extension/1` on descriptor 3:
  asked in `lint` and `plan` in the planning sandbox, their work done at
  `build` in a sandbox made from their needs, and at `launch` by the app's
  launcher, unsandboxed.
- Code instructions: signatures read by binding, `lint`, `fmt` and
  `inspect`; `describe` planned into steps; execute steps with needs,
  declared calls, downloads, signals, and process uses.
- `WrappaExtensionKit` a public product a third party writes a handler
  with, its `@main` speaking the protocol.
- A caller's in-process handlers (`inProcess:`), and the seam M6's core
  modules plug into.
- `wrappa module` and `wrappa.modules` running a module's tools.

**Done when** (the strategy's row): the `handlers/` fixtures pass, with the
`plan/`, `lint/`, `fmt/`, `build/` and `launch/` cases each part adds. Also:
the docs are current and every gap below is settled in the spec; this plan
is moved to `docs/historical-plans/`; a built app whose launch runs a code
instruction opens by hand in a Screen Slots login.

## What exists, and what M5 adds

| Exists (M1–M4) | M5 adds |
| --- | --- |
| `WrappaExtensionKit` (internal target): `WrappaInstruction` (`keyword`, `usableIn`, `returns`, `body`), `StepContext` (`phase`, `usedIn`, `tree()`, `fsAccess(_:checksum:)`, `networkAccess()`, `work`, `runProgram`, `refuse`), `CoreStepContext` (wrappa's own: downloads, programs, processes, mounts, stores), `@Option`/`@Argument` slots read by `Mirror`, `Signature.json` (the `signature` answer's shape), `Schema`, `JSONValue`, `InstructionUse`, `make(_:)` checking a use against the signature | The protocol's messages, `HandlerServer` (answering requests from kit types), `main()` for `@main` handlers over fd 3, a recording `StepContext` for `describe` and `lint`, a protocol-backed one for `execute`, `step.add/run/edit/call/download/mount/signal`, the other providers' protocols (`WrappaUnpacker`, `WrappaPathScheme`, `WrappaCommandRunner`, `WrappaEditor`, `WrappaMountType`, `WrappaTool`, `WrappaWatchable`), a public product |
| `WrappaCoreInstructions`: `ADD`, `RUN`, `EDIT` (`--ini`, `--plist`), `START`/`STOP`/`WAIT`, `MOUNT`/`UNMOUNT`, `APP`, wrappa's own unpackers (libarchive, disk images), run in-process through `PlanStepContext` and `BuildStepContext` | Unchanged as the bottom layer. `ADD --unpack` and `fetch` mounts gain registered unpackers; `RUN`/`START` gain command runners; `EDIT` gains editors; mounts gain module types |
| The planner: `REGISTER INSTRUCTION` **blocks** planned (M2d), `PARAM`, `RETURN`; `Keyword` forms for every `REGISTER` (`Keywords+Register.swift`) bound but each other one fails `not-yet-supported` ("planned from M3"); a `REGISTER INSTRUCTION <name> <path>` use is `.unchecked` ("asked for in M5") | Planning every other `REGISTER`; asking programs through an injected `HandlerAsking` (D8) |
| `Lint` reports `unchecked` uses; `fmt` keeps a line it has no signature for (`signature-unknown` note), and reads neither modules nor programs; `format(_:file:access:)` ignores `access` | `fmt` and `lint` read modules and ask programs for signatures (M5b) |
| `Plan.PlannedStep.unpacker` (`"wrappa"` only), `via`, `programs`, `key`; `LaunchDocument` reading `launch.json` | A code instruction's `handler` and `steps`, execute nodes, the handlers a step is part of, `candidates` (G3) |
| `WrappaExecutor`: `SandboxProfile`, `ProgramRunner`, `Container`, `BuildStepContext`, downloads and the download cache, mounts, signal watchers (`SignalWatchers`, shared with the launch since M4e) | `Handlers/`: the process transport, the pool, the planning sandbox's profile, the client side of every action and of the handler's own requests |
| `WrappaLaunch`: the launch interpreter; a launch's `RUN` is run by `LaunchSession+Run` itself (M4's D5 `LaunchStepContext` wasn't built: run log, M4d) | `LaunchStepContext`, for a code instruction's execute steps and calls at launch (D7) |
| The CLI's `wrappa module` parses passthrough arguments and prints "not implemented" | The command, and `wrappa.modules.tools(of:)` / `.runTool(…)` |
| `Configuration` has no `inProcess:` (M3 left it for M5) | `inProcess:` |
| `wrappa-test-helper` (C): sleeps, lines, daemonize, hold-lock | `wrappa-test-handler` (Swift, test-only, on the kit) (D1) |

**Left for later:**

- **M6:** core modules (the generated Swift of implementation-notes.md
  § "Core modules: generated Swift", `CoreModules.all`, `coreModules:`),
  rosetta, wine, `WineKit`, `WineHostKit`. M5 builds the in-process seam
  they plug into ("What M6 needs from M5", below) and tests it with a
  test-only core module.
- **Not decided in the spec, so not built** (each is "Not decided yet"
  there): a block form for `EDITOR` and `MOUNT-TYPE`; a block `WATCHABLE`;
  a call giving `RUN` mounts of its own; steps side by side; a sandboxed
  launch.

## The parts

Dependency order: M5a → M5b → M5c → M5d, M5e and M5f (in parallel, in
worktrees where two touch the planner at once); M5g after M5a for tools and
after M5b for in-process asking. Sizes are rough and relative.

### M5a: The protocol, its transports, and the kit's core (L)

**What it delivers**

- **The messages**, in `WrappaExtensionKit/Protocol/`: `hello` (offering
  `wrappa-extension/1`; the reply's `protocol`, `error`, and `revision`,
  G5), `request` and `response` both ways, as `Codable` values over
  `JSONValue`, with an action's properties kept beside the reserved ones.
  One line each, UTF-8, `\n`-ended; a line over 64 MiB is a protocol
  error (D3).
- **`HandlerServer`** (kit side): given a request and a `HandlerPeer` (for
  the handler's own requests), finds the kit type for its `provider` and
  `name` (G1) and answers. Used by both transports, so a type answers the
  same in a program and in-process (D5).
- **The kit's `main`**: `@main` on a `WrappaInstruction` (or any provider
  protocol), or on a `WrappaHandlerProgram` listing several types for one
  program serving several registrations (G1). It reads `WRAPPA_PROTOCOL_FD`
  (3), marks it close-on-exec so what it starts doesn't inherit it
  (extension-protocol.md § "Messages"), answers `hello`, serves until EOF.
  A fresh value per request.
- **The kit's recording contexts** (the semantics of
  executable-handlers.md § "WrappaExtensionKit"):
  - **plan**: instructions before the first `step.work` become instruction
    steps; from it on, one execute step whose instructions are its calls;
    needs recorded; `step.work` skipped; signals recorded; no `step.work`
    → expanded;
  - **lint**: options parsed with unknowns marked; reading an unknown ends
    the check as `unchecked: true`;
  - **build/launch**: the body runs from the first `step.work`;
    instruction calls become `call` requests, downloads `download`
    requests, `trigger` on a declared signal a `trigger` request.
  The execute input the kit writes is its own (`{"options", "arguments",
  "used-in"}`), as extension-protocol.md § "Steps" allows any JSON.
- **The kit's public API grows** (G24): `step.add`, `step.run`,
  `step.edit(_:ini:)` / `(_:plist:)`, `step.call(_:options:arguments:)`,
  `step.fsAccess(program:)`, `step.networkAccess(_ url:checksum:)`,
  `step.download(_:checksum:) -> URL`, `step.unlistedDownloads()`,
  `step.mount(…)`, `step.store(_:write:rebuildOnContentsChange:) -> URL`,
  `step.signal(_:fields:) -> SignalHandle` with `trigger(_:)`. What's
  wrappa's alone stays in `CoreStepContext`; RUN's zero-argument
  `networkAccess()` moves there.
- **The process transport** (`WrappaExecutor/Handlers/HandlerProcess`):
  a `socketpair(AF_UNIX, SOCK_STREAM)`; `posix_spawn` with
  `POSIX_SPAWN_CLOEXEC_DEFAULT`, the child's end `dup2`ed to 3, standard
  input `/dev/null`, standard output and error to the log sink;
  `WRAPPA_PROTOCOL_FD=3`; under `sandbox-exec` for `lint`, `plan` and
  `build`, not for `launch` and `tool`. A reader task demultiplexes
  responses to wrappa's requests from the handler's own requests, so a
  `call` while wrappa awaits `execute`'s answer never deadlocks. Ending: close
  wrappa's end, then `SIGTERM`, then `SIGKILL` 10 s later
  (extension-protocol.md § "Processes"). Timeouts per G7.
- **The pool** (`HandlerPool`): one process per implementation and
  sandbox profile for asking during a plan, reused while it lives; a fresh
  one per execute step, per `watch`, and per `stop` (D4). A process that
  exits between requests is replaced; one that exits with a request
  unanswered fails it.
- **The in-process transport**: `HandlerServer` called directly with an
  in-process `HandlerPeer`, same JSON values in and out (D5).
- **A handler's implementation** (`HandlerImplementation`), worked out from
  a `REGISTER`'s path (executable-handlers.md § "Registering one"):
  - an executable (its SHA-256);
  - a script with a shebang, its interpreter found as a `RUN`'s program is
    (isolation.md § "How one is resolved"; missing on this Mac:
    `program-not-found`, naming it);
  - an `.artifactbundle`, its `info.json` read and the Mac's variant
    chosen (G15), its folder checksum;
  - a Swift package folder refused (`handler-unusable`), a core module's
    aside (M6);
  - read only when allowed, pinned by `--checksum`, or in an input's path,
    from the registering file's folder (isolation.md § "Paths outside the
    app"); a checksum that doesn't match fails the plan.
- **The planning sandbox's profile** (`SandboxProfile.planning`): read its
  implementation, its interpreter's installation, the system's files, the
  build's allowed paths and inputs' paths, and for `match` the archive;
  write only its own temporary folder (its `HOME` and `TMPDIR`); no
  network (extension-protocol.md § "The planning sandbox").
- **Signatures cached** in memory per `Wrappa`, keyed by implementation
  hash, provider and name (G9).
- **The handler's output** while it's asked goes to `Configuration.log`
  (category `handlers`), its last lines attached to a failure (G8); while
  it works, it's the step's output, as a `RUN`'s is.

**Spec it implements**: extension-protocol.md § "Messages", § "The
handshake", § "Requests and responses", § "Processes", § "The planning
sandbox"; executable-handlers.md § "Registering one", § "WrappaExtensionKit";
isolation.md § "Executable handlers' sandbox" (the asking half).

**Targets and types**

- `WrappaExtensionKit`: `Protocol/` (`HandlerMessage`, `HandlerRequest`,
  `HandlerResponse`, `Provider`, `Action`, `ProtocolPhase`), `HandlerServer`,
  `HandlerPeer` (protocol), `WrappaHandlerProgram`, `KitPlanContext`,
  `KitLintContext`, `KitWorkContext`, the provider protocols (bodies
  filled in by M5d–M5g), `Unknown` (the `{"unknown": …}` marker).
- `WrappaExecutor/Handlers/`: `HandlerProcess`, `HandlerPool`,
  `HandlerImplementation`, `ArtifactBundle`, `InProcessHandler`,
  `HandlerClient` (an actor: `ask(_:)`, `work(_:responder:)`), and
  `HandlerResponder` (protocol: what answers a handler's `call`,
  `download`, `trigger`, `started`, `ready`, `belongs-to`, `set-aside`;
  build and launch each give one).
- `CWrappaSystem`: nothing new expected (`socketpair` and `posix_spawn`
  are `libSystem`).
- `Tests/WrappaTestHandler/`: `wrappa-test-handler` (D1).

**Fixtures and tests**

- **`handlers/` (new area, D2)**, transport cases:
  - `hello` offers `wrappa-extension/1`; a handler answering a version
    wrappa doesn't offer, or `hello` with `error`, fails the plan showing
    it;
  - a request answered with an unknown property: ignored;
  - a message wrappa doesn't understand, or a response to no request:
    fails, naming it;
  - a handler that exits between requests: the next is served by a fresh
    process; one that exits with a request unanswered fails it;
  - output on standard output doesn't reach the protocol (a handler that
    prints a line, then answers);
  - a child the handler starts doesn't hold fd 3 (the kit closes it);
  - a `/bin/sh` script handler, a shebang interpreter that's missing
    (`program-not-found`), an artifact bundle without the Mac's
    architecture (`handler-unusable`), a Swift package folder
    (`handler-unusable`), a path not allowed (`path-not-allowed`), a
    `--checksum` that doesn't match (`checksum-mismatch`);
  - the planning sandbox: a `signature` that reads an allowed path works,
    one that reads elsewhere or reaches the network fails (the handler
    reports what it couldn't do).
- **Kit conformance** (`handlers/kit-*`, D2): the test driver sends
  requests to `wrappa-test-handler` and subset-matches the answers:
  `signature` from `@Option`/`@Argument`, `describe` in `plan` (instruction
  steps, one execute step, calls, needs, signals), `describe` in `lint`
  with an unknown (`unchecked: true`), a refusal (`error`).
- **Both transports** (implementation-notes.md § "Code instructions" -
  tests run each both ways): every kit case runs in-process and as the
  program, and the transcripts must be equal.
- **Unit tests**: message coding, line framing, the oversized line,
  demultiplexing a `call` during `execute`, ending (EOF, `SIGTERM`, then
  `SIGKILL`), the pool's reuse and replacement, `info.json` parsing.

**Done when**: the transport and kit cases pass both ways; the launcher
still links only `/System` and `/usr/lib`; `BoundaryTests` pass with the
kit's new rule (below).

### M5b: Code instructions, linted and planned (L)

**What it delivers**

- **Signatures before binding.** A pre-pass over every file a build reads
  (the Wrappfile and its modules) finds each `REGISTER <point> … <path>`
  whose point has a signature (`INSTRUCTION`, `MOUNT-TYPE`, `TOOL`,
  `WATCHABLE`), asks each for its signature, and binds with them. The
  binder stays synchronous (D8). `used-in` expands to contexts
  (extension-protocol.md § "Signatures"); `returns` is the use's handle
  kind; `wrappa:repeat`, `wrappa:handle`, `format` and booleans given bare
  are read into slots. No answer: uses `.unchecked` with the reason, as
  today.
- **`fmt` reads modules and asks programs** for what it can't place, under
  `access` (`--allow-path`), so a code instruction's block-opening and
  spacing follow its signature; with no answer it keeps the line and says
  so, as today (cli.md § "The style").
- **`inspect`** asks signatures as binding does (swift-api.md § "Checking
  and planning").
- **`lint` asks every use** (`describe` in the `lint` phase), in stages it
  can't plan and `IF` branches a plan wouldn't take, after wrappa's own
  signature check; a value only a plan knows sent as `{"unknown": "<source
  text>"}`; `context` with `used-in`, `stage`, `folder` only. Answers:
  nothing, `error` (`refused`), `warnings`, `unchecked: true` (listed,
  not failing).
- **`plan` asks for steps** (`describe` in `plan`), with `context`'s
  `used-in`, `stage`, `folder`, `platform`, `states` (named as where it
  was registered, G-states below) and `alive`:
  - **instruction steps** planned as if written at the use: checked
    (isolation, `--checksum`, stores), `via` gaining the instruction, a
    custom instruction in the handler's scope found where it's registered;
  - **execute steps**: needs checked (`fs-access` paths and programs,
    `network-access`, `downloads`, `unlisted-downloads` (a build only),
    `mounts`, `stores`), calls planned in order as if written, each
    instruction a launch can't take failing the plan naming the chain;
  - **`sets`**: new values of states declared where it's used, as a `SET`
    after its steps; a module's handler may set its module's states;
  - **`returns`**: the step whose handle the use returns, checked against
    the signature's kind;
  - **`signals`**: declared with their schemas, named through the module's
    namespace for a module's handler; two uses giving one different
    schemas fail (G12);
  - **all instruction steps**: expanded, never run as the handler's.
- **A use run as a process** (`--monitor-process` on a code instruction;
  `process` in the request, `started-by: "instruction"`): exactly one
  execute step marked `process`, or the plan fails (`not-one-process-step`).
- **In a `LAUNCH` block**: planned with `used-in: launch`, values only the
  launch knows sent as unknowns; a step or call holding one fails the plan;
  the plan records how to fill each in (G2). `stores[].launch` is `true`
  for a store a launch's `stores` need names.
- **The plan's form** (G3): the use's `handler` (`{"program":
  "Resources/wrappa/handlers/<sha256>/<file>", "sha256"}`), its `steps`,
  execute nodes with `execute`, `label`, `needs`, `calls`, `process`,
  `ready`, `stop`; the text form of executable-handlers.md § "When the
  build is planned" (`› ` lines). `Plan+Decoding` and `LaunchDocument`
  read it (M4's D3 test covers both).

**Spec it implements**: executable-handlers.md § "Code instructions", § "Its
signature", § "When the build is planned", § "When it's linted", § "Where it
can be used", § "What it may call"; extension-protocol.md § "The actions",
§ "Steps", § "Signatures", § "The `lint` phase", § "What it needs",
§ "At launch" (planning half); cli.md § "What it checks", § "The style";
building/planning.md § "Its schema".

**Targets and types**

- `WrappaPlanner/Handlers/`: `HandlerAsking` (the protocol the planner
  asks through, D8), `SignatureSet` (the pre-pass), `Planning+CodeUse`
  (describe → steps), `NeedsCheck`, `Planning+Calls`, `Unknowns` (marking
  and recording, G2).
- `Plan`: `PlannedStep.handler`, `.steps` for a use, `PlannedExecute`
  (`input`, `label`, `needs`, `calls`, `process`, `ready`, `stop`,
  `unknowns`).
- `Wrappa`: an `ExecutorHandlerAsking` handing the planner the pool.

**Fixtures and tests** (each case's handler is `wrappa-test-handler`, a
kit type or `replay`, D1)

- `lint/`: an unknown option (wrappa's check, before `describe`), a value
  of the wrong kind, a refusal (`refused`), warnings, an unknown argument
  answered `unchecked`, a use in an `IF` branch not taken still asked, a
  use in a launch of a build-only instruction (`wrong-context`, naming the
  chain), a program with no signature (uses unchecked, not wrong).
- `fmt/`: a code instruction opening a block by its signature; one whose
  program gives none keeps its spacing with a note; a module's instruction
  formatted once the module is read.
- `plan/`: steps under the use (text and JSON); an execute step's needs
  and calls; a pinned `fs-access`; an `fs-access` not allowed
  (`path-not-allowed`); a `network-access` not allowed
  (`request-not-allowed`); `unlisted-downloads` in a launch (fails);
  `sets` read by the next line; `returns` named with `AS`; a declared
  signal read by an `ON` above the use (G12); one expanded (all
  instruction steps, `via`); `--monitor-process` with one process step,
  and with two (`not-one-process-step`); a launch use with an unknown
  carried in `execute` and recorded (G2); a call to `ADD` from a launch use
  (fails, naming the chain).
- `handlers/`: the `describe` requests' `context` as sent (`states` with a
  module's short names, `alive`, `platform`), recorded with `replay`.
- `inspect` lists a code instruction's inputs and signals.

**Done when**: those cases pass; the `not-yet-supported` for a code
instruction's signature and `REGISTER INSTRUCTION <path>` are gone.

### M5c: Code instructions, built and launched (L)

**What it delivers**

- **Execute at build**: a fresh process under `sandbox-exec` with the
  profile its needs make (isolation.md § "Executable handlers' sandbox":
  tree, temp, stores its mounts link to, `fs-access` paths and programs
  with their installations, network only with `network-access`); its
  `mounts` placed first and removed after; its `stores` locked for the
  work; `granted` as checked; `tree` and `temp` given.
- **The handler's requests** (`BuildResponder`):
  - `call`: the next declared, compared (G11); run by wrappa under its own
    instruction's rules, as part of the step (shown under it); answered
    `ok`, or `ok: false` with `error` and `log`; calls never made fail the
    step when it answers;
  - `download`: a declared one, or any with `unlisted-downloads`, checked
    then; through the download machinery and cache; asked twice,
    downloaded once;
  - `trigger`: a declared signal, data checked; an event, as any trigger;
    allowed while a `call` waits;
  - `started`, `ready`, and a `START`'s `stop` input: M5c builds them for
    a code instruction's use run as a process; M5e reuses them for
    runners.
- **Layer keys** (building/layers.md § "Build layers"): the
  implementation's hash and the declared calls; `unlisted-downloads`
  not covered. Restored steps send nothing, so no triggers are replayed.
- **The build's events and report**: a call under its use
  (`INSTALL-FONTS › RUN fc-cache …`); triggers as events.
- **Into the app**: each third party's implementation a launch uses is
  copied once to `Resources/wrappa/handlers/<sha256>/<file>`, mode 755,
  signed with the app (G16).
- **At launch** (`LaunchStepContext`, D7): `execute` in the `launch` phase,
  unsandboxed, input as planned with each unknown filled in as the step is
  reached (G2); `tree` the app's `Contents/`; calls answered only as
  declared, each run as the launch runs that instruction (`RUN`, `START`,
  `STOP`, `WAIT`, `EDIT` in a store, `TRIGGER`, a module's mount); downloads
  per G17; triggers into the launch's signal core; a failure fails the
  launch as any step's does (the error window before a window, the log
  after). The stores a `stores` need names are made, checked and locked
  before the first step (`stores[].launch`).
- **Waiting at launch** follows M4's G11 (a step waits for what its
  program started), except what `belongs-to` hands a started process.

**Spec it implements**: executable-handlers.md § "When it's built", § "As a
process", § "What it may reach", § "In a launch"; extension-protocol.md
§ "The handler's requests" and its subsections (`started`, `ready`,
`trigger`, `call`, `download`), § "What it needs", § "At launch";
isolation.md § "Executable handlers' sandbox", § "At launch";
building/layers.md § "Build layers"; app-runtime.md § "Launching" (a code
instruction among the steps).

**Fixtures and tests**

- `build/`: the font example end to end (downloads from the local server,
  a call, a `fs-access` read); an undeclared call (the step fails, showing
  both); a call never made; a call that fails, the handler carrying on;
  a trigger with bad data (fails); `unlisted-downloads` with a checksum
  (kept in the download cache); a layer restored without running the
  handler (no triggers); the key changing when the handler's file changes;
  writing outside the tree refused by the sandbox; the network refused
  without `network-access`; `events.json` with the use's triggers.
- `launch/`: a launch-only instruction filling in `${store.settings}`
  (the protocol's example); a failing execute (error window recorded,
  steps after it not run); an undeclared call at launch; a declared
  `RUN` call at launch run unsandboxed.
- `build/` app checks: `Resources/wrappa/handlers/<sha256>/…` present,
  signed (`codesign-verify`), once for two uses.
- `handlers/`: the `execute` request's `granted`, `tree`, `temp`, and the
  request/response order of a call, a download and a trigger, by `replay`.

**Done when**: the cases pass; a built app with a launch code instruction
opens by hand in a slot.

### M5d: Path schemes and unpackers (L)

**What it delivers**

- **`${handler.…}`** (lexical: blocks of `UNPACKER`, `PATH-SCHEME`,
  `COMMAND-RUNNER`), in the scope check and the evaluator.
- **Lookup newest first**: the stage's own above the step, then up its
  `FROM` chain, then the top level's last-written first, then wrappa's
  (extension-points.md § "Which one is used"); a named registration
  declared once (`declared-twice`), `http`/`https` stacking.
- **Path schemes**:
  - names (letters, digits, `-`, two or more; `stage`, `store` reserved:
    `reserved-name`); `<name>://` full form, `--short` patterns; where each
    may be written (paths.md § "Where a path can have a scheme");
  - declarative `--match`/`--to`/`--separator`, `$$1` captures (a `$n`
    naming no group: `bad-capture`), a path not matching
    (`scheme-no-match`), a result reaching outside the app;
  - executable `resolve` in `lint` (a path written out), `plan` and
    `launch`, with `use` (`app`/`source`), `null` passing a short form on,
    its `needs` and `calls` for its own scheme's download;
  - chains through other schemes, a cycle (`handler-cycle`);
  - downloading: a block given `${handler.action}`, `.path`, `.url`,
    `.destination`, its steps part of the reading step; an executable's
    `download` action; what's downloaded then wrappa's (checksum, cache,
    unpack); the plan naming who downloads (`https:4`, `wrappa`).
- **Unpackers**: `--extension` and `--magic` matching, an executable
  without either asked `match`; chosen while planning when the archive can
  be read, otherwise when built, shown `decided when built` with
  `candidates` newest first; the chosen handler's checks only then;
  `describe` → steps part of the unpacking step (no layers between), sharing
  its temp and grants; `ADD --unpack` and a `fetch` mount's `unpack=true`;
  `--unpack=<path in archive>` through a temporary folder.
- **Keys**: every handler a step takes part in, by implementation (G18 for
  candidates).

**Spec it implements**: extension-points.md § "REGISTER", § "Which one is
used", § "REGISTER UNPACKER", § "REGISTER PATH-SCHEME" and its
subsections; executable-handlers.md § "Unpackers", § "Path schemes";
extension-protocol.md § "Resolving", and the `unpacker` and `path-scheme`
rows of § "The actions"; paths.md § "Paths with a scheme", § "`http` and
`https`"; building/planning.md § "Its schema" (`unpacker`, `candidates`).

**Fixtures and tests**

- `plan/`: the wine-like declarative scheme (full and short forms, the
  plan showing the full form), the dosbox `$$1` example, `gog://` to
  `https://` downloaded by wrappa, a cycle, `$3` with two groups, `stage`
  registered, a scheme registered twice, a short form claimed by two (the
  newest wins), an executable resolving from a state set by a code
  instruction (the protocol's `WINE::DRIVE` example, with test handlers),
  one answering `null`, a scheme in `RUN`'s command (not resolved).
- `plan/`: unpacker matching by extension and by magic, newest first
  through `FROM` and two modules; a download not in the cache →
  `decided when built` with `candidates`; an unpacker needing a missing
  program chosen (fails) and only a candidate (doesn't).
- `build/`: the zstd-style block unpacker run (with `/usr/bin/gzip`
  standing in, as zstd isn't on a stock Mac), an `ftp`-style block
  download served by the local server, an executable unpacker's `match`
  and `execute`, an `https` registration that passes one URL on and
  takes another, `# unpacked by …` in the build's report.
- `handlers/`: `match`, `describe` and `resolve` requests as sent.
- `lint/`: a `${handler.…}` outside its blocks, an unknown `${handler.x}`.

**Done when**: the cases pass; `PlannedStep.unpacker` carries real names.

### M5e: Command runners (M)

**What it delivers**

- **Every `RUN`'s and `START`'s command asked**, whole, after `${…}`: in a
  stage, a `LAUNCH` block, a handler's block, and a handler's declared
  `RUN` calls; newest first; `LAUNCH <program>` not asked.
- **Three answers**: not its own; a rewrite (asked again from the newest,
  a cycle failing, `handler-cycle`); handled, with `describe` given the
  command and the `RUN`'s or `START`'s options.
- **Forms**: declarative (`--match`/`--to`, captures); a block with
  `--match`, `${handler.command}` and `${handler.rest}`, its steps each a
  step of its own with the `RUN`'s mounts in place and `--uses`/`--network`
  added; an executable with or without `--match`.
- **Its options**: `PARAM … --option` in a block, an executable's checked
  by it; one word before the command; a runner declaring one of `RUN`'s
  (`reserved-option`); an option no runner of the command takes
  (`unknown-option`, naming the runner); passed on through rewrites.
- **The program wrappa allows** is the rewritten command's first word.
- **As a process** (a `START`, or a `RUN` with `--monitor-process`,
  `--fail-when`, `--done-when`): one process step, `started`, `ready`,
  `stop` (sent to a fresh process, a minute, then `SIGTERM`/`SIGKILL`),
  `belongs-to` (handed to a started process: the `RUN`'s clean-up and a
  launch step's wait leave it).
- **`context.alive`** with `as`, `command`, whether this handler runs it,
  and mounts' targets.
- **At launch**: a command reading a value only the launch knows asked
  with it marked (G19), a rewrite kept and filled in when reached.
- **The plan's text**: `# rewritten by python:3`, `# run by wine:2`.

**Spec it implements**: extension-points.md § "REGISTER COMMAND-RUNNER",
§ "Its forms", § "Its options"; executable-handlers.md § "Command
runners", § "As a process"; extension-protocol.md § "Running a command",
§ "Stopping a started process", § "`belongs-to`: a started process's
programs"; processes-and-mounts.md § "Command runners", § "A `RUN`'s
processes".

**Fixtures and tests**

- `plan/`: the `python3` declarative example; a rewrite chain and a cycle;
  a block runner with `${handler.rest}` and a `PARAM --option`; a runner
  option given to a command no runner handles (`unknown-option`); a runner
  declaring `--network` (`reserved-option`); an executable runner
  rewriting with Windows `\` kept (the protocol's `wine` example); one
  handling with `--uses` among the options; a launch command with an
  unknown.
- `build/`: a handled command's execute; a `START` whose runner sends
  `started` and `ready`, then `STOP` using its `stop` input; a `stop` that
  never answers (ended after the minute, shortened by a test-only
  override); `belongs-to` leaving a program for the started process, which
  the `RUN`'s clean-up spares and the process's `STOP` ends.
- `launch/`: a `RUN` in a `LAUNCH` block rewritten with a state's value
  filled in.

**Done when**: the cases pass; the `RUN`/`START` "runner's options"
`not-yet-supported` sites are gone.

### M5f: Editors, mount types and watchables (L)

**What it delivers**

- **Editors**: `--option` names registered (one of `EDIT`'s own, or
  another editor's, `declared-twice`); options of two editors
  (`two-editors`); `--default-target` read where registered, else a
  target needed; `describe` given target, options in order, `create` and
  `alive`; steps part of the `EDIT`'s step; at launch per G22.
- **Mount types**: names through the module's namespace
  (`type=wine::drive`); the signature's `settings` checked by `lint`
  (repeats as lists, bare as `true`; `rebuild-on-contents-change` and
  `type` wrappa's); path settings resolved by kind, `text` as written;
  `describe` → `place`, `remove`, `writes`; wrappa's own `mounts` needs
  placed before the first place step and removed after the last remove;
  two mounts writing one path (`mounts-collide`); `replaces-target` and
  `set-aside` (moved aside on the same volume, put back whatever
  happened); at launch, targets outside the app, `writes: []`, the M4
  `not-yet-supported` for a module's type gone.
- **Watchables**: keywords registered and read through the module's
  namespace (`NET::PORT-OPEN`); binding a watcher's arguments by the
  signature's `arguments` and `${signal.<name>.<field>}` reads by its
  `fields`; the signature's `needs` checked when planned; `watch` for as
  long as the signal is armed (in a build in the sandbox its needs make,
  at launch unsandboxed), each `trigger` checked against `fields`;
  `unwatch` (G10) and its minute; a `watch` that ends by itself fails
  what armed it; `process` for a signal given one. The plan's watcher
  node for a launch (G3).

**Spec it implements**: extension-points.md § "REGISTER EDITOR", § "REGISTER
MOUNT-TYPE", § "REGISTER WATCHABLE"; executable-handlers.md § "Editors",
§ "Mount types"; extension-protocol.md § "Mount types", § "Watching",
§ "`set-aside`: moving a target's contents aside"; states-and-signals.md
§ "Signals" (a registered watcher), processes-and-mounts.md § "What ends
them".

**Fixtures and tests**

- `plan/`, `lint/`: an editor's option; a default target; none and no
  target; options of an editor and `--ini`; an option registered twice; a
  mount type's settings checked (`wrong-kind`, `unknown-option`), its
  steps under the `RUN`, two mounts colliding, a mount type in a launch
  (planned, no longer `not-yet-supported`); a registered watcher's
  arguments and a field read that doesn't exist (`unknown-field`).
- `build/`: an editor that writes the file with nothing alive and calls
  `RUN` with something alive (two cases, the plan showing which); a mount
  type's place and remove around a step, remove after a failed step;
  `set-aside` putting a target back; a watchable triggering an `ON` and a
  `--ready-when`, `unwatch` when the signal disarms, bad data failing.
- `launch/`: a mount type at launch with `set-aside` outside the app; a
  watchable at launch.
- `handlers/`: `watch`/`trigger`/`unwatch`/response order, by `replay`.

**Done when**: the cases pass.

### M5g: Tools, `wrappa module`, in-process handlers, the public kit (M)

**What it delivers**

- **Tools**: `REGISTER TOOL` only at a file's top level (`wrong-context`
  elsewhere, G20); `signature` with `options`, `arguments`, `returns`;
  `run` in the `tool` phase, unsandboxed, with `options`, `arguments`
  (paths absolute), `temp` and the module's `params` (G21); its `value`
  checked against `returns`; no `call` or `download`.
- **`wrappa module`** (cli.md § "wrappa module"): `<module>` as `USE`
  names one (a path; a core module's name fails until M6 as
  `unknown-module`); params before the tool's name; `--allow-path` before
  it too (G13); its top level run without a tree to find the tools,
  needing no params to list them; the tool's command line parsed by its
  signature (G14), exit 2 when it doesn't match; `--help`; `wrappa module
  <module>` listing the tools; the value printed as text or with
  `--format json`; exit 1 on the tool's error; `--format`, `--help` (and
  `--allow-path`) reserved.
- **`wrappa.modules`**: `tools(of:)`, `runTool(_:of:params:arguments:options:)`
  (swift-api.md § "Modules' tools"), `ModuleReference.path(_:)` and
  `.core(_:)`.
- **In-process handlers** (swift-api.md § "In-process handlers"):
  `Configuration.inProcess: [any WrappaHandler.Type]`; asking actions
  answered in-process once the program's `hello` gives the same revision
  (G5); `execute`, `download`, `watch` always to the program; what they
  declare checked against `access` as a program's is.
- **`WrappaExtensionKit` a public product** (G6), its API documented by
  its doc comments; `Package.swift`'s comment updated; AGENTS.md's table.
- **The sweep**: every remaining `not-yet-supported` naming M3 or M5 for
  extension work is gone or renamed to a later milestone with a reason;
  stale "planned from M3" milestones on `REGISTER` keywords fixed. Found
  while surveying, not extension work: `--kind=<module>::<kind>` ("a
  module's kinds come with REGISTER KIND", `Planning+Declarations.swift`)
  is picked up here if small, else logged for M6.

**Spec it implements**: extension-points.md § "REGISTER TOOL"; executable-handlers.md
§ "Tools"; extension-protocol.md § "Tools"; cli.md § "wrappa module";
swift-api.md § "Modules' tools", § "In-process handlers", § "Where it
lives"; isolation.md § "Tools".

**Fixtures and tests**

- **CLI tests** (cli/): `wrappa module ./m.wrappfile` lists tools;
  `--help`; a run printing text and JSON; a wrong option (exit 2,
  nothing run); a missing param (exit 2); listing with a missing param
  (works); a tool's error (exit 1); a returned value not matching
  `returns` (exit 1, naming the tool); a declared param named `format`
  (lint error).
- `lint/`: `REGISTER TOOL` in a stage; a module param named `help`.
- `handlers/`: `run`'s request (absolute paths, `temp`, `params`).
- In-process: a caller's type answers `describe` in-process (the program
  is asked only `hello`; asserted by `replay` seeing no `describe`); a
  mismatched revision falls back to the program; `execute` goes to the
  program.
- A test building a tiny handler package against the public kit product
  (compile-only), so the public surface is checked.

**Done when**: the cases pass, `PendingFixtures` is empty, the sweep is
done, and the docs and AGENTS.md are current.

## Boundary rules

Checked by `Tests/PackageTests/BoundaryTests.swift` and
`LauncherResourceTests`; each change goes into those tests in the part that
makes it.

- **The launcher never depends on the parser or planner** (unchanged). Its
  closure stays M4's; the protocol client lives in `WrappaExecutor` and the
  kit's messages in `WrappaExtensionKit`, both already in it.
- **`WrappaExtensionKit` depends on no other target of the package**, and
  on Foundation only (new test). It's what a third party links.
- **The planner never depends on `WrappaExecutor`**: it asks through
  `HandlerAsking`, which `Wrappa` gives it (D8). Unchanged rule, now with
  a reason to break it, so it gets a test.
- **No third party's code is loaded into wrappa**: only `inProcess:` types
  the caller links, and only for asking actions
  (implementation-notes.md § "Code instructions").
- **`wrappa-test-handler` is never a product** (the existing check for
  test-only targets covers it).
- **The launcher links only `/System` and `/usr/lib`**: `socketpair`,
  `posix_spawn` are `libSystem`.

## Decided, and cross-cutting recommendations

- **D1. Test handlers.**
  - `wrappa-test-handler`, a Swift `executableTarget` in
    `Tests/WrappaTestHandler/`, built by `swift test` beside the test
    helper, linking `WrappaExtensionKit`: a `WrappaHandlerProgram` with a
    kit type for each provider (an instruction like `INSTALL-FONTS`, a
    launch-only one, a scheme resolving from a state, a runner, an editor,
    a mount type, a tool, a watchable).
  - Its `replay <transcript>` mode: a scripted fake handler (the
    strategy's "a scripted fake handler and the transcript it expects").
  - Small `/bin/sh` script handlers in a case's folder, to prove a script
    works with only a stock Mac (`read -r line <&3`, `printf '%s\n' … >&3`,
    canned answers). No case uses `python3`, `swift` or anything else from
    the developer tools as an interpreter.
  - `$HANDLER` is replaced by its path, as `$HELPER` is; a case that writes
    it runs in a copy of itself; `--allow-path` covers it.
- **D2. The `handlers/` fixture area.**
  - **A transcript** is JSON lines, each `{"→": <message>}` (wrappa to the
    handler) or `{"←": <message>}` (the handler to wrappa), with
    `{"$any": true}` and the subset rules of every area, and
    `{"$capture": "id1"}` / `{"$ref": "id1"}` for ids.
  - **Client cases** (`handlers/<case>/`): a `Wrappfile` registering
    `$HANDLER replay transcript.jsonl`; `case.json`'s `do` (`lint`, `plan`,
    `build`, `launch`, `tool`); the usual expected files of that area. The
    replay handler matches each `→` as a subset, sends each `←`, writes
    `replay-result.json` (consumed fully, or the first mismatch), and
    answers a mismatch with `error`; the case also requires the transcript
    consumed.
  - **Kit cases** (`handlers/kit-*`): `case.json`'s `serve` (a kit type's
    name), and `exchange.jsonl` where the test driver sends `→` lines and
    subset-matches `←` ones, run against the program and in-process.
- **D3. The transport's details.** One `socketpair`; the child's end at 3,
  `WRAPPA_PROTOCOL_FD=3`; wrappa's end close-on-exec; `SIGPIPE` ignored on
  wrappa's side (a write to a dead handler is an error, not a signal); a
  line over 64 MiB is a protocol error. Recorded in implementation-notes.md
  as agreed in M5a.
- **D4. Process policy**, as implementation-notes.md § "Code instructions"
  leans: one process per implementation and planning profile while a
  `Wrappa` plans (lint, plan, inspect, fmt), a fresh one per execute step,
  `download`, `watch`, `stop` and tool `run`; at launch, one per execute
  step. The spec promises nothing, and the fixtures assume nothing.
- **D5. One server, two transports.** `HandlerServer` in the kit answers a
  request from kit types; the kit's `main` drives it over fd 3, and
  wrappa's in-process transport drives it directly with a peer that
  answers the handler's requests in-process. So `inProcess:` and M6's core
  modules give byte-for-byte the answers their programs would, and the
  "both ways" test compares JSON.
- **D6. The kit's execute input** is the kit's own: the use's options,
  arguments and `used-in`, so the body can be run again at build. The
  kit's recording finds the first `step.work` by order, so calls made
  before it in the body are instruction steps, skipped when built.
- **D7. `LaunchStepContext`**, deferred from M4 (its D5), is built in M5c:
  `StepContext` for a code instruction's execute and calls at launch,
  reusing `LaunchSession`'s `RUN`, `START`, `STOP`, `WAIT`, `EDIT`,
  `TRIGGER` and mounts.
- **D8. The planner asks through a protocol.** `HandlerAsking { func
  ask(_ implementation: HandlerImplementationRef, _ request: JSONValue)
  async throws -> JSONValue }`, given by `Wrappa`, faked in planner unit
  tests. Signatures are fetched in a pre-pass before binding, so the
  binder stays synchronous (it binds with a `SignatureSet`).
- **D9. Where the code goes.**
  - Kit: `Sources/WrappaExtensionKit/Protocol/`, `Kit/`.
  - Client: `Sources/WrappaExecutor/Handlers/`.
  - Planner: `Sources/WrappaPlanner/Handlers/` (registrations, lookup,
    asking, needs, unknowns), with `Planning+Uses.swift` (runners and
    editors), `Planning+Steps.swift` (unpackers), path reading (schemes).
  - Launcher: `Sources/WrappaLaunch/LaunchStepContext.swift`,
    `LaunchSession+Handlers.swift`.
- **D10. A registration's name in the text form and the plan** is
  `<module name>:<line>` for a module's (`zstd:2`), `<at.file>:<line>` for
  the Wrappfile's own (`Wrappfile:4`), and `wrappa` for wrappa's own, as
  the spec's examples show them (G4).

## Decided in M5a

*Claude, 2026-12-10, while building M5a.*

- **Where things live.** The kit (`WrappaExtensionKit/Protocol/`, `Kit/`):
  `HandlerMessage`, `HandlerRequest`, `HandlerResponse`, `Provider` and
  `ProtocolPhase` (RawRepresentable structs, so a value wrappa doesn't know
  still parses), `LineReader` (64 MiB), `HandlerServer`, `HandlerConnection`
  (lines in, lines out; the kit's `main` and the in-process transport both
  drive it), `WrappaHandlerProgram`, the recording and work contexts.
  `HandlerImplementation`, `HandlerFailure` and `ArtifactBundle` are in
  `WrappaCoreInstructions`, the lowest layer both the planner and the
  executor see (D8). `HandlerProcess`, `HandlerClient`, `HandlerResponder`
  and `HandlerPool` are in `WrappaExecutor/Handlers/`. `HandlerAsking` (the
  planner's protocol) is in `WrappaPlanner/Handlers/`; `HandlerHost` in
  `Wrappa/Handlers.swift` conforms, holds the pool, the signature cache and
  the time limits, and logs (`handlers`).
- **Internal hooks** (the fixture writer's assumption 1): `Wrappa`'s
  `handlerImplementation(path:checksum:folder:access:)`,
  `handlerAsking.ask(...)`, `endHandlers()` and
  `withHandlerTimeLimit(_:)` (a new `Wrappa` with both limits set;
  `WRAPPA_TEST_HANDLER_TIMEOUT` still sets the default in debug). They
  throw `WrappaError` `problems`, one problem with the check, so the
  runner's `errorJSON` needed no change.
- **Ending a process**: close wrappa's end, 2 s to exit, `SIGTERM`, the
  grace (10 s), `SIGKILL`, each to its session (spawned `SETSID`).
- **The pool**: a request goes to an idle process of its implementation
  and sandbox, or a new one; so concurrent asks never share one, and a
  `call` made while a process works (M5c) can't deadlock on its own
  handler. `HandlerNotRunning` (EPIPE, or closed) retries once with a new
  process; any other failure ends the process.
- **Protocol breaks** fail the waiting request with `HandlerProtocolError`
  (the unit test expects that type), mapped to `handler-failed` by the
  host. A time limit passing is a `HandlerFailure` `handler-failed`.
- **A response with `error`** is `refused`, its message the handler's text
  and its last 20 lines.
- **Log lines**: output as `<shown>: <line>` (info); wrappa's own as
  `<shown>: started, as process N` and `<shown>: sending <action>, <name>`
  (debug), worded so they never match what a case's handler prints.
- **A single-type `@main`** serves its provider under any registered name.
- **The fixture runner hard-links the test handler** where it can instead
  of copying it: a fresh copy's first exec waits for macOS to check it,
  which overran the 1 s time-limit cases under load.
- **The assumptions' answers** (all confirmed or settled in the docs):
  1 as above; 2 `handler-failed`, `handler-unusable` added to cli.md
  (and `refused`, `checksum-mismatch` widened); 3 wrappa ignores unknown
  response properties (extension-protocol.md); 4 the triple is the
  planned Mac's (`Configuration.mac`); 5 last 20 lines in the message, a
  silent hello counts as unanswered; 6 EPIPE on send is "exited between
  requests"; 7 ids are text, scripts run by absolute path; 8 output read
  until the handler exits, then what's buffered; 9 the kit refuses a use
  outside `usableIn` itself; 10 the planning sandbox may run macOS's own
  programs (`curl`), as they reach nothing more without the network.

- **After the M5a review** (*Claude, 2026-12-10*; implementation-notes.md
  § "A handler's socket" has the details):
  - writes on a per-process queue, the time limit counting from before the
    write; cancelling a request ends its process (`CancellationError`);
  - end-of-file on the socket: out of the kqueue and closed; written,
    unanswered requests fail 2 s later if it hasn't exited (spec updated);
  - what's left of a handler's session is ended (TERM, grace, KILL) before
    it's reaped, even when it exited by itself (spec clarified);
  - **a `HandlerPool` per operation**: `HandlerHost.operation { asking in … }`.
    **M5b must wrap lint, plan, inspect and build in it** and pass `asking`
    to the planner; the hooks' pool is ended by `endHandlers` and, as a
    backstop, when the `Wrappa` is let go of. A closed pool throws
    `CancellationError`; exited processes are pruned;
  - a pinned handler is copied (a bundle whole), the copy checked and run
    (`HandlerCopies`, per `Wrappa`; executable-handlers.md updated);
  - two `HandlerNotRunning`s in a row are a `handler-failed` naming the
    handler; quoted lines cut at 200 characters; output lines at 64 KiB;
    the kit's child programs get only 0–2, default signals, none blocked.
- **After M5a's second review** (*Claude, 2026-12-10*):
  - pinned copies: copied into a unique folder, checked, then moved into
    `<folder>/<hex>/<name>` without replacing (a racing copy wins) and made
    read-only; no lock held while hashing; a bundle with a symlink leading out
    of it is refused (`handler-unusable`); the folder is
    `wrappa-handlers-<pid>-<uuid>`, swept by a later wrappa a day after its
    pid is gone; removed only after the hooks' pool has closed;
  - `end()`, `ended` and `finished` wait on an event, never a sleep, so a
    cancelled task waits rather than spinning;
  - `HandlerPool.close()` returns only once nothing is starting or ending;
  - a request is marked written under the same lock as its last write.

## Decided in M5b

*Claude, 2026-12-10, while building M5b.*

- **Signatures in a pre-pass.** `Program.load(_:text:request:)` reads the program and
  its modules once, collects each bodiless `REGISTER INSTRUCTION <name> <path>`, reads
  its implementation (a failure fails the line at the path's word) and asks `signature`
  (lint phase, upper-case name) through the operation's pool, then loads and binds again
  with the answers (`CodeSignatures`, keyed by the file's real path and the line). The
  binder stays synchronous. A signature answered with an error, or one wrappa can't read
  (`SignatureUnreadable`), leaves the line passing and its uses unchecked; a plan reaching
  one fails at the use, with why (Q6).
- **A use is planned by writing its steps as Wrappfile lines**, padded so they parse at
  the use's line and column, bound in a handler context, then planned as any node, with
  `via`/`uses` pushed. A use whose steps are all instructions is expanded in place; one
  with an execute step is a node naming its program (`handler`) with its steps under it.
- **Q1:** code instructions take no body in v1 (extension-protocol.md § "Signatures",
  syntax.md).
- **Q2:** `format(_:file:access:)`: `file` is the path as shown, absolute or from the
  current folder; relative `REGISTER`/`USE` paths read from its folder; it reads modules
  and asks signatures before formatting (swift-api.md § "Checking and planning").
- **Q3:** check ids `handler-warning`, `not-one-process-step`,
  `unlisted-downloads-at-launch`, `signal-schemas-differ`; a launch step or call holding
  an unknown is `known-when-reached`.
- **Q4:** `context.alive` is one list; a process `{as, command, by-this-handler}`, a mount
  `{as, target}`. `by-this-handler` is "a use of this instruction started it" (from
  `via`). `stage` is `null` at the top level and in a launch. `platform`, `states` and
  `alive` are sent in a build's plan phase only.
- **Q5:** a use wrappa's own signature check fails isn't sent `describe`.
- **Simplifications, for later:** lint sends a value as known only when it's a literal
  word or an expression reading no name (a `CONST` read is sent as unknown, though the
  spec says it may be given); `--monitor-process` arming isn't planned beyond the one-
  process-step check; an execute step returning a handle with `AS` isn't handled; a
  build or launch holding a code instruction stops with `not-yet-supported` (M5c).
- **Fixture fix:** `plan/code-plan-module-states-short-names` declared `STATE drives = []`
  without `--kind`, which the spec makes an error; it now has `--kind=list --of=text`.

## Decided in M5c

*Claude, 2026-12-10, while building M5c.*

- **Rulings written into the docs:** an `ON SIGNAL` in a `LAUNCH` block may come above
  the use there that declares it (states-and-signals.md § "A code instruction's
  signals"); a failed execute step at launch exits 1 (app-runtime.md § "When a launch
  ends", extension-protocol.md § "At launch"); the handler's stderr while it works is the
  step's `output` events (stream `stderr`), and the launch's log at launch; an unlisted
  download nothing allows fails the step (`step-failed`); an execute step's event keyword
  is the use's instruction name (states-and-signals.md).
- **The plan's execute step** gains `name` (the instruction's, for `execute`'s `name`),
  `declared` (each call as `describe` declared it, with how many planned nodes it made,
  so a call is compared with its declaration and run from its own nodes) and `signals`
  (`{own: {name, schema}}`, the use's code signals and the bus key each triggers).
- **`execute`'s request** sends `tree` and `temp` with no trailing `/`; `granted` adds
  `found` to an `fs-access` program and `folder` to a mount and a `stores` need.
- **The sandbox reads the handler's own implementation** (its file, bundle, libraries and
  interpreter's installation: `HandlerImplementation.own`), never the folder it's
  installed in, which may be the Wrappfile's own folder.
- **A call** runs its planned nodes through `Builder.run` with its own temp and
  containment names (`<step>-call-<n>`); its response is `ok`, or `ok: false` with
  `error` and `log` (its last lines). At launch, `log` is empty for now.
- **Held launch `ON`s:** an `ON SIGNAL` in a `LAUNCH` block naming a signal nothing has
  declared yet is held as a placeholder and planned once a use there declares it; one no
  use declares fails the plan (`undeclared-name`). A use's code signals in a launch are
  among the launch's outside signals, emitted as `SIGNAL` nodes before its steps.
- **Handlers a launch uses are copied** into `Contents/Resources/wrappa/handlers/<sha>/<name>`,
  `<sha>` the SHA-256 of the file that runs, mode 755, after `launch.json` is written.
- **`started`/`ready` are minimal**: answered, with no arming of `--monitor-process` yet.
- **At launch**, an execute step runs unsandboxed, its unknowns filled in from the
  plan's recorded expressions, its pinned downloads kept in the Mac's download cache
  (`WRAPPA_TEST_SHARED_DOWNLOADS` in a debug launcher, for tests), its triggers delivered
  to the launch's `ON`s; a quit cancels the handler's work.
- **Fixture fix:** the four `launch/code-launch-*` cases that succeed expected no error
  window; headless, a launch that ends without a window shows one (app-runtime.md § "The
  loading and error windows"), as `block-steps-in-order` expects, so they now expect the
  "ended before it opened a window" report and no other. `plan/code-plan-needs-stores-and-mounts`
  gained its `data/` folder (an empty folder git doesn't keep), as a bind of a missing
  path now fails the plan.
- **Review fixes:**
  - a step's number, list, object, boolean or null is written `${<value>}`, so it keeps
    its kind in any slot (a text slot given `3` fails the plan as it would in a
    Wrappfile);
  - a `RUN`'s or `START`'s command is parsed back and refused (`refused`) unless the
    line reads it exactly: no leading option, no trailing `AS <name>` or `\`, no blank at
    either end;
  - a need's object with a field the protocol doesn't give it is refused; a mount's
    settings were already checked by `MountSpec`;
  - a `bind` source with a scheme other than `stage://`/`store://` is
    `not-yet-supported` (M5d), a bind of a missing path `file-missing`, a mount target
    leaving the app or a store path leaving its store `refused`, at plan time; the
    executor's `placeMounts` checks them again when placing;
  - a `downloads` need of `stage://…` plans its stage, builds it before the step, and is
    answered with a copy in the handler's `temp`; refused in a launch;
  - an execute step's key now holds its `fs-access` paths' fingerprints, its `downloads`'
    (pinned checksum, stage key, a Mac path's fingerprint), its mounts' sources, and its
    `stores` need's stores (identity, fingerprint unless `rebuild-on-contents-change` is
    false); a `stores` need with `write` counts as writing the store.
- **Left for later:** `--monitor-process` arming and `started`/`ready` semantics beyond
  answering; downloads by a registered scheme (M5d), so `http`/`https` only; a launch
  call's `log`; RUN's own `--mount` of a module-scheme bind source (same reading as a
  relative path; M5d); the launch checked by hand in a Screen Slots login.

## Spec gaps to settle before fixtures

Numbered for M5. Each gives the doc and section, the question, the
recommendation, and the part it blocks. Each is a clarification, not a new
feature, unless it says otherwise. **(Callum)** marks the ones worth his
look; the run goes ahead with the recommendation and logs it. The rest the
run decides and logs.

- **G1. extension-protocol.md § "The actions", § "Signatures"; executable-handlers.md
  § "Registering one".** **(Callum)**
  - *The contradiction:* "One program can serve several extension
    points", and the wine module registers one program,
    `bin/wine-handler`, as `TOOL audit` and `TOOL shadows`, an editor, and
    mount types. But `signature` is "given nothing", and `describe` (a
    mount type's), `run` and `watch` don't say which registration they're
    for, so one program can't give two tools two signatures.
  - *Recommend:* every request to a named registration carries **`name`**,
    the name it was registered under: an instruction's and a watchable's
    keyword in upper case (`INSTALL-FONTS`, `PORT-OPEN`, without the
    importer's namespace), a path scheme's, mount type's and tool's as
    written. `signature` is "given only its `name`"; its cache is keyed by
    the implementation's checksum, provider and name. Unnamed points
    (unpacker, command runner, editor) get none. A program asked for a
    name it doesn't serve answers `error`. The kit's
    `WrappaHandlerProgram` dispatches on it. (M5a)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "Messages" (the table), § "Requests and responses", § "The actions", § "Signatures", and every example request to a named registration; executable-handlers.md § "Registering one", § "Its signature", § "WrappaExtensionKit" (`WrappaHandlerProgram`). Judgment: `name` is reserved only for providers with named registrations, as an unpacker's `match` already has a `name` of its own (the archive's); noted in the doc rather than renaming `match`'s property.
- **G2. extension-protocol.md § "At launch"; building/planning.md § "Its
  schema".**
  - *The problem:* at launch the launcher replaces each
    `{"unknown": "<its source text>"}` in an execute step's input with the
    value as reached, but it has no parser to read `${store.settings}/drift.ini`.
  - *Recommend:* the plan records, on each execute node, **`unknowns`**:
    `[{"unknown": "<source text>", "expression": <tagged expression>}]`,
    the expression in the plan's own form. The launcher replaces every
    object in `input` exactly equal to `{"unknown": s}` by the value of
    `s`'s expression. A field added within `wrappa-plan/1`. Two reads with
    the same text are one value, which they are. (M5b, M5c)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "At launch"; planning.md § "Its schema" (`unknowns`, on an execute step).
- **G3. building/planning.md § "Its schema", § "The plan as JSON".**
  *Callum may want to look; the run decides.*
  - *The question:* the JSON shape of a handler's part: a code
    instruction's steps ("Its planned `steps` follow"), an execute step, and
    the steps an unpacker, editor, runner, scheme download or mount type
    adds to the step they're part of; a registered watcher in a launch.
  - *Recommend* (fields added within `wrappa-plan/1`):
    - a code instruction's use is a node with **`handler`** (as the spec
      gives it) and **`steps`**: its steps as nodes (an instruction step a
      full node with `key`; an execute step `{"execute": <input>, "label",
      "needs", "calls": [<node>…], "process", "ready", "stop", "unknowns",
      "key", "at"}`); an expanded use has no node of its own, its steps
      with `via`, as a block's are;
    - a step a handler takes part in has **`handled-by`**: `[{"point":
      "unpacker" | "path-scheme" | "command-runner" | "editor" |
      "mount-type", "by": "zstd:2", "handler": <implementation or null for
      a block>, "steps": [<node>…]}]`, a mount type's with `place` and
      `remove` in place of `steps`; `unpacker` and `candidates` stay as
      the spec has them;
    - a rewritten command keeps its `RUN` node with the command as
      rewritten and `"rewritten-by": ["python:3"]`;
    - a registered watcher is `{"watchable": "NET::PORT-OPEN", "handler":
      <implementation>, "arguments": [<value>…]}`;
    - the builder's `step-started` event gains `handled-by` names, for
      "`# unpacked by zstd:2`".
    (M5b, M5d–M5f)
  - *Written into the spec (2026-12-10):* planning.md § "Its schema" (a code instruction's `steps`, execute steps, `handled-by`, `rewritten-by`, a registered watchable's watcher). Not written: the `step-started` event's `handled-by`, as states-and-signals.md § "The builder's events" was being edited by another agent; left for the coordinator.
- **G4. extension-points.md § "Which one is used".** The text form names "the
  file and line that registered it" as `zstd:2`, `https:4`. *Recommend:*
  D10's form. (M5d)
  - *Written into the spec (2026-12-10):* extension-points.md § "Which one is used".
- **G5. swift-api.md § "In-process handlers"; extension-protocol.md
  § "The handshake".** "Each reports an implementation revision (the program
  in its `hello`)", but `hello`'s reply has no such field. *Recommend:* the
  reply's optional **`revision`** (text); a kit type's
  `static var revision: String?` (nil: never used in-process), which the
  kit's `main` sends. In-process answers are used only when a type serving
  the request's provider and `name` reports the program's revision. (M5a,
  M5g)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "Messages" (the table), § "The handshake"; swift-api.md § "In-process handlers"; executable-handlers.md § "WrappaExtensionKit".
- **G6. swift-api.md § "Where it lives"; executable-handlers.md
  § "WrappaExtensionKit"; implementation-notes.md § "The package's layers".**
  **(Callum)** The spec calls the kit "a Swift package for writing an
  executable handler", and in-process handlers are "WrappaExtensionKit
  types", but the public products listed are `Wrappa`, `WrappaRuntime` and
  the core modules', and the layers note says the targets above
  `WrappaRuntime` stay internal. *Recommend:* `WrappaExtensionKit` is a
  library product of the root package (a handler depends on wrappa's
  package by URL and links only it); swift-api.md § "Where it lives" and
  implementation-notes.md list it. The API's names stay "the shape". (M5g,
  but the target's public surface is designed from M5a)
  - *Written into the spec (2026-12-10):* swift-api.md § "Where it lives"; executable-handlers.md § "WrappaExtensionKit"; implementation-notes.md § "The package's layers".
- **G7. extension-protocol.md § "Processes".** Only `stop` and `unwatch`
  have a time limit (a minute). *Recommend:* `hello` within 10 s, and each
  asking request (`signature`, `describe`, `match`, `resolve`) within a
  minute, else the process is ended and the plan fails naming the handler
  and the action. `execute`, `download`, `watch` and a tool's `run` have
  none (they do work, which may be long, and can be interrupted). A debug-only `WRAPPA_TEST_HANDLER_TIMEOUT` shortens
  them, as `WRAPPA_TEST_QUIT_GRACE` does. (M5a)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "Processes"; `WRAPPA_TEST_HANDLER_TIMEOUT` in implementation-notes.md § "Code instructions".
- **G8. extension-protocol.md § "Messages".** Standard output and error are
  "its log, kept with the step's output", but asking isn't a step.
  *Recommend:* while asked, they go to `Configuration.log` (category
  `handlers`), and a failed request's problem carries their last 20 lines.
  (M5a)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "Messages"; swift-api.md § "Configuring" (the `handlers` category).
- **G9. extension-protocol.md § "Signatures".** Where the cache lives.
  *Recommend:* in memory for each `Wrappa`; no file, so caching.md
  is unchanged. (M5a)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "The actions", § "Signatures"; executable-handlers.md § "Its signature". caching.md unchanged.
- **G10. extension-protocol.md § "Processes", § "Watching".** "wrappa sends
  one request at a time … a process never has two in hand", but `unwatch`
  goes to the process still answering `watch` (the example). *Recommend:*
  say so: `unwatch` is the one request sent while another (its `watch`) is
  unanswered. (M5f)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "Processes", § "Watching", § "The handler's requests".
- **G11. executable-handlers.md § "When it's built"; extension-protocol.md
  § "`call`".** "Compared in its planned form": the handler sends its call
  as it declared it, not as wrappa planned it (paths resolved, schemes
  resolved). *Recommend:* compared with the call as `describe` declared it
  (instruction, options in order, arguments; JSON-equal), and run as
  wrappa planned it from that declaration. (M5c)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "`call`: running an instruction"; executable-handlers.md § "When it's built".
- **G12. states-and-signals.md § "A code instruction's signals".** An `ON
  SIGNAL steam::download` above the `STEAM::INSTALL` that declares it, and
  a read of its data, name a signal nothing in any Wrappfile declares,
  known only from `describe` in `plan`. *Recommend:* a signal name no
  declaration makes, through a module registering a code instruction (or
  a file's own), is checked once the stage's uses are planned: in `plan`,
  an error then if no use declared it; in `lint` without a plan, listed
  unchecked. (M5b)
  - *Written into the spec (2026-12-10):* states-and-signals.md § "A code instruction's signals".
- **G13. cli.md § "wrappa module".** **(Callum)** The module's handlers are
  read "allowed or pinned by its `--checksum`", but the command takes no
  `--allow-path`, so a tool registered without a checksum can never run.
  *Recommend:* `wrappa module <module> [--allow-path <path>]… [--<param>=<value>]… <tool> …`,
  as `lint` takes it; `ModuleReference` gains `access:` in the Swift API;
  `allow-path` is reserved as `format` and `help` are. (M5g)
  - *Written into the spec (2026-12-10):* cli.md § "wrappa module" (and its Deviations row); swift-api.md § "Modules' tools" (`.path(_:access:)`).
- **G14. cli.md § "wrappa module".** How a tool's command line is read:
  *Recommend:* options `--name=value`, a `bool` given bare as `true`
  (written as an instruction's), an argument or value read by its kind as
  `--input` reads text (input.md), a path of a path's format made absolute
  from the current folder. The value is printed, as text, as a string
  itself and anything else as JSON with two-space indent. (M5g)
  - *Written into the spec (2026-12-10):* cli.md § "wrappa module".
- **G15. executable-handlers.md § "Registering one".** Which executable in
  an artifact bundle. *Recommend:* its `info.json` (schema 1.0) must have
  exactly one artifact of type `executable`; the variant whose
  `supportedTriples` has this Mac's (`arm64-apple-macosx` or
  `x86_64-apple-macosx`) is used; none, or not one artifact, fails the
  plan (`handler-unusable`). (M5a)
  - *Written into the spec (2026-12-10):* executable-handlers.md § "Registering one". The check id (`handler-unusable`) is left to the fixture pass, as cli.md § "Check ids" adds ids as they're implemented.
- **G16. executable-handlers.md § "In a launch".** What's copied into the app
  and named by `<sha256>`. *Recommend:* only the file that runs (an
  executable, a bundle's chosen variant, a script itself), mode 755, in a
  folder named by its own SHA-256, keeping its name; a script's sibling
  files aren't copied, which the doc says. (M5c)
  - *Written into the spec (2026-12-10):* executable-handlers.md § "In a launch".
- **G17. executable-handlers.md § "In a launch"; extension-protocol.md
  § "At launch".** A declared download asked for at launch. *Recommend:* it
  was checked against the build's rules when planned, so it isn't checked
  again; a pinned one is checked against its checksum and kept in the
  person's download cache (the account's, building/caching.md); an
  unpinned one is fetched each time. Through a registered scheme's handler
  (`download` in the `launch` phase) or wrappa's own. (M5c, M5d)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "At launch"; executable-handlers.md § "In a launch".
- **G18. building/layers.md § "Build layers".** A step whose unpacker is
  decided when built. *Recommend:* its key holds every candidate's
  implementation, as which one is chosen depends on them. (M5d)
  - *Written into the spec (2026-12-10):* layers.md § "Build layers".
- **G19. extension-protocol.md § "Running a command".** "A value only the
  launch knows is marked `{ "unknown": … }` in the command", but
  `command` is text. *Recommend:* in a launch, a command that reads one is
  sent as a list of parts, text and `{"unknown": "<source text>"}`, in
  order; a `command` answer may be such a list, each unknown kept as
  given, and the launcher fills them in. A handler reading only text sees
  a list only for launch commands that read such a value. (M5e)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "Running a command".
- **G20. extension-points.md § "REGISTER TOOL".** "Registered at a module's
  top level": a Wrappfile's own top level too? *Recommend:* any file's top
  level, as any file can be given to `wrappa module`; anywhere else
  `wrong-context`. (M5g)
  - *Written into the spec (2026-12-10):* extension-points.md § "REGISTER TOOL".
- **G21. extension-protocol.md § "Tools".** A tool "is given [the module's
  params] before the tool's name", but `run` carries no `params`, so a
  sign-out tool can't know whose store. *Recommend:* `run` carries
  **`params`**, each the module's param by name, as given or defaulted. (M5g)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "The actions", § "Tools".
- **G22. extension-protocol.md § "The actions"** lists an editor's
  `execute` in `build` only, while executable-handlers.md lets each
  handler say where it can be used, and a launch may `EDIT` in a store
  (M4e). *Recommend:* an editor is asked `describe` with `used-in` and may
  refuse; its `execute` may be sent in `launch` too. (M5f)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "The actions" (an editor's `execute` in `launch`); executable-handlers.md § "Editors".
- **G23. extension-protocol.md § "The actions" (`context.folder`); executable-handlers.md
  § "When the build is planned".** *Recommend:* `folder` is that of the
  file the use is written in, and a relative Mac path in its steps and
  calls is read from there, as if written at the use; each step's `at` is
  the use's, with `via` gaining the instruction. (M5b)
  - *Written into the spec (2026-12-10):* extension-protocol.md § "The actions" (`context.folder`), § "Steps"; executable-handlers.md § "When the build is planned"; planning.md § "Its schema".
- **G24. executable-handlers.md § "WrappaExtensionKit".** The kit's API as
  spec'd (`step.add`, `step.download(path, checksum:)`, …) differs from
  the code (`fsAccess`, a URL-less `networkAccess()`); and "how the kit
  declares the kind of handle an instruction returns" is "not decided",
  though the code has `static var returns: Schema?`. *Recommend:* the
  M5a API above; `returns` as the code has it, written into the doc as
  decided. (M5a)
  - *Written into the spec (2026-12-10):* executable-handlers.md § "WrappaExtensionKit" (the API, `returns` decided, `WrappaMountType`, `WrappaTool`).
- **G25. extension-points.md § "REGISTER"** (`REGISTER` of a path not
  allowed). *Recommend:* the `REGISTER` line fails (`path-not-allowed`),
  and its uses are unchecked, not reported again. (M5b)
  - *Written into the spec (2026-12-10):* extension-points.md § "REGISTER".

## For Callum

These go ahead on the recommendation; each is logged in the run log as
"Callum may want to look":

1. **G1: `name` in each request**, so one program serves several
   registrations (the wine module needs it).
2. **G6: `WrappaExtensionKit` as a public product.** It widens the public
   surface agreed on 2026-11-21.
3. **G13: `wrappa module --allow-path`**, a new flag.
4. **G3: the plan's shape for handlers**: worth a glance, as it's what a
   caller reading `wrappa-plan/1` sees.

**Decided by the run (2026-12-10).** G1 (`name` in each request), G6
(`WrappaExtensionKit` a public product), G13 (`wrappa module
--allow-path`) and G3 (the plan's shape for handlers) went ahead on the
recommendation and are written into the spec, pending Callum's look: each
is marked so where it's recorded (implementation-notes.md § "The package's
layers" for G6, cli.md's Deviations row for G13).

## Check ids

Each part's fixture pass gives ids to the checks it covers, in cli.md
§ "Check ids". Existing ids reused where they fit (`refused` for any
handler's `error` while asked, `wrong-context`, `declared-twice`,
`unknown-option`, `path-not-allowed`, `request-not-allowed`,
`program-not-found`, `checksum-mismatch`, `unknown-field`). Expected new:

- `handler-unusable` (a Swift package folder, a bundle with no variant for
  this Mac): M5a.
- `handler-failed` (no answer, a broken message, a version it can't
  speak): M5a.
- `not-one-process-step`, `unlisted-downloads-at-launch`,
  `signal-schemas-differ`: M5b.
- `reserved-name` (`stage`, `store`), `bad-capture`, `scheme-no-match`,
  `handler-cycle`: M5d.
- `reserved-option`: M5e.
- `mounts-collide`: M5f.

## Risks

- **fd 3 under `sandbox-exec`.** A deny-default profile with the network
  refused may refuse reading or writing an inherited `AF_UNIX` socket, or
  `sandbox-exec` may not pass descriptor 3 on. The spike below settles it
  before M5a's code. Fallback: two pipes (fd 3 read, fd 4 write), which
  would change the spec's "a socket".
- **Deadlock in a two-way protocol.** wrappa awaits `execute` while
  answering `call`s that run whole instructions (a `RUN` with its own
  sandbox and processes). One reader task per process, and calls run off
  it.
- **Planner purity.** Asking means spawning, which the planner can't do
  itself; D8's protocol keeps it so, at the cost of a pre-pass for
  signatures. A Wrappfile whose modules register handlers in modules found
  only by planning (none: `USE` paths are written out) is the case to
  watch.
- **Cancellation.** An interrupted build must end every handler process it
  started, mid-`call` included; the existing interrupt path must reach the
  pool.
- **Process cost.** A fresh Swift program per execute step costs tens of
  milliseconds; acceptable, and D4's policy can change without the spec.
- **Swift 6 and the kit.** `Mirror`-based slots and a fresh value per
  request under strict concurrency; `@main` on a protocol extension with
  an async `main` in a library product.
- **A handler at launch on another Mac.** A script's interpreter may be
  missing where the app is opened; the failure must name it in the error
  window. An executable built for one architecture fails on the other:
  the plan only checks the building Mac's.
- **Plan growth.** New fields within `wrappa-plan/1` must stay additive;
  `LaunchDocument` and `Plan+Decoding` must read them (M4's D3 test).
- **Size and parallel work.** Seven parts touching the planner's
  `Planning+Uses.swift` and `Planning+Steps.swift`; D/E/F in worktrees,
  merged with `Scripts/format`, `Scripts/rebuild-launcher` and
  `Scripts/rebuild-revision` after, as the handover says.
- **A third-party handler's sandbox needs** (a Swift program's runtime
  reading `/usr/lib/swift`, `dyld` caches) are covered by the system's
  files; checked by the spike with a kit program.

## Spike, before M5a's fixtures

**Done 2026-12-10: a socket on fd 3 works** in all 9 cases (Swift, sh, zsh × unsandboxed, build and planning profiles), with no extra sandbox rules; the two-pipes fallback isn't needed. What M5a takes from it: the handler's exit (waitpid / a process source) ends it, not EOF, since a grandchild may hold fd 3 (wrappa can't prevent it): on exit read what's buffered, `shutdown(SHUT_RDWR)` its end, ignore anything later. wrappa's end is close-on-exec (`fcntl` after `socketpair`) with `SO_NOSIGPIPE`; spawn with `POSIX_SPAWN_SETSIGDEF` so a handler writing after wrappa closed gets SIGPIPE. One reader thread per process (the buffer is 8 KiB; full duplex works). Tests to add: the end detected while a grandchild holds fd 3; SIGPIPE after wrappa closes. The kit sets `FD_CLOEXEC` on fd 3 at startup; script authors are told to start children with `3>&-`. Findings: `.local/spikes/2026-12-10-handler-fd3/README.md`.

### The original question

**fd 3 transport under the sandbox** (small, `.local/spikes/2026-12-10-handler-fd3/`):

- a `socketpair` end at descriptor 3 through `posix_spawn` with
  `POSIX_SPAWN_CLOEXEC_DEFAULT`, under `sandbox-exec -p` with the build's
  deny-default profile (network refused) and the planning profile;
- full duplex: the handler sends a request while wrappa's is unanswered;
- handlers as a Swift executable (on the kit's draft `main`), a `/bin/sh`
  script and a `/bin/zsh` script;
- EOF seen by the handler when wrappa closes its end; wrappa seeing the
  handler's exit; `SIGPIPE`;
- a child the handler starts not inheriting fd 3 once marked
  close-on-exec;
- the same unsandboxed, as a launch runs it.

Findings go to implementation-notes.md (a new "The extension protocol's
transport" section), and the spec changes first if it fails.

## What can only be checked by hand

- **A launch code instruction in an app opened from Finder**, in a Screen
  Slots login: it runs, a failure shows the error window, and the log has
  the handler's output.
- **A handler written by someone with only a stock Mac**: a `/bin/sh`
  handler, and one shipped as an artifact bundle, on the no-Xcode Mac the
  strategy plans (recorded for that pass).
- **`wrappa module`'s text output** read by eye.

## What M6 needs from M5

So M5's seams fit the core modules:

- **`HandlerImplementation` has room for `.core(module:path:revision:)`**,
  served in-process by `HandlerServer` (D5), in the builder and the
  launcher alike; `planning.md`'s `{"core": "wine", "path": "./Start/",
  "revision"}` decoded. M5 tests the seam with a test-only core module
  given through an `@_spi(Testing)` configuration.
- **In-process execute** for core modules only: the kit's work context
  with `runProgram` under `sandbox-exec` with the needs' profile
  (implementation-notes.md § "Code instructions"), and needs held by code.
- **Every provider kit protocol complete**, as wine registers an
  instruction set, a path scheme resolving from a state, an editor using
  `alive`, a command runner with options, process, `ready`, `stop` and
  `belongs-to`, mount types with `replaces-target` and `set-aside` at
  launch, a watchable (`WINE::CPU-IDLE`), and tools (`audit`, `shadows`)
  in one program (G1).
- **`context.states` and `sets` by the registering module's short names**,
  and a module's handler's signals through its namespace.
- **`wrappa.modules.runTool(of: .core("wine"))`** reaching a core module
  once M6 registers them.
- **Layer keys** that take a core module instruction's revision in place
  of a hash.

## Checklist

- [x] The spike, and its findings in implementation-notes.md
- [x] Each part: gaps settled in the spec, fixtures (a separate pass), the
  code, a review, fixes, and its "Decided" entries here
- [x] cli.md § "Check ids": the new ids, as each part's fixtures add them
- [x] extension-protocol.md: G1, G5, G7, G8, G10, G11, G19, G21, G22; the
  "field names may still change" status note updated
- [x] executable-handlers.md: G15, G16, G23, G24; planning.md: G2, G3
- [x] swift-api.md § "Where it lives" (G6), § "Modules' tools" (G13);
  cli.md § "wrappa module" (G13, G14)
- [x] implementation-notes.md: the transport (D3), the process policy
  (D4), one server and two transports (D5) marked agreed
- [x] AGENTS.md: `WrappaExtensionKit` as a product, the
  `Tests/WrappaTestHandler/` row, the `handlers/` area in
  Tests/Fixtures/README.md
- [x] glossary.md: "transport" only if a doc comes to use it as a term
  (none expected)
- [ ] A launch code instruction checked by hand in a slot, and recorded
  (*not done when the plan was moved, 2026-12-11: carried to the M6 plan's
  hand checks; launch fixtures cover it headless*)
- [x] This plan moved to `docs/historical-plans/2026-12-10-m5-extensions.md`

### Critical files

- /Users/callumgare/repos/wrappa/Sources/WrappaExtensionKit/ (`WrappaInstruction.swift`, `Signature.swift`, `Use.swift`, `Slots.swift`): the kit's protocol, server, contexts and public API
- /Users/callumgare/repos/wrappa/Sources/WrappaExecutor/Handlers/ (new) and `SandboxProfile.swift`: transport, pool, planning profile
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Language/Keywords+Register.swift: forms and stale milestones
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Flow/Planning+Expansion.swift (`planRegister`), `Binding/Binder.swift`, `Binding/CustomInstruction.swift`: registrations and signatures
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Planning+Uses.swift, `Stages/Planning+Steps.swift`, `Flow/Planning+LaunchSteps.swift`, `Flow/Planning+LaunchMounts.swift`, `Stages/Planning+ScopeCheck.swift`: runners, editors, unpackers, launch mounts, `${handler.…}`
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Plan.swift, `Plan+Nodes.swift`, `Plan+Decoding.swift`, /Users/callumgare/repos/wrappa/Sources/WrappaLaunch/LaunchDocument.swift: G2, G3
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Formatting/Formatter.swift, `Lint.swift`, `Inspect.swift`, /Users/callumgare/repos/wrappa/Sources/Wrappa/Wrappa.swift (`format(_:file:access:)`): fmt and lint asking
- /Users/callumgare/repos/wrappa/Sources/Wrappa/Builder.swift (`CoreInstructions.named`), `Configuration.swift`: running handlers' steps, `inProcess:`
- /Users/callumgare/repos/wrappa/Sources/WrappaLaunch/LaunchSession+Run.swift, `LaunchSession+Steps.swift`: `LaunchStepContext`
- /Users/callumgare/repos/wrappa/cli/Sources/wrappa/Wrappa.swift (`Module`): `wrappa module`
- /Users/callumgare/repos/wrappa/Package.swift, Tests/PackageTests/BoundaryTests.swift: the kit product, the test handler, boundaries
- /Users/callumgare/repos/wrappa/Tests/WrappaTests/FixtureTests.swift, Tests/Fixtures/README.md: the `handlers/` runner

## Decided in M5c's review

*Claude, 2026-12-10, fixing the security and correctness review of M5c.*

- **A download's name** is `RequestURL.name(of:)` (an `ADD`'s, percent-decoded), or
  `download` when that's no file name (none, `.`, `..`, holding `/`);
  `Downloader.target(named:in:)` refuses anything but one name directly in its folder, at
  build and launch (extension-protocol.md § "`download`: getting a file").
- **One request at a time** was already the spec; now enforced: `ExecuteResponder`
  refuses any request but `trigger` while another is answered (an `error`, failing the
  step). `HandlerProcess` keeps the task answering each of the handler's own requests
  until its response is about to be written. **Ruling:** a handler that answers
  `execute` with one of its requests still being answered fails the step, and the
  request is cancelled and waited for (not waited out) before the step ends;
  `HandlerProcess.end()` cancels and awaits them first, so an interrupted build or a
  quit launch leaves no call running. Written into extension-protocol.md § "The
  handler's requests".
- **An execute step's key covers its calls**: each call's sources, stores, programs,
  search path and unpacker, worked out as its own node's would be (`KeyWorker.reads`,
  `callInputs`), under `calls` in the step's inputs; a call's unpinned `http(s)` `ADD` is
  prefetched while looking for the layer and the call adds that file
  (`ExecutePlace.prefetched`); stores a call writes count in `writable` and
  `writesSessionStore`; a call's `stage://` sources are in its step's `stagesNeeded`.
  layers.md § "Build layers" says so.
- **A `downloads` need for a path of the Mac's** is supported, as an `ADD` of it: the
  handler asks as declared (relative to the use's folder, or in full), compared once
  written in full (`ExecuteRules.folder`; execute steps now record the use's `folder`);
  the build checks it again as it's read (allowed or pinned, checksum verified) and
  answers with a copy of the file or folder in `temp`, the source out of the sandbox.
  Its key entry gains the source's modes, as an `ADD`'s does. **Ruling:** refused at
  plan time in a launch (`refused`), as `ADD` isn't taken there.
- **A `bind` source** is checked (`allowedRead`) but no longer added to the step's
  `reads`, so a handler reads only the copy in its tree (isolation.md § "Executable
  handlers' sandbox").
- **At launch, `granted`** gives each `stores` need its `folder` (made for one it
  writes); both extension-protocol.md sections agree.
- **An unpinned handler** isn't copied (a replay or rules handler, and any script, reads
  files beside itself through its own path, so running from a copy isn't simple); the
  file that runs is hashed as an execute step runs it and as it's copied into the app,
  and one that isn't the planned SHA-256 fails the step, or the build for the app's copy
  (`step-failed`, no step). executable-handlers.md § "Registering one" says so.
- **A failed call at launch** answers `log` with its commands' last 20 lines: a call's
  `RUN` is spawned with its output read line by line (to the log, and kept) while the
  task-local `LaunchSession.callLines` is set.
- **Tests:** fixtures `build/code-build-download-name-stays-in-temp`,
  `launch/code-launch-download-name-stays-in-temp`, `build/code-build-sandbox-bind-source-not-read`,
  `launch/code-launch-call-fails-log`, `launch/code-launch-granted-store-folder`,
  `build/code-build-download-mac-path`, `plan/code-plan-error-launch-downloads-mac-path`,
  `build/code-build-layer-key-call-source-changed`, `build/code-build-layer-key-call-session-store`,
  `build/code-build-layer-key-call-download-changed`; tests `ExecuteWorkTests` (one at a
  time, a call unanswered at `execute`'s answer, cancelling, a trigger beside a call) and
  `HandlerChangedTests`.

## Decided in M5d

*Claude, 2026-12-10, while building M5d (`REGISTER PATH-SCHEME` and `REGISTER UNPACKER`,
as a block or a program), and fixing the six findings of M5c's second review.*

**The six M5c review fixes** (commits 2d24752, cbaefa2, e3e4c42, 45fd2f0):

1. **A handler's download of a file of the Mac's, or another stage's, only as declared**,
   whatever checksum its request carries, as its own checksum would otherwise let it read
   any file (extension-protocol.md § "`download`: getting a file").
2. **A checksum mismatch's error never holds the hash found** when answered to a handler,
   so it can't learn a file's hash by asking with a wrong one; the step's own failure
   still shows it (`WithheldFromHandler`).
3. **At launch, a cancelled call's command is ended, not waited for.**
4. **A call to another code instruction runs** its execute steps, each with its own
   handler and calls, part of the step; its key covers them.
5. **A handler registered through a link** is placed in the app as the file it points to,
   whose bytes were hashed, never the link.
6. **An early answer is decided as it's read**: a handler's request whose response wrappa
   hadn't begun to write when it read `execute`'s answer fails the step; and **every
   process of a handler rechecks its file** as it starts, whatever it's asked
   (executable-handlers.md § "Registering one").

**Rulings, each written into the docs:**

1. An unregistered `foo://` path fails the plan wherever it's written (`undeclared-name`),
   never read as a relative path (paths.md § "Paths with a scheme").
2. `handled-by` names only a download a registration makes and the unpackers; a scheme
   that only resolves adds none; wrappa's own `https` and unpacking are never named. In
   events it's a key of `step-started`, a list of names (states-and-signals.md § "The
   builder's events"); in the plan, entries with `url`, `needs`, `destination`, `source`,
   `level`, `into-destination`, and `/<step-temp>/…` for the step's temporary folder
   (planning.md § "Its schema").
3. A scheme handler's `network-access` need is allowed as any request is, even when the
   path read is pinned (extension-protocol.md § "Resolving"; checked again when built).
4. A handler's download error, or a checksum mismatch, is `download-failed`, `failures[].url`
   the scheme's path, `reason` the handler's text (extension-points.md § "Downloading").
5. A registered scheme's download is named by its path's last segment (`RequestURL.name`).
6. An unpacker decided when built: `"unpacker": null`, `candidates`, `key` null; once the
   archive is in the download cache a plan reads its first bytes and decides.
7. A code instruction's `mounts` need records the resolved bind source; a declared
   `downloads` path in a scheme its program downloads is kept as written, with the scheme's
   program in the execute step's `handled-by` (extension-protocol.md § "What it needs").
8. Check ids: `bad-name` (a scheme name under two characters), `undeclared-name`
   (`${handler.x}` outside its block or a field the point doesn't give; an unregistered
   scheme), `reserved-name` (`stage`, `store`), `bad-pattern` (`--match`, `--short`),
   `bad-capture`, `scheme-no-match` (a pattern that doesn't match, or a program answering
   null for a path written in full), `handler-cycle`, `missing-option` (a block unpacker
   with no matcher), `wrong-kind` (bad magic or separator; a download where a path in the
   app is taken; a declarative plain path where something is read from; leaving the app; a
   block scheme serving a code instruction's download or bind source). All in cli.md.
9. `resolve` in the `launch` phase: no v1 launch slot resolves a path read from a state
   through a registered scheme; it's used as written, and `resolve` is never sent in
   `launch`. Written down as a v1 clarification, resolving at launch v1.x (paths.md § "Where
   a path can have a scheme", extension-protocol.md § "At launch"). A scheme's `download`
   at launch is built: a launch's declared download in a program scheme is sent to the
   app's copy of the scheme's program in the `launch` phase, then checked and cached.

**Other decisions:**

- **A download is a file**, from a block's `${handler.destination}` or a program's answer:
  one that's a link, a folder, or outside its temporary folder fails the download
  (extension-points.md § "Downloading", extension-protocol.md § "Resolving"). The spec
  had said "file or folder"; a folder can't be checked against a checksum or cached.
- **A download's `calls`** (in `resolve`'s answer) aren't built: a `call` from `download`
  is answered `ok: false`. Marked v1.x in extension-protocol.md § "Resolving".
- **An unpinned download a registered scheme makes** has no key before its step runs: it's
  only fetched by its handler as the step runs, so no layer is restored or kept from that
  step on in its stage (layers.md § "What a source adds to a key"). Fetching it while
  looking for a layer would mean running a handler outside its step.
- **Layer keys** gain `handled-by` (each handling's program SHA-256 or block steps, not
  `by`), `candidates` (matchers, program, block steps) and `resolved-by` (the SHA-256 of
  each scheme program asked to resolve a path the step reads; in memory, not in the plan's
  JSON), only when non-empty, so other steps' keys are unchanged.
- **Decided when built, before `step-started`**: the first level's unpacker is chosen
  where the archive can be had then (prefetched, downloaded into the cache by its checksum,
  a Mac file, another stage's), so `step-started` names it. A level inside another, or an
  archive a registered scheme downloads, is chosen as the step unpacks it and isn't named.
  A failure choosing (a program's `match` failing, a chosen block's checks) reports the
  step started and failed.
- **A program chosen when built** is asked `describe` in the `build` phase with real paths,
  and may answer only execute steps needing only `fs-access` and `network-access`.
- **A `fetch` mount's unpacker** is chosen while planning by name, or first bytes from the
  download cache; one only the build could read is wrappa's (v1.x). Unpacked under
  `/<step-temp>/fetch-<n>/`.
- **Several `--unpack`s:** `unpacker` names the last level a registered unpacker
  unpacks, else `wrappa`.
- **An unpacker's execute steps** are sent as `provider: unpacker` (`PlannedExecute.provider`),
  with no `name`.
- **`LAUNCH`'s one program** is resolved through a registered scheme's short or full form
  (`LAUNCH C:\game.sh`); `planLaunch` became async.
- **Non-http URLs** (a scheme handler's `network-access`) are compared as http ones are,
  their scheme kept; a host allowed alone allows only http and https (isolation.md § "How
  a URL is resolved").
- **lint** asks a program scheme `resolve` in the `lint` phase for each path it plans;
  unpackers are never asked in lint.
- **Left over:** a fetch mount's archive that only the build can read is unpacked by
  wrappa's own; an archive a registered scheme downloads, with candidates, is decided in the
  step and not named in `step-started`; a block scheme's download for a code instruction
  is refused (`wrong-kind`); `resolve` at launch (v1.x).
## Decided in M5d's review

Each is written into the docs in the commit that made it (branch
`worktree-agent-a330baeea01e530c2`, baac657..4e34571).

- **An unpacker's `match` reads the archive it's given, in both phases.** Its
  planning sandbox gets read access to that one file. A source pinned only by
  its checksum (not allowed by `--allow-path`) is given to `match` only once its
  checksum verifies. Otherwise `match` isn't asked, and the choice is left to
  build time. (extension-protocol.md § "The planning sandbox")
- **`decidedFirst` stays inside the stage.** A stage's archive is read only if
  its real path stays inside that stage's tree. Otherwise the unpacker is left
  for the step to decide.
- **Needs answered at build time are checked as planned ones are.** An
  unpacker's `describe` answered at build time is checked the same way as at
  plan time: fields, checksum format, network URLs allowed or pinned, fs-access
  paths allowed or pinned. `grant` also checks every network-access URL again
  before a handler gets the network, for any handler.
  (extension-points.md, isolation.md)
- **A checksum mismatch keeps the found hash apart.** It carries the expected
  and found hashes separately (`ChecksumMismatch`). Each error a handler may be
  answered with (`ExecuteFailed`, `WrappaError`, `LaunchFailure`) has a
  `forHandler` text without the found hash. Every call error, and every log a
  handler is answered with, uses that text.
- **Cancelling a launch call ends what it started.** A launch call that's
  cancelled while its command's leftover processes run ends all of them, as a
  quit does. The launcher then waits for them in an uncancelled task, pausing
  between checks instead of spinning.
- **An ADD's unpacking is keyed by every unpacker that could unpack it**
  (`unpacking`). That means every registration whose magic, extension or `ask`
  could match, by its program and context or its block's steps. So the key is
  known when planned even when the choice is left to build time. A layer kept
  by one build is restored by the next. A build-time `describe` is sent the
  same context the plan would have sent. (planning.md, layers.md,
  extension-points.md)
- **A fixture fix.** `plan/unpacker-plan-requests-as-sent` was moved from a
  replay transcript to a rules script, because `match` now runs in its own
  process (its own planning sandbox).
- **`Builder.work` and mounts.** A download is given no tree, only its
  temporary folder, so a `mounts` need in a download's `resolve` answer fails
  the plan (`refused`). The doc comment now says what `work` grants.
- **A chain of resolving can't go on forever.** A path that resolves through
  more than 64 paths without repeating fails with `handler-cycle`, at plan time
  and at launch. 64 matches the nesting limit. (extension-protocol.md
  § "Resolving", cli.md)
- **What a handler wrote must be its own.** A file a handler wrote is refused
  when its link count is above 1 (a hard link). That holds for the file at the
  top and for every file inside a folder. A symlink inside a folder is kept as
  a link, as `ADD` copies one.
- **A handler's download may be a folder.** A pinned folder is checked against
  its folder checksum (NAR). The download cache holds files only, so a folder
  is never kept there and is downloaded again each time a step reads it. An
  unpinned folder's checksum is its NAR hash. (extension-points.md, caching.md,
  extension-protocol.md)
- **A download's `calls`** (from `resolve`) are planned, compared and run as an
  execute step's are, as part of the step that reads the path. They count
  toward its key (`handled-by-calls`) and run at build and at launch. They're
  made only when the handler is actually sent `download`, not when the file
  comes from the download cache.
- **`resolve` at launch.**
  - **Where:** v1's only slot is `EDIT`'s file in a `LAUNCH` block. It's the
    only block slot that takes a path in the app and reads a value known when
    reached.
  - **When planned:** a known-when-planned `EDIT` file in a launch is now
    resolved by a scheme while planning. It wasn't before.
  - **What the plan records:** a file known only when reached records the
    visible schemes, newest first, in `path-schemes`. The app holds their
    programs.
  - **How the launcher resolves:** it applies `--match` and `--to` itself. For a
    program, it sends `resolve` (phase `launch`, `context` with `used-in`
    `launch`) to the app's copy of the program, as a single request.
  - **What fails the step:** an unregistered scheme, a chain that never ends, or
    a path the scheme answers as its own. A launch downloads only what its work
    declared, so the last can't be fetched.
  - **Stores:** a `store://` path it resolves to must name a store the launch
    already uses.
  - (paths.md, extension-protocol.md § "At launch", planning.md § "Its schema")
- **Not done, found on the way:** watcher paths (`ON FILE`, `LOG`, `GROWS`,
  `STALLED`) and a code instruction's path arguments aren't resolved through
  registered schemes, neither when planned nor at launch. Before this change, a
  known `EDIT` file in a launch wasn't resolved either. This looks like a
  separate gap from the M5d findings.

## Decided in M5e

Command runners: planned, linted, built and launched (c1956fb, 6472d43, 3a37935).

- **`reserved-option`** is a check id of its own: a runner may not declare an
  option `RUN` or `START` has. `handler-cycle`, `bad-pattern`, `bad-capture`
  and `missing-option` apply to runners too. (cli.md)
- **Lint asks runners** with the command's parts, a value lint can't know
  sent as `{"unknown": "${…}"}`. It asks only the runners visible in the file
  and in the modules it imports (their top level), not every module in the
  build. (extension-protocol.md § "Running a command")
- **A block runner can't run a process** (a `START`'s command, or a `RUN` given
  `--monitor-process`, `--fail-when` or `--done-when`): only an executable
  handler can say which program it started, so the plan fails with
  `not-one-process-step`. (extension-points.md § "Its forms")
- **A handled `RUN` is one step and one layer**: a block's steps and an
  executable runner's execute steps run as part of the `RUN`'s step, its
  `--mount`s placed around all of them, for both forms. An executable runner's
  sandbox comes from its own needs only; the `RUN`'s `--uses` and `--network`
  are passed to it to read, not added. (extension-points.md, isolation.md)
- **Fixture corrected**: runner-plan-rewrite-chain expected `/bin/echo` in
  `programs`, which contradicts isolation.md (macOS's own programs aren't
  listed). Its plan.json now expects `[]`.
- **`stop`** is sent to a fresh process of the runner's handler, within the
  handler time limit (a minute; `handler-time-limit` in tests shortens it).
  At build it runs in the `execute`'s sandbox plus `(allow signal)`, as the
  process it stops is in another sandbox. An error or no answer warns, then
  wrappa ends the process itself (TERM, KILL after the grace); the build or
  launch isn't failed. Its output is the `START`'s step's.
- **`belongs-to`**: `process` indexes `context.alive`'s processes oldest first,
  and must be one the same runner runs. At build the pids are spared by the
  `RUN`'s containment and adopted by the started process, so its stop ends
  them. At launch the same: the `RUN` doesn't wait for them (or what they
  start), and they're stopped with the process. (executable-handlers.md § "In
  a launch", processes-and-mounts.md)
- **A runner's `RUN` with a process signal** watches the program its work
  says it started; `--done-when`/`--fail-when` end it (and its work) as a
  `RUN`'s command is ended.
- The kit's `WrappaCommandRunner` is M5g; not built here.
## Decided in M5d's second review

- **A handler's output is taken before it's checked.** `HandlerOutput.take` opens
  the written file's folder with `O_DIRECTORY|O_NOFOLLOW` (a link anywhere on the
  way counts as outside), checks the opened folder's real path (`F_GETPATH`), and
  `renameat`s the file into a new 0700 folder under one only wrappa writes
  (`work/taken/<step>` in a build, the session's `taken/` in a launch). Only then
  is it checked (no links, inside), so the handler can't swap it between the
  check and the move. On failure the taken folder is removed.
- **A download has no tree.** A block download's steps, and a program download's
  calls, run against an empty tree of their own (`work/download-trees/<UUID>/Contents`);
  a program download's sandbox writes only its temporary folder and granted paths.
  Anything left in that tree fails the step. When planned (builds only), a call
  whose instruction is `ADD`, `EDIT`, `APP` or `MOUNT` is refused; a `RUN` that
  writes the tree fails when built. A launch's download calls are unchanged.
- **The unpack key's folder is relative.** The context's folder is written
  relative to the Wrappfile's folder (`.` for that folder), absolute only when
  it's outside, so the same project elsewhere keeps its layers.
- **An unpacker decided first is chosen by the link's name.** The name matched
  is the one the source is written with (`named`), while the containment check
  and the file handed to `match` use the real path.
- **A checksum on a network-access need doesn't allow the request.** The planner,
  the builder's grant and the built-time check all require the request to be
  allowed (`--allow-net-req`); the protocol's table changed (clarified 2026-12-11).
- **First bytes only after the checksum.** A pinned-only archive's first bytes
  are read only once its checksum verifies, otherwise its unpacker is decided
  when built.
- **A launch's scheme download honours its declared downloads.** The resolve's
  `downloads` reach the rules, and the handler's own fetch goes through the
  step's downloader (pinned, cached).
- **Watcher paths and a code instruction's path values resolve through schemes
  when planned.** `wrapp-relative-path` and `any-path` resolve against the app,
  `host-relative-path` against the source; `any-path` and watchers keep an
  absolute result. An unregistered scheme fails with `undeclared-name`. A watcher
  path with a scheme known only when reached fails the step cleanly (build:
  `wrong-kind`; launch: "is a path with a scheme").

### Not done

- A code instruction's values known only when a launch reaches them aren't
  scheme-checked.
- The `resolvedBy` handlers used for a code instruction's path values aren't put
  in its step's key.
- `TRIGGER` calls inside a download still depend on whether the download was
  cached.
- No fixture for a watcher path with a scheme known only when a build reaches it
  (the launch's has one).
## Decided in M5e's review

- **A pid a runner names must be its work's.** `started` and `belongs-to` name
  only a process the work started: at build, a member of the work's container
  (the sandbox marker); at launch, a descendant of the step (`WRAPPA_LAUNCH`,
  the roots' sessions, the parent chain). Any other pid is refused: the step
  fails at once (the response is raced against the refusal) and the pid is
  never signalled. Each pid is held as a `ProcessIdentity`, pid plus start time
  (`proc_pidinfo`), so a reused pid is never signalled either; a zombie counts
  as ended. (extension-protocol.md § "Running a command", isolation.md)
- **A handed program is the `START`'s, with its descendants.** `belongs-to`
  hands the program over to a `Lineage`: the identities handed, their parents,
  and any group or session they lead alone, refreshed every 0.25 s. Once the
  handled `RUN` ends (sealed), whatever's left in its container (build) or
  step (launch) that descends from a handed program belongs to the `START`;
  the rest is the `RUN`'s, ended as its leftovers are. `STOP`, quitting and
  the build's end end all of it (TERM, KILL after the grace). The handler's
  own session/group kill spares handed pids, signalling members one by one.
  The `RUN`'s container is kept until the last holder releases it.
  (implementation-notes.md § "Programs a handler names")
- **An unnamed `START` can be handed programs.** `belongs-to` finds the
  started process by its place (`at`, `via`), not its `AS` name.
- **A launch runner's `execute` gets `context.alive`**: a snapshot taken when
  the request is sent, oldest first, `{as, command, by-this-handler}`;
  `belongs-to`'s `process` indexes it. (extension-protocol.md, clarified
  2026-12-11)
- **A handled `RUN` keeps its `--timeout`**, at build and launch, for block
  and executable runners: it covers all the runner's steps or work; what's
  running is ended as a `RUN`'s command is and the step fails. At build it's
  `Builder.within`, cancelling the work; at launch a timer cancels the steps,
  ends the runner steps, and TERMs then KILLs what the steps started but
  handed over. (processes-and-mounts.md § "Command runners")
- **Waiting for a runner's ready is cancellable**, at build and launch: the
  started process is ended when the wait is cancelled.
- **`stop` keeps `(allow signal)`, but its own children are contained**: it
  runs in a container of its own (`containment/stop-<UUID>`), killed and
  removed when `stop` ends, whether it answered or failed. (isolation.md)
- **A runner's process reports its work's status**: 0, or 1 when the work
  failed, once the work has ended and the program is dead; never a fixed 0.
- **A runner's steps reach what the `RUN`'s step reaches**: their stores and
  `stage://` sources, and their calls', are lifted into the handling and so
  the step (`PlannedStep.parts`, `storesReached`, `stageSourcesReached`); a
  stage they add from is built first (`stagesNeeded`). (extension-points.md
  § "Its forms", clarified 2026-12-11)
- **A runner's steps are in the `RUN`'s layer key as calls** (`runner-steps`):
  their sources (a stage's key, an unpinned download fetched while looking for
  a layer), their stores' fingerprints, their programs; one that writes a
  session store means the step is never restored. Only command runners'
  steps: a scheme's or unpacker's block steps are unchanged. (layers.md §
  "Build layers", clarified 2026-12-11)
- **A scheme that resolves a code instruction's path value is in the key** of
  each of the use's execute steps (`resolved-by`), as for a step's source.
- **A code instruction's path value known only at launch isn't resolved**: its
  unknown is recorded with `"path": true`, and a value with any scheme in it
  (`https://` too) fails the step before `execute` is sent. (paths.md,
  planning.md § "Its schema", clarified 2026-12-11)
- **A `TRIGGER` in a scheme's download fails the plan (`refused`)**: among a
  program's download calls, or a block scheme's download steps. Recording
  triggers with the cached file and replaying them was set aside: the download
  cache is shared by every build and app and keyed by the file alone, so the
  triggers would belong to whichever scheme first downloaded it.
  (extension-protocol.md § "Resolving", clarified 2026-12-11)
- **The hello timeouts under load are the handler's start, not wrappa's.**
  Traced through a full run: wrappa wrote its `hello` offer within a second
  every time, but replies came 3-14 s later when many new programs started at
  once (unsandboxed test helpers were slow to start too). The product default
  stays 10 s. Fixture cases without `handler-time-limit`, and the tests that
  start handlers on a plain `Wrappa`, give `hello` a minute
  (`Wrappa.withHelloTimeLimit`, internal); a fixture's `outside` process is
  waited for a minute. (Tests/Fixtures/README.md)
- **Split for lint**: `ExecuteRules`, `RunnerStop`, `Builder+Within`,
  `LaunchSession+HandledTimeout`, `LaunchHanded`, `ProcessIdentity`; `codeAlive`
  moved to `Planning+Alive` (CodeUse was over 400 lines on main).
## Decided in M5e's second review

- **A handled `RUN`'s timeout at launch spares what it handed over and gives
  the grace.** The timer is awaited, not cancelled, once the work ends, and
  its grace waits with `pause` (not cut short by cancelling), ending early
  once the step's own processes are gone. Each step's `LaunchHanded` is taken
  before the work is cancelled, so the SIGTERM and SIGKILL reach only the
  `RUN`'s own; a quit during the grace leaves the rest to the quit. The build
  side (`Builder.within`) already gave the grace (`Container.stop` uses
  `pause`) and spared what was handed (`members()` is the step's own), so it's
  unchanged. (processes-and-mounts.md § "Command runners", clarified
  2026-12-11)
- **A launch runner step is sealed only once its own has ended**, after its
  wait for what it started; a step that fails or is cancelled first isn't
  sealed, so what's left of its own is never counted as a started process's.
- **One lineage per started process** (`Lineages<Key>`, keyed by the
  adopting `RunnerProcess`; `Handing` shared by `Container` and
  `LaunchHanded`). A process two lineages could claim goes by its parent
  first, then to the lineage first handed programs. A program handed again to
  another process moves, and its group and session stop being the first
  one's own. Once sealed, what no lineage finds is given to every one of them
  (it can only have come from what was handed over), and while more than one
  shares a step it's still looked at every 250 ms. (extension-protocol.md §
  "`belongs-to`", implementation-notes.md § "Programs a handler names")
- **Hand-over happens inside `RunnerProcess.adopt`**, under its lock, after
  the stopping check: a refused adopt hands nothing over, so the `RUN`'s
  clean-up ends the pids; a refused hand-over adopts nothing.
- **A named pid's identity is read with its check**: read, checked (sandbox
  marker at build, step membership at launch), then confirmed unchanged
  (`Handing.relations`), for `started` and `belongs-to`.
- **A launch's scans remember each process's `WRAPPA_LAUNCH`** by pid and
  start, reading `KERN_PROCARGS2` only for processes not seen, into one kept
  buffer, forgetting what's no longer in the table. A process that execs
  with an empty environment after it was first seen keeps its marker (found
  more reliably, not less). A handler's `signal` looks for what's spared once
  per signal, and its session only when it has members.
- **`belongs-to` at build matches a `START` planned more than once at one
  place by which of them it is** (its occurrence among what's alive beside
  the step), not the newest.
- **A download refuses anything that may trigger**: a `TRIGGER` anywhere
  steps are kept, a handler's steps and calls included (a block command
  runner's for a `RUN` call), a step's trigger points, and a code instruction
  whose execute step declares `signals`. (extension-protocol.md §
  "Resolving", clarified 2026-12-11)

### Not done

- No build fixture for a handled `RUN`'s timeout sparing what it handed over:
  a build has no `TRY`, so a timed-out step fails the build, whose end stops
  everything. The build path was checked by reading it instead.
- No fixture for a refused adopt (a `START` being stopped while a `RUN`'s
  work hands it programs): it needs a stop racing the hand-over. Unit tests
  cover `adopt` refusing while stopping and on a refused hand-over.
- No fixture for a `START` in a loop at build; `ProcessTable` has a unit test.

## Decided in M5f

Editors, mount types and watchables: planned, linted, built and launched
(df16a4a, c23f196, e710b2b, 18ec60d). Items marked
**(for Callum)** are ones you may want to look at.

### Editors

- **An editor's option names are global keys**: they're looked up as
  `NameKey`s, like a command runner's, so two editors visible at once that
  declare the same option are told apart by the editor chosen, not by the
  option. (extension-points.md § "`EDITOR`")
- **Lint walks run before the plan**, and `describe` isn't sent while lint
  plans: lint checks an editor's options from its signature alone.
- **A module's default target in lint** is read through `LintConsts`, as a
  module's params are, so a `PARAM` default there is known to lint.

### Mount types

- **Collisions are checked for wrappa's own mounts too**: a typed mount and a
  mount of wrappa's own colliding fail as the spec says two typed ones do. (processes-and-mounts.md)
- **(for Callum) `rebuild-on-contents-change`** is parsed and checked (its
  values and where it may be written), but doesn't change a layer's key yet:
  a gap, not built in M5f. A mount type's contents changing rebuilds nothing
  until it's added to the key. (layers.md § "Build layers")
- **A typed mount's settings** are appended again to the step's options as
  written, so a layer key holds them once, in the step's own form.
- **`set-aside`'s sibling** is named `.<name>.wrappa-set-aside-<uuid>`, beside
  the target, so a crash leaves it findable and a second mount never meets
  it. It's put back whatever happens, a cancel included, by an actor
  (`SetAsides`) that every path through the step ends with.
- **Removal runs in an unstructured `Task`**, so a cancelled build or launch
  still removes what it placed and puts back what it set aside; the step
  awaits it.
- **(for Callum) `set-aside` at launch** is allowed only within a store folder
  the type's `stores` need writes, and never within the app bundle: a launch
  is unsandboxed, so this is the one check between a handler and the
  person's files. (isolation.md, executable-handlers.md § "In a launch")
- **A launch `MOUNT` whose whole value is known only when reached** is now
  `wrong-kind`, not `not-yet-supported`: its type has to be known when planned
  to plan its `place` and `remove`.
- **`UNMOUNT` of a name not in place at launch does nothing**, as `STOP` of an
  ended process does.
- **`context.alive` includes mounts** for editors and mount types, merged with
  processes by step, oldest first.
- **At the end of a launch** typed mounts are removed and processes stopped
  interleaved, newest first by step, so a mount placed after a process
  started is removed before it's stopped.
- **Fixture corrected**: build/mount-type-build-place-and-remove/events.json
  had a `step-started` in an `$only` and a `step-finished` in an `$inOrder`
  that contradicted each other; it's two patterns now.

### Watchables

- **Watchers aren't in layer keys**, as wrappa's own aren't: a watcher
  changes what triggers, not what a step makes.
- **(for Callum) A watch's failure at launch fails the launch**
  (`failLaunch`), not only the step that armed it: at launch there's no
  step to fail for a signal armed by its declaration, so both are treated
  the same.
- **A launch watch's environment has no launch marker** (`WRAPPA_LAUNCH`):
  it's not a step's process.
- **A launch watcher's JSON** adds `name` (as registered) and `context` to
  the plan's `ON` node, so the launcher needs no registration to send
  `watch`. planning.md is clarified to say so (2026-12-11).
- **A build watch's temporary root** is the system temporary folder, in its
  own sandbox; its sandbox is its needs' `fs-access` and `network-access`
  only, read-only on its own program, with no store or program needs (a
  watch makes nothing).
- **`unwatch` has a time limit of its own** (a minute, `TimeLimits.unwatch`,
  shortened by `handler-time-limit` and `WRAPPA_TEST_HANDLER_TIMEOUT`); one
  not answered in time warns and ends the process.
- **A stage built `FROM` another doesn't carry on a registered watch**: the
  watch is the arming stage's, ended with it (`WatcherProbe.carriesOn`).
- **`process`'s `path`** is left out of `watch` while the program isn't known.
- **The handlers test harness** allows the program's `.replay.jsonl` in the
  watch sandbox, so the test handler can play its transcript; a real
  handler's sandbox is unchanged.

## Decided in M5f's review

Fixes for the M5f code review, and `rebuild-on-contents-change` on a mount type
built. Items marked **(for Callum)** are ones you may want to look at.

### `rebuild-on-contents-change` on a mount type

- **A store setting is a store the build step reaches**: each setting whose value
  is a `store://` path (a list's items too) is recorded as used and merged into
  the step's stores, so its identity is always in the key, and its fingerprint
  unless the mount gives `rebuild-on-contents-change=false`. One flag covers
  every store setting of the mount. At launch nothing is keyed.
- **(for Callum) A kept store in a build mount type's setting now fails the plan**
  (`kept-store-in-build`), as any build mount of one does: it follows from making
  it a store the step reaches (plan/mount-type-plan-error-kept-store-in-build).
  Before, a kept store's path reached the handler unchecked.

### Editors at launch

- **The store check runs on the target as resolved**: a target known only when
  reached is evaluated, resolved through the schemes visible there (as the core
  `EDIT`'s is), then checked with the core `EDIT`'s own `storePlace`, which
  standardizes `..` before comparing, so `${store.x}/../../escaped` is refused
  and `${store.x}/sub/../file` is allowed. A default target, a path in the app
  the editor places elsewhere, isn't checked.

### Set-aside paths and a launch mount's target

- **A trailing `/` counts as an empty last part** and is refused, with `.` and
  `..`, by one helper (`SetAsides.namesAPlace`) used at build and at launch.
- **(for Callum) Only a `target` setting is checked to be outside the app**, as
  the one setting wrappa knows the meaning of. At plan, one whose schema is
  `wrappa:wrapp-relative-path` is `launch-writes-app` (reusing EDIT's check id
  rather than a new one). At launch, one that's an absolute path is resolved
  (`..` standardized, links in the existing part followed) and refused inside
  the app bundle; one that isn't absolute (`store://…`, a Windows path of kind
  `text`) isn't checked, as it's outside the app or the type's to read. A known
  absolute target can't be checked at plan, as where the app will be isn't
  known then.
- **A target known only when reached is recorded in the plan** as the handling's
  `target-reached`, its expression, so the launcher can check it; planning.md
  documents it with the mount type entry's other fields.

### Ending what's alive at build

- **One order for everything alive** (`AliveOrder`, a process-wide counter):
  a started process takes its place as it's added to the table, a mount as it's
  placed (a step's own) or kept (a `MOUNT`'s). `endAlive` then repeatedly ends
  the newest of the two, for a stage's end, an end body's end, a failed step, a
  cancelled build and a finished one alike; with no stage it takes a step's own
  mounts too, then lets every lock go. A typed mount is newer than the mounts
  its steps needed, so it's removed first and removes them itself, as before.
- **The failure path has no fixture of its own**: a failed build's tree is
  thrown away, so the order can't be seen in it; it runs the same `endAlive` as
  the stage's end, which the fixture covers.
- **The cancelled set-aside test observes through a second mount type**: an
  `observer` type placed before `swap` on the same `RUN` is removed after it,
  and its remove step reports (in the `output` events) whether the original is
  back. A fixture can't cancel a build, so it's a Swift test.

### What a launch sets aside, after a crash

- **The journal is a folder of records, `<key>/set-asides/<uuid>.json`**, one
  file each, rather than one file: two launches of a store without
  `--exclusive` can run at once, and one file each needs no lock to write.
  Each is written under a hidden name and renamed, so a crash never leaves half
  of one: `{"format": "wrappa-set-aside/1", "original", "aside", "session"}`.
- **(for Callum) A record is put back only once its launch isn't running**: it
  names the launch's session folder, and is skipped while that folder's
  `session.lock` is held. Without this, a second launch of a store without
  `--exclusive` would put the first's set-aside back under its running mount.
- **Recovery is only for the stores the launch opens**, after their locks are
  taken, before the first step (`recoverSetAsides`); a store no launch reads
  again keeps its record until one does. A record whose sibling is gone (put
  back, and the record not yet cleared) is just cleared. One naming a path
  outside its store's `contents/`, or a sibling not named as wrappa names one,
  is left and logged, as the file is the store's and can't be trusted blindly.
- **A put-back that fails keeps its record**, for the next launch to try.
- **`StoreLocation.setAsidesFolder` is `package`**, not public: a caller's own
  launcher (`WrappaRuntime`) doesn't run mount types, so it has no records to
  recover.

### A build's watch and its needs (finding 6)

- **Checked as the watch is armed, synchronously, before its process starts**:
  the handler against its planned checksum (`Builder.checkUnchanged`), each
  `fs-access` `path` with a `checksum` (`FileChecksum.verify`), each `program`
  resolved with the build's access and search path (`ProgramResolver`), its
  `allowed` paths and links added to the sandbox and `stepSearchPath` used for
  the watch's `PATH`. `BusWatching` now carries the build's `access` and
  `searchPath` for this.
- **One that fails is never started and fails what armed its signal**, as a
  watch that can't start does (finding 8's rules), with "its handler couldn't
  start: …". Documented as a clarification in extension-protocol.md
  § "Watching".
- **Launch is untouched**: a launch's handlers are unsandboxed and use the
  app's checked copy, so neither the sandbox nor `--checksum` apply there.

### `unwatch` after `watch` (finding 7)

- **`HandlerProcess.send` tells `assigned` the id once the line is written in
  full**, from the writer queue's completion, rather than before it's
  enqueued; never for a line that wasn't written (the watch then fails
  anyway). `HandlerWatch` already sent a pending `unwatch` from `assigned`, so
  an early disarm now waits for the `watch`'s bytes; nothing is queued twice.
- **The test is deterministic**: it checks, from `assigned`, that the request
  is marked written (or already answered). The old order fails it every time.

### What a failed watch fails (finding 8)

- **"Still running" is judged by step number**: at build the bus records
  `stepRunning` (set at `stepStarted`, cleared at `stepFinished` or when
  nothing's running); a watch remembers the step that armed it (its owner's,
  for a `RUN`, else the step running as it's armed). If that step is still
  the one running, the failure is attributed to it as before; otherwise it's
  `ofTheBuild` and the build's error names no step (`step: null`).
- **At launch it ends the step as `--fail-when` would**: a `RUN` (plain or a
  runner's) via `endRunningStep`, a `START` waiting for `--ready-when` by
  cancelling its wait; the step then throws its failure, which `TRY` catches.
  Otherwise `failLaunch`, as before.
- **(for Callum) A `START`'s `--monitor-process` watch failing after the
  `START` returned fails the build or launch**, not the step running then,
  even inside a `TRY` around that step: it didn't arm it.

## Decided in M5f's second review

Fixes for the second review of M5f's review fix. Items marked **(for Callum)**
are ones you may want to look at.

### A store's `contents/` set aside (finding 1)

- **At launch, a folder its needs let it write is refused itself**: only a
  strict descendant of a `stores` need's `contents/` may be set aside, with
  "asked to set aside …, which is a folder its needs let it write, not
  something in one". Compared on real paths, so `…/contents/../contents` is
  refused too.
- **(for Callum) Nothing changes at build**: a build's `writes` root is the
  type's own target, which setting aside is the point of, and a build keeps
  no journal, so nothing can be stranded; refusing it would break every
  build use.
- **Recovery accepts an `original` equal to the store's `contents/`**: the
  `inStore` check now compares the original's full real path (its parent's
  real path plus its last part), so an older launch's record naming
  `contents/` is put back.

### Concurrent recovery (finding 2)

- **(for Callum) A claim is a rename to `<id>.claimed-<pid>-<sec>-<usec>.json`**:
  the claimant is the recovering process, named by its pid and its start
  time from `sysctl(KERN_PROC_PID)`, rather than its session's
  `session.lock`. A store may be shared by key between apps whose session
  folders are in different places, so a session can't be named in a file
  name; pid plus start time is self-contained, and isn't fooled by a reused
  pid. A claim whose process isn't running, or started at another time, is
  claimed again by the same rename.
- **The session check comes before the claim**: an unclaimed record whose
  launch is still running is skipped without being renamed, so that
  launch's own put-back always finds `<id>.json` to clear. A session that
  isn't running never runs again, so checking first leaves no gap.
- **After claiming, the record is read again and its aside checked again**;
  gone, it was put back by whoever held it, and the record is just
  cleared. One that can't be read, is out of its store, or fails to put
  back is renamed back to `<id>.json` (unclaimed), for a later launch.
- **The stress test jitters each recoverer's start** (a random sleep up to
  300 µs) and runs 200 rounds of 2 to 4 at once. Without jitter it found no
  loss in 400 rounds against the old code; with it, 2 losses in 400. With
  claims, 1500 rounds showed none. 200 rounds catches the old race about
  two times in three, so it can pass against the old code by luck.

### `unwatch` after an ended watch (finding 3)

- **`!watchEnded` added to `assigned`'s guard**, with its decision split
  into `unwatchesOnAssignment(_:)` and the end into `watchHasEnded()`,
  internal, so a test drives the exact order (disarm, watch answered, id
  given) without timing. extension-protocol.md § "Watching" now also says
  that `unwatch` is never sent once the `watch` is answered (clarified).

### Removing across a device (finding 4)

- **`OneDeviceRemoval` replaces `FileManager.removeItem`** in every
  put-back (build, launch and recovery): it first walks the whole tree with
  `lstat` (links not followed) and refuses before removing anything if any
  entry's `st_dev` differs from the folder holding the path; then it removes
  with `unlink`/`rmdir`, refusing again at any entry found on another
  device.
- **Such a record is kept, with a `warning: ` line** naming the original,
  where it's still set aside, and the mount point found. At build or launch
  end (not recovery) it's reported as a put-back failure, as before.
- **The device lookup is injectable** (`OneDeviceRemoval.Device`), and the
  tests use it to put one subfolder on a fake device. The only real device
  read is `firstOnAnotherDevice(in: "/dev")`, which only `lstat`s.
- **Documented in extension-protocol.md** (putting back never crosses onto
  another volume) and in **extension-points.md § "REGISTER MOUNT-TYPE"**
  (recovery runs none of the type's `remove` steps, so what they'd have
  saved from the crashed launch is lost).

### A build watch's access (finding 5)

- **`BusWatching.access` is a `Result`**, built from `Result { try stepAccess() }`.
  The watch takes `.get()` among its other checks as it's armed, so the
  error fails what armed it, as other start failures do.
- **(for Callum) The test drives `SignalBus.watchProbe` directly** with a
  failing access: `stepAccess()` can't throw today (`planningRequest` has
  no throwing path), so no build can show it. The test can't fail
  against the old code. It wouldn't compile, because the type changed.

### A cancelled launch `RUN` (finding 6)

- **The cancelled path clears `signals.watchFailures[step]`.** The test runs
  `runCommand` directly, then on the actor, in one go, fails a watch for
  the step and cancels its task, so the cancelled path is the one taken.
  It fails without the fix.

### No fixture for a running launch's record (finding 7)

- Nothing done, as ruled.

## Decided in M5g

Items marked **(Callum?)** are ones Callum may want to look at.

### The kit

- **Every extension point has a kit protocol**: `WrappaTool` (`run(_ tool: ToolContext) -> JSONValue`), `WrappaWatchable` (`watch(_ watching: Watching)`, `Watching.trigger(_:)`), `WrappaMountType` (`place`/`remove`, `usableIn` defaulting to build and launch, `replacesTarget` false, `writes` []), `WrappaEditor` (`body(_:editing:)`), `WrappaUnpacker` (`static matches(_:name:)`, `body(_:unpacking:)`), `WrappaPathScheme` (`resolve(_:use:context:) -> PathResolution` of `.notMine`, `.path`, `.download`; `download(_:into:_:)`), `WrappaCommandRunner` (`resolve(_:context:) -> CommandResolution` of `.notMine`, `.rewrite`, `.handle`; `body(_:running:)`; `stop(_:pid:)`). One server (`HandlerServer`) answers all eight providers, in a program or in-process.
- **`WrappaHandler.main()` serves any single type**, replacing `WrappaInstruction.main()`; `WrappaHandlerProgram` lists several. A provider that registers no name (an unpacker, a command runner) is answered by the program's first type of that provider.
- **A use run as a process is marked `process: true` by the kit itself** when its body calls `step.process(ready:stop:)`, and `StepContext` gained `started`, `ready`, `belongsTo` and `setAside` for the work of such steps (their defaults throw "not offered" outside a kit work context).
- **A path scheme's `download` work sends its requests** (the context is a working one), and `resolve` answering `.download` records the download, answering its needs and every recorded instruction as calls.
- **A watch is answered only after its `unwatch`'s response is sent** (`didSend(responseTo:)`), so wrappa never reads a watch's end before the unwatch it asked for.
- **The `notYetSupported` hook is gone from `CoreStepContext`**: nothing wrappa's own instructions do is unbuilt any more.

### Tools

- **A tool is registered only at a file's top level, outside every block**; anywhere else is `wrong-context` (Frame narrowing, as the spec says "fails lint").
- **A module's tools are found by reading its file** (load, bind, scope check, the pre-pass asking each tool's signature), not by running its top level as a build would. Tools sit only at the top level, outside every block, so nothing a value decides can change which tools there are. cli.md's "Its top level is run, without a tree, to find its tools" is true in effect; left as written. **(Callum?)**
- **A tool's signature that declares `format`, `help` or `allow-path` is `reserved-option`**; a module PARAM named `allow-path` is refused as `checksum`, `format` and `help` are. modules/overview.md, instructions.md § "PARAM" and cli.md now name `allow-path` (clarified 2026-12-11). **(Callum?)**
- **New error code `tool-failed`**: a tool that fails, or gives back a value its `returns` doesn't take. What doesn't match the signature (unknown tool, unknown/missing/ill-kinded param, a wrong option or argument) is `invalid-request`, so the CLI exits 2 for it and 1 for `tool-failed`. Added to swift-api.md's table. **(Callum?)**
- **`runTool` comes in two forms**: `arguments:`/`options:` as `BuildRequest.InputValue`s (options a dictionary), and `commandLine:currentFolder:`, the words after the tool parsed by its signature as `wrappa module` parses them. swift-api.md's example changed from `arguments: [appURL]` to `[.hostRelativePath(appURL)]`.
- **A tool runs as an unsandboxed `HandlerProcess`**, `HOME` the account's home, a temporary folder of its own, and no time limit (a person runs it on purpose, and it may take as long as it takes).
- **`wrappa module` parses its own words before the tool's name**: `--allow-path` (also `=` form; `*` for any) only there; `--<param>=<value>` there, as text, read by the param's kind by the library; `--format` and `--help` anywhere after the module. `wrappa module --help` prints the command's own help; `wrappa module <m> <tool> --help` prints `ModuleTool.help`.

### In-process handlers

- **Only `signature`, `describe`, `match` and `resolve` are answered in-process**, and only by a type that serves the request's provider and name and has a revision equal to the program's `hello` revision. The program is always started (or an idle one reused) to read that revision, through a new `HandlerPool.revision(of:sandbox:)`. A type with no revision is never used.
- **An in-process answer can send no requests of its own** (asking actions never do); one that tried would fail as `handler-failed`.
- **What an in-process answer declares is checked as a program's is**: it comes back through the same `HandlerHost.ask` path, so the planner's checks against `access` apply unchanged.
- **The in-process test writes to `Resources/notes.txt`, made by a `RUN mkdir`**: the spec-first case wrote `Contents/notes.txt`, which `codesign` refuses as unsealed content in the bundle's root. The case's intent (execute goes to the program) is unchanged.

### The sweep

- **An option nothing takes is `unknown-option`**: in a build, one `RUN` or `START` doesn't have when no command runner runs the command; in a launch, likewise, and an `EDIT`'s no editor takes. Was `not-yet-supported` naming M3.
- **A module-qualified read of a namespace no module declares** (`${m::param.x}`, `${m::handler.x}`, `${m::error.x}`, `${m::platform.arch}`) is `undeclared-name`; `${m::signal.<name>.<field>}` is now read as the spec's table says. Was `not-yet-supported` naming M3.
- **A use of an instruction nothing registers** is `undeclared-name`, but one through a module that couldn't be read adds nothing, as its `USE` was reported.
- **A value known only when reached in a build's step, `IF` condition or `FOR` list is `known-when-reached`**, not `not-yet-supported`.
- **`USE` with a path worked out from a value is `not-written-out`**; cli.md's row says so (clarified 2026-12-11).
- **An `EDIT`'s `any-path` target is resolved through the registered path schemes** like any instruction's `any-path` argument (`wine://C:\…`), as paths.md says. What's still left with a scheme after resolving (`stage://`, `store://`, a URL) is `wrong-kind` in a build. An `ADD` source in an unregistered scheme is `undeclared-name` (the planner reports it first anyway).
- **Keywords no longer carry a `milestone`**. The fallbacks that named one now say "isn't planned by this version of wrappa"; they're unreachable as far as the tests show.
- **Named for M6, with the wine module that first needs them** (still `not-yet-supported`): a `PARAM` of a handle's kind, `RETURN` of a node other than `STORE` (in a build and a launch), and `REGISTER KIND` with `--kind=<module>::<kind>`. `REGISTER KIND` isn't planned at all yet (no kinds registry), so it isn't small enough to pick up here. All three are specced v1 features. **(Callum?)**

## Decided in M5g's review

Items marked **(Callum?)** are ones Callum may want to look at.

### In-process handlers

- **A kit program's `hello` lists what it serves, as `serves`**: each `{"provider", "name"?, "type"}`, `type` the type's `String(reflecting:)`. `name` is left out for a provider with no names (unpacker, editor, command runner) and for a type served alone by `X.main()`, which answers whatever name it's registered under; an entry with no name matches every name of its provider. Of a nameless provider, only the program's first type answers, so only it is listed. extension-protocol.md § "The handshake" and swift-api.md § "In-process handlers" say so (clarified 2026-12-11).
- **An in-process type answers only when its revision is the program's AND the program lists its identity for the request's provider and name**. A program that lists none (one not built on the kit) is never answered for in-process. The kit fills `serves` in, so no kit program needs changing.
- **`HandlerMessage.Hello.reply` gained `serves: [Served] = []`**, a public kit API change (a third associated value; constructing without it still compiles, matching on it needs three). `HandlerMessage.Served` is public, with `identity(of:)` and `serves(_:provider:name:)`. **(Callum?)**
- **`HandlerPool.revision(of:)` became `hello(of:)`**, giving the revision and `serves`.
- **The test handler's MARK now writes `marked by <process name>`**, so `executeIsSentToTheProgram` sees `marked by kit` (the program's link name) and would see the test runner's name if `execute` ran in-process. The kit doesn't let a test-only type share another's identity (identity is the Swift type name), so this is the "another way".

### Tools and `wrappa module`

- **A tool's paths are made absolute at any depth**: through `items` and `properties` (and an object schema's `additionalProperties`), not only a value whose own schema is a path. extension-protocol.md § "Tools" and cli.md § "wrappa module" say so (clarified 2026-12-11).
- **A module param given a value of the wrong kind is one `wrong-kind` problem, naming `PARAM`** (the caller's, `invalid-request`, exit 2), no longer also "the module declares no PARAM". `readGiven` takes a `keyword:`, `INPUT` by default.
- **A problem in the module's own `PARAM` line (a default of the wrong kind) is the module's**: it fails listing and running alike with `problems` (exit 1), whatever the caller gave. Before, it was lumped with the caller's and only seen when running.
- **`--<param>` bare before the tool's name is `true`**: the CLI passes it as the JSON value `true`, and the library reads it by the param's kind, so a param of another kind given bare is `wrong-kind` naming `PARAM` (exit 2) rather than a CLI-side "needs a value". `any` takes it as `true`, as `USE` does.
- **`.core(name)` fails `unknown-module`**, with "a module's file is written ./<name>" when the name has a `/` or ends `.wrappfile`, as `USE`'s check does. cli.md's `unknown-module` row and § "wrappa module" say so (clarified 2026-12-11). The CLI prints the message, not the check id, so its tests check the message.
- **Tool names are case-insensitive**: declared as `tool.<lower-cased name>`, so `other` and `OTHER` are `declared-twice`; `runTool` and the CLI's `--help` find a tool in any case. The handler is still sent the name as its `REGISTER` writes it. extension-points.md § "REGISTER TOOL" gives the example (clarified 2026-12-11).
- **The kit refuses `run` outside the `tool` phase** ("<name> isn't asked run in <phase>"). `ToolServer` moved to `Kit/ToolServer.swift` to keep `ProviderServers.swift` under SwiftLint's file length.
- **"REGISTER TOOL's its name is written out" fixed in both places it came from**: `HandlerSignatures.swift` (MOUNT-TYPE, WATCHABLE, TOOL) and `CodeSignatures.swift` (INSTRUCTION) now say "REGISTER X's name / handler's path is written out". No test pins the message.

### The sweep's tests

- **`unknown-option` with no runner at all**: `lint/runner-lint-option-with-no-runner` (build `RUN`, build `START`, launch `RUN`).
- **`undeclared-name` for a module's param read through its name**: `lint/modules-error-param-read-through-name`, with a real module whose `CONST` is read through its name beside it.
- **A build's `EDIT` through a registered scheme**: `plan/scheme-plan-build-edit-resolved` (`cfg://a.ini` → `Resources/a.ini`) and `plan/scheme-plan-error-build-edit-stage` (`stage://…` is `wrong-kind`).
- **`known-when-reached` for a build's `IF` and `FOR`**: `lint/flow-error-build-if-for-known-when-reached`, reading `${process.server.pid}`. **(Callum?)** This is the user-visible requirement, but it's reported by `Scope` (a process's fields can't be read by a build's step), which predates the sweep. The `.reached` arms the sweep renamed in `Planning+Control.swift` (IF, FOR) and `Planning+Values.swift` (a step's value) look unreachable today: in a build's main flow, `Scope` gives `.reached` only with `reachedAllowed`, `heard` or `stateReads` set, which are set only for an `ON` body (compiled separately, where `FOR` is `wrong-context`) and a watcher's arguments. So they're defensive, with no test that reaches them; I didn't add an artificial unit test (setting `inLaunch` on a build's planning) to force them.

### Test runs (hdiutil avoided)

- Root: `InProcessHandlerTests`, `HandlerMessageTests`, `ModuleToolTests`, `HandlerFixtureTests` (all of `handlers/`), `LintFixtureTests`, `PlanFixtureTests`, `LintPlanningTests`, `PackageTests`, `LauncherResourceTests`, `WrappaExtensionKitTests`, `WrappaPlannerTests` and the handler-related suites: all pass. No full `swift test`, `Scripts/check` or unpacker/download fixtures.
- CLI (from a copy in a folder named `wrappa`): `ModuleCommandTests`, `CommandTests`, `FmtTests`, `HashTests` pass. `EndToEndTests` and `InterruptTests` not run.
- Both lints clean.
