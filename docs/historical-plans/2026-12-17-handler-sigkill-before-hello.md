# A handler SIGKILLed before it answers `hello` (found 2026-12-17, fixed 2026-12-18)

Status: **fixed 2026-12-18.** syspolicyd killed processes of the hard-linked test
handler or launcher when another case deleted the link macOS named them by. Placed links
now outlive their folders until the test process ends; the agreed note is
docs/implementation-notes.md § "Hard-linked executables in tests". The fix chosen was the
second below ("Keep the links…").
*(Post-implementation, 2026-12-18, Claude for Callum: that alone failed within six runs
of the loop below. The ended processes' links were still links to the build's file, so
deleting them raced a process started from `.build/debug/…` directly. Each test process
now links to a copy of its own; the agreed note has it. With that, one more kill was
caught, on run 8 of a loop while a full build ran beside it, of a handler started from a
lint case's kept link, the path syspolicyd couldn't read hidden by its log's privacy. 150
runs of a loop since, recording `unlink`, `rename` and `exec` with `eslogger` too, caught
none. If it shows up again, record those events as well, and compare the unlinks of the
victim's inode just before its kill.)*
Before that: seen twice in full runs, never alone. Every local
`Scripts/check --record-signals` (AGENTS.md asks for it) now records who sends each
`SIGKILL`/`SIGTERM`, so the next sighting should name the sender: then come back here.
Not the stray SIGTERM, which is fixed (docs/historical-plans/2026-12-13-stray-sigterm.md).

## The symptom

A handler a test starts dies of `SIGKILL` (signal 9) before it answers `hello`, with
nothing on its standard error. Several die within about a second, in different tests:

- `plan/code-plan-error-launch-calls-add`: "…/bin/saves exited (signal 9) before it
  answered hello".
- `plan/code-plan-error-needs-mount-sources`: the same for `bin/patcher`, every statement.
- `TestHandlerRulesTests.aRulesScriptDoesARulesWork`: `handler.waitForExit()` was
  "signal 9", stderr empty ("line 2: the handler ended; expected hello"). This one runs
  `.build/…/wrappa-test-handler` itself, through `HandlerDriver`, unsandboxed.
- Maybe related, same run: `WineKitTests/ShutdownTests.aRunningProgramIsWaitedForThenKilled`
  ended `.killed` not `.killed9`, `wine.calls == ["-w"]`, `killed == ["game.exe",
  "wineserver"]`: the FakeWine processes look ended early.

All pass alone (3 runs each) and in quiet full checks.

## Sightings

1. **M6** (docs/historical-plans/2026-12-11-m6-core-modules.md, root `swift test` in a
   worktree): `build/scheme-build-error-download-fails`'s `ftp` handler, "exited (signal 9)
   before it answered hello", load average 13-17. Put down to "the memory-pressure kill
   seen before (M6b, M6h, M6i)", never verified.
2. **2026-12-17 ~17:05:45**, `Scripts/check` on main at 7ad161b6 (log:
   `/private/tmp/claude-501/s/150444537011/scratchpad/main-check.log`, may be cleared).
   In the **first seconds** of the WrappaTests run (tests started 17:05:42; the patchers,
   pids 90431-90569, were spawned 17:05:45-46).
   - **Not two suites**: the Wine session's full check started at 17:09, after the kills.
   - The only other test process, `swiftpm-testing-helper` 48364 (pre-fix code), exited
     at 17:05:01, 44 s before. The stray-SIGTERM bug ran inside its test process, so it
     died with it.
   - The two `swift-package` processes then were `swift test` itself (one multicall
     binary), not a concurrent build; the build took 8 s.

## Ruled out

- **The kernel (jetsam, memory pressure, code signing)**: `log show` 17:04-17:23 had no
  `memorystatus`/jetsam kill and no kernel `CODE SIGNING` line; no `JetsamEvent` report
  in `/Library/Logs/DiagnosticReports` that day. amfid's lines then were the usual ad-hoc
  `-423` notes. (Still the answer if a recorded run shows no sender.)
- **`Container`** (post-fix): a handler's profile denies by default and a container's
  marker and control share a folder, so a handler is denied both or allowed both, never a
  member. Container rules are only given to a build step's handlers
  (`Builder+Execute.swift:111`, `RunnerStop.swift:29`); the victims were plan-time handlers
  (planning sandbox) and one `HandlerDriver` ran. Folders are UUID-named, never reused.
- **The tests' sweeps**: `killTagged` (`pgrep -f -- --tag=<tag>`) and `killLeftovers`
  (`pgrep -f <folder>`): every tag and folder holds a UUID.
- **wrappa ending a handler** (`HandlerProcess.end`): SIGTERM first, then 2 s + 10 s
  before SIGKILL; `signal()` is guarded by `reaped`. The victims got a bare SIGKILL
  within a second.
- **`HandlerDriver.deinit`**'s SIGKILL: its own unreaped child, only once the test is done.
- **A rebuild of the test handler mid-run**: none (its mtime, and no concurrent build).

## Reproduction attempts (none caught it)

- 2026-12-17 18:23-18:56: two full root `swift test` suites at once in two worktrees,
  twice (4 suites), under `eslogger signal`. No "signal 9". Every SIGKILL a test process
  sent went to its own child, its own tree's grandchild or its own test's orphan; none
  crossed suites; no copied handler got a SIGKILL without a SIGTERM first (the 145 bare
  SIGKILLs to `.build`'s `wrappa-test-handler` are `HandlerDriver.deinit`).
- 2026-12-17 19:24 and 19:34: `Scripts/check --record-signals` on main (7a3c19ad), the
  second while the "Test suite review and profiling" session ran a profiling build and
  tests at once. Both passed. Records: `.build/signals/20261217-192358.jsonl`,
  `.build/signals/20261217-193421.jsonl`.

## Leads not yet checked

- **A test sending a bare SIGKILL to a pid it may no longer own** (from the test review):
  `killRecorded` (`Tests/WrappaExecutorTests/HandlerProcessTests.swift:38-43`, a `defer`
  after the grandchild was confirmed dead), `HeldLock.stop()` run from both `defer` and
  `deinit` (`Tests/WrappaRuntimeTests/WrappaRuntimeTests.swift:97-104`),
  `Processes.swift:127` `waitpid` on a pid Foundation's `Process` owns. Pid reuse makes
  these unlikely; the sender would be the test runner.
- **`SpawnedProcess.signalGroup`** (`Sources/WrappaExecutor/Processes/SpawnedProcess.swift`
  ~220, 235): `killpg`, then `kill`; can it run after its process was reaped?
- **`ProcessIdentity.swift:29`** (`if isAlive { kill }`): does `isAlive` check the start
  time, or only that the pid exists?
- `ProcessTable.swift:79`, `CoreHandlerSession.swift:175/283/306`, `DiskImages.swift:331`,
  `WrappaLaunch`'s `LaunchProcesses.signal` and `LaunchHanded.swift:109`,
  `WineServer.swift:96-137`, `WineRunner+Programs.swift:85`, any `Process.terminate()`.
- Thread-pool starvation (test review): ~90 synchronous tests block in `usleep`/`poll`
  loops on Swift's cooperative pool, so plan/lint tests take 290-340 s under load. It
  explains slow tests and late `hello` timeouts, not a bare SIGKILL, but note it.

## What's in place to catch it (2026-12-17, on main from 7a3c19ad)

- **`Scripts/check --record-signals`**: `eslogger signal` (root, `sudo`) records every
  SIGKILL and SIGTERM with sender and target into `.build/signals/<time>.jsonl` (the
  tests' output beside it, `<time>-tests.log`), and ends by printing what was sent to each
  handler that exited before `hello`, or "nothing: … macOS ended it". Needs `jq`,
  `gtimeout`. Stopped by its own pid on exit; `gtimeout` ends it after 3 h regardless.
- **The failure message** names the handler's pid, how long it lived and the local time:
  "exited (signal 9) before it answered hello (pid N, 0.82 s after it started, at
  17:05:45.528)".
- **Tests tolerate load** (so real failures stand out): `testHelloTimeLimit`, 3 min, for
  every test's handlers and the launcher; `launch/block-run-timeout` 10 s.

## When it's caught

1. Keep `.build/signals/<time>.jsonl` and `<time>-tests.log` (copy them out of `.build`).
2. The report names the sender's pid and program. If it's the test runner
   (`swiftpm-testing-helper`/`xctest`), find which code: the leads above, then a hunt that
   logs a Swift stack at each `kill`/`killpg` (the stray-SIGTERM hunt did this:
   docs/historical-plans/2026-12-13-stray-sigterm.md, "How to hunt next time" and the
   2026-12-17 sections).
3. If nothing sent it, it's the kernel: `log show --start "<date> <time-5s>" --end
   "<time+5s>"` for `memorystatus`, `jetsam`, `CODE SIGNING`, and `JetsamEvent` reports.

## Caught (2026-12-17 23:46, by the test review's session)

**Reproduction**: `swift test --skip-build --filter LintFixtureTests` in a loop, nothing
else running: it failed once in 37 runs and once in 98 (each run about 0.5 s of tests).
The failure: `lint/code-lint-context-stage-as-planned`'s `bin/patcher` "exited (signal 9)
before it answered hello (pid 62345, 0.01 s after it started, at 23:46:48.130)".

**The sender is `/usr/libexec/syspolicyd`** (pid 559), from `eslogger signal`. Its log at
that moment (`sudo log show --start "2026-12-17 23:46:46" --end "2026-12-17 23:46:50"`):

    syspolicyd [com.apple.syspolicy.exec] Unable (errno: 2) to read file at <private> for pid: 62345 process path: <private> library path: (null)
    syspolicyd [com.apple.syspolicy.exec] Terminating process due to Malware rejection: 62345, <private>

**The target path eslogger gave is another case's**:
`…/wrappa-case-…/code-lint-unknown-option/bin/patcher`, though pid 62345 was
`code-lint-context-stage-as-planned`'s handler. Every placed test handler is a **hard link**
to `.build/…/wrappa-test-handler` (`HandlerFixtureTests`, since M5a on 2026-12-10;
`placeExecutable` since ed6c17a7, 2026-12-17 22:41, which also links the launcher), so all
the cases' handlers are one vnode, and the kernel names a process of it by whichever link
was last exec'd. Checked by hand: run `b/h`, exec `a/h` (a hard link to it), and
`proc_pidpath` of the `b/h` process says `a/h`. When that other case deletes its folder
just as syspolicyd scans the new process, syspolicyd's read of the path fails (ENOENT) and
it kills the process as a "malware rejection". Every sighting fits: the victims were
placed handlers, or (`TestHandlerRulesTests`) the `.build` handler itself, the same vnode.
Load makes the window wider; it isn't the cause.

Records: `.local/signals-caught/20261217-234101-lint-loop.jsonl` and
`…-tests.log` (copied out of `.build/signals/`). Scratch script that caught it (may be
cleared): `/private/tmp/claude-501/s/559763312771/scratchpad/catch-sigkill.zsh`.

**Fixes weighed** (Callum chose the second, 2026-12-18):
- Copies (each its own vnode): safe, but each new copy's first run waits for macOS's
  check, which is why the links were made (a handler case's one-second limits; the launch
  fixtures went from 518 s to 162 s with links).
- Keep the links, but never delete or rename one while the test process runs: a folder's
  cleanup leaves its placed links (and their folders), and a later run removes those of
  test processes that have ended.
- Not a link: a symlink would keep the vnode's name the build's, but the launcher finds
  its app from its own path, and handlers are hashed and copied as files.

