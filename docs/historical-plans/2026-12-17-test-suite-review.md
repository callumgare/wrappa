# Test suite review and profile (2026-12-17)

A review of every test target in both packages, a profile of where the time goes, and
a proposal for splitting CI. Findings come from five read-only reviews (one per area)
whose main claims were checked against the code, plus measured runs in a worktree at
7a3c19ad. "Verified" means checked in the code or measured; "lead" means plausible but
unconfirmed.

## 1. Where the time goes

### CI today (run 50006707239, one macOS job, 3 cores, 10.5 min)

| Phase | Time |
| --- | --- |
| root build (with tests) | 155 s |
| WrappaTests | 145 s |
| api docs: `dump-symbol-graph` (a second full build) | 104 s |
| cli build (compiles the root library a third time) | 70 s |
| PackageTests | 24 s |
| WrappaExecutorTests | 25 s |
| WineKitTests | 16 s |
| every other target, lint, format | < 40 s together |

Everything runs one after another in one job.

### Measured locally (10 cores)

WrappaTests run **serially** (`SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1`, event
stream timings): **1093 s** of work inside CI's 145 s.

| Suite | Serial time | Cases | Median case |
| --- | --- | --- | --- |
| LaunchFixtureTests | 518 s | 150 | 3.13 s |
| BuildFixtureTests | 374 s | 393 | 0.43 s |
| StoreFixtureTests | 55 s | 40 | 0.34 s |
| PlanFixtureTests | 32 s | 410 | 0.01 s |
| HandlerFixtureTests | 27 s | 92 | 0.03 s |
| LintFixtureTests | 8 s | 182 | |
| everything else | ~75 s | | |

The slowest single cases (12–14 s) all wait out a real grace or timeout:
`build/proc-run-daemon-stopped`, `build/proc-run-leftover-child-stopped`,
`launch/block-run-timeout`, `launch/sig-quit-stops-on-body-step-after-grace`,
`build/runner-build-stop-never-answers`, `launch/runner-launch-timeout-spares-handed`,
`build/watchable-build-unwatch-never-answered`.

## 2. Speed-ups, biggest first

1. **Hard-link the launcher in launch fixtures (measured: 518 s → 162 s serial).**
   `LaunchFixtureRun.makeApp` (`Tests/WrappaTests/LaunchFixtureTests.swift:179`) copies
   the 12.9 MB debug launcher to a new path for every case, so macOS's first-run check
   runs 150 times. `linkItem` (falling back to `copyItem` across volumes) took the median
   case from 3.13 s to 0.68 s; all 150 cases still pass. Measured with the C test
   helper: a fresh copy's first exec costs 50–300 ms, a hard link's nothing. The same
   applies to `LauncherTests`' `FakeApp` (`LauncherTests.swift:36`), `ADD $HELPER` cases
   and `InstallCase.startRunning`.
2. **Stop blocking the cooperative pool (flaky as well as slow; see 3.1).** This is
   the reason more parallel width makes the suite *slower*: with 22 tests at once on 10
   cores, WrappaTests took 499 s, against 145 s at width 8 on CI's 3 cores. Pure
   in-process plan cases took 290–360 s of wall time.
3. **Make grace and timeouts injectable.** `Container.grace` is a fixed `static let 10`
   (`Sources/WrappaExecutor/Containment/Container.swift:24`). `ContainmentTests` is
   `.serialized` and two of its tests each wait 10 s or more, so they make up about 20 s
   of the executor target's 25 s. The 12–14 s fixture cases above wait out the same
   grace. Pass the grace in (default 10, with one test that the default is 10, citing
   the doc) and use about 1 s in tests. The same goes for `HandlerProcess.exitAfterClose`
   (2 s) and `closeWait` (2 s) where they aren't what's tested. Drop `.serialized` from
   `ContainmentTests`, `ShutdownTests` (WineKit) and `ClosingTests`: each test has its
   own root.
4. **Cache doc headings in `everyCitationResolves` (PackageTests 23 s → ~2 s, verified).**
   `Citations.problem(with:root:)` (`Tests/WrappaTestSupport/Citations.swift:114`)
   re-reads and re-parses the cited doc for each of about 3,200 citations.
5. **`CoreModuleTests.theCheckFailsOnAGeneratedFileNoModuleWrites`.** It copies
   `Sources/` (16 MB) and runs `Scripts/rebuild-core-modules`, which runs `swift format`,
   four times. The first and last `--check` repeat other tests. Keep the failing check
   and one write, copy only `Sources/*/*.swift` and `Modules`, and give the script a
   mode that skips formatting.
6. **Skip signing in fixture builds that don't check it.** Every launch case builds the
   app (which ad hoc signs the universal launcher, then the app) and then replaces the
   launcher. Use a test-only `.none` signing unless a case checks `codesign-verify` or
   `signatures`.
7. **Smaller items.**
   - `make-archives.sh` rebuilds its archives on every run (32 cases, some with
     `hdiutil`): cache them by the script's hash.
   - `DocExampleTests` lints about 240 doc blocks one after another in two tests: make
     them parameterised.
   - `KitPublicAPITests` runs a cold `xcrun swiftc -typecheck`: give it a module cache
     path, or move it to the api-docs job.
   - `HighlightSpansTests` walks the whole repo, including `.build` and `node_modules`.

## 3. Flakiness

### 3.1 Blocking waits on Swift's cooperative pool (high; flagged by three reviewers)

`runProgram` (`Tests/WrappaTestSupport/Processes.swift:14`) waits in a `usleep` loop for
up to 600 s. `HandlerDriver.receiveLine` and `waitForExit` block in `poll`/`usleep` for
up to 300 s and 120 s. `HeldLock`'s loops, `killTagged` (`pgrep` then `kill`) and the
CLI's `runWrappa` do the same. About 90 synchronous `@Test`s, which Swift Testing runs on
the same pool, call these.

The pool has one thread per core, so 3 on CI. A few of these at once stall every other
test's continuations, *and the builder's own async timers* (`--timeout`, the hello
limit, watchers, quit grace). Wall-clock assertions and backstops then fire.

*Corrected while implementing:* `Sources/Wrappa/Signing.swift:196-197` does block
(`readDataToEndOfFile` + `waitUntilExit`), but the builder already calls `Signing.sign`
through `Builder.offThePool` (`Builder.swift` ~169), so no library fix is needed. Other
blocking calls remain in `Sources/` (`Installing.swift`'s `usleep`, `waitUntilExit` in
`LauncherResource`, `RosettaInstaller`, `Winetricks`, `DiskImages`, `StoreCatalog`); they
weren't part of this review and are left as a possible follow-up.

Fix:
- Add async `runProgram`/`waitForExit` built on `awaitTermination`, and give
  `HandlerDriver` an async reader (a `DispatchSource` or its own `Thread` with a
  continuation; `LayerStoreTests:244` already does this).
- Make the callers `async`.
- Add a swiftlint custom rule that bans the blocking helpers in tests.

### 3.2 Seen failing in the stress run

- **`WineHostKitTests.RightsTests`: all six failed together** (verified). The test
  driver, a freshly built binary, printed nothing within `OutsideDriver.line`'s 10 s
  (`Tests/WineHostKitTests/OutsideDriver.swift:50`), because macOS's first-run check
  under load took longer than that. On a quiet machine the target passes in 0.7 s. Give
  the first line a 60 s+ backstop, as the rest of the suite does for first runs.
- **Fake-tool disk-image tests wait on the real Mac-wide lock** (measured 37 s each
  while another suite held it). `DetachingTests` and `DiskImagesTests` use fake tools,
  but `HDIUtilImaging.detach` still `flock`s `/tmp/wrappa-disk-image-attach.lock`, with
  up to 30 min of `lockWait`. Put the lock's path in `DiskImages.Tools`, so the fakes
  use their own.

### 3.3 Races settled by sleeping, and backstops too short

- `HandlerChangedTests.swift:24`: the test must append to `bin/later` within the
  handler's `sleep 2`. Use a marker file the handler waits for.
- `InstallingTests.swift:186`: needs `/bin/sh` plus the helper started within 300 ms.
  Spin until first seen (60 s backstop), then watch for 0.3 s.
- `BuildSignalsTests` `:146`, `:87`, `:252/255`: `sleep 2/3/0.6` stands in for the 0.25 s
  watcher. `:126` is a negative test that also passes when the watcher is merely slow;
  add a control signal that must trigger.
- `LaunchSessionTests.swift:121` and `LaunchStepsTests.swift:95`: they sleep 200–300 ms
  then quit, so under load the quit can come before the program starts. Wait for
  `session.running` instead.
- `LaunchWindowTests.swift:70`: `sleep 1; exit 3`, so the window has to be seen within
  1 s.
- `ExecuteWorkTests.swift:97,118,212`: sleeps stand in for "the call has started".
  Use a `Gate`.
- `DownloadTests.swift:166-177`, `aHashsLockIsWaitedFor`: passes even if the lock
  doesn't block whenever the waiter starts late.
- `WineRunTests.swift:79-83`: a 2 s polling budget. `StoreRemovalTests.swift:161` and
  `MountRemovalTests.swift:140`: 1 s. Raise them to a shared 60 s constant.
- `LaunchProcessesTests.swift:141,172,237`: wait 10 s for a ready file and **never fail**
  if it doesn't appear, so the test passes without testing anything.
- `InstallFixtures.swift:122-127`: waits 10 s for a new-path helper, then carries on
  without a word.
- `WineHostKit` `HandshakeTests:42`, `RightsTests:118`, `MessageTests:118`,
  `WindowHostTests:95,154`: "nothing arrived after 50–200 ms" negatives. Send a barrier
  message and wait for it; Mach delivers in order.
- `stores/store-remove-refused-while-locked/result.json`: `"within": "5s"`.
- `build/runner-build-block-timeout`: two `sleep 0.8` steps under `--timeout=1s` pass
  for the wrong reason when one step alone overruns.

### 3.4 Hangs instead of failures

There's no `.timeLimit` on the build, plan, lint, handlers or fmt fixtures, or on
`CoreHandlerSessionTests` (`await assigned.wait()` with no backstop, and the watch task
swallows errors with `try?`). The same goes for `FakeWine.stopServer`'s loop,
`OutsideDriver.finish`'s `waitUntilExit()` and GenCLIDocsTests' `dumpHelp()`
(`readDataToEndOfFile` + `waitUntilExit`). A hang runs into CI's 90-minute job timeout.

### 3.5 Kills of pids the test may no longer own (lead for the SIGKILL hunt)

- `killRecorded` (`HandlerProcessTests.swift:38-43`) SIGKILLs a grandchild in a `defer`,
  *after* the test has asserted it is dead.
- `HeldLock.stop()` runs twice, from `defer` and from `deinit`
  (`WrappaRuntimeTests.swift:97-104`), and `Processes.swift:127` can `waitpid` a pid that
  Foundation's `Process` owns.
- `killTagged`'s `pgrep -f -- --tag=<name>` is an unanchored regex. A store fixture whose
  name is a prefix of another's would kill that test's helpers. The tags carry no run
  id, so two checkouts testing at once could kill each other's.

Fix: kill only through `ProcessIdentity` (pid plus start time), never stop twice, and add
a UUID to every tag. The other session ruled out the container lead and the kernel
lead; this is the one left open.

## 4. Tests that don't test what they claim

- **Error-code-only cases.** 18 build cases' `error.json` is just
  `{"code": "step-failed"}`, which any failing step satisfies:
  - `build/proc-program-other-in-folder-refused` passes if `tool-a` isn't found.
  - `build/proc-timeout-fails-step` passes if the helper is missing.
  - `build/error-run-write-outside-app` has no `after.absent` for the escape path.
  Add `message-contains`, and have a meta-test refuse a bare `step-failed`.
- **`build/error-run-network-none` reaches the real internet** (verified). It curls
  `https://example.com/`, so on a runner without network it passes whether or not the
  sandbox works, and a broken sandbox makes the suite reach the internet. Point it at
  the case's local `$SERVER` and assert curl's error.
- **Lint warnings are unconstrained** (verified). 160 of the 182
  `lint/*/diagnostics.json` files have no `warnings` key, including the `clean-*` cases.
  Treat a missing key as `[]`.
- **`plan/wine-plan-busy-signal/plan.json`** asserts only the stage names, not the
  signal its `about` describes. Audit plan.json files under ~60 bytes against their
  `about`.
- **`case.json` keys are never checked**, so a typo silently turns a check off. Add a
  meta-test of the allowed keys and file names per area.
- **`StoreFixtureTests` reimplements the CLI's argument parsing and exit codes**, so its
  `docs/cli.md` citations test the test. Move those cases to `cli/`, or drop the
  citations.
- **Tests that pass with zero cases.**
  - `cli/Tests/wrappaTests/HashTests.swift:12-15` uses `try? contentsOfDirectory ?? []`.
  - `BoundaryTests.swiftFiles` returns `[]` when enumeration fails.
  - `CoreModuleManifestTests` loops over a filter that could be empty.
- **The AppKit boundary test checks a hand-written list of 10 targets**
  (`BoundaryTests.swift:39-56`), not "everything but the launcher and WineHostKit", as
  AGENTS.md says it enforces. Derive the list from `package.paths`.
- **Syntax-test helpers index `[0]` after a non-requiring `#expect`**
  (`WrappaSyntaxTests/Helpers.swift:56-61`, about 48 sites). A parser regression traps
  and kills the whole test process. Use `try #require`.
- **Weak or tautological checks:**
  - `ShutdownTests.swift:198`: `cpuTime() >= 0` can't fail.
  - `WrappaTests.swift:6`: `targetBuilds() {}` is an empty test.
  - `SetAsideTests:27` accepts any error.
  - `SpecAgreementTests.swift:43`: `contains("--key")` also matches `--key-file`.
  - About 20 `problem(with:) != nil` checks in `KindsTests` never say which problem.
  - `ExecuteWorkTests.swift:188` only checks `outcome != nil`.
- **Negative checks that pass when slow:** `LayerStoreTests:244` (a 200 ms sleep
  assumes the race happened), and the WineHostKit sleeps in 3.3.
- **The real-`hdiutil` suite never runs automatically.** It's opt-in by design
  (`WRAPPA_TEST_DISK_IMAGES=1`, implementation-notes, agreed in M6 Q27), but nothing
  runs it. A CI job of its own suits it: a fresh runner can't wedge anyone.
- **The harness breaks under a symlinked checkout path** (seen: 11 plan cases failed in
  a worktree under `/tmp`). The expected paths resolve symlinks and the planner keeps
  them as given. Worth deciding which is right for a project reached through a link.
- **Duplicates.**
  - `everyScriptHandlerAnswersHello` is in both `TestHandlerTests:139` and
    `TestHandlerRulesTests:275`.
  - Detach escalation is tested in both `DiskImagesTests` and WineKit's
    `DetachingTests`.

## 5. Brittle checks

**`theExpectedSpansAreCurrent` caused 4 of the last 5 CI failures.** It keys doc
examples by line number (`docs/execution-model.md:229`), so any edit above an example
makes the file stale. Its fixture sample is `stride(by: count / 100)` over a sorted
list, so adding any fixture shifts the sample too. Fix:
- Key a doc example by the slug of its nearest heading plus an index.
- Sample fixtures by a stable hash of their path.
- Compare per case, so the failure names what's stale.

## 6. Structure

- **Shared waiting helpers.** `finishing`, `waitUntil`, `Gate` and `Once` live only in
  `WrappaExecutorTests/Waiting.swift`. Polling loops are rewritten in a dozen places,
  with backstops anywhere from 1 s to 600 s. Move them to `WrappaTestSupport`, with one
  backstop constant and async process helpers.
- **Split WrappaTests (79 files) by cost**, with its shared helpers (`FlowCase`, `Bench`,
  `FakeApp`, `building()`, `temporaryFolder`, `leftovers`) in a test-only library:
  - planning, in-process: Flow, Values, Lint, Stages, DocExample and similar;
  - builds;
  - handlers;
  - the launcher;
  - repo checks: staleness of generated files, revisions, citations, spans and spec
    agreement, which are now spread over PackageTests, WrappaPlannerTests and
    WrappaTests.

  The fixture suites can stay where they are: `--filter` on their suite names shards
  them without a new target.
- **The CLI tests duplicate `waitForExit` and `makeTree`, and the copies have
  drifted.** The root package can't depend on a path package, so accept the copies but
  name one canonical, or move the CLI's tree building onto its own JSON reader.
- **Temporary folders leak** in `RosettaInstallerTests.helper()` and one
  `UnpackerTests` case. Use one `TemporaryFolder` (with `deinit`) from
  `WrappaTestSupport` everywhere.
- **A property test over the real corpus** of about 630 `.wap` files (docs, modules,
  fixtures):
  - `fmt` is idempotent;
  - formatting keeps the meaning;
  - the parser never traps on any prefix or on single-character insertions.

  It's cheap, and catches edge cases the 15 `fmt` fixtures miss.

## 7. CI: proposed split

The repo is public, so standard macOS runners cost nothing, and up to 5 run at once on
the free plan.

**Sharing `.build` between jobs isn't worth it.** `.build/debug` is 288 MB, and an
upload plus download takes about as long as a job's own 155 s build, so the critical
path doesn't shrink. Each job builds for itself.

| Job | Runs | Estimate |
| --- | --- | --- |
| `docs-and-lint` | swift format lint, swiftlint, `Scripts/check-docs`, `Scripts/build-api-docs` | ~3 min |
| `cli` | cli build and tests | ~2 min |
| `root-unit` | root build, every target but WrappaTests | ~3.5 min |
| `root-fixtures-launch` | root build, WrappaTests `--filter 'LaunchFixtureTests\|StoreFixtureTests\|HandlerFixtureTests'` | ~4–5 min |
| `root-rest` | root build, WrappaTests `--skip` those three | ~4–5 min |
| `grammar` (Linux, as now) | unchanged | <1 min |
| `disk-images` (optional, on `main` only) | `WRAPPA_TEST_DISK_IMAGES=1` for the real-`hdiutil` suite | ~3 min |

That brings the critical path from 10.5 min to about 4.5–5 min.
- Give `Scripts/check` a `--part <name>` option so CI and local runs share one
  definition of each part, keeping plain `Scripts/check` as "everything".
- Keep `--per-target`'s one-target-at-a-time behaviour inside each part.
- Retune `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH` once 3.1 is fixed: today
  more width is slower.

### Progress

- 1 (hard-linked launcher): ed6c17a7. Citation cache: 10cc7fee.
- 2: `.serialized` removed from ContainmentTests, ShutdownTests and ClosingTests (each
  test has its own folder): 07192db9. The injectable `Container.grace` is deferred: a
  static 10 s (`Sources/WrappaExecutor/Containment/Container.swift:24`) used at six
  construction sites, too much plumbing for 5–10 s of CI.
- 3: async process helpers, in-process `killTagged`, `HeldLock`'s single stop: 1cb4c4e5.
  The CLI's helpers and the lint rule `tests_never_block_a_thread`: 079834e9.
- 4: backstops and the shared `waitUntil` (WrappaTestSupport/Waiting.swift), the store
  tags' run id: 5d7e24c8. The disk-image lock in `DiskImages.Tools`: 5de54c93. The 3.3
  races, the 3.4 time limits, `ProcessIdentity` kills and `WNOWAIT`: c3a0c65b. Left as
  they are: WineHostKit's `HandshakeTests:42`, `RightsTests:118` and
  `WindowHostTests:95,154` negatives (no ordered barrier without hooks in WineHostKit; they
  can only pass falsely, never flake), and `aFileSignalTriggersOnceThroughFrom`'s and
  `aStartsFailWhenEndsWithItsProcess`'s last half-second "nothing more triggers" windows.
- **Found while doing 4: the SIGKILL-before-hello cause.** syspolicyd kills a process
  of the hard-linked test handler (or launcher) when the link it names the process by,
  another case's, is deleted as it scans. Hard links share one vnode; ed6c17a7 widened it
  to the launcher. Fixed in 8e60518f (placed links kept until the test process ends,
  Callum's choice) and 7118e324 (each test process links to a copy of its own, as the
  first fix alone still failed within six runs: the next process's sweep deleted links to
  the build's own file). One more kill was caught with 7118e324, on run 8 of a loop beside
  a full build, cause unknown; 150 runs since caught none. The hunt:
  docs/historical-plans/2026-12-17-handler-sigkill-before-hello.md.
- 5: the weak fixtures and checks (section 4): 8d64b076. A step-failed `error.json` says
  what its message holds, and `FixtureFormatTests` refuses a bare one and an unknown
  `case.json` key; the network case uses the local server; lint lists left out are
  empty; the store fixtures no longer copy the CLI; zero-case runs fail; AppKit is
  checked over every target; the syntax helpers require nodes; the weak checks say
  which problem. Found on the way: `docs/isolation.md` said a refused program in an
  allowed program's folder gives "Operation not permitted", but the shell reports it not
  found (the doc now says so), and a null of the wrong kind said "got null null"
  (00b61fbd). Kept: both detach-escalation tests (WineKit's tests its own adapter).
  The spans keying (section 5): 320390b5.
- 6: the CI split, `Scripts/check --part`, and the real disk images' job on `main`:
  b0bc15d0. The shared waiting helpers: 436b0628. RosettaKit's leaked folders: 7fb6ce31.
  **Not done**: the WrappaTests target split. Its gain was CI parallelism, which the
  parts and `--filter` now give without moving 79 files; left for Callum to decide.
  `SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH` left at `2 × cores + 2` until CI's
  per-part timings show whether more width helps now that nothing blocks the pool.
- Open: the symlinked-checkout question (section 4), for Callum.

### Suggested order

1. Hard-link the launcher (one line, measured −70 % of the biggest suite).
2. Citation heading cache. Injectable grace, with `.serialized` removed.
3. Async process helpers, and async `Signing` (fixes the starvation, the main flake
   source).
4. The 10 s first-line backstop in WineHostKit, the disk-image lock path, and the 3.3
   and 3.4 items.
5. Tighten the weak fixtures and checks (section 4) and the spans keying (section 5).
6. The CI split, then the WrappaTests target split and the shared helpers.
