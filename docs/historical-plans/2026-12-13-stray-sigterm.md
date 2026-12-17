# The stray SIGTERM in WrappaTests: found and fixed (2026-12-13 to 2026-12-17)

Status: **fixed**: 25e8952e (`fix(builder):`, `Container.isMember`), verified 2026-12-17.
A `RUN`'s container, killing what was left as its step ended, could find every
sandboxed process on the Mac a member once its marker file was gone (see "2026-12-17,
15:10: caught, and the cause"). Kept as the hunt's record: parked on 2026-12-13, resumed
and solved on 2026-12-17. The separate, still unexplained `SIGKILL` of a handler before it
answers `hello` is not this bug; its notes are in
`.local/plans/in-progress/2026-12-17-handler-sigkill-before-hello.md` (Callum's clone).
Tools and evidence from 2026-12-13 are in `.local/tools/sighunt/` (see "Tools").

## The symptom

Now and then, during the root package's `WrappaTests` target, **the test process
(`swiftpm-testing-helper`) sends SIGTERM to a process that isn't its own**:

- 2026-12-13 ~15:2x: `Scripts/check` itself exited **143** (SIGTERM) about 66 s into
  `WrappaTests` (log: `evidence/check5-exit143.log`, last test lines before the cut:
  `aSessionStoresReaderIsRestoredWhileItHoldsTheSame`, `LayerBuildTests`).
- 2026-12-13 ~15:2x: two launch fixtures' launchers died of `signal 15` before writing
  anything (empty log, no `ui` records): `launch/environment` and
  `launch/waits-for-what-it-started` (`evidence/run2-launchers-sigterm.log`). Dying before
  the launcher's `QuitSignals` are installed means the signal came within moments of the
  launcher starting.
- 2026-12-13 15:51:48 (**caught**, see below): the test process SIGTERMed its
  grandparent.
- 2026-12-13 ~16:20: a `swift test --filter '^WrappaTests\.'` run under the wrapper
  exited 143 (hunt run 2, no backtrace: lldb had attached to the wrong process).

Also possibly related, **unconfirmed**: CI run 49059269878 (`Scripts/check --per-target`
on `macos-latest`) ran ~50 min then "The hosted runner lost communication with the
server"; no log kept (`BlobNotFound`).

## The catch (2026-12-13 15:51:48, eslogger)

Running `swift test --skip-build --filter '^WrappaTests\.'` under `sigwho` (pid 36418)
with `sudo eslogger signal` logging every signal on the Mac:

- Sender: **pid 36474, `swiftpm-testing-helper`, the test process of that very run**
  (its parent 36419 = `swift test`, whose parent is `sigwho` 36418).
- Target: **pid 36418, `sigwho`: the test process's grandparent**. One `kill()` to that
  pid alone, not a group signal (eslogger showed a single target; nothing else in the
  group was hit).
- About 65 s into the run (same moment as the 143 above), in a burst where the test
  process SIGTERMed many `Contents/MacOS/helper` processes (wrappa-test-helper copies in
  built apps), some orphaned (ppid 1), each in a session/group of its own (sid == pgid ==
  pid), started ~55 s earlier (`sleep 60s`-style helpers being ended at a test's or a
  build's end). Targets' fields: `evidence/eslogger-catch-targets.jsonl`; all signals
  around it: `evidence/eslogger-around-catch.txt`.
- The target's own fields: ppid 72594 (the shell that ran the loop), pgid = sid = 72594,
  responsible pid = itself (36418), started before the test process.
- Tests running at that moment (started, not finished): many, including the build,
  launch, handler and store fixtures, `OwnLauncherTests.aCallersLauncherRunsWineThroughTheLibrariesAlone`,
  `aLaunchHandlerChangedSincePlanningFailsTheBuild`, `aStartsFailWhenFailsTheBuildWithNoStepRunning`,
  `aWatchableChangedSincePlanningFailsTheStepArmingIt`, `buildsSharingACacheAtOnceEachBuild`
  (full list from `evidence/run6-caught.log`; the SIGWHO line is in it).

## When it happens, and when it doesn't

- **Seen 4 times in ~15 local runs, every time while another Claude session was busy on
  this Mac** (building in the shared `.build`, running the CLI's tests, committing).
- **Not seen in 8 local runs on a quiet Mac** (other session paused), nor with **3 copies
  of WrappaTests running at once** (one round, 3 runs), nor in **32 CI runs** (run
  49073818302 on branch `ci/sighunt`, 4 jobs × 8 runs of WrappaTests alone, lldb attached,
  heavily loaded 3-core runners).
- So load alone, and two runs of WrappaTests at once, don't seem to be enough. Something
  the other session did seems to matter: building (swapping binaries in `.build` under a
  running test? e.g. the launcher, the test helper or handler programs a test copies or
  runs from `.build`), or the CLI package's tests (`cli/Tests/wrappaTests/InterruptTests.swift`
  and `EndToEndTests.swift` signal processes), or something Mac-wide both touch.
  Not tested yet. Maybe it's also just rare and the clean streak is luck.

## Ruled out (by reading the code and the catch)

- **A group signal**: eslogger showed one target; `sigwho`'s group wasn't signalled.
- **Production pid handling** looks careful: `SpawnedProcess.signalGroup` checks it isn't
  reaped; `HandlerProcess.signal` checks `reaped`; `ProcessIdentity.signal` checks the
  start time; `LaunchProcesses.members` handles reaped roots (`exited`) and only trusts the
  responsible pid when the launcher is responsible for itself (never under tests).
- **WineKit's shutdown** (`WineProcesses.kill`) sends only SIGKILL; `PlainWineProgram.signal`
  checks `isRunning`.
- **RosettaKit** sends no signals.
- **`killTagged`** (test support) sends SIGKILL via `/bin/kill`, not SIGTERM.
- **`Container.members`** (sandbox check on the marker file) can't match an unsandboxed
  process; `sigwho` isn't sandboxed.
- **Launch ids** are UUIDs, so two launches can't share `WRAPPA_LAUNCH` markers.
- **Short TOCTOU windows** (scan, then kill): pids are handed out in order and wrap at
  99999. On this Mac a full test run went through ~100k pids in ~35 min, so a pid read
  milliseconds ago is never reused that fast. A pid held **minutes** after its process
  was reaped can be.

## Not yet checked (candidates)

- `Tests/WrappaTestcoreHandlers/TestcoreHandlers.swift` `stop(_:pid:)`: `kill(pid,
  SIGTERM)` on any pid it's given, no identity check (test-only code; runs in-process in
  debug builds).
- `RunnerProcess` (`for pid in programs.handedMembers() { Darwin.kill(pid, SIGTERM) }`)
  and `Container`'s `Handing` (what's handed to a started process).
- `HandlerProcess.sessionMembers(sparing:)` / `sparingNow()`.
- `CoreHandlerSession` (`program.signalGroup(SIGTERM)` at lines ~171 and ~304).
- `LaunchSession` paths that signal (`signalWhole`, `signalWhatItStarted`,
  `LaunchProcesses.signal`) when run **in-process** in WrappaTests.
- Anything that reads a pid from a file, lock or cache written earlier (a store lock's
  holder, a download cache lock, a state file), since a pid kept minutes or a run apart can
  name anything after the counter wraps.
- Why the target is the **grandparent** each time (the 143 killed `Scripts/check`, the zsh
  above `swift test`; the catch hit `sigwho`, above `swift test`). Something that walks
  `parent` twice, or takes a process's parent's parent? Or coincidence of which pid got
  reused?

## Fixed along the way (committed, f9e4678 on local main, not pushed as of writing)

`test: a reaped process's pid is never signalled or waited for again`:

- `Tests/WrappaTestSupport/HandlerDriver.swift`: its `deinit` sent SIGKILL to and
  `waitpid`ed its handler's pid even after `waitForExit` had reaped it. Now a `reaped`
  flag stops both.
- `Tests/WineKitTests/FakeWine.swift`: `hasEnded` forgot a program reaped elsewhere
  (`waitpid` < 0) without dropping it from `started`, so the deinit could SIGKILL/wait a
  stale pid.
- `Tests/WrappaTests/WineExtrasHandlersTests.swift`: `theStandInCurlHandsOverItsURLAndFile`
  used `Process.waitUntilExit()`, which **hung the whole run for 10+ min** once (the stand-in
  curl had exited but Foundation never saw it: its status was reaped by someone else).
  Now `awaitExit(process)` with a time limit. Evidence: `evidence/hang-sample-curl-test.txt`.
  The other `waitUntilExit()` calls in tests (`grep -rn 'waitUntilExit()' Tests`) can hang
  the same way.

These may or may not have been the cause; the strays were still seen after them (the
catch was with them in place).

## How to hunt next time

Only with **no other agent using this Mac** (or prove the interference by running the
suspect activity on purpose: e.g. `(cd cli && swift test)` or a `swift build` in the
main checkout while WrappaTests runs in a separate worktree).

1. Use a separate worktree with its own `.build` (`git worktree add --detach
   ../wrappa-sighunt HEAD`), so builds in the main checkout can't swap binaries under the
   test or block on SwiftPM's lock.
2. Build `sigwho` (`clang -O2 -o sigwho .local/tools/sighunt/sigwho.c`).
3. Run `hunt.sh` (one run at a time through `swift test`, lldb on the test process whose
   grandparent is the wrapper) or `hunt2.sh` (N copies at once, running
   `swiftpm-testing-helper` directly). Adjust their hard-coded paths first.
   - lldb works: `swiftpm-testing-helper` has `get-task-allow`. Put breakpoints on
     `-s libsystem_kernel.dylib -n kill` and `-s libsystem_c.dylib -n killpg` only; a bare
     `-n kill` also matches Swift methods named `kill`, whose condition lldb can't parse,
     and it stops there (false hits).
   - Running the helper directly needs `DYLD_FRAMEWORK_PATH` (Xcode's
     `Platforms/MacOSX.platform/Developer/Library/{Frameworks,PrivateFrameworks}`) and
     `DYLD_LIBRARY_PATH` (`.build/out/Products/Debug` and
     `Platforms/MacOSX.platform/Developer/usr/lib`), set **inside** the `/bin/sh -c`
     command: macOS strips `DYLD_*` when it runs a protected binary like `/bin/sh`.
     Arguments as `swift test` passes them: `--test-bundle-path <B> --filter
     '^WrappaTests\.' <B> --testing-library swift-testing`.
   - Use `taskpolicy -b` so the hunt yields the CPU.
4. **`sudo eslogger signal` names every signal's sender, but don't leave it running**:
   two instances left running for ~50 min made Homebrew programs (cog, jq, gh, swiftlint)
   hang at launch in dyld's code-signature check, for every session on the Mac. Stop it
   (`sudo pkill -x eslogger`) as soon as a catch is in. Note the background task's exit
   doesn't mean eslogger exited: check with `pgrep -fl eslogger`. `filter.sh` turns its
   JSON into one line a signal.
5. On CI: `ci-hunt.sh` + `ci-sighunt.yml` (a workflow on a throwaway branch, uploading
   all logs as artifacts). It never reproduced there (32 runs).

## CI's own failures (separate from the stray signal)

Every WrappaTests run on `macos-latest` (Xcode 26.6, 3 cores) failed, consistently, on:
the `handlers/` fixtures (182 issues over 32 runs), `buildsSharingACacheAtOnceEachBuild`
(30 of 32 runs), `aStartsFailWhenFailsTheBuildWithNoStepRunning`, and a few `build/` and
`launch/` fixtures. Two runs' logs are in `.local/tools/sighunt/evidence/ci/` (run 49073818302's artifacts expire).
Being worked on separately.

**Resolved 2026-12-17** (CI green on main from fc857440). Causes, all fixed: wrappa's timers
on `DispatchQueue.global()`, starved on a loaded Mac (now `timerQueue`, an overcommit serial
queue); Swift Testing running every case at once on 3 cooperative threads, so wall-clock
limits expired (`Scripts/check` caps it, `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH`,
two a core plus two: WrappaTests 272 s with failures down to ~130 s, none); a fixture's
`cleanUp()` stuck in `waitUntilExit()` on an outside helper wrappa had reaped in-process;
`whenTrustedItFindsWhatNothingElseWould` reading the runner's real pid 900. Reproduced and
checked in a tart VM on kiya sized like CI (3 cores, 7 GB): `wrappa-check`, TART_HOME
`/Volumes/1TB SSD/wmb/tart`. The stray SIGTERM itself is still unexplained.

## Tools (`.local/tools/sighunt/`)

| File | What |
| --- | --- |
| `sigwho.c` | Runs a command as its child; logs the sender (pid, path) of SIGTERM/INT/HUP it gets, then carries on |
| `canary.c` | Keeps spawning short-lived children that log any signal's sender (unused: eslogger did the job) |
| `filter.sh` | eslogger JSON → one line a signal (`time sig N from pid exe -> pid exe tppid P`) |
| `hunt.sh` | WrappaTests via `swift test` under sigwho, lldb attached, repeated |
| `hunt2.sh` | N copies at once, the helper run directly, lldb on each |
| `ci-hunt.sh`, `ci-sighunt.yml` | The CI version (branch `ci/sighunt`, deleted after) |
| `evidence/` | The logs quoted above |

## New lead (2026-12-13 evening): a program frozen at once

`launch/quit-kills-what-ignores-sigterm` failed twice in a row in the `wrappa-pool`
worktree (and once in an earlier hunt run). Its program started (the launch log says
`started the program MacOS/tool (pid …)`), yet `tool.sh`'s first command, `touch
"$HOME/ready"`, never ran in 60 s, and the launcher was SIGKILLed after 120 s. A process
that freezes straight after it starts fits a **stray SIGSTOP** (macOS: 17) as well as a
stray SIGTERM fits the launchers that died: `Container.kill` sends `SIGSTOP` to every
member it finds, then `SIGKILL` and `SIGCONT`. If a member list ever holds a pid that's
since been reused, that's a stray SIGSTOP (and SIGKILL). Worth checking with eslogger (it
logs SIGSTOP too; mind the warning above about leaving it running).

### Resolved: not frozen, the launcher was slow to start (2026-12-13 20:36)

Traced (the fixture's `tool.sh` logging to a file outside the test's folders): the program
ran `touch "$HOME/ready"` with the right `HOME`, exit 0, and the file existed at exactly the
path the test then reported as "never appeared". The test's 60 s deadline starts when it
starts the launcher, and **the launcher took 48–71 s to start its program** (launcher vs
program start times, from `ps etime`, in three caught cases). The launch log's first line
("launching …") comes just before the program starts, so the time goes before wrappa's
launch code runs: the launcher process starting up. Leading theory, not yet confirmed:
macOS assessing each freshly copied executable on its first run (the 17 MB launcher copied
into each test's app; handler binaries in temporary folders, whose "didn't answer hello
within 60 s" may be the same thing), queuing up under load. A quick benchmark of 40 fresh
copies of the 53 KB test helper at once was fast (under 1 s), so size or signing may matter.
**Benchmark the launcher only with `--headless` and a real app, in a Screen Slots login**:
the launcher has no `--version`, and without `--headless` it starts as a GUI app on the
person's screen (it did, 40 copies, 2026-12-13 ~20:38).

The test side: such a failure then leaves the program running as an orphan (the test
SIGKILLs the launcher after 120 s, and the program ignores SIGTERM by design). Two were
found and killed after these runs.

### Confirmed: first runs of fresh launcher copies are slow (2026-12-13 ~21:15)

Measured headless (safe outside a slot), a trivial app built by the CLI, 20 copies of the
app started at once, each with a home of its own:

| Copies | First run (median / max) | Same copies again |
| --- | --- | --- |
| `cp -R` (new files) | 4.4 s / 7.5 s (another round 2.4 s / 4.3 s) | 0.07 s / 0.09 s |
| launcher as an APFS clone (`cp -c`) | 2.4 s / 4.3 s | |
| launcher as a hard link to an already-run copy | 0.23 s / 0.24 s | |
| stripped launcher (10.8 MB, not 17.7 MB), new files | 1.9 s / 3.1 s | |

So macOS assesses an executable per file on its first run (a hard link, the same file, is
fast; a clone with the same content is as slow as a copy), and it queues under load: 20 at
once on a quiet 10-core Mac already costs seconds, so a full test run (many fresh apps and
handlers at once, on 3 cores on CI) reaching 48–71 s fits. Size matters somewhat (stripping
the launcher's symbols saves 40% of its size and ~25% of the time); the 53 KB test helper is
fast. The launcher is built `swift build -c release` universal and not stripped
(`Scripts/rebuild-launcher`).

Fix candidates: the tests' deadlines counted from the program starting (the launch log's
first line), not the launcher's spawn; fewer fresh launches at once (`RunLimiter`); a
stripped launcher (helps real apps' first launch too). Not decided.

### Research: what scans, and can we know when it's done (2026-12-13 ~21:30)

- **What:** on the first exec of a file, syspolicyd runs a Gatekeeper assessment; an ad-hoc
  signed binary "isn't exempt", so syspolicyd has XprotectService scan the whole file
  (YARA) while the kernel **holds the exec** before any of the program's code runs. The
  verdict is then cached (kernel log on the next run: `evaluation result: … exec, allowed,
  cache`). Seen here too: XprotectService 55–70% CPU and syspolicyd during our 20-copy run.
  Cost reported elsewhere ≈ 0.12 s + 6.6 ms/MB per binary, apparently one at a time.
- **Cache key: per file.** Measured: a hard link to an already-run launcher is fast (0.23 s);
  an APFS clone (same content, new inode) is as slow as a copy. Reports elsewhere suggest the
  cdhash matters too (a re-signed copy rescans). No xattr marks a scanned file (checked).
- **No API says "scan finished".** Only a live `log stream --level debug` shows syspolicyd's
  `scan finished, waking up any waiters` (not `log show` afterwards). `spctl --assess
  --type execute` does **not** pre-warm it (measured: launches after it just as slow,
  2.36 s vs 2.38 s median). Reading the file, or running it as `sh file`, doesn't scan; only
  exec does.
- **Mitigations reported:** System Settings → Privacy & Security → Developer Tools (add the
  terminal or runner; `sudo spctl developer-mode enable-terminal` shows the pane): reported
  to exempt its children from XProtect, but no before/after numbers found, some still see
  slowness, it's per machine (can't ship in the repo), and untested on GitHub's hosted
  runners (this Mac: `DevToolsSecurity -status` → disabled). Disabling SIP removes the
  scan (not an option). Fewer/smaller fresh binaries, and reusing one file (hard link or the
  same path), avoid it.
- **So the best signal of "the scan is over" is the program's own first line running**: a
  `started` record the launcher writes first thing in `main` with `--record-ui` (proposed),
  and, for handlers, their `hello`.

Sources: lapcatsoftware.com/articles/2025/5/1.html and /2024/2/3.html; github.com
heyJordanParker/php-sharp#995 (log trace, cost model); mentaldesk/a-team#730;
Falconiere/toolu-ghrunner#107; nexte.st/book/antivirus-gatekeeper.html.

## 2026-12-17: another look

- **No catch with eslogger** during one WrappaTests run overlapping another session's
  tests (the docs session's `swift test`): no test process signalled any process older
  than itself, and the run passed. Evidence:
  `/private/tmp/claude-501/s/182940148349/scratchpad/es-signal.json` (scratch, may be gone).
- **The responsible pid doesn't pick the target out.** Under VS Code's remote server
  (`.vscode-server`), `responsibility_get_pid_responsible_for_pid` gives every process
  itself, up the whole chain (shell, claude, node), so "responsible for itself" fits any
  process here. A side effect: in-process launches in tests trust the responsible pid
  (`isTrusted(for: getpid())` is true); the comment at
  `Tests/WrappaExecutorTests/LaunchProcessesTests.swift:347` assumes it never is. Harmless
  as far as read: a match needs `responsible(for: pid) == launcher`, which only the
  launcher itself meets.
- **`LaunchProcesses.members` can't be the sender**: it reads only processes started no
  earlier than the launcher, and the targets were older.
- **A false lead to avoid**: a background task's process group is SIGTERMed when its Claude
  conversation is compacted or ends, so a hunt started from a conversation dies with it
  (`SIGWHO: signal 15 from pid … (?)`, its child ending 15). Run long hunts from a
  conversation that stays up, or detach them (`nohup`, `setsid`).
- **Still unchecked senders**: `TestcoreHandlers.stop` (`kill(pid, SIGTERM)` on a pid
  possibly reaped), Foundation `Process.terminate()` / `kill(process.processIdentifier)` in
  tests on a child wrappa reaped in-process, `RunnerProcess.handedMembers`, pids read from
  files or locks.
- `hunt3.sh` (scratchpad; worktree `../wrappa-sighunt` with its own `.build`): up to N
  runs under `sigwho`, lldb breaking on `kill`/`killpg` aimed at the wrapper, `swift test`,
  0 or -1.

### 2026-12-17, later: the hunt had been attaching to the wrong process

`swift test` starts **two** `swiftpm-testing-helper … --testing-library swift-testing`
processes: the first exits within moments (listing the tests), the second runs them. A
hunt that attaches to the first helper it finds gets `attach failed: no such process`
and then runs blind, with no breakpoint, the likely cause of 2026-12-13's run 2 as
well. The scratch `hunt3.sh` now waits 3 s and attaches only to a helper that's still
alive. Restarted 12:29 with 6 runs; lldb attached (`h3-lldb1.log`).

Static review this session also ruled out, for the caught case (a live process older
than the test process): every stale-pid sender (a reused pid is always newer than the
process that had it), `Container` (sandbox_check gives 0 for these unsandboxed
processes) and `LaunchProcesses` (drops what's older than the launcher, always the
test process). Seen on the way, checked and harmless: `LaunchHanded.roots` keeps a reaped
handler's pid as a running root until the step is sealed, so a process that reuses
it is listed as the step's in that window, but only to split the step's processes into
handed and own (a stranger can't join a lineage), and nothing signals the step's own
before sealing; once sealed the roots count as exited.

### 2026-12-17, afternoon: lldb dropped, every kill logged instead

- **lldb was unreliable even attached to the right helper**: a conditional breakpoint on
  `kill` stopped when its condition was false, lldb then exited, and left the test process
  stopped (state `T`) from 12:57 to 13:42. The kill had gone through; nothing was
  signalled. So no more debugger.
- **Now**: in the worktree `../wrappa-sighunt` (hunt-only, never committed), every
  `kill(`/`Darwin.kill(`/`killpg(` in Sources/ and the test targets (39 sites) calls
  `huntKill`/`huntKillpg` (`HuntKill.swift`, a copy in each module that kills). With
  `WRAPPA_HUNT_LOG` set it logs, with `Thread.callStackSymbols`, any signal aimed at pid
  ≤ 0, at the test process itself, or at a process started before the test process, then
  sends it. Not covered: Foundation's `Process.terminate()`, `killTagged`'s `/bin/kill -9`.
  Scratch `hunt4.sh N`: up to N runs of `swift test --skip-build --filter '^WrappaTests\.'`
  under `sigwho`, stopping on a HUNT or SIGWHO line.
- **Run 1 (13:43–14:13): no catch**; no HUNT line, sigwho not signalled. Its failures under
  load were `build/runner-build-timeout`, `build/wine-build-fake-busy-signal`,
  `handlers/signature-time-limit`, `launch/wine-launch-server` and
  `ReturnedKindWorkTests` (a time bound); the revision, core-module and launcher
  staleness failures are the hunt's own edits. Run 2 was stopped soon after 14:13 for the
  docs session's full check.
- **Not this bug**: the docs session's `ModuleToolTests` "exited (signal 9) before it
  answered hello" was its own subagents relinking `wrappa-test-handler` in main's `.build`
  while the check ran it through a rules script's `#!`.

### 2026-12-17, 15:10: caught, and the cause

**Caught** (hunt4 run 2, `h4-hunt2.log` in the scratchpad): the test process sent
`SIGKILL` to `appstoreagent`, `com.apple.ColorSyncXPCAgent` and `colorsync.useragent`,
all older than it, from `Container.signal` ← `ProgramRunner.end`'s delayed `SIGKILL`
(a `timerQueue.asyncAfter` of `Container.grace`).

**Cause: `Container` membership racing the folder's removal.** A member is a process
denied the marker and allowed the control. A missing marker reads as denied to *every*
process, unsandboxed ones too (checked with the scratch `sbx`: marker gone, control
there → `1` and `0` for a plain zsh and for these agents). `rawMembers` checks both files
exist once, then scans every process on the Mac; `member(_:)` and `handOver` don't check
at all. `ProgramRunner.end` schedules its `SIGKILL` scan for the same moment `stop()`'s
grace ends and the step's `defer { container.remove() }` deletes the folder, so a scan
that overlaps the removal (longer under load: more processes, slower checks) matches
every process it checks after the marker goes, and signals them. The immediate
`SIGTERM` scan can race a removal the same way: the 2026-12-13 catch (the grandparent,
older and alive) fits.

**Fix**: `isMember` trusts a match only if the marker and control still exist after the
two checks (the folder's name is a UUID's, so a gone marker never comes back). Test:
`ContainmentTests.nothingIsAMemberOnceTheMarkerIsGone` (fails without the fix).
Done in `../wrappa-flaky` (branch `fix/flaky-under-load`).

The earlier "Container is ruled out" assumed the files exist; it holds only while they do.
Likely victims besides: tests that fail only under a full run (a watcher's or handler's
process killed), e.g. `build/wine-build-fake-busy-signal`, which never fails alone.

## 2026-12-17, 17:05: verified, and landed

The fix (`Container.isMember` trusts a match only if the marker and control still
exist after both checks) landed on main as 25e8952e, with
`ContainmentTests.nothingIsAMemberOnceTheMarkerIsGone` (fails without the fix).

The hunt ran again with the fix applied in its worktree: two full WrappaTests runs
(16:04-16:30 and 16:30-17:05), the second while another full `Scripts/check` was loading
the Mac, so harder than the run that caught it. Neither logged a `SIGWHO: signal` or a
`HUNT` line. (Run 2 printed "CAUGHT", but only because `h4-hunt2.log` was still the 15:10
catch's file, byte for byte; the script didn't clear old logs.) The hunt worktree is
removed.

Not proof, since the bug needed load and luck, but the cause is understood, the test
reproduces it deterministically, and the fix closes it. Watch `wine-build-fake-busy-signal`
and the other load-flaky fixtures: some may have been this bug's victims.

