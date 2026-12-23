# Testing wrappa

For people working on wrappa: how its tests are set up, and the traps they work around.
How to run them is in [AGENTS.md](../AGENTS.md#commands); this page says why they're built
as they are. Each `WRAPPA_TEST_…` variable it describes is read by a debug build alone, and
none of its hooks is spec.

## The CLI's tests

The CLI's tests run the built `wrappa`, which must never touch the account's caches,
stores or downloads, nor `/Library/Caches`. A debug build of the CLI (what `swift test`
builds) reads `WRAPPA_TEST_ROOT`, which only its tests set. A release build ignores it.
The CLI puts everything wrappa keeps under that folder, through
`Configuration.isolate(under:)`, an `@_spi(Testing)` call. The folder holds a home, whose
`Library/Caches/wrappa/` the caches follow, a shared download cache and a temporary
folder. It's a test hook, not a feature, so the CLI's reference doesn't document it.

## Shorter time limits

A handler has a minute to answer `hello` and each asking action
([extensions/protocol/messages.md § "Processes"](extensions/protocol/messages.md#processes)).
A debug build shortens both to `WRAPPA_TEST_HANDLER_TIMEOUT` seconds, so a test of a
handler that doesn't answer is quick. A release build ignores it. The launcher's own waits
are shortened the same way, by `WRAPPA_TEST_QUIT_GRACE` and `WRAPPA_TEST_HELLO_LIMIT`
([Running the launcher headless](#running-the-launcher-headless)).

## Running the launcher headless

The tests run the [launcher](glossary.md#launcher) without a window reaching the screen of
whoever runs them, through two flags and three environment variables. None of them is
something an app does: LaunchServices never passes the flags, and the spec doesn't mention
any of them. The `launch/` fixtures run the launcher this way
([Tests/Fixtures/README.md](../Tests/Fixtures/README.md)).

- **`--headless`** runs the launch with no `NSApplication`, on `dispatchMain()`, so there's
  no Dock icon and no window. No window source is used. A launch that fails gets the error
  window, which is recorded and dismissed at once. What depends on windows (the Dock) is
  tested with fakes, and by hand.
- **`--record-ui=<file>`** appends one JSON object a line for each thing the launch asks
  its UI to do. The launcher's `main` writes `{"kind": "started"}` first thing. After it
  come `{"kind": "error-shown", "message": "…", "log": "<the log's path>"}` (dismissed at
  once when headless) and `{"kind": "finished", "exit-status": <n>}`. The flag records
  outside headless mode too, beside the windows, for `Scripts/check-launcher-gui`.
  - `started` lets a test count its time limits from when the launcher runs, not from
    when it was spawned. macOS checks the whole of a new executable before its first run,
    and the checks queue. With many new apps at once, as in a full test run, a launcher
    has started a minute after it was spawned. Nothing reports when a check ends.
- **`WRAPPA_TEST_QUIT_GRACE`** (seconds) replaces the ten seconds the launcher waits
  before ending something harder, so a test of a quit runs quickly. It's read by a debug
  launcher only (`#if DEBUG`, as the CLI's `WRAPPA_TEST_ROOT` is). It covers every such
  wait: the ten seconds before SIGKILL at a quit, the ten an `ON` body's step is given at
  a quit, and the ten between SIGTERM and SIGKILL of a `STOP`, a `--timeout`, a
  `--done-when` or `--fail-when`, and a failed launch.
- **`WRAPPA_TEST_HELLO_LIMIT`** (seconds), read by a debug launcher only, replaces the
  minute a handler the launch starts has to answer `hello`. The library's own tests do the
  same with `withHelloTimeLimit`. The tests give three minutes (`testHelloTimeLimit`): a
  full run starts so many new programs at once that one can take over a minute to start.
- **`WRAPPA_TEST_SHARED_DOWNLOADS`** (a folder), read by a debug launcher only, replaces
  `/Library/Caches/wrappa/downloads`. That's the Mac's download cache, where a launch's
  code instruction keeps a pinned download, so with it a test never reaches the real one.

## testcore and the modules' stand-ins

`testcore` is a core module that only tests have, so the machinery is tested without Wine.
It has an instruction usable at build and launch, a command runner whose command runs as a
process, a path scheme, an editor, a mount type, a watchable and a tool. Its `.wap` file is
in `Tests/CoreModules/testcore/` and its handlers in `Tests/WrappaTestcoreHandlers/`, and
[Tests/Fixtures/README.md](../Tests/Fixtures/README.md) describes it. It's a test hook,
never a product, and never spec:

- **`Testcore`** is an `@_spi(Testing)` `CoreModule`, compiled only into a debug build. A
  test gives it in `coreModules:`.
- **A debug launcher's table has it**, as a launch case's app runs the debug-built
  launcher. A release launcher's table doesn't.
- **A debug CLI gives it** while `WRAPPA_TEST_ROOT` is set, as only its tests set that, so
  `wrappa module testcore …` is tested.
- **`wrappa-testcore-handler`** is its handlers built as a program (test-only, never a
  product). A test asks the handlers both ways, in-process and over descriptor 3, and
  compares the answers
  ([Two transports, one protocol](internals/handlers.md#two-transports-one-protocol)).
  **`wrappa-rosetta-handler`** does the same for the rosetta module's handlers.

A module wrappa ships is tested with stand-ins for the Mac, each read by a debug build
alone:

- **`WRAPPA_TEST_ROSETTA`** (`present`, `missing`, `declined`, `installs-after=<n>`,
  `intel`) stands in for whether the Mac has Rosetta and what opening the helper does. So
  no test opens an app or depends on the Mac it runs on
  ([Tests/Fixtures/README.md](../Tests/Fixtures/README.md), under "The rosetta module").
  The rosetta module's handlers read it from their `environment`, or, built as a program,
  their own.
- **The wine module's**, read the same way:
  - **`WRAPPA_TEST_WINE_VERSIONS`** is a JSON list of versions as `versions.json` writes
    them, added to the module's table. An id the table already has is replaced. With it, a
    test lays in a Wine its own server serves. That's either a fake one, a tiny archive
    whose `bin/wine` and `bin/wineserver` are `/bin/sh` scripts, or a local real build
    (`WRAPPA_TEST_WINE_ARCHIVE`, below). It's the seam [Testing Wine](#testing-wine)
    describes: `WINE::INSTALL`'s path is the real one either way. A version it adds has
    none of the module's stages, which are its file's, so a test installs it with
    `WINE::INSTALL --version=<id>` in a stage of its own.
  - **`WRAPPA_TEST_WINE_GRAPHICS=null`** has `WINE::PREFIX --create` seed
    `HKCU\Software\Wine\Drivers` `Graphics`=`"null"` in the prefix's `user.reg` before
    `wineboot`, which keeps it. So no Wine program a test runs opens a window.
  - **`WRAPPA_TEST_WINE_IMAGES=folder`** has packing and unpacking use `FolderImaging`,
    not `hdiutil`.
  - **`WRAPPA_TEST_WINE_WAIT=<seconds>`** is the limit on the runner's wait for leftover
    processes, in place of 5 minutes, so a test reaches it.
  - **`WRAPPA_TEST_WINE_DOWNLOADS`** is a JSON object of the module's pins by name
    (`winetricks`, `cabextract`, `dxmt`, `dxvk`), each `{"url", "sha256"}`. They replace
    the module's own, so a test's server serves them. A pin keeps its headers
    (`cabextract`'s `Authorization`), so a test sees them sent.

  The real-Wine tests (`RealWineTests`, one serialized suite) run only with
  `WRAPPA_TEST_WINE_ARCHIVE` naming a local `wine-mac-builds` archive, on a Mac with
  Rosetta. Otherwise they're skipped, saying so. They share one download cache and layer
  cache, and must run in a Screen Slots login.

## Testing Wine

Most of the wine module is tested with a fake Wine, and the rest with a local real build,
both installed the same way.

- **A test's Wine comes through one seam**: a test-only override of the module's
  [version table](modules/wine.md#versions-and-their-features). It adds an entry whose URL
  is the test HTTP server's and whose checksum is the archive's. For real Wine, the archive
  comes from a variable naming a local build (`wine-mac-builds/out/*.tar.xz`). With none,
  the real-Wine tests are skipped, saying so (`.enabled(if:)`, as the `nix-hash` check
  is). The same seam serves a fake Wine (a tiny archive with a `bin/wine` script), so the
  module's `WINE::INSTALL` path is the same in both.
- **What a fake `wine` can test** (no Wine, no Rosetta, seconds):
  - the version table and its stages, `WINE::INSTALL`'s steps and the feature checks when
    planning;
  - the runner's reading of a command (`start /wait /unix`, Windows paths) and the
    environment it gives;
  - `WINE::PREFIX`'s states and its `ON BUILD END`;
  - the shutdown sequence, against a fake `wineserver` (`-k`, `-k9`, `-w`) and
    `wrappa-test-helper` processes in a folder;
  - packing's registry clean-up on fixture `.reg` text, the record's JSON and the shadow's
    name.

  Packing, attaching and detaching need no Wine either: a small folder, under the attach
  lock, in seconds.
- **What needs real Wine**: what `wineboot` makes (`--create`'s links removed, C: only,
  the `app` link), running a program and reading its output, the sandbox's Wine rules, the
  shutdown against Wine's own services, registry edits through Wine, and a launch from the
  image.
- **Disk images go through `DiskImaging`**. It has two implementations: `HDIUtilImaging`,
  the real one (on `DiskImages`), and `FolderImaging`, a stand-in for tests
  (`@_spi(Testing)`). `FolderImaging` packs by copying the folder to
  `wine-prefix.dmg.folder`, beside an image file of a few random bytes. The bytes give each
  packing a new hash, as `hdiutil` gives each image new ids. Attaching clones the folder,
  or the shadow's when there is one, to the mount point. Detaching moves the mount point's
  contents into the shadow, a folder at the shadow's path. It's a test hook, never spec.
- **The shutdown's tests** use a fake `wineserver`, a `/bin/sh` script that answers `-k`,
  `-k9` and `-w` and logs each call. Wine's processes are copies of `wrappa-test-helper`
  in a fake Wine folder, started with a Windows name as their `argv[0]`, so the process
  list finds them as it finds Wine's. A running server is such a copy too, daemonized and
  named `wineserver`.

## The launcher's GUI checks

The launcher's GUI checks are `Scripts/check-launcher-gui`, run in a Screen Slots login
only, with the apps in `Tests/LauncherGUI/`.

## `wrappa replay`

The CLI has a hidden command for playing back a recorded build.

- **`wrappa replay <events.jsonl>`** draws a recorded `--reporter json` log as
  `--reporter`, `-v` and `--width` say, at the events' own times. It isn't in `--help` or
  the CLI reference.
- **`--cast <file>`** writes an asciicast v2 recording instead: what `pretty` writes, with
  its colours, and when.
- **It's for a bug report's log, the golden tests and the website.** The home page's
  terminal plays a cast of a real build of `website/demo/`
  ([documentation-tooling.md § "The demo's build"](documentation-tooling.md#the-demos-build)).

## Hard-linked executables

Some tests run a built executable from a path of their own: the test handler as a case's
`bin/patcher`, or the launcher in an app's `Contents/MacOS`. This section explains how
they place it, and why a test never deletes one while it runs.

- **Placed as hard links** to a copy of the build's file the test process made
  (`placeExecutable` in `Tests/WrappaTestSupport/PlacedExecutables.swift`). A program's
  first run from a new file waits while macOS checks it. That takes a second or more for
  the launcher, and far longer under load. A link is the file already checked. The launch
  fixtures, run one at a time, took 518 s with copies and 162 s with links, and a handler
  case's one-second limits failed with copies.
- **macOS names a process by the link its file was last run through.** Every link is one
  vnode, so a process started from one case's link can be named, a moment later, by
  another case's. To see it, run `b/h`, then its hard link `a/h`: `proc_pidpath` of the
  first process says `a/h`.
- **syspolicyd kills a process whose file it can't read.** It checks each new process by
  reading the file at the path macOS names it by. That may be another case's link, deleted
  with its folder just then. The read then fails (`ENOENT`) and syspolicyd sends
  `SIGKILL`, logging "Unable (errno: 2) to read file … for pid: N" and "Terminating
  process due to Malware rejection: N" (or "Gatekeeper rejection"). The test sees a handler that "exited (signal 9)
  before it answered hello" a few milliseconds after it started, or a launcher that never
  wrote `started`. Load widens the window, but it isn't the cause. A rename is the same as
  a delete here.
- **So a placed link outlives its folder until the test process ends.**
  `FixtureTree.remove` keeps every placed link in the tree, and the folders on its path,
  and deletes the rest. It lists the folder in the process's record
  (`$TMPDIR/wrappa-placed-executables/<pid>-<start time>`). The next test process's first
  `placeExecutable` removes what ended processes kept: no process runs through those links
  any more, so none is named by one. A folder holding a placed link is removed with
  `FixtureTree.remove`, never `FileManager.removeItem`.
- **macOS can name a process by a path that never existed.** It makes the path from the
  file's folder and its name, which it can read from two different links while others are
  being made and run. `a/bin/fonts` and `b/bin/hosts` give `a/bin/hosts`, and syspolicyd
  kills the process though nothing was deleted. A small C program that did only that lost
  some of its 6,000 processes in 11 runs of 12. **So every link to one file has the same
  name**, the copy's included, and any such mix is a link that's there. That program then
  lost none in 12 runs.
- **Each test process links to its own copies**, one for each file and name, made the first time
  it places one (under `$TMPDIR/wrappa-placed-executables/<pid>-<start time>/`), never to the build's
  file. Links to the build's file would share one vnode with the file every process runs.
  A test running `.build/debug/wrappa-test-handler` directly, or another test process,
  could then start a process named by an ended process's link just as the sweep deleted
  it. Keeping links to the build's file until the process ended failed this way within a
  few runs. A copy only one process links to is run by nothing once that process has
  ended.
- **If it happens again**, first ask the kernel which path it named the process by, with
  the pid and time from the test's failure:

  ```sh
  /usr/bin/log show --start "2026-12-24 03:13:52" --end "2026-12-24 03:13:55" \
    --predicate 'process == "kernel" AND eventMessage CONTAINS "would not allow process"'
  ```

  If no test placed a file at that path, two links' paths were mixed. If one did, it was
  deleted: run `Scripts/check --record-signals`. Its `eslogger signal`
  names the sender, `/usr/libexec/syspolicyd`, with a target path in another case's
  folder. It also keeps every program started, file deleted and file renamed on a test's
  paths (a `wrappa-…` name, `Tests/Fixtures/`), each with its inode
  (`.build/signals/<time>-files.jsonl.gz`). For each handler that ended before `hello`, it
  shows the path it was started from and every link to that file deleted or replaced
  during the run. syspolicyd's own log hides the path it couldn't read, so the deletion
  just before the kill is what names it. A loop of
  `swift test --skip-build --filter LintFixtureTests` reproduced it about one run in 40 to
  100. The hunt's notes are in
  [historical-plans/2026-12-17-handler-sigkill-before-hello.md](historical-plans/2026-12-17-handler-sigkill-before-hello.md).

## What a test run leaves running

A test process can die partway, from an interrupted `swift test` or a tool's timeout
killing it. This section explains how the tests make sure what it started can't run on for
days after.

- **Why it can.** wrappa starts a step's processes in sessions of their own and stops them
  itself
  ([wrapp/processes-and-mounts.md § "A `RUN`'s processes"](wrapp/processes-and-mounts.md#a-runs-processes)).
  So a signal sent to the test process's group never reaches them. Once the test process
  is gone, nothing stops them, and they run on under launchd. A build's processes are
  stopped by its watcher
  ([§ "When wrappa ends mid-build"](internals/sandbox-and-processes.md#when-wrappa-ends-mid-build)).
  A launch's, and what the tests start themselves, aren't.
- **What's left can stall the whole Mac.** Leftovers seen on one Mac included handlers
  waiting for a `hello` that never came, lock holders, headless launchers, and
  `START until [ -e Resources/go ]; do sleep 0.05; done` loops. Each loop started a
  `sleep` 20 times a second. Under load, one waited for the CPU partway through `execve`,
  and the kernel's process lookup waited on it. So `ps`, and everything else that lists
  processes, took up to 33 s.
- **Each test process makes its files in a folder of its own**,
  `$TMPDIR/wrappa-test-run-<pid>-<start time>` (`testTemporaryDirectory` in
  `Tests/WrappaTestSupport/TestRun.swift`), never in `$TMPDIR` itself. SwiftLint's
  `tests_use_their_runs_folder` keeps it so. A folder every run shares (the real-Wine
  tests' caches, the placed executables' records) is made in `$TMPDIR`, with a comment
  saying why.
- **A test process's first use of that folder stops what ended ones left running.** It
  finds every process of this account whose program, working folder or an argument is in
  the folder of a test process that has ended (no running process has its pid and start
  time). It pauses each with SIGSTOP, then kills them all. A test process running now,
  this checkout's or another's, is never touched. Nor is anything outside the tests'
  folders, such as a real app's `$TMPDIR/wrappa-<id>`. It doesn't delete those folders,
  as one may hold a mounted disk image; macOS clears `$TMPDIR` of what's old.
- **What the tests start also ends by itself**, for the time until another test process
  runs. `wrappa-test-helper` exits after 15 minutes whatever it was doing. The test
  handler's `{"hang": true}` exits once wrappa, its parent, is gone. A fixture's shell
  loop that waits for a file gives up after 12,000 tries (ten minutes or more), as
  `for i in $(seq 12000); do [ -e … ] && break; sleep 0.05; done`. No test runs that long.
