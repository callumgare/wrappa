# Plan: M4, launching

Date: 2026-12-10. Status: implemented 2026-12-10 (autonomous run; see `.local/autonomous-run-log.md`).
D1 and the four "For Callum" questions were decided by Callum; every other D
and G recommendation was adopted as written, and the G rulings were written
into the spec before the fixtures. Each part's own choices are in its
"Decided in M4a"–"Decided in M4e" sections at the end.

Milestone M4 of [the implementation strategy](2026-12-04-implementation-strategy.md):
"The block form of `LAUNCH` run, the launcher's runtime (app-runtime.md
§ "Launching": loading and error windows, quitting, logs, Dock and App Nap),
stores and locks at launch, `APP --executable`, the public `WrappaRuntime`".
It's split into M4a–M4e, which work the way M3's parts did: spec gaps
settled first, then a fixture pass (a separate agent, writing from the spec),
then the code, then a review against the spec, then fixes.

## Goal

When someone opens an app wrappa built, it does everything app-runtime.md
says:

- It shows a loading window until a window of the launch appears.
- It hands that window the front if the app is still in front.
- If the launch ends before any window appeared, it shows an error window.
- It quits cleanly: from the Dock menu, with ⌘Q while the launcher is in
  front, or on SIGTERM, SIGINT or SIGHUP.
- It keeps a log and keeps App Nap off.
- It makes, checks and locks the stores its launch reads.
- It runs a `LAUNCH` block's steps: control flow, states, processes,
  signals, `ON` and `EDIT` in a store.

**Done when** (the strategy's row): the `launch/` fixtures and the store
fixtures at launch pass. Also:

- a built app opens by hand in a Screen Slots login, and the GUI checks
  below pass there;
- this plan is moved to `docs/historical-plans/`;
- the docs are current, and every gap below is settled in the spec.

## What exists, and what M4 adds

| Exists (M1–M3) | M4 adds |
| --- | --- |
| `wrappa-launcher` (about 300 lines). It reads `launch.json`, refuses another format's major, and starts one program in `Contents/` with its arguments, given as `{"value": …}` only. It passes a quitting signal on, `waitpid`s, and exits with the program's status (0 after a quit, 128+n for a signal). It refuses `steps` and `{"expression": …}` arguments as "comes with M4", and has `--revision` | All of app-runtime.md § "Launching": an `NSApplication`, windows, the log, App Nap, the Dock, stores, blocks |
| The planner plans a `LAUNCH` block (`Flow/Planning+LaunchBlock.swift`, `+LaunchSteps.swift`): `IF`, `TRY`, `FOR`, `WHILE`, `REPEAT`, `BREAK`, `CONST`, `STATE`, `SET` and `RUN`, with tagged values and `states` taken from the build's end. Plan and lint fixtures cover these (`flow-launch-*`, `launch-*`) | Planning `START`, `STOP`, `WAIT`, `EDIT`, `ON`, `SIGNAL`, `TRIGGER` and `MOUNT`/`UNMOUNT` in a launch. Today these say "planned from M3" (`not-yet-supported`) |
| `LAUNCH <program>`: a program path worked out at launch is refused as "comes with M4" | Resolved by G3 |
| The plan's `stores`, with the stores a launch reads (`plan/store-plan-keep-read-by-launch`) | `stores[].launch` (G1); the launcher making, checking and locking them |
| `WrappaRuntime`: `StoreLocation` (by declaration, or `(app:named:)` from `launch.json`), `prepare()`/`complete()`, `StoreLock.tryTake`/`take(…wait:onWaiting:)`, `LockHolder.app`, the index, `store.json`, package `Roots`. Tests: `StoreLocationTests`, `StoreLockTests`, `StoreRemovalTests` | A launch's session stores (`$TMPDIR/<app id>/sessions/…`, which the code doesn't have yet: it puts every session store under `wrappa/`). The launcher as its first user. A test that swift-api.md's example compiles |
| **`APP --executable` is done.** It was pulled forward in M3d: the plan, `launch: null`, the stores it records, `program-missing`, `launch-and-executable`, and `build/store-app-executable-records-stores` | Nothing new to build. One check: a caller's launcher finds a module's store by name (`wine::prefix-data`) through `(app:named:)` (G14) |
| `ReachedValues`, the tagged-expression evaluator. It's in `Sources/Wrappa/Signals/` and imports `WrappaPlanner` for `Operators`, `Evaluator.text` and `Problem`. M3's D10 put it in `WrappaExecutor`, but it landed in `Wrappa` | Moved below both the planner and the launcher (D2). It also gains `{"object": …}`, which it doesn't evaluate today |
| `SignalBus` (in `Wrappa`, imports the planner), watcher probes (`WrappaExecutor/Signals`), `WindowList.owners()` | A bus the launcher can link (D4) |
| `ProgramRunner` and `Container` (sandboxed: `sandbox-exec` and `sandbox_check`) | Running programs unsandboxed, with best-effort containment (D5) |
| Tests: `LauncherTests` (a `FakeApp` around the **bundled** launcher), `LauncherResourceTests` (revision, `otool -L`), `BoundaryTests`, and `build/` cases' `run`, which runs the launcher with `HOME` set and reads a marker | The `launch/` fixture area and its runner (D7), and headless mode (D6) |

Left for later:

- **M5:** code instructions in a launch (executable handlers, their
  `execute` at launch, and `stores` needs), and module mount types at
  launch. M4 plans these as `not-yet-supported`, as M3 did for
  runner-owned options.
- **M6:** core modules' launch code compiled into the launcher, the
  wine-specific window filter (see the risks), and `ROSETTA::REQUIRE` at
  launch.
- **Not decided in the spec, so not built:**
  - following a launch's signals from outside;
  - a guard against a launch looping for ever;
  - a dialog for a launch waiting on a lock (an idea in
    implementation-notes.md);
  - launch hooks.

## The parts

Dependency order: M4a → M4b and M4c (in parallel) → M4d → M4e. Sizes are
rough and relative.

### M4a: The launcher's core, headless (M)

**What it delivers**

- **New targets** (D2, D3): `WrappaValues` and `WrappaLaunch`. The
  `wrappa-launcher` executable shrinks to `main.swift` and the AppKit UI.
- **Reading the launch.** `LaunchDocument` is a `Decodable` model of
  `launch.json`'s `format`, `launch`, `stores` and `app`. It's written
  apart from the planner's `Plan` decoding, which the launcher can't link,
  and a test keeps the two in step (D3).
- **One-program launch, completed.**
  - Arguments are tagged values worked out at launch: a `${platform.…}`,
    and a state at its build-end value (G3).
  - Before the program starts, the launcher checks that the program is on
    this Mac and can be run.
- **`${platform.arch}` and `${platform.macos}` at launch**, read from the
  Mac the app is opened on (G15).
- **Quitting.** Quitting signals go through dispatch sources on the main
  queue.
  - In GUI mode, the quit Apple event, the Dock menu's Quit and ⌘Q (a main
    menu built in code) reach `applicationShouldTerminate`, which returns
    `.terminateLater`.
  - The launch's processes are found (D5) and sent the signal. 10 s later,
    whatever is left gets SIGKILL (G9).
  - The launcher exits 0 once they've ended.
- **Exit status** (G8).
- **Logs** (G6): `~/Library/Logs/wrappa/<bundle id>/launch-<time>.log`.
  - It holds the launcher's own lines (prefixed) and the programs' output,
    as is.
  - Only the newest 10 are kept, pruned when a launch starts.
  - The program's stdout and stderr are piped into the log. They are no
    longer inherited from the launcher, which has none worth keeping when
    LaunchServices starts it.
- **App Nap**: `ProcessInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, …)`
  is held for the launcher's whole life.
- **The `LaunchUI` seam** (D6). The launch core calls it; it never calls
  AppKit itself.
- **Headless mode**: `--headless`, and `--record-ui=<file>` to record what
  the UI would have shown. Every test and fixture runs the launcher this
  way. Without `--headless`, the launcher is an `NSApplication` (the
  windows themselves come in M4b).
- **Containment, best effort** (D5): `LaunchProcesses` in
  `WrappaExecutor/Containment/`, used to quit.
- **The planner**: a `LAUNCH` program path known only when reached becomes
  `known-when-reached` (G3), no longer `not-yet-supported`.

**Spec it implements**

- app-runtime.md § "Launching" (steps 2, 3, 5, 6; **Logs**; App Nap)
- instructions.md § "LAUNCH" (the one-program form)
- planning.md § "Its schema" (`launch`, a value, the expression table)
- execution-model.md § "When a value is known" (`${platform.…}` at launch)
- isolation.md § "At launch"

**Targets and types**

- `WrappaValues`:
  - `TaggedValues.evaluate(_:at:resolve:)`, moved from `ReachedValues`,
    with `{"object": …}` added;
  - `Operators` and text conversion, moved from `WrappaPlanner/Values/Evaluator.swift`;
  - `ValueProblem { check, message, at: PlanLocation }`. `WrappaPlanner`
    maps it to its `Problem`.
- `WrappaLaunch`:
  - `LaunchDocument`;
  - `LaunchSession`, an actor that owns one launch from start to end;
  - `LaunchUI`, a protocol;
  - `LaunchLog`;
  - `LaunchOutcome { exitStatus, failure: LaunchFailure? }`;
  - `LaunchFailure { message, step: PlanLocation?, exitCode: Int32? }`, the
    same fields `${error.…}` reads (G10);
  - `LaunchRoots` (D8).
- `WrappaExecutor/Containment/LaunchProcesses`:
  - membership tests, best first: the responsible pid, the
    `WRAPPA_LAUNCH` environment variable, an inherited marker descriptor,
    the session, the parent chain;
  - `CWrappaSystem` gains `KERN_PROCARGS2` and `PROC_PIDLISTFDS` helpers
    if `libproc` lacks them;
  - the responsible pid is found through `dlsym` (D1).
- `wrappa-launcher`:
  - `main.swift` parses `--revision`, `--headless` and `--record-ui`, then
    either runs `NSApplication` with an `AppDelegate`, or runs
    `dispatchMain()` with `RecordingUI`;
  - `AppKitUI` comes in M4b.

Data between targets:

- `LaunchDocument` and `Roots` go into `LaunchSession`.
- `LaunchSession` emits UI requests (`showLoading`, `launchWindowAppeared(pid)`,
  `showError(LaunchFailure, log: URL)`, `finished(LaunchOutcome)`) and
  receives `quit()`, `reopen()` and `becameActive()`.
- `LaunchProcesses` hands `LaunchSession` sets of pids.

**Fixtures**

- **The new `launch/<case>/` area** (D7), with its runner. Cases:
  - a program in the app, and one on the Mac (absolute);
  - a missing program, and one that isn't executable: an error is
    recorded, and the exit status is 1;
  - a format of another major;
  - an argument that reads `${platform.arch}`;
  - exit statuses: 0, 7, and killed by a signal;
  - a quit by SIGTERM, SIGINT or SIGHUP (the helper's `--on-term` file;
    the launcher exits 0);
  - a program that ignores SIGTERM is killed after the wait (run with a
    short `quit-grace`, D7);
  - a grandchild that daemonizes is quit too, found by the environment
    marker;
  - the log is written and holds the program's output; 11 earlier logs
    become 10;
  - `launch-json-errors`: `launch: null` (an `APP --executable` app whose
    launcher was run anyway).
- **`plan/` and `lint/`**:
  - `LAUNCH ${state.x}/tool` and `LAUNCH ${platform.arch}`: the program
    must be known when planned (`known-when-reached`);
  - an argument reading `${platform.arch}` is tagged as an expression.
- **The existing `LauncherTests` and `build/` `run` cases** move to
  `--headless`, and run the debug-built launcher (D7).

**Done when**: the `launch/` program cases pass headless; the launcher still
links only `/System` and `/usr/lib`; and the boundary tests (below) pass.

### M4b: Windows, the Dock and activation (M)

**What it delivers**

- **`LaunchWindows`**, in `WrappaExecutor/Signals/`, extended from
  `WindowList`.
  - It polls `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements])`
    every 100 ms, from no later than the first spawn until the first
    window is found.
  - It keeps windows on layer 0 only, whose owner is the launch's
    (`LaunchProcesses`).
  - It sits behind a `WindowSource` protocol, so it can be tested with a
    fake list.
- **`AppKitUI`**, in the launcher:
  - **The loading window** is shown at once: the app's icon and name, an
    indeterminate spinner and a Quit button. Closing it quits (G5).
  - **On the first window**: the loading window closes, then
    `NSRunningApplication(processIdentifier:)?.activate(from: .current, options: [])`
    runs if `NSApp.isActive`. Otherwise it does nothing; macOS refuses,
    rightly.
  - **The error window** is an `NSAlert`: what failed, and the buttons
    Show Log (reveals the file in Finder) and Quit. It's shown in the
    loading window's place when the launch ends before any window, and the
    launcher exits once it's dismissed (G4, G5).
  - **Reopen and becoming active** (`applicationShouldHandleReopen`,
    `applicationDidBecomeActive`) hand the front back to the newest
    process of the launch that has a window on screen (G12).
  - **The main menu**: the app menu, with About, Hide, Hide Others and
    Quit (⌘Q).

**Spec it implements**: app-runtime.md § "Launching", steps 1 and 4,
**The Dock**, and the error window in step 4.

**Fixtures and tests**

- **Unit tests in `WrappaLaunchTests`, with a fake `WindowSource` and a
  recording `LaunchUI`:**
  - The first matching window closes the loading window and asks to
    activate its owner.
  - A window of a process outside the launch is ignored.
  - A non-zero layer is ignored.
  - A program that ends before a window gets `showError`.
  - One that ends after a window gets no error, only the log.
  - Reopen goes to the newest owner with a window.
- **`launch/` headless cases**: a program that exits before any window is
  recorded as `loading-shown` then `error-shown`. Headless mode never sees
  a window, so a case can only show the before-a-window path.
- **`LaunchProcesses`**: real processes through the test helper:
  - a child;
  - a `daemonize` grandchild with its environment kept (found by the
    marker);
  - one that clears its environment as well (missed headless, and the
    test says so);
  - the parent chain;
  - the responsible pid tested only for "missing, or not ours, gives
    nothing" (D1).
- **By hand in Screen Slots** (the GUI checks, below), with
  `Scripts/check-launcher-gui`: a zsh script run inside a slot that builds
  small test apps from `Tests/LauncherGUI/` and drives them (D9).

**Must handle (from M4a's review, 2026-12-10)**

- **The launcher's own helpers aren't the launch's.** With the
  responsible-pid lookup trusted, every process the launcher is
  responsible for counts. Once M4b adds `NSApplication`, AppKit's XPC
  services started for the launcher (ViewBridge, panels) would count, so
  the launch never ends and a quit signals them. M4b must exclude the
  launcher's own helpers (e.g. only count responsible-pid processes that
  are descendants of, or share a session with, a started program, or
  exclude XPC services by path) and check it in a Screen Slots launch.

**Done when**: the unit tests pass, and the GUI checks pass in a slot,
recorded in the run log.

### M4c: Stores and locks at launch, and `WrappaRuntime` finished (M)

**What it delivers**

- **The planner**:
  - `stores[].launch: true` on each store the launch reads (G1);
  - wrappa's own mount types in a launch fail the plan (a new check id,
    `mount-type-not-at-launch`);
  - a mount of a module's type is `not-yet-supported` until M5.
- **`WrappaRuntime`**:
  - A launch's session stores at `$TMPDIR/<app id>/sessions/<session>/stores/<key>/`.
    The package init's `session: String?` becomes
    `session: SessionOwner?` (`.build(id)`, `.launch(id)`).
  - `LaunchSessionFolder`: makes `$TMPDIR/<app id>/sessions/<id>/` and
    holds `flock` on its `session.lock` (close-on-exec). It also removes
    sibling sessions whose lock is free (G2).
- **The launcher, before the first step** (stores.md § "At launch"):
  - for each `launch: true` store, it runs `prepare()`, which checks
    `store.json`, makes the folders and the link, and adds the app to the
    index;
  - it takes the locks, all at once, in key order (key, then sharing),
    with `StoreLock.take(…, holder: .app(id), wait: nil)`. The first
    refusal is logged with its holder, and the wait never ends (stores.md);
  - then it runs `complete()`;
  - a store declared otherwise fails the launch, naming both declarations,
    before anything starts.
- **The locks are held until the launch ends**, and released before the
  launcher exits.
- **A launch's session stores are removed when it ends** (G2).
- **`wrapp-settings/`** is made at every launch, empty (G13).
- **`${store.<name>}`** resolves to the store's `contents/`, by
  `stores[].names` (G14).
- **The public `WrappaRuntime`**:
  - a test compiles swift-api.md § "WrappaRuntime"'s example verbatim,
    against the real API;
  - doc comments on every public symbol;
  - the check that `StoreLocation(app:named:)` finds a module's store by
    its namespaced name.

**Spec it implements**

- stores.md § "At launch", § "Where each lives" (a launch's session),
  § "How a lock is held" (a launch never times out; key order)
- app-runtime.md § "The person's files", § "Stores and locks"
- swift-api.md § "WrappaRuntime"
- planning.md § "Its schema" (`stores`)

**Fixtures**

- **`stores/` cases at launch** (`store-launch-*`). The runner builds the
  app, then runs its launcher headless with the case's `Roots`:
  - a kept store made at the first launch, and seeded by a block step;
  - a store found as it was left;
  - a store declared otherwise is refused, with the error naming both;
  - an exclusive store whose lock a helper holds (`hold-lock --for=2s`):
    the log names the holder, and the launch runs after the lock is freed;
  - two locks are taken in key order;
  - a session store is made, then gone after the launch;
  - an abandoned session is swept;
  - a store used only by the build isn't locked at launch (its lock stays
    free while the launch runs);
  - the index gains the app;
  - `wrapp-settings/` exists.
- **`plan/`**: `stores[].launch`. **`lint/`**: `MOUNT type=store` in a
  launch.
- **`WrappaRuntimeTests`**: the session paths for a build and for a launch;
  `LaunchSessionFolder`'s sweep; the swift-api.md example.

**Done when**: the `store-launch-*` cases pass, and swift-api.md's example
compiles.

### M4d: The block form, steps in order (L)

**What it delivers**

- **`LaunchInterpreter`**, in `WrappaLaunch`. It runs `launch.steps` from
  `launch.states`. Nodes are read from the plan's generic shape
  (`keyword`, `options`, `arguments`, `as`, `value`, `body`/`branches`,
  `condition`, `name`, `list`, `at`).
  - **Control flow**:
    - `IF`/`ELSE IF`/`ELSE`;
    - `FOR` over a list known when reached;
    - `WHILE`, `REPEAT … UNTIL` and `BREAK` (out of the innermost loop,
      through `TRY`);
    - `TRY … ELSE`, with `${error.step|exit-code|message}` (G10).
  - **Declarations**: `CONST`, `STATE` and `SET` at launch, checked
    against their schemas (`WrappaExtensionKit.Schema`).
  - **`RUN`**: its raw command quoted as syntax.md § "A raw command" says
    (`ShellWords`, in `WrappaCoreInstructions`), run by `/bin/sh -c` in
    `Contents/`.
    - It runs with the launcher's environment plus `WRAPPA_LAUNCH` (G7).
    - It's unsandboxed, through a new `LaunchStepContext: StepContext`
      (D5).
    - `--timeout` applies. The rest of what the command started is
      handled as G11 rules.
- **The programs check** (G16): before the first step, each program the
  steps reach unconditionally uses outside the app is looked for on this
  Mac. The others are looked for when reached.
- **A failed step fails the launch** (error window, or the log), unless
  it's in a `TRY`.
- **The loading window waits for the first window any step opens.**
- **Quitting ends the running step's processes**, and no later step runs.

**Spec it implements**

- instructions.md § "The block form", § "TRY", § "WHILE", § "REPEAT",
  § "BREAK", § "FOR", § "IF", § "SET", § "STATE", § "CONST"
- app-runtime.md § "Launching" (a launch of steps)
- execution-model.md § "What may be computed when"
- value-expressions.md (`error.…`, `platform.…`, `state.…` at launch)
- processes-and-mounts.md § "A `RUN`'s processes" (in a launch, best
  effort)

**Fixtures** (`launch/`, plus `build/` cases with `run` for the end-to-end
path from a Wrappfile)

- Steps run in order. A failure stops the launch, and the error names the
  step's line.
- `TRY`: `ELSE` reads `error.step` and `exit-code`. A `TRY` with no `ELSE`
  ignores the failure. `BREAK` in a `TRY` leaves the loop.
- `WHILE` with a counter state; `REPEAT … UNTIL` a file exists; `FOR` over
  a state's list.
- `IF platform.arch == "arm64"` picks a branch.
- A launch reads build-end states (`states`), then `SET`s its own.
- A program the first step uses that's missing from the Mac fails before
  anything runs. One inside an `IF` that isn't taken doesn't fail.
- The working folder is `Contents/`.
- `WRAPPA_LAUNCH` is in the environment.
- A quit during step 2 of 3: step 3 never runs, and the exit status is 0.
- The exit status after a failing step (G8).
- A `RUN` whose command exits while its child lives on (the stub
  launcher), as ruled in G11.

**Done when**: the block cases pass, including the existing
`build/flow-launch-block-recorded`, which gains a `run`.

**Must handle (from M4c's review, 2026-12-10)**

- **A `store://` path read at launch marks its store `launch: true`.**
  `Planning+StoreUses.swift` (around its `readByLaunch` handling) sets
  `readByLaunch` for `${store.…}` reads in a launch but not for a
  `store://` path written in a launch's step (a `RUN`'s word, an `EDIT`'s
  path). Nothing reads one at launch before M4d; once a block's steps run,
  such a store must be recorded `launch: true`, or it isn't made, checked
  or locked before the first step. Add a `plan/` case.

### M4e: Processes, signals, `ON` and `EDIT` at launch (L)

**What it delivers**

- **The planner, for the launch context**: `START`, `STOP`, `WAIT`,
  `EDIT`, `SIGNAL`, `ON` (with a body that may hold anything a launch
  runs except an `ON`), `TRIGGER`, `--monitor-process`, `--ready-when`,
  `--fail-when` and `--done-when`.
  - A `SIGNAL` declared outside the launch and named in it is recorded
    in the launch (G17).
  - `EDIT` of a path known when planned fails the plan (G18).
- **The launcher**:
  - **An alive table**: what's alive is known only as the launch runs. A
    `STOP` of a process that isn't alive does nothing. A `WAIT` fails as
    its process did.
  - **What's alive at the launch's end is stopped**, newest first.
  - **`${process.<name>.path|dir|name|stdout|stderr|output}`**: the output
    files live in the launch's session folder (G2), and the output also
    goes to the log.
  - **The signal bus at launch** (D4):
    - watchers are polled once a second, as in a build;
    - `PROCESS … --window` uses `LaunchWindows`;
    - `--when` and `--latest` work as in a build;
    - for one trigger, its `ON`s run in the order they're written;
    - `ON` bodies run beside the main steps (G19);
    - `ON STATE CHANGE` and `ON CONDITION` fire at a launch `SET`;
    - at the launch's end, a body that's running finishes, and waiting
      triggers are dropped (G20 for a quit);
    - triggers are logged.
  - **`EDIT` at launch** (`--ini`, `--plist`, M3b's editors) of a file in
    one of the launch's stores. A path outside them fails the step (G18).
  - **Windows**: the windows of started processes and of `ON` bodies'
    steps count for the loading window.

**Spec it implements**

- instructions.md § "START", § "STOP", § "WAIT", § "EDIT" (at launch),
  § "ON", § "TRIGGER", § "SIGNAL", and the block form's list
- processes-and-mounts.md § "In a `LAUNCH` block"
- states-and-signals.md § "Where `ON` can be written" (in a `LAUNCH`
  block), § "Arming a signal" (scope: the launch's end), § "Watching a
  process"
- stores.md § "At launch" (seeding a store with a step)

**Fixtures**

- **`launch/`**:
  - a started ticker runs beside the steps, `STOP` ends it, and one still
    alive at the end is stopped (`not-running`);
  - `WAIT` on a failing process fails the launch;
  - `ON LOG … MATCHES` with a `SET` that a later step reads (after
    `WAIT`);
  - `ON STATE CHANGE` reads the new value;
  - `ON SIGNAL` with `--when`;
  - `--monitor-process` with `${param.p.output}`;
  - `--done-when` ends a step and it succeeds;
  - `EDIT --ini` of `${store.saves}/x.ini` after a seeding `RUN`;
  - `EDIT` of a path outside the stores fails the step;
  - an `ON` body running when the launch ends finishes.
- **`plan/` and `lint/`**:
  - `START` and the rest in a launch, planned as nodes;
  - `EDIT Resources/x.ini` in a launch (`launch-writes-app`);
  - a top-level `SIGNAL` used in a launch is recorded (G17).

**Done when**: the process and signal cases pass, the strategy's "Done
when" holds, and the checklist below is complete.

**Must handle (from M4c's review, 2026-12-10)**

- **A `store://` path read at launch marks its store `launch: true`**, as
  M4d's note says, for what M4e adds: `START`'s command, `EDIT`'s path, a
  watcher's `FILE` path and the like written as `store://…` in a launch.

## Boundary rules

Checked by `Tests/PackageTests/BoundaryTests.swift` and
`LauncherResourceTests`. Each change below goes into those tests in the part
that makes it.

- **The launcher never depends on the parser or planner.** Its closure
  becomes:
  - `wrappa-launcher`;
  - `WrappaLaunch`;
  - `WrappaExecutor`;
  - `WrappaCoreInstructions`;
  - `WrappaExtensionKit`;
  - `WrappaValues`;
  - `WrappaRuntime`;
  - `CWrappaSystem`;
  - `WrappaLauncherRevision`.

  It still excludes `WrappaSyntax`, `WrappaPlanner` and `Wrappa`.
  `WrappaValues` depends on `WrappaExtensionKit` only (for `JSONValue`),
  never on `WrappaSyntax`. That's why `ValueProblem` carries its own
  `PlanLocation`, not the syntax tree's `SourceLocation`.
- **`WrappaRuntime` needs no AppKit, and no other target of the package.**
  This is unchanged (the existing test). A launch session's folder and
  lock stay in it, with no AppKit.
- **AppKit stays in the `wrappa-launcher` target.** A new test asserts that
  `WrappaLaunch`, `WrappaExecutor`, `WrappaValues` and `WrappaRuntime`
  import neither AppKit, Cocoa nor SwiftUI. `WrappaExecutor` already
  imports CoreGraphics (for `WindowList`), which is fine.
- **The launcher links only `/System` and `/usr/lib`.**
  - AppKit and CoreGraphics are in `/System`.
  - The responsible pid is found through `dlsym(RTLD_DEFAULT, …)` in
    `libquarantine`, which `libSystem` already loads, so nothing is
    linked for it.
  - `libarchive` (through `CWrappaSystem`) is `/usr/lib`.
  - The `otool -L` test runs on the bundled launcher, as today.
- **implementation-notes.md § "The package's layers"** says the launcher
  "links `WrappaExecutor` and core modules' instruction code only". It
  gains `WrappaLaunch` and `WrappaValues`. AGENTS.md's target table gains
  both.

## Decided, and cross-cutting recommendations

- **D1. The responsible pid: decided, Callum, 2026-12-10.**
  - The launcher uses `responsibility_get_pid_responsible_for_pid`
    (private SPI, found through `dlsym` in `libquarantine`) as its first
    test of whether a process or window is the launch's.
  - It falls back to the `WRAPPA_LAUNCH` environment variable
    (`KERN_PROCARGS2`), then the parent chain.
  - It degrades gracefully:
    - a missing symbol is skipped, with no error;
    - the SPI is trusted only when the launcher is responsible for
      itself, `responsible(getpid()) == getpid()`, which is so when
      LaunchServices opened it. Run from a terminal or a test, everything
      is the terminal's, so a match would mean nothing;
    - it's never needed for correctness, only for reach.
  - It identifies the launch, not a step: every process of the launch
    shares it. So it serves the window owner, quitting and the launch's
    end, but a `RUN`'s leftovers (G11) are found by the step's own marker
    (`WRAPPA_LAUNCH=<session>:<n>`), its session and its parent chain.
  - Recorded in implementation-notes.md § "The launcher's windows" as
    agreed.
- **D2. `WrappaValues`, a new internal target**, for what both the
  planner and the launcher compute.
  - It holds `JSONValue` operators, value-to-text conversion and the
    tagged-expression evaluator.
  - `WrappaPlanner`, `Wrappa` and `WrappaLaunch` depend on it.
  - The planner's own `Evaluator` keeps the planning-only parts (scopes,
    known when planned).
  - The existing check that both evaluators agree on the planner's
    expression cases now runs against `WrappaValues`.
  - It's not public. `WrappaExtensionKit` becomes a public product in M5,
    and operators aren't API.
- **D3. `WrappaLaunch`, a new internal target**, for the launch's logic
  with no AppKit.
  - It lets the interpreter, stores at launch and the window logic be
    tested in-process, with fakes, and without rebuilding the universal
    launcher.
  - It decodes `launch.json` itself (`LaunchDocument`).
  - A test decodes the `launch` of every `plan/` fixture with both
    `LaunchDocument` and the planner's `Plan` decoding, and compares them,
    so the two readers of one format can't drift.
- **D4. One signal bus.**
  - `SignalBus`'s core moves into `WrappaExecutor/Signals/`: armed
    watchers, the trigger queue, listeners in written order, `--latest`,
    `--when`, and the last read when a process ends.
  - Its listener bodies and its owners become plan-independent (a
    listener's body is a closure the caller gives).
  - The build's planner-typed adapter stays in `Wrappa`. The launch's is
    in `WrappaLaunch`.
  - The build's 50,000-trigger cascade guard stays the build's (G21).
  - If the extraction turns out larger than M4e can carry, the fallback is
    a launch-only bus that shares the probes, with a test running the same
    trigger sequences through both. It's recorded under "Decided" if
    taken.
- **D5. Running at launch, unsandboxed, contained as best it can be.**
  - `LaunchStepContext` implements `StepContext` for a launch's `RUN`,
    `START`, `STOP`, `WAIT` and `EDIT`. It reuses `SpawnedProcess` and
    output handling, but not `sandbox-exec` or `Container`.
  - Each process it starts gets `POSIX_SPAWN_SETSID`.
  - It gets `WRAPPA_LAUNCH=<session>:<n>` (G7).
  - It inherits one descriptor open on the session folder's `marker`
    file, without close-on-exec.
  - `LaunchProcesses` finds what's left by: the responsible pid (launch
    scope only, D1), then the environment variable, then the marker held
    open (`PROC_PIDLISTFDS`), then the session, then the parent chain.
  - Stopping is SIGTERM, then SIGKILL 10 s later, as a `STOP` is. Each is
    stopped first, then all are killed.
  - processes-and-mounts.md already says a fully detached process may be
    missed at launch.
- **D6. The `LaunchUI` seam and headless mode.**
  - `LaunchUI` is a protocol `LaunchSession` calls:
    - `showLoading()`;
    - `windowAppeared(owner:)`;
    - `showError(_:log:) async`, which returns when dismissed;
    - `finished(_:)`.
    The UI calls back `quit()`, `reopen()` and `becameActive()`.
  - `AppKitUI` implements it in the launcher, and `RecordingUI` (in
    `WrappaLaunch`) implements it for tests.
  - **`--headless`** runs the launch on `dispatchMain()` with no
    `NSApplication`, so no Dock icon or window ever reaches the screen of
    whoever runs the tests.
  - **`--record-ui=<file>`** appends one JSON line per UI call, such as
    `{"kind": "error-shown", "message": "…", "log": "…"}`. A headless
    error is dismissed at once.
  - LaunchServices never passes either flag. Both are written down in
    implementation-notes.md, not in the spec: they're how wrappa tests its
    launcher, not something an app does.
  - `--headless` uses no window source, so window-dependent behaviour is
    covered by `WrappaLaunchTests`' fakes and the GUI checks.
- **D7. The `launch/` fixture area.**
  - **A case holds:**
    - `case.json` with `cites` and `about`;
    - `launch.json`, written by hand: the boundary is `launch.json` → the
      launcher;
    - `app/`, copied as the app's `Contents/`, with files placed by mode
      as `tree.json` does;
    - `info-plist` (`{"CFBundleIdentifier": …}`).
  - **The runner:**
    - makes `X.app` in a temporary folder;
    - copies in the **debug-built** `wrappa-launcher` (built by
      `swift test` beside the test helper), so working on the launcher
      needs no universal rebuild. `LauncherResourceTests` keeps checking
      the bundled one;
    - runs `X.app/Contents/MacOS/<it> --headless --record-ui=<file>` with
      `HOME` and `TMPDIR` the case's own (`$HOME`, `$TMPDIR`), and
      `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, as launchd gives an app.
  - **New `case.json` keys:**
    - `prepare`: as `install-` cases have, plus `stores` (folders to
      plant) and `hold-lock` (a helper started before the launch:
      `{"store": "<folder>", "for": "2s"}`);
    - `quit`: `{"signal": "TERM", "when-file": "<path>"}`, sent once the
      file exists;
    - `quit-grace`: a test-only override of the 10 s SIGKILL wait, read
      from `WRAPPA_TEST_QUIT_GRACE` in a debug launcher only (`#if DEBUG`,
      as the CLI's `WRAPPA_TEST_ROOT` is);
    - `after.not-running`, as `build/` has.
  - **Expected files** (subset-matched; placeholders `$HOME`, `$TMPDIR`,
    `$CASE_DIR`, `$HELPER`, `$RUN`):
    - `result.json`: `{"exit-status", "ui": [{"$inOrder": […]}], "files": {"$HOME/…": {…}}}`;
    - `log.json`: the launch's log as lines, with `$inOrder` and
      `{"$matches": …}`;
    - `stores.json`: each store's folder as `stores/` reads it.
  - **`build/` cases' `run`** gains `--headless`, the debug launcher, and
    the same `ui`, `log` and `quit` keys, for end-to-end cases from a
    Wrappfile.
  - **`stores/` cases at launch** use `"do": "launch"` in `builds`, after
    a build.
- **D8. The launcher's roots.**
  - `LaunchRoots` reads `HOME` and `TMPDIR` from the environment, falling
    back to `getpwuid` and `confstr(_CS_DARWIN_USER_TEMP_DIR)`. That's what
    lets a test give a home of its own, and it's what launchd sets for an
    app anyway.
  - It builds the package `Roots` that `WrappaRuntime` takes.
  - To check in M4a: Foundation's `homeDirectoryForCurrentUser`
    ignores `HOME`, so `Roots.standard` isn't used by the launcher.
- **D9. The GUI checks are by hand, with a script to help.**
  - `Scripts/check-launcher-gui` (zsh; may use developer tools, as
    Scripts do) runs inside a Screen Slots slot. It builds the apps in
    `Tests/LauncherGUI/` with the CLI, opens them with `open`, then checks:
    - for the window: the CGWindowList, read through
      `osascript -l JavaScript` with the ObjC bridge;
    - which app is in front: `lsappinfo front`;
    - quitting: the quit Apple event (`osascript -e 'quit app id …'`).
  - It prints pass or fail for each check that can be automated, and
    lists the rest for a person, or an agent with screenshots, to look at.
  - It never runs on Callum's screen.

## Spec gaps to settle before fixtures

Numbered for M4. Each gives the doc and section, the question, the
recommendation, and the part it blocks. Each is a clarification, not a new
feature, unless it says otherwise.

- **G1. planning.md § "Its schema" (`stores`), and stores.md § "At
  launch".**
  - *The problem:* `stores` lists those the build or the launch use, and
    those `APP --store` names, so the launcher can't tell which its launch
    reads. Locking a cache store that only the build uses would block
    rebuilding the app while it runs, and stores.md says the launcher makes
    and locks the stores the launch reads.
  - *Recommend:* add `"launch": true|false` to each entry: true when the
    launch reads the store (`${store.…}`, a `store://` path, or, from M5, a
    handler's `stores` need). Within `wrappa-plan/1`, as a field added.
    The launcher prepares and locks only these. (M4c)
  - *Written into the spec (2026-12-10):* stores.md § "At launch"; planning.md § "Its schema" (`stores[].launch`); app-runtime.md § "Stores and locks".
- **G2. stores.md § "Where each lives" (a launch's session), and
  app-runtime.md.**
  - *The problem:* only a build's session stores are said to be removed at
    its end, nothing says what `<session>` is for a launch, and nothing
    says who removes one a crash left.
  - *Recommend:*
    - a launch's session id is a new UUID;
    - its folder `$TMPDIR/<app id>/sessions/<id>/` is removed when the
      launch ends, however it ends;
    - the folder holds `session.lock`, held with `flock` while the launch
      runs, and the next launch of the app removes sessions whose lock is
      free;
    - a process's output files (`${process.x.stdout}`) and the
      containment marker live there too, beside `stores/`. (M4c, M4e)
  - *Written into the spec (2026-12-10):* stores.md § "Where each lives" (a launch's session) and § "Stores"; app-runtime.md § "Before the first step"; glossary.md § "Session".
- **G3. states-and-signals.md § "Known when planning"** says "What the
  build records into the app needs known values too: a `LAUNCH`'s program
  and its arguments". planning.md, by contrast, tags the arguments "as
  everything in a launch is", and execution-model.md makes
  `${platform.…}` at launch the opening Mac's.
  - *The question:* what may a one-program `LAUNCH` read?
  - *Recommend:*
    - the program's path must be known when planned
      (`known-when-reached` otherwise; a block computes a path);
    - an argument may read `${platform.…}`, worked out when the app is
      opened, and otherwise must be known when planned (a state reads its
      build-end value).
    - Reword states-and-signals.md to say so. (M4a)
  - *Written into the spec (2026-12-10):* states-and-signals.md § "Known when planning"; planning.md § "Its schema"; instructions.md § "LAUNCH"; execution-model.md § "When a value is known"; cli.md § "Check ids" (`known-when-reached`). Judgment: a state reads its build-end value in the program path too, so `LAUNCH ${state.x}/tool` plans; only `${platform.…}` (or another value known when reached) in the path is `known-when-reached`. The M4a fixture list should use `${platform.arch}` there.
- **G4. app-runtime.md § "Launching", step 4.**
  - *The question:* "A program that ends before its window appears gets
    the error window". Is that so even with exit status 0, and for a block
    whose steps all succeed without opening a window?
  - *Recommend:* yes, as written. The person opened an app and nothing
    appeared. The error window says the app ended before opening a window,
    with the status and the log. *For Callum:* a launch that only opens
    something else (`open https://…`) would show it. (M4b)
  - *Written into the spec (2026-12-10):* app-runtime.md § "Launching" (step 4) and § "The loading and error windows" (Callum: exit 0 included).
- **G5. app-runtime.md § "Launching".**
  - *The question:* what's in the loading window and the error window,
    and when is the loading window shown?
  - *Recommend:*
    - the loading window is shown at once (step 1), with the app's icon,
      its name, an indeterminate spinner and Quit;
    - the error window is an alert naming what failed (the program and
      its status or signal, or the step's line, or the launcher's
      message), with Show Log and Quit;
    - closing either quits.

    No status text in the loading window for a lock wait: that's the
    parked dialog idea (implementation-notes.md § "A dialog for a launch
    waiting on a lock"). (M4b)
  - *Written into the spec (2026-12-10):* app-runtime.md § "The loading and error windows"; glossary.md § "Loading window", § "Error window".
- **G6. app-runtime.md, **Logs**.**
  - *The questions:* the time's format in the file's name; what's in the
    log; when old logs are pruned.
  - *Recommend:*
    - `launch-YYYYMMDD-HHMMSS.log`, in local time, with `-2`, `-3` and so
      on added if a second launch starts within the same second;
    - the launcher's own lines, each prefixed `[wrappa] ` with a time: the
      launch's start, the stores and the lock waits with their holders,
      each step's start and end with its line, triggers, failures, the
      quit and the exit status;
    - the programs' output, as written;
    - pruned when a launch starts, keeping the newest 10, this one
      included. (M4a)
  - *Written into the spec (2026-12-10):* app-runtime.md § "Logs".
- **G7. app-runtime.md § "Launching", step 2** ("with the launcher's own
  environment").
  - *The problem:* finding the launch's processes (to quit them, and for
    their windows) needs a marker in their environment.
  - *Recommend:* the environment is the launcher's own plus one variable,
    `WRAPPA_LAUNCH`, naming the launch and the process, stated in the
    spec. A `RUN`'s own `export`s still win. (M4a)
  - *Written into the spec (2026-12-10):* app-runtime.md § "The launch's processes"; instructions.md § "The block form".
- **G8. app-runtime.md § "Launching", step 6.**
  - *The question:* what's the exit status of a block, or of a launch that
    fails without a program's status?
  - *Recommend:*
    - a quit gives 0;
    - a launch that ends gives 0;
    - a step that fails gives the failed command's status (128+n for a
      signal);
    - a failure with no status (a missing program, a store declared
      otherwise, an `EDIT`) gives 1, as does an unreadable `launch.json`.
      (M4a, M4d)
  - *Written into the spec (2026-12-10):* app-runtime.md § "When a launch ends".
- **G9. app-runtime.md § "Launching", step 5.**
  - *The question:* how long does a quit wait for the program before
    killing it, and with which signal?
  - *Recommend:*
    - the signal the launcher was sent (SIGTERM for the Dock's Quit, ⌘Q
      or the quit Apple event) goes to every process of the launch;
    - 10 s later, whatever is left gets SIGKILL, as a `STOP` does;
    - the launcher then exits 0. (M4a)
  - *Written into the spec (2026-12-10):* app-runtime.md § "Quitting".
- **G10. value-expressions.md (`error.…`) and instructions.md § "TRY".**
  - *The question:* what are `${error.step}`'s and `${error.exit-code}`'s
    values?
  - *Recommend:*
    - `step` is text, `<file>:<line>` as `at` gives it
      (`Wrappfile:12`);
    - `exit-code` is an integer, or `null` for a failure that isn't a
      command's;
    - `message` is wrappa's description;
    - a quit isn't a failure, so it never runs an `ELSE`. (M4d)
  - *Written into the spec (2026-12-10):* value-expressions.md § "The failure a `TRY` reads"; instructions.md § "TRY".
- **G11. processes-and-mounts.md § "A `RUN`'s processes"**, read with
  app-runtime.md step 6. *For Callum.*
  - *The problem:* a `RUN` is contained: when its command exits, the rest
    is stopped after 10 s. At launch, a program often starts the real one
    and exits: a game's own launcher, a shell script that backgrounds the
    game, or Steam's stub. Stopping what's left would kill the game 10 s
    in. And for the one-program form, "when the program has ended, the
    launcher exits" would leave the game running with the app gone from
    the Dock.
  - *Recommend:* at launch, a step (and the one program) ends when its
    command **and what it started** (found as D5 says) have ended. Nothing
    is stopped after 10 s; what's left is stopped only when the launch
    ends or the person quits. The exit status stays the command's.

    The windows logic already treats a process's descendants as the
    program, so this makes "the program" mean one thing. A daemon meant to
    outlive its step belongs to a started process (`belongs-to`, M5),
    which this leaves alone.
  - *Cost:* a step whose command leaves something running by accident
    waits for it.
  - This is a deviation from a build's `RUN`, stated in
    processes-and-mounts.md § "In a `LAUNCH` block". (M4d)
  - *Written into the spec (2026-12-10):* processes-and-mounts.md § "In a `LAUNCH` block" and § "A `RUN`'s processes"; app-runtime.md § "The launch's processes"; instructions.md § "RUN", § "The block form"; wine.md § "Running programs" (its own wait is a build's only) (Callum: waits for everything).
- **G12. app-runtime.md, **The Dock**.**
  - *The question:* in a block, which process does a Dock click or ⌘-Tab
    bring forward?
  - *Recommend:* the newest process of the launch with a window on screen;
    with none, the launcher's own window if one is showing, and otherwise
    nothing. (M4b)
  - *Written into the spec (2026-12-10):* app-runtime.md § "The Dock".
- **G13. app-runtime.md § "The person's files"** ("An app whose launch
  reads no store still has `wrapp-settings/`").
  - *The question:* who makes it, and what's in it?
  - *Recommend:* the launcher makes it, empty, at every launch. Nothing
    goes in it yet. An `APP --executable` app's program owns its folders.
    (M4c)
  - *Written into the spec (2026-12-10):* app-runtime.md § "The person's files".
- **G14. planning.md § "Its schema"** (a store's `names` "with their
  namespaces as a launch's `{"read": "store.…"}` names them").
  - *The question:* how does a read map to a name? The read is
    `platform::store.sign-in`, but the name is `platform::sign-in`.
  - *Recommend:* say so: a read `<modules>::store.<name>` finds the entry
    whose `names` holds `<modules>::<name>`, and `store.<name>` finds the
    one holding `<name>`. `StoreLocation(app:named:)` takes the same form.
    (M4c)
  - *Written into the spec (2026-12-10):* planning.md § "Its schema" (`stores`); swift-api.md § "WrappaRuntime".
- **G15. value-expressions.md (`platform.arch`).**
  - *The question:* at launch, under Rosetta (the person ticked "Open
    using Rosetta", or the launcher's x86_64 slice ran), is it the
    process's architecture or the Mac's?
  - *Recommend:* the Mac's (`sysctl hw.optional.arm64`), as "the Mac the
    app is opened on" says, and as the build reads it. `platform.macos` is
    the same form a build gives. (M4a)
  - *Written into the spec (2026-12-10):* value-expressions.md § "The Mac".
- **G16. app-runtime.md § "Launching"** ("Before the first, the launcher
  checks that each program the steps use outside the app … is on this
  Mac").
  - *The problem:* a launch's nodes don't record `programs` (planning.md
    lists them for a build's steps only), and checking every branch would
    fail a launch over a program in an `IF` it never takes, or in a `TRY`
    that handles it missing.
  - *Recommend:*
    - the planner records, on a launch's `RUN` and `START`, `programs`
      in the build's rule (isolation.md § "Which programs": the first word
      and `--uses`), as written: `{"name", "path": <absolute or in-app,
      or null for a bare name>}`;
    - the launcher looks a bare name up on its own `PATH` and reads a
      script's shebang at launch;
    - before the first step it checks those reached unconditionally
      (outside every `IF`, `TRY`, loop and `ON`);
    - the others are checked when reached, failing that step as a program
      that can't be run.

    (M4d)
  - *Written into the spec (2026-12-10):* app-runtime.md § "Before the first step"; planning.md § "Its schema" (a launch's `programs`).
- **G17. states-and-signals.md and planning.md.**
  - *The problem:* a launch may name a signal declared outside it (a
    top-level `SIGNAL`, or a module's): `ON SIGNAL x`,
    `--monitor-process=x`, `TRIGGER x`. `launch.json` records the build's
    states but no signals.
  - *Recommend:* `launch` gains `"signals": [ <SIGNAL node>, … ]`: the
    declarations it names from outside, as planned nodes. Each is armed
    afresh at the launch's start, if it has no parameters, as "a launch's
    signals are its own". (M4e)
  - *Written into the spec (2026-12-10):* planning.md § "Its schema" (`launch.signals`); states-and-signals.md § "Where `ON` can be written".
- **G18. instructions.md § "The block form"** (`EDIT` "of a file in a
  store").
  - *The question:* how is that checked?
  - *Recommend:*
    - a path known when planned (one in the app, or the Mac's) fails the
      plan, with a new check id, `launch-writes-app` for one in the app;
    - a path known when reached must be inside the `contents/` of one of
      the launch's stores when reached, or the step fails. (M4e)
  - *Written into the spec (2026-12-10):* instructions.md § "EDIT" (in a `LAUNCH` block); cli.md § "Check ids" (`launch-writes-app`, and `launch-edit-outside-stores` for an absolute Mac path).
- **G19. states-and-signals.md § "Where `ON` can be written"** (at launch).
  - *The question:* does an `ON` body run beside the launch's main steps,
    and what does a step that fails in a body do?
  - *Recommend:*
    - bodies run beside the main steps, one trigger at a time, as the
      queue says;
    - a `SET` takes effect at once for whatever reads the state next;
    - a step that fails in a body fails the launch, unless it's in a
      `TRY`, as any step does. (M4e)
  - *Written into the spec (2026-12-10):* states-and-signals.md § "Where `ON` can be written"; instructions.md § "ON".
- **G20. app-runtime.md** ("when it ends, an `ON` body that's running
  finishes"). *For Callum.*
  - *The question:* does that hold for a quit? A body running a long
    `RUN` would hold the quit up.
  - *Recommend:* on a quit, a body's running step is ended as the main one
    is, and the body stops. "Finishes" holds when the launch ends by
    itself. (M4e)
  - *Written into the spec (2026-12-10):* app-runtime.md § "Quitting"; states-and-signals.md § "Where `ON` can be written"; instructions.md § "The block form" (Callum: 10 s, then SIGTERM, then SIGKILL).
- **G21. states-and-signals.md § "Signals"** (more than 50,000 triggers
  from one fail the build) and § "Not decided yet" (a guard for a launch).
  - *The question:* does the cascade limit apply at launch?
  - *Recommend:* no. It's the build's. A launch's guard is "not decided
    yet", and `ON STATE CHANGE` setting its own state is allowed to loop.
    Say so in § "Signals". (M4e)
  - *Written into the spec (2026-12-10):* states-and-signals.md § "Signals" and § "Not decided yet".
- **G22. instructions.md § "LAUNCH"** ("The launcher refuses a launch of a
  major it doesn't know"), and how a failure shows when the launcher can't
  read its launch.
  - *Recommend:* every failure before or during the launch (an unreadable
    `launch.json`, another major, `launch: null`, a store refused) is shown
    in the error window and the log, and exits 1. Nothing fails silently
    with the app just vanishing. (M4a)
  - *Written into the spec (2026-12-10):* app-runtime.md § "Before the first step", § "The loading and error windows", § "When a launch ends"; instructions.md § "LAUNCH".

## For Callum

**D1 is decided** (the responsible pid; see above). These four need his
answer before their fixtures are written. The rest of M4 can go ahead with
the recommendations:

1. **G11: what's left when a launch's `RUN` exits.** This is the one that
   matters most. Should a launch wait for what the program started, rather
   than stopping it after 10 s as a build's `RUN` does? It affects every
   game whose own launcher starts the game and exits, and every Wine game
   through `wine start`.
2. **G4: an error window for a launch that ends with status 0 before any
   window**, as written, or only for a failure?
3. **G20: does a quit end a running `ON` body's step**, or let it finish?
4. **The lock wait shows only the spinner** (G5). Keep the "dialog for a
   launch waiting on a lock" parked for v1, so a launch blocked by Second
   Chance holding a store shows no reason on screen (the log has it)?

## Check ids

Each part's fixture pass gives ids to the checks it covers, in cli.md
§ "Check ids". Expected:

- `known-when-reached` (existing), for `LAUNCH`'s program: M4a.
- `mount-type-not-at-launch`: M4c.
- `launch-writes-app`: M4e.
- `launch-edit-outside-stores` (added when G18 was written into the spec: an `EDIT` in a launch of an absolute path on the Mac): M4e.

The launcher's own failures aren't check ids or `WrappaError` codes. The
launcher isn't the API: they're messages in the error window and the log,
which fixtures match with `message-contains`.

## Risks

- **`NSApplication` and the main thread.** The launch is async
  (`LaunchSession` is an actor), and AppKit needs the main run loop. Swift
  6's `@MainActor` isolation of `AppKitUI` against an actor-isolated
  session needs care, especially `applicationShouldTerminate`'s
  `.terminateLater` reply.
- **The responsible pid is private SPI.** It may change or go away in a
  macOS release. D1's degrading path is tested; its reach is checked by
  hand in each macOS major's GUI pass.
- **Scanning every process** (`KERN_PROCARGS2`, `PROC_PIDLISTFDS`) on quit
  and at a step's end costs milliseconds per process. It only runs then,
  not continuously.
- **A program's first window**:
  - Wine may first show a hidden or 1×1 window, which would close the
    loading window early (M6's spike; a size or alpha filter can be
    added);
  - a program with no window waits for ever, as the spec says.
- **The debug launcher in fixtures** could hide a stale bundled binary.
  `LauncherResourceTests`' revision tests catch that, and one smoke test
  runs the bundled launcher headless.
- **`HOME` and `TMPDIR` for the launcher** (D8): if a corner of Foundation
  the launcher uses ignores them, a test could write to the real
  `~/Library`. A test asserts nothing appears in the real home.
- **D4's bus extraction touches M3's builder.** Every M3 event and signal
  fixture must still pass. The fallback is in D4.
- **Another agent is editing `Sources/` and `docs/` as this is written.**
  M4a's target moves (`ReachedValues`, `Operators`) start from whatever
  main holds then.

## What can only be checked by hand

In a Screen Slots login, with `Scripts/check-launcher-gui` doing what it
can. Recorded in the run log, per part:

- **The loading window** appears at once. It closes when the program's
  window appears, and the program comes to the front.
- **Going to Finder during loading**: the program's window opens behind,
  and clicking the Dock icon then brings it forward.
- **⌘-Tab to the app** hands the front to the program.
- **The error window** for a program that exits at once: how it looks,
  Show Log, and Quit.
- **Quit**: from the Dock menu, ⌘Q while the launcher is in front, ⌘Q
  once the program is in front (that's the program's own), and the quit
  Apple event. Logging out with the app open quits it cleanly.
- **A grandchild that double-forks, `setsid`s and clears its environment**
  is found by the responsible pid, both for its window and to be quit.
- **App Nap is off**: Activity Monitor's App Nap column shows "No" for
  the launcher while the program is in front.
- **Two Dock icons** for a bare AppKit program: the launcher's, and the
  program's.
- **A lock wait**: a second app holding an exclusive store. The spinner
  shows until the store is free, then the program starts.

## Checklist

- [x] Each part: gaps settled in the spec, fixtures (a separate pass), the
  code, a review, fixes, and its "Decided" entries here
- [x] AGENTS.md: the `WrappaValues` and `WrappaLaunch` targets, and the
  `launch/` fixture area in Tests/Fixtures/README.md
- [x] implementation-notes.md:
  - § "The package's layers" (the launcher's targets);
  - § "The launcher's windows", marked agreed, with D1;
  - headless mode (D6);
  - containment at launch (D5), as § "Finding a launch's processes"
- [x] glossary.md: any term the gaps add (none expected beyond the
  existing "launch" and "launcher")
- [x] The GUI checks passed in a slot, and recorded (run log, 2026-12-10). Left for Callum by hand: ⌘-Tab, the two Dock icons, App Nap, logging out
- [x] This plan moved to `docs/historical-plans/2026-12-10-m4-launching.md`

### Critical files

- /Users/callumgare/repos/wrappa/Sources/wrappa-launcher/ (`main.swift`, `LaunchFile.swift`, `Running.swift`): rewritten around `WrappaLaunch`
- /Users/callumgare/repos/wrappa/Sources/Wrappa/Signals/ (`ReachedValues.swift`, `SignalBus*.swift`): moved down (D2, D4)
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Values/Evaluator.swift: `Operators` moved to `WrappaValues`
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Flow/Planning+LaunchBlock.swift, `Planning+LaunchSteps.swift`, `Planning+Launch.swift`: the launch context's remaining keywords, `programs`, `signals`, G3
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Stores/Planning+StoreUses.swift: `stores[].launch`
- /Users/callumgare/repos/wrappa/Sources/WrappaRuntime/Stores/StoreLocation.swift: a launch's session stores
- /Users/callumgare/repos/wrappa/Sources/WrappaExecutor/Containment/, `Processes/`, `Signals/WindowList.swift`: `LaunchProcesses`, `LaunchWindows`, `LaunchStepContext`
- /Users/callumgare/repos/wrappa/Package.swift and Tests/PackageTests/BoundaryTests.swift: the new targets and their boundaries
- /Users/callumgare/repos/wrappa/Tests/WrappaTests/FixtureTests.swift and LauncherTests.swift: `--headless`, the debug launcher, the `launch/` runner

## Decided by Callum (2026-12-10)

- **D1, the responsible-pid SPI:** accepted, with the fallbacks kept.
- **G11:** a launch step waits for everything its program started. Nothing is stopped after 10 s at launch.
- **G4:** a launch that ends before any window shows the error window, exit 0 included.
- **G20:** a quit lets a running `ON` body's step finish, but within a time limit. The main session chose 10 s, the same grace as elsewhere. After that the step is stopped as a quit stops anything (SIGTERM, then SIGKILL after the grace).
- **The lock-wait dialog:** parked for v1. The loading window stays up, and the wait goes to the log.
- **Every other gap** takes the plan's recommendation.

## Decided in M4a (2026-12-10, the implementing agent)

- **No `NSApplication` yet.** Without `--headless`, the launcher runs on
  `dispatchMain()` too, with a `RecordingUI` that records nothing unless
  `--record-ui` is given, so an app opened from the Finder shows no window
  until M4b (its failures are in the log). The launch's logic is an actor
  (`LaunchSession`) that calls `LaunchUI` and is called back by
  `quit(signal:)`; quitting signals come through dispatch sources on the main
  queue (`QuitSignals`), and the program is waited for on a thread of its own
  (`SpawnedProcess`'s `waitid`), so M4b's `NSApplication` can own the main
  thread. `reopen()` and `becameActive()` aren't on the session yet: they need
  M4b's window tracking.
- **The program's output is the log's descriptor**, opened to append and
  given to the program as its stdout and stderr (`SpawnedProcess.spawn(…,
  output:)`), not a pipe the launcher relays: it's in the log as written,
  ordered with the launcher's own lines, and nothing is lost if the launcher
  ends first. Its input is `/dev/null`; it's started with `POSIX_SPAWN_SETSID`
  and `POSIX_SPAWN_CLOEXEC_DEFAULT`.
- **`LaunchProcesses`** reads the table only at the program's end, while
  waiting, and at a quit, and keeps only this account's processes started no
  earlier than the launcher. The wait for what the program left ends after
  two empty looks 100 ms apart (a forking daemon may be between parent and
  child); it looks every 250 ms while something's left. **The inherited
  marker descriptor waits for M4c**, which makes the session folder it would
  be open on. Written into implementation-notes.md § "Finding a launch's
  processes".
- **A quit** sends its signal to each program's process group and to every
  process found; after the grace, SIGKILL to whatever is found, again at each
  look until nothing is left. A second quitting signal is ignored. A quit
  before the program has started starts nothing and exits 0.
- **The log's line time** is local, to the millisecond:
  `[wrappa] 2026-12-10 14:30:05.123 …`, written into app-runtime.md § "Logs".
  Pruning orders by modification time, then name, and touches only
  `launch-*.log`.
- **`LaunchDocument`** reads `launch.json` from a `JSONValue` by hand rather
  than through `Decodable`, so each failure is a `LaunchFailure` with a
  message for the error window; the format's major is checked first. The D3
  test runs inside `PlanFixtureTests` on every plan case that plans: the app's
  `launch.json` read by both readers, compared field by field.
- **The app's id and name** come from `Info.plist` (`CFBundleIdentifier`,
  `CFBundleName`), so the log has a folder even when `launch.json` can't be
  read; without them, the app's folder name.
- **`wrapp-settings/`** is made in M4a (the fixture asked for it); a failure to
  make it fails the launch, exit 1.
- **A launch that ended by itself** passes the error window a `LaunchFailure`
  as its report (`<name> ended before it opened a window: its program
  MacOS/tool exited with status 7`, or `was ended by signal 9 (SIGKILL)`);
  `LaunchOutcome.failure` is nil for an exit 0.
- **The one-program `LAUNCH` is planned at the build's end**, recorded as a
  block is, with the names at its line and each state at its value at the
  end (G3).
- **`TaggedValues`**: a read with fields (`{"read": "state.x.k"}`, which the
  planner folds a field path into) indexes its base's value when the reader
  doesn't know the whole name, so it fails as planning would (`missing-key`).
  The planner's reached object, which wrote `{"object": [values]}`, now
  writes `{"object": {"<key>": …}}` as planning.md's table says.
- **`Mac.this`** reads `HostMac` (`hw.optional.arm64`, then
  `sysctl.proc_translated`), as the launcher does.
- **App Nap**: the session holds `.userInitiatedAllowingIdleSystemSleep` from
  before the loading window to after `finished`, through an `ActivityHolder` a
  test replaces.

## Decided in M4c (2026-12-10, the implementing agent; copied by the coordinator)

- *Corrected after M4c's review, 2026-12-10:* the session folder's lock is made and
  taken in one `open` (`O_CREAT | O_EXLOCK | O_NONBLOCK`), and the sweep never touches a
  `.making-<id>` folder younger than an hour (`LaunchSessionFolder.abandonedMaking`), not
  even to try its lock, which would make the maker's `O_EXLOCK` fail; an older one is
  removed if its lock is free or missing. Before, a concurrent sweep could take or
  rename a folder between its `mkdir`, the lock's `open` and the `flock` (a probe saw
  71 failures in 2400 with 8 threads; a regression test now makes 8 × 150).
- *Corrected after M4c's review:* a mount in a launch that isn't one (no `type=`, a value
  that's neither a word nor an object, or a type that's neither wrappa's own nor
  `<module>::<type>`) is `wrong-kind`, with `MountSpec`'s message where it has one; a
  type with `::` is a module's (`not-yet-supported`, M5), and a mount value known only
  when reached is `not-yet-supported`. Before, one with no readable type planned
  silently, and `type=bogus` was reported as a module's.
- *Corrected after M4c's review:* the locks and session folder are held on the actor
  (`LaunchSession.stores`, `.sessionFolder`) and let go in `run()` once the outcome is
  known, after the error window, on a thrown failure too; before, `launch()`'s `defer`s
  released them before `failed()` showed the window. app-runtime.md § "When a launch
  ends" now says so.
- `SessionOwner` is a package enum (`.build`, `.launch`). A launch's session store records the app id in its `store.json`; a build's records `null`.
- The session id is the launch's own `settings.id` (lower-cased UUID), shared by the session folder and `WRAPPA_LAUNCH`. The folder is made as `.making-<id>` with its lock held, then renamed.
- The sweep removes unlocked or lock-free session folders, leftover `.removing-*` folders, and hidden folders whose lock exists and is free.
- `LaunchStores` takes each lock with its own wait loop (retry every 1 s, check for a quit every 100 ms) rather than `StoreLock.take`, so a quit ends the wait: exit 0, no error window.
- The log names the holder at the first refusal and again whenever a different process takes over.
- In a launch, wrappa's own mount types fail `mount-type-not-at-launch`; a module's type is `not-yet-supported` (M5); see the review's correction above for the rest.
- `LaunchStores.contents(read:)` maps `store.x` / `m::store.x` to a store's `contents/`, for M4d.
- Locks are released and the session folder removed once the launch has ended, after the error window is dismissed, so locks stay held while it's up (on a thrown failure too since the review's fix, above).
- The inherited marker descriptor (`PROC_PIDLISTFDS`) moved to M4e.
- Spec clarifications written into stores.md / app-runtime.md: launch:true stores handled whatever the launch's form; the last holder stays in the lock file; a refusal names key, store.json's record and the launch's declaration, all checked before any lock; store.json checked before anything is made; locks taken one at a time in key order; a session folder without session.lock is swept.
- Fixed: `StoreLocation.relativePath` lost `/private` for paths not yet existing (lock link one folder short).

## Decided in M4b (2026-12-10, the implementing agent)

- **`LaunchWindows`** is in `WrappaExecutor/Signals/LaunchWindows.swift`, beside
  `WindowList` rather than replacing it (the watcher probe keeps its own reading,
  without `.excludeDesktopElements`). Types: `ScreenWindow { owner, layer, number }`,
  `WindowSource` (`onScreen()`), `WindowServerWindows` (the CG list). The session gets
  a source through `LaunchSettings.windows` (nil headless) and polls at
  `LaunchSettings.windowPoll` (100 ms; tests use 20 ms).
- **No full process scan per poll.** A window owner's membership is asked of
  `LaunchProcesses.isMember(_:step:roots:exited:)`, which reads only that process and
  its parents (`proc_pidinfo`, one `KERN_PROCARGS2`), and `LaunchWindows` caches the
  answer by pid and start time. `members(…in:)` and `isMember` share one per-process
  test (`Membership`).
- *Corrected after M4b's review, 2026-12-10:* the exclusion below is broadened to system
  helpers too: a process found only by the responsible pid is left out when its
  executable is an XPC service's or under `/System/` (not `/System/Volumes/`),
  `/usr/libexec/` or `/usr/sbin/` (`LaunchProcesses.isSystemHelper`), as
  `diskimages-helper` is held under the responsible pid of whoever attached a disk
  image. `isMember` reuses one `KERN_ARGMAX` buffer (`SharedArguments`).
- **XPC helpers:** a process matched only by the responsible pid is excluded when its
  executable is inside an XPC service bundle (`.xpc/Contents/MacOS/`). Checked on this
  Mac: every helper apps' responsible pids gather is one (ViewBridge-style framework
  services, WebKit's, `SetStoreUpdateService`, SourceKitService); app-embedded non-XPC
  helpers (Firefox's `crashhelper`) are kept. A process with the launch's
  `WRAPPA_LAUNCH` is a member even if it's an XPC service. Applied everywhere the
  responsible pid is (the end of the launch, a quit, windows), not only to the
  launcher's own helpers, as a program's XPC services are the launcher's
  responsibility too.
- **The session's API:** `LaunchUI` is unchanged (no new requirements, to keep M4c's
  merge small). *Changed after M4b's review:* `showError` returns `Bool`, false when
  the person quit before it could be shown, and the session then ends the launch as a
  quit (exit 0); a quit while it's up still keeps the launch's status. The UI asks `LaunchSession.newestWindowOwner() -> pid_t?` for both
  reopen and becoming active (rather than separate `reopen()`/`becameActive()`), and
  activates the pid itself; `programs` lists the started pids (used by tests).
- **After a window appeared**, a program's end shows nothing; a non-zero status is
  still `LaunchOutcome.failure` (`its program … exited with status n`), not shown.
- **`AppKitUI`** (`Sources/wrappa-launcher/AppKitUI.swift`), `@MainActor`, is the app
  delegate and window delegate too. `applicationShouldTerminate` → `quit()` →
  `.terminateLater`, never replied to: main.swift's task exits with the outcome's status.
  The error alert ("<name> didn't open", the failure's message, Quit, Show Log) is
  *(corrected after M4b's review, 2026-12-10)* never run modally: its window is laid out
  and shown as an ordinary window, its buttons targeting `AppKitUI`, and `showError`
  awaits a continuation that Quit, or a quit, resumes. As first built it ran `runModal`
  from a `DispatchQueue.main.async` block, and a nested loop entered from a main-queue
  block never drains the main queue, so the quitting signals' sources, @MainActor work
  and the quit Apple event (which AppKit doesn't act on during an app-modal loop, as seen) didn't dismiss it
  (seen in a slot). `quitting` is checked after the recording's await, right before
  showing it. Show Log reveals the log and leaves the alert up; a Dock click brings it
  forward. The loading window: 64 pt icon (`NSApp.applicationIconImage`),
  bold name, small spinner, Quit (Escape); `windowShouldClose` quits; closing it for the
  first window uses `close()`, which doesn't ask the delegate. The quitting signals go
  through `AppKitUI.quit(signal:)` outside headless mode, so they dismiss the error
  window too.
- **`--record-ui` works outside headless mode as well** (`AppKitUI` forwards to a
  `RecordingUI`), for the GUI check script to read what the windows were asked.
- **`Scripts/check-launcher-gui`** refuses to run without `--in-slot`. It builds the
  debug CLI (`WRAPPA_TEST_ROOT` under its work folder), the apps in
  `Tests/LauncherGUI/<app>/Wrappfile`, and two programs with `xcrun swiftc`: the window
  program (`--window-after`, `--exit-after`, `--exit`, `--detach`, `--ignore-term`) and
  a probe (window list, frontmost pid, responsible pids, activate, quit Apple event via
  `NSRunningApplication.terminate()`), in place of D9's `osascript -l JavaScript` and
  `lsappinfo`, which are harder to read reliably. It refuses a stale checked-in
  launcher.
- **Test helper:** `child`, `session-child` and `clear-env` commands, for the real
  `LaunchProcesses` tests (a child; the parent chain; a daemon with its environment
  cleared, missed headless).
- **Fixed on the way:** cli's `EndToEndTests.buildsAnAppThatLaunches` ran the launcher
  without `--headless` (missed when M4a moved the tests); with M4b's `NSApplication` it
  showed the error alert and hung until its 60 s kill. It now passes `--headless`.
- **Not done here:** the GUI checks themselves (left to the coordinator, in a slot).

## Decided in M4d (2026-12-10, the implementing agent)

- **The interpreter is the session's**, not a separate `LaunchInterpreter` type: it's
  `LaunchSession+Steps.swift` (control flow, declarations) and `LaunchSession+Run.swift`
  (a `RUN`), extensions of the actor, so a step's processes, the quit, the windows and
  the log stay in one place. `run(_ node:)` is one `switch` on the keyword returning a
  `Flow` (`.next`, `.breaking`, `.quit`) and throwing `LaunchFailure`: M4e adds `START`,
  `STOP`, `WAIT`, `ON`, `EDIT` there. Values are read through `LaunchScope` (states by
  `[<modules>::]<name>` as `launch.states` keys them, consts, the `ELSE` failure stack,
  platform, stores). Nodes are read through `LaunchNode`, a view on the JSON.
- **No `LaunchStepContext` yet (D5 deferred).** `Run.body` builds a build's environment
  (its own `PATH`, `HOME`, `TMPDIR`) and resolves programs as a build does, neither of
  which a launch wants, so the launch's `RUN` is run by the session itself: the raw
  command's parts worked out with `TaggedValues`, quoted by `RawCommand.shellText()`,
  `/bin/sh -c` in `Contents/` with the launcher's environment plus
  `WRAPPA_LAUNCH=<launch>:<n>` (n counts the steps that started a command), output to
  the log. M5's code instructions at launch will need a `StepContext`; build it then.
- **The planner records more for the launcher** (planning.md § "Its schema", fields added
  within `wrappa-plan/1`): a launch `RUN`'s `programs` (`WrittenProgram`, in
  `WrappaCoreInstructions`: first word with values known when planned read in, then
  `--uses`; in-app paths normalised as `AppPath` does, so `MacOS/tool`); and `schema` on
  a launch's `CONST`/`STATE`/`SET`, so the launcher checks a value set when reached
  against its kind (a build-end state's kind is otherwise unknown to it). `Plan`'s
  decoding reads both back for a launch's nodes (`launchStep`).
- **A first word or `--uses` known only when reached** isn't in `programs`; the launcher
  works the command out and checks `programs` ∪ the reached first word ∪ reached
  `--uses` as it reaches each `RUN`. Before the first step it checks the top-level
  `RUN`s' planned `programs` only. A shebang's interpreter is read when checked, an
  in-app script's included; `#!/usr/bin/env x` looks `x` up on the launcher's `PATH`.
- **Messages**: a step is named `<KEYWORD> at <file>:<line>` in the log
  (`RUN at Wrappfile:4 started (pid …)`, `… ended: its command exited with status 0`)
  and in failures (`RUN at Wrappfile:5 failed: its command exited with status 3`), which
  is also `${error.message}`. Written into app-runtime.md. A block that ends with no
  window shows "<name> ended before it opened a window: its launch's steps all ran".
- **`--timeout` at launch** ends the step's command and what it started (SIGTERM, then
  SIGKILL after `quitGrace`, 10 s), only while the command itself still runs (its
  leftovers' wait isn't counted). The step fails as no command's failure: exit-code null,
  exit 1 outside a `TRY` — as a build's `TimedOut` carries no status.
- **A value problem when reached** (a read with no value, a list glued into a word, a
  condition that isn't a boolean, a `FOR` over a non-list, a kind refused) fails the
  step, exit-code null; the list-in-a-word check is the planner's, repeated for values
  known only when reached (`LaunchSession.unquotable`).
- **A loop yields each pass** (`Task.yield()`), so a `WHILE` of `SET`s that never starts
  a command can still be quit.
- **A failure after a window appeared** is logged and shows nothing (exit status still
  the failure's), as for one program.
- **Not done here:** the "must handle" for `store://` at launch. No M4d instruction takes
  a path at launch (a `RUN`'s raw command isn't a path slot, and its `--mount` is refused
  in a launch), so there's no way to write a `plan/` case yet; M4e's `EDIT`/`START`
  (and M5's module mounts) must mark a `store://` they read `readByLaunch`, in
  `Planning+StoreUses.swift`, as the M4e note says.
- **Spec answers to the fixture writer's questions** (all written into the docs):
  1. `programs` skips only `ShellWords.notPrograms` (special built-ins, keywords, and
     built-ins whose macOS program is a wrapper script: `cd`, `read`, `wait`, …);
     `echo`, `test`, `printf`, `true`, `false`, `kill`, `pwd` are recorded, as macOS has
     them as real programs (isolation.md § "Which programs").
  2. An in-app path is written from `Contents/`, normalised (`MacOS/tool`) (planning.md).
  3. `<KEYWORD> at <file>:<line>` (app-runtime.md § "The loading and error windows",
     § "Logs").
  4. Yes: a script's interpreter is checked before the first step, an in-app script's
     included (app-runtime.md § "Before the first step").
  5. Yes, `undeclared-name`; an inner `ELSE` reads its own failure
     (value-expressions.md § "The failure a `TRY` reads").
  6. `--timeout` at launch: exit-code null, exit 1 outside a `TRY` (instructions.md
     § "RUN", app-runtime.md § "When a launch ends").
  7. A `${…}` in a `RUN`'s first word known when planned is read in for `programs`; one
     known only when reached is left out and checked when reached (planning.md); `null`
     is written into a raw command as JSON writes it, `null` (syntax.md § "A raw command").

## Decided in M4e (2026-12-10, the implementing agent)

- **One signal core, two buses.** `SignalWatchers<Owner, Place>` (WrappaExecutor) holds
  the watchers armed and read, `QUIET`, waits (`expect`/`park`/`cancelWait`) and a
  watcher's data by its `FIELD`s. The build's `SignalBus` delegates to it unchanged in
  behaviour (all build `proc-*`/`sig-*` fixtures green before the launch work), and the
  launch's `LaunchSession` uses it with `LaunchArmOwner` (`launch`, `step(n)`,
  `process(pid)`, `once(id)`). A once-armed watcher yields at most one moment per read
  (a stalled poll of `build/sig-start-ready-when` found five matching lines and
  triggered five times; the old bus did the same). `RegexGroups` moved to WrappaValues
  so the launcher can find a `MATCHES`'s groups.
- **Strands.** An `ON` body runs on strand 1 (`@TaskLocal LaunchSession.strand`), one
  trigger at a time, in trigger order then written order; `scope` is computed from the
  shared `states` and the strand's `LaunchFrame` (consts, failures, the trigger heard),
  so the M4d code is unchanged. `--when` is evaluated as the body is about to run;
  `--latest` drops the listener's queued triggers.
- **Side failures** (a body's failure, a `--fail-when`, a watcher's data that doesn't
  fit) set `sideFailure`, drop the queue, cancel every signal wait and end the steps
  running (main and body) whole; a `--fail-when` also ends its started process at once.
  *(Corrected after review, 2026-12-10: no longer SIGTERM to every process; started
  processes are stopped at the end, newest first, as a build's failed step does.)* The main strand's next node, a `TRY`'s catch, `WAIT` and a `RUN`'s end throw
  it, and `runSteps` prefers it over the step's own failure, so the error window names
  the body's step and the exit status is its command's.
- **The launch's end** (`endTheLaunch(failure:)`, every exit path of `runSteps`): drop the
  queue, set `closing` (no new body is queued, but triggers still reach waits and
  endings, so a body's `--ready-when`/`--done-when` work), fail as above if it failed,
  await the body runner, then set `ended`, stop polling, and stop what's alive newest
  first, each awaited before the next. A quit still signals everything at once
  (app-runtime § "Quitting"). *(Corrected after review, 2026-12-10.)*
- **Waiting for bodies** (corrected after review, 2026-12-10): a main step (RUN with
  signal options, STOP, WAIT) waits only for the bodies of its own signals' triggers —
  its options' signals and, for a started process, any signal whose watcher reads its
  output or end — queued or running when it ends, and what those bodies trigger in turn
  (tracked by a trigger's `root`). A step in a body doesn't wait. The body runner yields
  after each body, so a self-triggering body can't starve the actor.
- **A quit (G20):** `end(with:sparingTheBody:)` spares the body's running step (its
  command's group and its `WRAPPA_LAUNCH` step members); after the grace, everything
  else is SIGKILLed and the body's step gets SIGTERM, then SIGKILL after another grace —
  also when its command has exited but what it started still runs (fixed after review).
- **A `RUN` with signal options** has its output kept (session folder
  `processes/<step>/`, and the log), its watchers armed `.step(n)` with its process as the
  parameter, and `--done-when`/`--fail-when` recorded as endings that end it whole. After
  its command and what it started end: output waited for, a final read, disarm, wait for
  the bodies. `--fail-when` fails it with exit-code null (exit 1).
- **`START`** is `/bin/sh -c` as a `RUN`, its output always kept; `MonitoredProcess.path`
  is its first planned program's path (else `/bin/sh`). A per-process task does the
  final read when it ends and drops its `--fail-when`. `--ready-when` waits for the
  trigger, or fails the step if the process ends first. `WAIT` of a process that ended
  by itself returns its status; `STOP`/`WAIT` of one not in the table (never started,
  already stopped or waited) does nothing.
- **`EDIT` at launch** is `Edit.editAtLaunch` with the store's `contents/` as the tree
  (`AppTree(folder:)`, rooted at `contents/` itself; a `..` leaving it is refused, in
  the plan for a known `store://` path and at the step otherwise — fixed after review);
  every `EDIT` now replaces its file by writing beside it and renaming (in place for a
  file with other hard links); a
  target is `store://…` or an absolute path under a store's folder, compared with links
  followed (`/var` vs `/private/var`). Planning: a known in-app target is
  `launch-writes-app`, a known absolute one `launch-edit-outside-stores`, `store://`
  marks the store `launch: true`; the path checks of a build's `EDIT` aren't run.
- **Planner:** `START`, `STOP`, `WAIT`, `SIGNAL`, `ON …`, `TRIGGER`, `EDIT` are planned as
  launch nodes (`Flow/Planning+LaunchSignals.swift`); `PlannedStep.launchFields` carries
  `listens` and `watcher`; `PlannedLaunch.signals` the outside signals named. A launch's
  own `SIGNAL` is declared as anywhere but never armed or ordered by the build. A
  watcher's `store://` path in a launch marks its store, as does one known when reached
  whose text starts `store://<name>/`; `store://${…}/…` is `known-when-reached`. `${process.…}` reads are taken
  anywhere in a launch.
- **Spec answers** (written into the docs): 1. a `--fail-when` that fails a launch exits 1
  (app-runtime § "When a launch ends"); 2. G20 is the exception in § "Quitting";
  3. `WRAPPA_TEST_QUIT_GRACE` shortens every ten seconds the launcher waits
  (implementation-notes § "Running the launcher headless"); 4. paths.md § "`store://`"
  allows `EDIT`'s target and a watcher's path in a launch, and keeps "as a destination"
  an error for `ADD` and build steps; 5. a command's `store://` is the shell's text and
  marks no store (paths.md); 6. an in-app `EDIT` target known only when reached fails the
  step, exit-code null (instructions.md § "EDIT"); 7. newest first, each ended before the
  next, at the launch's end and a failure, but a quit signals everything at once
  (processes-and-mounts.md, corrected after review); 8. a `SIGNAL` node's body is `PARAM`s, `ON`, `FIELD`s,
  in that order (planning.md), and a `WAIT` of a process not alive does nothing
  (instructions.md § "WAIT"); 9. no path checks on a launch `EDIT`.
