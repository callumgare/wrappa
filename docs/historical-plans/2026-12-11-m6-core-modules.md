# Plan: M6, core modules

Date: 2026-12-11. Status: done, 2026-12-12 (M6j closed it; moved here from `.local/plans/in-progress/`). Claude.

Milestone M6 of the implementation strategy (kept locally, `.local/plans/in-progress/2026-12-04-implementation-strategy.md`):
"The core modules' generated Swift (implementation-notes.md § "Core modules:
generated Swift"), `rosetta`, then `wine` with `WineKit` and `WineHostKit`",
sized XL, "its plan sets [done], after the Wine spike". The spike is done
(implementation-notes.md § "Testing Wine"), and its findings shape the tests
below. M6a (`REGISTER KIND`, handle `PARAM`s, `RETURN` of any handle) is done
([historical-plans/2026-12-11-m6a-kinds-and-returns.md](2026-12-11-m6a-kinds-and-returns.md)).
The rest is split into M6b–M6j, which work as M3's, M4's and M5's parts did:
the part's spec gaps settled in the spec first, then a fixture pass (a
separate agent, writing from the spec), then the code, then a review against
the spec, then fixes, each with a "Decided in M6x" section here.

v1 is under the feature freeze (AGENTS.md § "Maintenance"): everything
modules/wine.md and modules/rosetta.md say is built, nothing is deferred, and
nothing new is invented. Where the spec doesn't say enough to build from, it's
listed under [Questions](#questions), with a recommended ruling, to be written
into the spec as a clarification ("clarified <date>") before the part's
fixtures. A ruling Callum hasn't seen goes ahead on the recommendation and is
marked **(Callum?)** in the part's "Decided" section, as before.

## Goal

- **Core modules work as the spec says** (modules/overview.md § "Core
  modules"): `USE wine` and `USE rosetta` import a Wrappfile compiled into
  wrappa, whose code instructions, path scheme, editor, command runner, mount
  types, watchable and tools run inside wrappa (and inside the launcher at
  launch), held to their needs by code; `wrappa module wine …` runs its tools;
  a caller links only the core modules it uses (`coreModules:`).
- **`rosetta`** (modules/rosetta.md): `ROSETTA::REQUIRE` at build and launch,
  the prebuilt x86_64 helper app, and its library for a caller's own launcher.
- **`wine`** (modules/wine.md), all of it: versions and features, the prefix
  and its states, running programs and sharing a server, `wine://`, the
  registry editor, winetricks, Direct3D, drives, links, registry layers, the
  prefix in a disk image and its shadow, its stores, signals, tools, and what
  a caller's own launcher needs.
- **`WineKit`**, the plain-Swift library under the module, public, and
  **`WineHostKit`**, Wine's host mode (scope: Q25, below).

**Done when**: every part's fixtures pass (lint, plan, build and launch cases
for both modules, with a fake Wine where the spike says one serves, and the
few real-Wine tests passing on a Mac with a local Wine build); the hand checks
below are done in a Screen Slots login and recorded; the docs say what's built
(the "Status: draft spec, nothing implemented yet" notes gone from
modules/wine.md, modules/rosetta.md and modules/overview.md's "neither built
yet"); AGENTS.md, the glossary and implementation-notes.md are current; and
this plan is moved to `docs/historical-plans/2026-12-11-m6-core-modules.md`.

## What exists, and what M6 adds

| Exists (M1–M6a) | M6 adds |
| --- | --- |
| `USE <bare name>` fails `unknown-module` (`Program.filePath(of:)`, `Modules.read`'s `.core`): "this wrappa has no core module" | Core modules found by name among the caller's `coreModules:`, their Wrappfile embedded as text and parsed as any module's |
| `HandlerImplementation` (WrappaCoreInstructions): a program at a path, its checksum, reads | `.core(module:path:revision:)`: served in-process, every action (asking, `execute`, `download`, `watch`, `stop`, `run`), in the builder, the launcher and `wrappa module` |
| In-process handlers: asking actions only, for a caller's `inProcess:` types checked against the program's `hello` (M5g) | In-process execute for core modules, with no program: the kit's work context with wrappa's own peer, programs it starts under `sandbox-exec` with its needs' profile |
| `CoreStepContext` (wrappa's own instructions only) | What a core module's work needs beyond a third party's: extra sandbox rules for Wine's server and the window server, unsandboxed `hdiutil`, telling the loading window what a launch waits for (D3) |
| The plan names a handler as `{"program", "sha256"}` | `{"core": "wine", "path": "./Handlers/", "revision": "…"}` (planning.md § "Its schema"), in the plan, the layer key and `launch.json`; the launcher checks the revision |
| The launcher links `WrappaLaunch`, `WrappaExecutor`, `WrappaCoreInstructions`, … | Every core module's handler code, `WineKit` and `RosettaKit`; still no parser or planner, still only `/System` and `/usr/lib` |
| `Configuration` has no `coreModules:` | `coreModules: [any CoreModule.Type]`, as swift-api.md § "Configuring" shows; the CLI links them all |
| `Scripts/rebuild-revision` hashes `Sources/`; `Scripts/rebuild-launcher` the launcher's targets | Both cover `Modules/` and the new targets; `Scripts/rebuild-core-modules` (Q1) and `Scripts/rebuild-rosetta-helper` (Q24) |
| Disk images: wrappa's own unpacker attaches under `/tmp/wrappa-disk-image-attach.lock` (WrappaCoreInstructions) | The attach and detach code moved to a target `WineKit` can share (D5) |

## Package layout

D1 below. In short (names subject to Q2 and Q3):

```text
Modules/rosetta/rosetta.wrappfile              the module's Wrappfile (embedded)
Modules/rosetta/helper/                        the helper's source (Scripts/rebuild-rosetta-helper)
Modules/wine/wine.wrappfile                    the module's Wrappfile (embedded)
Modules/wine/versions.json                     the version table (rendered into the Wrappfile)

Sources/DiskImages/        hdiutil attach/detach under the attach lock (no product; D5)
Sources/RosettaKit/        product: is Rosetta here, open the helper           (Foundation, CoreServices)
Sources/WineKit/           product: prefixes, programs, shutdown, registry,    (Foundation only)
                           drives, links, layers, the image, its record
Sources/WineHostKit/       product: host mode                                  (AppKit; Q25)
Sources/WrappaRosettaHandlers/  ROSETTA::REQUIRE's kit types, the helper's bytes (generated)
Sources/WrappaWineHandlers/     the wine module's kit types: an adapter over WineKit
Sources/WrappaCoreModules/      generated: the table of every core handler, by module and
                                path, with revisions; linked by the launcher and the builder
Sources/WrappaRosetta/     product: `Rosetta: CoreModule` (embedded Wrappfile, generated)
Sources/WrappaWine/        product: `Wine: CoreModule` (embedded Wrappfile, generated)
```

- **Who links what**: the launcher links `WrappaCoreModules` (so every
  core handler, `WineKit`, `RosettaKit`), never `WrappaWine`'s embedded
  Wrappfile. `Wrappa` links `WrappaCoreModules` too, but runs only the
  handlers of the modules the caller gave in `coreModules:`; `WrappaWine`
  and `WrappaRosetta` give the Wrappfile and name. A caller that doesn't link
  `WrappaWine` can't `USE wine`; its apps still carry a launcher that could
  run Wine's launch code, as the launcher is built once for every caller
  (implementation-notes.md § "The package's layers").
- **Data between targets**:
  - `CoreModule` (protocol, `Wrappa`): `static var name`, `static var
    file` (for messages, `wine:12`), `static var wrappfile: String`,
    `static var uses: [any CoreModule.Type]` (Q4).
  - `CoreHandlerTable` (`WrappaCoreModules`, generated): `[module: [path:
    (types: [any WrappaHandler.Type], revision: String)]]`, the same table
    the builder serves `.core` from and the launcher checks a plan's
    `{"core", "path", "revision"}` against.
  - `HandlerImplementation.core(module:path:revision:)` from the planner (a
    `REGISTER` in a core module's text) to the executor and the plan.
  - `WineKit`'s values are its own (`WineVersion`, `WineFeatures`,
    `WinePrefix`, `PrefixRecord`, `RegistryFile`, `RegistryLayer`,
    `WineSession`, `DiskImage`, `Shadow`), never a kit type: the adapter in
    `WrappaWineHandlers` turns protocol requests into its calls.
  - `WineKit` takes what it can't do itself as protocols the adapter gives
    (D4): `WineProgramRunner` (start a Wine program: through the step's
    sandboxed `runProgram`/`startProcess` at build, plainly at launch and in
    a caller's own launcher), `DiskImaging` (real `hdiutil`, or a folder
    stand-in in tests, D6).

## The parts

Dependency order: M6b → M6c; M6d (WineKit has no wrappa dependency) can
start beside M6b; M6e after M6b, M6c and M6d; M6f after M6e; M6g after M6f;
M6h after M6g; M6i after M6d, and only if Q25 says so; M6j last. Sizes are
rough and relative.

### M6b: Core modules' machinery (L)

**What it delivers**

- **Generating the joins** (Q1): `Scripts/rebuild-core-modules` reads
  `Modules/*/` and writes, checked in: each module's embedded Wrappfile as a
  raw string (enough `#`s that the file can't end it), the version stages
  rendered from `versions.json` (Q6), the helper's bytes (Q24), and
  `CoreHandlerTable` with each handler folder's revision. A test fails while
  any of them is stale, as `LauncherResourceTests` does for the launcher;
  `Scripts/format` runs it.
- **`CoreModule`, `Configuration.coreModules:`**, `USE <name>` resolving to
  a given core module (its name its own unless `AS`; no `DIRECTLY` or
  `--checksum`, both refused), one not given failing `unknown-module` with a
  message saying it isn't linked (Q4), a core module bringing those it
  `USE`s.
- **Its `REGISTER`s** read as `.core(module:path:revision:)` (Q3): no file
  read, no checksum, no planning sandbox, never `handler-unusable` for a
  Swift package folder (executable-handlers.md § "Registering one": "except
  a core module's").
- **Every action in-process** for a core implementation, through
  `HandlerServer` with an in-process peer (implementation-notes.md § "A
  handler's socket", "One server, two transports"): asking as M5g does but
  with no program and no `hello` (a core module is part of wrappa); and
  `execute`, `download`, `watch`, `unwatch`, `stop` and `run`, which M5 sent
  only to programs. The handler's own requests (`call`, `download`,
  `trigger`, `started`, `ready`, `belongs-to`, `set-aside`) are answered by
  wrappa's existing peer code.
- **Held to its needs by code** (isolation.md: "wrappa's code holds them to
  it"): the kit's work context, run in-process, refuses a path, URL or
  program the step didn't declare; programs it starts run under
  `sandbox-exec` with the profile its needs make (implementation-notes.md
  § "Code instructions" - rules for in-process code), with D3's exceptions.
  Cancellation is cooperative: a cancelled core step's work must return, as
  it can't be killed.
- **The plan and layers**: `{"core": …, "path": …, "revision": …}` as the
  handler of a use, in its key (building/layers.md: "wrappa's revision of a
  core module's"), in `launch.json`; `Plan+Decoding` and `LaunchDocument`
  read it.
- **At launch**: the launcher serves a core handler from `CoreHandlerTable`
  in-process, unsandboxed as any launch step, and fails the step
  (`step-failed`, naming it) when the plan's revision isn't the table's.
  Nothing is copied into `Resources/wrappa/handlers/` for it
  (executable-handlers.md § "In a launch").
- **`wrappa module <core name>`** and `wrappa.modules.tools(of: .core(…))`
  / `runTool`: the module's tools, in-process, unsandboxed.
- **`lint` and `plan` from a sandboxed caller** work for a Wrappfile whose
  handlers are all core modules' (swift-api.md § "Building").
- **The test-only core module** (`@_spi(Testing)`), `testcore`, with an
  instruction (plan and execute, one at launch), a command runner with a
  process, a scheme, an editor, a mount type, a watchable and a tool, so
  M6b's machinery is tested without Wine. Its handler types also build as a
  test-only executable (`wrappa-testcore-handler`), so each case runs both
  ways and compares JSON (implementation-notes.md § "Code instructions":
  "Tests run each core instruction both ways").

**Fixtures and tests first** (spec-first pass):

- `lint/core-…`, `plan/core-…`: `USE testcore` and its things through its
  namespace; `USE testcore AS t`; `USE testcore DIRECTLY` and `--checksum`
  refused; a core module the caller didn't give (`unknown-module`, the
  message saying so); the plan's `handler` as `{"core", "path",
  "revision"}`; a use's needs refused as a program's would be.
- `build/core-…`: an execute step in-process writing to the tree; a program
  it starts sandboxed (refused a path it didn't declare); a declared
  download; its `call`s in the report; a command runner's process started,
  ready and stopped through `stop`.
- `launch/core-…`: a launch's core instruction runs from the launcher's
  table, its output in the log; a `launch.json` naming a revision the
  launcher hasn't fails the step, naming it.
- `handlers/core-both-ways-…`: the same requests to the in-process server
  and to `wrappa-testcore-handler`, the answers equal.
- CLI: `wrappa module testcore <tool>` (behind the test SPI: the CLI's tests
  use a debug-only switch, as `WRAPPA_TEST_ROOT`), its JSON output and exit
  codes.
- Unit and package tests: the generated files are current; every embedded
  Wrappfile lints clean; `BoundaryTests` (below).

**Hand check**: carried over from M5, **a launch code instruction in an app
opened from Finder** (a `testcore` launch instruction, and a third party's
program for comparison): it runs, a failure shows the error window, and the
log has the handler's output.

**Done when**: the fixtures pass both ways, `BoundaryTests` pass with the
new targets, and the hand check is recorded.

### M6c: rosetta (M)

**What it delivers** (modules/rosetta.md):

- **`RosettaKit`** (Q2), plain Swift, no AppKit, no wrappa target: `isAvailable`
  (always `true` on Intel; on Apple silicon whether `arch -x86_64
  /usr/bin/true` succeeds), `openHelper(at:)` through Launch Services
  (Q23), and `waitUntilAvailable(…)`, polling with no time limit, ending
  when the helper's open fails (the person declined).
- **The helper**: built by `Scripts/rebuild-rosetta-helper` from
  `Modules/rosetta/helper/` (Q24), x86_64 only, an `Info.plist`, embedded as
  bytes by the generator; a test checks it's current, x86_64-only, and not a
  slice of a system program.
- **`ROSETTA::REQUIRE`**, a code instruction usable in a build and a launch:
  - **build**: puts the helper at `Contents/Helpers/Install Rosetta.app`
    unless it's there; on Apple silicon, checks the building Mac when the
    build reaches the step, failing with `softwareupdate
    --install-rosetta --agree-to-license` in the message. Signed with the
    app, inside out (it's a bundle, so `Signing.bundles(in:)` covers it).
  - **launch**: on Apple silicon, checks; without Rosetta opens the helper,
    tells the loading window it's waiting for Rosetta (D3's core-only
    `waiting(for:)`), waits until the check passes, and fails the launch
    with the spec's message if opening the helper fails; on Intel does
    nothing.
  - **planned**: a launch use in an app whose build has no helper fails the
    plan (the build's `ROSETTA::REQUIRE` recorded, as a module state the
    launch's use reads).
- **The loading window's text** for a wait on the person (app-runtime.md
  § "The loading and error windows"): `LaunchUI` gains a call for it,
  `AppKitUI` shows it, `--record-ui` records it.

**Fixtures and tests first**:

- `lint/rosetta-…`, `plan/rosetta-…`: usable in a build and a launch; a
  launch use with no build use fails the plan.
- `build/rosetta-…`: the helper in the tree once however many uses (two
  modules requiring it); signed; the build-Mac check (a test-only switch,
  as below, standing in for a Mac without Rosetta).
- `launch/rosetta-…` (headless): with Rosetta, nothing happens; "missing"
  (a debug-only `WRAPPA_TEST_ROSETTA=missing|declined|installs-after=<n>`
  read by the launcher, as `WRAPPA_TEST_QUIT_GRACE` is) records the
  waiting text, then runs, or fails with the message; on an Intel fact,
  nothing.
- Unit: `RosettaKit`'s check against a fake `arch`.

**Hand checks** (a Screen Slots login; the Mac-without-Rosetta ones in a VM,
`wine-mac-builds`' `./wmb vm` (Tart) or similar, recorded): the helper opened
on a Mac without Rosetta brings macOS's prompt; declining fails the launch
with the message; installing lets the launch go on; the loading window's
text. These answer rosetta.md's "Not decided yet".

**Done when**: fixtures pass; hand checks recorded (the VM ones may be
recorded as blocked, with the reason, if no VM can be had: then rosetta.md's
"Not decided yet" stays).

### M6d: WineKit's ground (L)

Everything `WineKit` does that needs no Wine, tested in seconds
(implementation-notes.md § "Testing Wine": "What a fake `wine` can test").
Built beside M6b, as it depends on no wrappa target.

**What it delivers**

- **Versions and features**: `WineVersion` (id, major, URL, SHA-256,
  preview, `has`), `WineFeature`, the checks a planned step makes ("needs
  `color-depth`"), and the major-version rule for `--unpack`.
- **The environment** a Wine process gets (wine.md § "Running programs"),
  for where it runs (a tree, an attached image), from a version's features
  and given folders (Q12): `WINEPREFIX`, `USER=wrappa`, library paths,
  MoltenVK and GStreamer settings, `WINEDEBUG`, msync/esync with `msync`,
  `WINEDLLPATH_DXMT` when `SharedSupport/dxmt` is there,
  `WINEMAC_ACTIVATION_POLICY=accessory` at build with `activation-policy`;
  nothing inherited from `DYLD_*`.
- **Reading a command its own way**: a Windows path with `\`, Windows
  arguments, `start /wait /unix`, the patterns the runner claims (`wine`,
  `wine64` if shipped, `wineserver`, `[A-Za-z]:\`, the tree's `wine` by
  path).
- **The registry, as text**: `.reg` (`REGEDIT4` and Wine's own
  `WINE REGISTRY Version 2` files) read and written losslessly enough to
  edit; `--registry=` split at the last `\` before the first `=`, `@`, data
  prefixes (`dword:`, `hex:`…); removing a value or key; importing a file.
- **Registry layers**: compose (clear what a layer owns, write its keys,
  record where each came from), split (each owned difference to the topmost
  layer owning it, under a lock and compare-and-set, Q18), ownership by key
  and `{key, value}`, the 32-bit view unless `include-32-bit=false`,
  matched without case; `MachineGuid`'s layer (`identity.reg`, made on
  first use); per-session keys left out (Q15).
- **The prefix record**, `wine-prefix.json` (Q14): written and read, its
  format checked, failing clearly on a mismatch, naming both formats.
- **Packing and the image** (wine.md § "Packing", § "At launch",
  § "Shadows"): per-session and per-Mac keys removed, scratch folders
  removed, `.metadata_never_index` and `.fseventsd/no_log` in the source
  folder, a sparse APFS case-insensitive 64 GB image from the folder
  (`hdiutil create -srcfolder`), converted to `ULFO` (lzfse), the folder
  removed, the record written. Attaching with `-shadow <prefix-data>/shadow/<hash>.shadow
  -nobrowse -noautoopen` at `~/Library/Caches/wrappa/wine/<app id>/prefix`,
  the `app` link beside it; detaching, deferred and escalating
  (implementation-notes.md § "Attaching disk images"), always after Wine is
  shut down; clearing what a killed session left. All through
  `DiskImaging` (D6), the real one on the shared `DiskImages` target (D5).
- **Shutting Wine down** (implementation-notes.md § "One place that Second
  Chance's code should be consulted"): **read Second Chance's
  `Packages/Modules/wine/Sources/WineKit/WineServer.swift` (`shutDown`,
  `waitUntilStoppedOrIdle`, `clearLeftovers`) and its
  `docs/historical-plans/2026-11-02-wine-hangs-under-load.md` first**, then
  write wrappa's: the grace period telling system programs from a running
  one, `wineserver -k`, `-k9`, then processes in the prefix by working
  folder (and, from the spike, by files mapped from the Wine folder),
  leftovers a caller names; waiting for a build's programs beside a server
  by the process list (as the stand-in `wineserver -w` must too).
- **Drives and links on disk**: a drive's relative link (in the prefix,
  through the `app` link, to a store's folder at its fixed depth), its
  registry type, `.windows-label` and `.windows-serial`; a folder link and a
  file-pattern link replacing their targets (with wrappa's set-aside at the
  mount type's level), new matching files moved into the store at close
  and after a crash (Q17); the session's own links (temp).
- **A Wine session's state on disk** (D7): what's attached, placed and
  composed, kept beside the mount point, so any request (or a launch after
  a crash) can carry on or clean up, and the image is detached only once
  nothing of Wine's needs it.
- **Processes**: Wine's programs found by working folder and mapped files;
  CPU use summed for the watchable (Q19).

**Fixtures and tests first**: a new fixture area, `wine/` (`Tests/Fixtures/wine/<case>/`,
run by `WineKitTests`), for what the spec pins down as data:

- `wine/registry-edit-…`: a `user.reg`/`system.reg` before, an `EDIT
  --registry…` value, the files after (as text, compared by keys and
  values, not formatting).
- `wine/registry-layers-…`: the three files, layers (a `.reg` and `owns`),
  composed files and the record; a changed set of files, split into the
  layers; the 32-bit view; a `{key, value}` owner with `:` and `,`; two
  layers owning one key (topmost wins); a deletion (`[-key]`, `"name"=-`).
- `wine/pack-registry-…`: a prefix's `.reg` files with a builder's fonts,
  `/Users/<name>` paths, host name, devices and `MachineGuid`, and the files
  after packing's clean-up.
- `wine/record-…`: the record's JSON for a packing; a record of another
  format refused, naming both.
- `wine/environment-…`: a version's features and where it runs, and the
  environment (subset).
- `wine/command-…`: a command and its reading (`start /wait /unix`, Windows
  arguments).
- Unit tests: the shutdown sequence against a fake `wineserver` (a script
  answering `-k`, `-k9`, `-w`) and `wrappa-test-helper` processes in a
  folder; the drive and link layouts in a temporary folder; the session
  state across two "processes" (two `WineSession` values from the same
  folder); the shadow's name from the record.
- **Disk-image tests** (Q27): packing a small folder, attaching with a
  shadow, writing through it, detaching and re-attaching, a busy detach;
  opt-in (`WRAPPA_TEST_DISK_IMAGES=1`), and run in the done pass.

**Done when**: the `wine/` cases and unit tests pass; the disk-image tests
pass in one opt-in run, recorded.

### M6e: The wine module at build: Wine, the prefix, running programs (L)

**What it delivers**

- **The module's Wrappfile** (`Modules/wine/wine.wrappfile`): `USE rosetta`;
  `CONST user = "wrappa"`, the prefix's path; the module's kinds (a drive,
  as M6a's `wine::drive`); `STATE prefix` (`none`, `created`, `packed`),
  `drives`, the version laid in and its features, where it was packed
  (D8); its four stores with their keys, retention, sharing and lock
  (wine.md § "Its stores"); the registrations; a stage per version
  (`STAGE macfixes-11.23-build4` … `WINE::INSTALL --version=…`), rendered
  from `versions.json` (Q6).
- **`WINE::INSTALL [--version]`** (Q5): a block: `ADD --checksum=… --unpack
  <url>` into `SharedSupport/wine` and `Frameworks`, `ROSETTA::REQUIRE`
  straight after, `APP --entitlement=…` (Q13), the version's state set, and
  a code step for what's left for the Mac that builds (nothing known yet).
- **`WINE::PREFIX --create|--pack|--unpack|--delete`**: a block per form,
  its work done by code instructions (wine.md § "The prefix"): `--create`'s
  `wineboot` (Mono and Gecko installed, not overridden), the defaults
  written directly, C: only (every other letter blocked at `x:` and `x::`),
  every link out of the prefix removed in the same step, the `app` link,
  `prefix` to `created`, and its `ON BUILD END` packing while `created`;
  `--pack` (M6d's packing, unsandboxed, D3) and the plan failing when not
  `created`; `--unpack` (major version checked, an older format migrated or
  refused); `--delete` failing the plan while a Wine process is alive,
  naming its `START`.
- **The command runner at build**: it claims Wine's commands, rewrites
  nothing, handles them: the environment, `start /wait /unix`; a `RUN` with
  no server alive starts one around its program and shuts it down after; a
  `START wineserver --foreground --persistent` is Wine's session, ready
  once the server answers, stopped gracefully through `stop` so its `.reg`
  files are written; Wine's own services handed to it (`belongs-to`);
  waiting its programs out with a limit (Q10), beside a server until only
  system programs are left; the desktop started first; "no display"
  retried once (Q28); `--monitor-process`; `--display-mode` at build (Q11);
  its stores need (`gstreamer-build`, with `rebuild-on-contents-change:
  false`).
- **Wine's sandbox at build** (Q7): the rules wineserver needs, and, for a
  program that may show a window, the window server's services, narrowed in
  a slot (below).
- **`wine://` and `C:\…`** (wine.md § "Windows paths"): resolving to the
  tree's prefix when planned, another letter through `drives` from the line
  after `WINE::DRIVE`, an unknown letter refused (extension-protocol.md
  § "A path scheme that resolves from a state"); after `--pack`, a path into
  `C:\` fails, naming the line that packed it; in a launch, taken as text
  only by the module's own slots, and failing the plan elsewhere once the
  prefix is packed.
- **Feature checks when planning**, naming the feature.
- **Test hooks** (D9, D10): the version table's test-only entries, and the
  null driver.

**Fixtures and tests first**:

- `lint/wine-…`, `plan/wine-…` (no download needed, so the real table):
  the stages by build id; `WINE::INSTALL`'s steps, checksum and
  entitlements in the plan; `--create` and its `ON BUILD END` in the plan;
  `--pack` without a prefix; `--delete` beside a started `wineserver`; the
  runner's rewritten plan (`RUN wine 'C:\setup.exe' /s` as its steps, its
  options, `--display-mode`); `wine://C:\…` and `D:\…` resolved; `E:\…`
  refused; a path after `--pack`; a launch's `C:\…` outside the module's
  slots; `${wine::const.user}`.
- `build/wine-fake-…` with **a fake Wine** (D9): a `make-archives.sh` making
  a tiny `.tar.xz` with `bin/wine` and `bin/wineserver` scripts (each logs
  its arguments and environment to a file in the tree, and `wineboot` makes
  a prefix's skeleton: `drive_c`, `dosdevices/c:`, `dosdevices/z:` → `/`,
  profile folders linked to `$HOME`, `user.reg`, `system.reg`), served by
  the case's server through a test-only version: `WINE::INSTALL`'s layout,
  `ROSETTA::REQUIRE` after it, the entitlements; `--create`'s links removed,
  C: only, the `app` link, the defaults in `user.reg`, `prefix` states;
  `--pack`/`--unpack`/`--delete` (packing behind the folder stand-in, D6);
  the runner's environment and command as the fake logged them; a server
  started, its services handed over, stopped through `stop`; the shutdown
  against the fake.
- **Real-Wine tests** (D11), skipped, saying so, without
  `WRAPPA_TEST_WINE_ARCHIVE` or Rosetta: `WINE::INSTALL` and `--create` once
  for the run (the links `wineboot` really makes removed, C: only, the
  `app` link, the profile named `wrappa`, `hostname` gone from the packed
  registry); `RUN wine cmd /c echo …` read back; `START wineserver`, two
  `RUN`s and `STOP`, the registry written by the stop; the step sandbox's
  Wine rules (every real-Wine test runs in it).

**Hand checks** (a slot): an installer that shows its windows, run at build
with the mac driver in the step's sandbox: the narrowed window-server rules
work (the spike needed every `mach-lookup`, `iokit-open` and
`ipc-posix-shm`), no Dock icon and never the front (`accessory`); a
`wineboot` with the mac driver in the sandbox doesn't hang.

**Done when**: fixtures and the real-Wine tests pass (the latter on this
Mac with a local build), and the hand checks are recorded with the rules
settled into isolation.md.

### M6f: The wine module at build: the registry, drives, links, extras (L)

**What it delivers**

- **The editor** (`EDIT --registry`, `--registry-remove`,
  `--registry-import`), its default target the prefix: written by WineKit
  with nothing of Wine's alive, or through `call RUN wine regedit /S` with a
  `.reg` of the change when something is (from `alive`); the plan showing
  which; `ColorDepth` needing `color-depth`.
- **`WINE::DRIVE` at build**: the link and registry type, `drives` set, the
  three kinds of folder (in the prefix, elsewhere in the app through the
  `app` link, a path of the Mac's listed for the record and made at each
  session's open); `--cdrom`, `--label`, `--serial` (failing the plan where
  the folder can't be written), `--seed` (launch only); a kept store as its
  folder failing the plan; no handle returned.
- **Mount types at build**: `wine::drive` (`letter`, `source` cloned and
  merged first-wins, `path`, `cdrom`, `label`, `serial`; placed and removed
  only with nothing of Wine's alive, checked when planned); `wine::link`
  (a cache or session store, or a folder in the app read-only; folder and
  file-pattern targets, `replaces-target` with wrappa's set-aside);
  `wine::registry` (composed when placed, split when removed, only with
  nothing alive).
- **The session's own links at build**: `C:\windows\temp` and the user's
  `Temp` to a folder of the session's own, removed when it closes (Q30);
  drives at a path of the Mac's made while it's open; links out of the tree
  allowed while open and gone before a layer.
- **`WINE::WINETRICKS <verb> [--script --checksum]`**: the pinned script;
  `unlisted-downloads`; the stand-in `curl` handing each URL to the
  handler, which downloads through wrappa, passing on SHA-256s it can read;
  the stand-in `wineserver -w`; `cabextract` (Q21); cached on the verb and
  the script's checksum.
- **Direct3D**: `WINE::DXMT` (DXMT 0.80 into `SharedSupport/dxmt/`),
  `WINE::DXVK --into=<Windows folder>` (DXVK-macOS 1.10.3's 64-bit
  `d3d11.dll` and `d3d10core.dll`), `WINE::BUILTIN-DIRECT3D` (the
  prefix-wide overrides), each download pinned through a `fetch` mount; the
  warning without `view-layer` (Q22).
- **Signals**: the watchable `WINE::CPU-IDLE` and `WINE::BUSY-SIGNAL
  [--idle-after] AS <name>` (a block returning a signal on it, M6a's
  `RETURN SIGNAL`, in its block form), at build (Q19).

**Fixtures and tests first**:

- `plan/wine-…`: the editor's two ways in the plan (beside a started server
  and not); `ColorDepth` without `color-depth`; `WINE::DRIVE`'s three
  folders, `--label` on a Mac path failing, a kept store failing; a
  `wine::drive` or `wine::registry` mount placed beside a live server
  failing; `WINE::WINETRICKS`'s needs and key; DXMT/DXVK's pinned fetches;
  `WINE::BUSY-SIGNAL` as `--done-when`.
- `build/wine-fake-…`: `user.reg`/`system.reg` after each editor form with
  nothing alive (with the fake Wine, the `regedit` call logged when a fake
  server is alive); a drive's link, relative, through the `app` link; a
  `wine::drive` mount's merged sources; a `wine::link` to a session store
  and its seeding; a registry layer composed and split around a fake
  program that edits `user.reg`; winetricks with a fake script and a local
  server (the stand-ins' calls, downloads through wrappa, `requests.json`);
  DXMT/DXVK from the case's server.
- `events/…`: `WINE::BUSY-SIGNAL`'s trigger after a fake program goes quiet.
- Real-Wine: `EDIT --registry` with and without a server, read back with
  `reg query`; a `wine::link` written by `cmd /c echo > …`.

**Hand check**: one real winetricks verb (`cnc_ddraw`, or a small one)
against the network, by hand (tests never reach the internet), recorded.

**Done when**: fixtures and real-Wine tests pass; the hand check recorded.

### M6g: The wine module at launch, and its tools (L)

**What it delivers**

- **Wine's session at launch** (wine.md § "At launch"): Rosetta first
  (through `RosettaKit`, with the loading window's text, as
  `ROSETTA::REQUIRE`'s), the `prefix-data` lock held by the launcher through
  the runner's `stores` need (Q16), the record read and checked, a killed
  session's leftovers cleared, the image attached with its shadow, the
  `app` link remade, the session's links (temp to the `temp` store,
  GStreamer's registry to `gstreamer`), drives at Mac paths, `MachineGuid`'s
  layer; a launch that never runs Wine touches none of it.
- **The runner at launch**: no limit on its programs (the launch's own
  wait), the launch options (Q11), the `stores` need (`prefix-data`,
  `temp`, `gstreamer`), Windows paths taken as text and resolved against
  the attached image.
- **`WINE::DRIVE` and the mount types at launch**: a kept store as a drive
  (`--seed`/`seed`), links into the attached image (writes to the shadow),
  registry layers composed before Wine starts, split after it stops and
  after each of Wine's saves (polled, D7), a save found unsplit at the next
  launch split first; placing either with Wine alive failing the step.
- **Closing the session** at a `STOP`, the launch's end, a failed step or a
  quit: Wine shut down, the registry split, file-pattern links' new files
  moved, the links removed, the image detached once nothing else needs it.
- **The launcher**: Wine's windows counted only when they're real (the M4
  risk: a hidden or 1×1 first window must not close the loading window;
  settle the filter from what Wine shows in the slot), `diskimages-helper`
  already left out (M4b).
- **Tools**: `wrappa module wine audit <app>` and `shadows <app>
  [--remove=<hash>]` (Q20), unsandboxed, holding the lock to remove.
- **Test hooks**: the debug launcher reads the null driver and the
  folder-stand-in image from the environment (D6, D10), so launch fixtures
  run headless and with no disk image.

**Fixtures and tests first**:

- `plan/wine-launch-…`: the runner's `stores` need in `launch.json`; a
  launch's `C:\…` in the runner's command, `wine::link`'s `target=`,
  `WINE::DRIVE`'s folder and `--seed` kept as text; anywhere else failing;
  a launch option at build failing.
- `launch/wine-fake-…` (headless, the fake Wine, the folder stand-in): the
  session opened once for a `MOUNT` then `START wineserver` then `RUN`; the
  links into the "image", a store written through `wine::link`; a registry
  layer composed then split into its store; `MachineGuid` made once and
  kept; the session closed at the end, at a failed step and at a quit; a
  launch with no Wine step touching nothing (no Rosetta asked, nothing
  attached); a second launch waiting on `prefix-data`'s lock
  (`stores/`-style, `hold-lock`).
- `stores/wine-…`: `prefix-data`, `temp`, `gstreamer` as a launch leaves
  them, read back by `WrappaRuntime`.
- CLI: `wrappa module wine shadows <app>` and `--remove` (JSON), on a
  fixture app's stores; `audit` behind the disk-image opt-in.
- Real-Wine (opt-in images too): the app built in M6e's run packed, launched
  headless from its image with a shadow, a program's write through a link
  landing in the store, the shadow kept for the next launch, the image
  detached at the end.

**Hand checks** (a Screen Slots login, with a real Wine app built from a
small Windows program; Callum's M4 checks, done with it):

- the loading window, then the program's first real window in front (not a
  hidden or 1×1 Wine window); going to Finder while it loads;
- **⌘-Tab** to the app hands the front to the program;
- **the Dock icons**: the launcher's, and Wine's own beside it;
- **App Nap** off for the launcher while the program is in front
  (Activity Monitor);
- **quitting**: the Dock menu's Quit, ⌘Q once Wine is in front (Wine's
  own), the quit Apple event, and **logging out** with the app open: Wine
  shut down, the registry split, the image detached, nothing left attached
  (`hdiutil info`) and no Wine process left;
- a second open of the app waits for the first;
- wine.md's "Not decided yet" items that can be checked here (attach time
  with a shadow; a quarantined app's image attaching; files on the volume
  owned by the person; Wine's writes through links on the mounted image; a
  translocated or read-only copy), each recorded, and any that changes the
  design raised with Callum before M6g is done.

**Done when**: fixtures and the opt-in real-Wine launch test pass; the hand
checks are recorded.

### M6h: A caller's own launcher (M)

**What it delivers** (wine.md § "A caller's own launcher", § "The
libraries"; rosetta.md § "A caller's own launcher"; swift-api.md § "Where it
lives"): `WineKit`'s and `RosettaKit`'s public API, as Second Chance's
launcher would use it, with nothing of wrappa's stores in it (the caller
gives the stores' folders, holding their locks through `WrappaRuntime`):

- opening and closing a session for an app (the same code the module's
  launch half uses), links and registry layers given in code, the runner's
  launch options as values, `WINE::DRIVE`'s launch form as a call;
- a program's output, streamed as it runs; Windows processes found by their
  exe's name; the caller's environment variables and in-process plugins
  (`WINEMAC_PLUGINS`, with `plugin-hook`; none without it); leftovers named
  for shutdown; programs other than the main one kept as accessories (with
  `activation-policy`); migrating a prefix of an older format (format 1 has
  none: the mechanism, and the refusal);
- finding a shadow; `audit` and `shadows` as library functions;
- `RosettaKit`'s check and the helper's opening.

**Fixtures and tests first**: a test "own launcher" in `WrappaTests` that
builds an app with `APP --executable` (a fake-Wine app), then, through
`WrappaRuntime` and the libraries alone (no `WrappaLaunch`), finds the
module's stores by name (`wine::prefix-data`…), takes their locks, opens a
session on the folder stand-in, runs a fake program, streams its output,
finds it by exe name, shuts down naming a leftover, and closes. A package
test that `WineKit` and `RosettaKit` depend on no wrappa target and not
AppKit.

**Done when**: the test passes, and the public API is documented (DocC
comments; the website's API pages come in M7).

### M6i: WineHostKit (L, only if Q25 says so)

**What it delivers** (wine.md § "A program's windows in the app's own"):
the host side of `wine-mac-builds`' app-embedded protocol, version 1
(`~/repos/wine-mac-builds/docs/app-embedded-protocol.md` and `.h`): checking
in the Mach service given as `WINEMAC_HOST_SERVICE`, `WINE_HOST_PID`,
`HostWindows` written for the programs that go to the host; the AppKit host
that shows a program's windows as the app's own, with its behaviour written
into wine.md first (fullscreen Spaces, the pointer, the close button, the
Window menu, a display unplugged, input methods, Metal views), from Second
Chance's `docs/wine.md` § "A program's windows in the wrapp's own"; event
times on `-[NSEvent timestamp]`'s clock with `host-event-time`, and
otherwise Wine's ticks; layers with `view-layer`. wrappa's launcher still
doesn't link it (wine.md: "would link `WineHostKit` too once its launch
shows Wine's windows").

**Tests**: protocol messages against a fake driver over Mach ports (the
`.h`'s structs, both ways); the host's windows by hand only.

**Hand checks** (a slot, a small program through a test host app): its
windows appear as the host's, input reaches it, fullscreen, the close
button.

**Done when**: the protocol tests pass and the hand checks are recorded.

### M6j: Closing M6 (S)

The docs pass (status notes, AGENTS.md, glossary, implementation-notes.md),
the opt-in suites run once in a slot (disk images, real Wine, the launcher's
GUI checks with a Wine app), `Scripts/check` once the Mac allows, and the
plan moved.

## Decided, and cross-cutting recommendations

- **D1. The layout above.** Handler code is ordinary targets under
  `Sources/`; each module's Wrappfile and data under `Modules/<name>/`, so
  the Wrappfile isn't a SwiftPM source file. `Scripts/rebuild-revision` and
  `Scripts/rebuild-launcher` hash `Modules/` and the new targets too, so the
  builder's and launcher's revisions move with them.
- **D2. One handler folder per module**, `./Handlers/`, served by one table
  entry listing every kit type the module registers (one program serving
  several registrations, telling them apart by `provider` and `name`, as
  extension-protocol.md § "Requests and responses" lets a program). Its
  revision is a hash of the module's handler target and what it compiles
  against (its library, the kit), so a change to `WineKit` changes it (Q3).
- **D3. A core module's work gets a core-only context**, as wrappa's own
  instructions get `CoreStepContext`, never in the public kit: extra
  sandbox rules for the programs it starts (Wine's server, the window
  server: Q7), running `hdiutil` and Wine's shutdown signals unsandboxed
  (Q9), and telling the loading window what a launch waits for. Each use is
  a named capability the adapter asks for, not a general escape.
- **D4. `WineKit` runs nothing itself without being told how.** It takes a
  `WineProgramRunner` (start a Wine program, wait, signal), so at build
  every Wine program runs in the step's sandbox through the context, and at
  launch or in a caller's launcher plainly. Its own `hdiutil` calls go
  through `DiskImaging`.
- **D5. A shared `DiskImages` target** (no product, named without wrappa)
  holds `hdiutil attach`/`detach` under the attach lock, moved out of
  `WrappaCoreInstructions`, which then uses it, as `WineKit` does. It
  depends on no wrappa target, so `WineKit` still doesn't (wine.md § "The
  libraries"). **(Callum?)** if a target `WineKit` depends on counts as
  "wrappa's".
- **D6. Disk images behind `DiskImaging`**: `HDIUtil` (real), and a folder
  stand-in for tests (pack copies the folder to `wine-prefix.dmg.folder`
  with the same record, attach clones it to the mount point and keeps
  writes in a "shadow" folder), chosen by `@_spi(Testing)` configuration in
  the builder and a debug-only `WRAPPA_TEST_WINE_IMAGES=folder` in the
  launcher, as `WRAPPA_TEST_QUIT_GRACE` is. Real images are tested opt-in
  (Q27).
- **D7. A Wine session's state lives on disk**, beside the mount point at
  launch and in the tree's session folder at build: each request stands
  alone (extension-protocol.md § "Processes"), and a core handler built as
  a program must behave the same (the "both ways" test). Registry saves are
  found by polling the `.reg` files' modification times (`fseventsd` is
  off on the volume).
- **D8. The module keeps more states than the spec names** where a
  requirement needs one: the version laid in (its features), and the line
  that packed the prefix (for the "naming the line that packed it" error).
  They're the module's own names, not spec.
- **D9. A fake Wine**: a tiny archive made by a fixture's
  `make-archives.sh`, served by the case's server through a test-only
  version entry, so `WINE::INSTALL`'s path is the real one
  (implementation-notes.md § "Testing Wine": "The same seam serves a fake
  Wine"). Its scripts use `/bin/sh` and `wrappa-test-helper` only.
- **D10. Test hooks are debug-only or `@_spi(Testing)`**, never spec: the
  version table's extra entries; the null driver
  (`WRAPPA_TEST_WINE_GRAPHICS=null`, seeding `Graphics=null` in `user.reg`
  before `wineboot`, read by the debug builder and launcher, Q8); the
  folder stand-in image; `WRAPPA_TEST_ROSETTA`. Each is written into
  implementation-notes.md as the test hooks before them were.
- **D11. Real-Wine tests are one serialized suite**, `RealWineTests`
  (`.serialized`, `.enabled(if:)` naming `WRAPPA_TEST_WINE_ARCHIVE` and
  Rosetta), sharing one download cache and one layer cache for the run, so
  `WINE::INSTALL` and `--create` happen once (15 s, plus 7-25 s); each test
  removes its `/tmp/.wine-<uid>/server-*` folder and kills its own Wine
  processes by mapped files; the null driver always, as `swift test` runs
  in Callum's own login, where the mac driver would open windows. The
  test-only version entry lists every feature. Peak disk ~1.5 GB, checked
  before the run starts (skip, saying so, when short).
- **D12. Check ids are assigned by each part's fixture pass**, reusing
  existing ones (`refused`, `wrong-context`, `wrong-kind`,
  `undeclared-name`, `step-failed`, `unknown-module`). Expected new ones:
  `feature-missing` (a step needs a Wine feature its version lacks),
  `prefix-not-created` (`--pack`, `--delete` of none, `C:\` after `--pack`),
  `wine-alive` (a registry layer, drive mount or `--delete` beside a live
  Wine process), `rosetta-helper-missing` (a launch `ROSETTA::REQUIRE` with
  no build one). Each gets its row in cli.md § "Check ids".

## Boundary rules

Checked by `Tests/PackageTests/BoundaryTests.swift`; each change goes into
those tests in the part that makes it.

- **The launcher never depends on the parser or planner** (unchanged), now
  with `WrappaCoreModules`, the handler targets, `WineKit`, `RosettaKit` and
  `DiskImages` in its closure; still only `/System` and `/usr/lib`
  (`LauncherResourceTests`' `otool -L`).
- **`WineKit`, `RosettaKit`, `DiskImages` and `WineHostKit` depend on no
  `Wrappa*` target**; `WineKit`, `RosettaKit` and `DiskImages` not on
  AppKit. **Only `wrappa-launcher` and `WineHostKit` may use AppKit** (the
  existing test widened, Q25).
- **`WrappaExtensionKit` still depends on nothing**: the core-only context
  is `package`, never public.
- **Test-only core modules and their executables are never products.**

## Questions

Each with a recommended ruling. "Blocks" says which part's fixtures wait on
it. The ones marked ★ change the spec's words beyond a clarification, or
reverse an implementation note, so they want Callum's eye first.

### Q1. Generating the joins: a plugin or a script? ★

implementation-notes.md § "Core modules: generated Swift" leans to a
SwiftPM build-tool plugin. **Recommended: a script,
`Scripts/rebuild-core-modules`, writing checked-in Swift, with a test that
fails while it's stale**, as the launcher, its revision and the builder's
revision already are. A build-tool plugin in a package depended on by URL
makes Xcode ask the person to trust it (Second Chance builds in Xcode), and
it would run in every caller's build; a checked-in file is what the release
checks anyway. The note is updated to point at this plan. Blocks M6b.

### Q2. Rosetta's library and products

rosetta.md says "the module's library offers both" (the check and opening
the helper) but names neither it nor the module's product. **Recommended:
`RosettaKit`** (plain Swift, no AppKit, named without wrappa, as `WineKit`)
**and `WrappaRosetta`**, both products, as swift-api.md § "Where it lives"
lists "one for each core module, and the libraries a core module is built
on". rosetta.md and swift-api.md say so. Blocks M6c.

### Q3. How a core module's Wrappfile registers its handlers, and their revision

modules/overview.md says a core module's code instructions are "Swift
packages in its own folder (`REGISTER INSTRUCTION install ./Install/`)",
and implementation-notes.md has a revision per instruction folder; but
extension-points.md's wine examples write `REGISTER EDITOR … --checksum=sha256:…
bin/wine-handler`, and every core module's code compiles against its
library. **Recommended: a core module registers `./Handlers/` (a folder
of its own, compiled into wrappa), no `--checksum`; one folder per module
(D2), its revision covering what it compiles against.** extension-points.md
and extension-protocol.md's "Part of the wine module" examples changed to
that form (they're the wine module's, so they should be its real lines).
The layer key keeps the builder's revision as well, which already changes
with any of wrappa (implementation-notes.md: "coarser than the spec
allows"), so nothing goes stale either way. Blocks M6b.

### Q4. `coreModules:`, and a core module another uses

swift-api.md shows `coreModules: [Wine.self]`, but `wine` uses `rosetta`.
**Recommended: a core module brings the core modules it uses** (`Wine`
brings `Rosetta`), and a `USE` of one the caller didn't give fails
`unknown-module`, saying the program using wrappa doesn't include it (not
"this wrappa has no core module"). The CLI gives them all. swift-api.md
§ "Configuring" says so. Blocks M6b.

### Q5. `WINE::INSTALL` with no `--version`

The signature has `[--version=<version>]`, but nothing says what it
installs without one, and "there's no stage for a major version that picks
its newest build". **Recommended: `--version` is required** (the signature
drops the brackets), as anything else is a pick that changes under the
Wrappfile when wrappa updates. Alternative: the newest build not marked a
preview, shown in the plan. Blocks M6e.

### Q6. Where the version table lives, and the test seam

**Recommended: `Modules/wine/versions.json`** (id, URL, SHA-256, preview,
`has`), rendered by the generator into the Wrappfile as a `CONST` of the
table and a `STAGE <id>` each; the pins taken from
`wine-mac-builds.cals.cafe/v1/builds.json` for the seven builds wine.md
lists (only `-macos-x86_64` archives); a `@_spi(Testing)` way to give the
module extra entries, rendered when the configuration is made
(implementation-notes.md § "Testing Wine": "a test-only override of the
module's version table"). **To confirm**: that all seven builds are
published (this Mac's `wine-mac-builds/out/` has none of them). Blocks M6e.

### Q7. What a Wine step's sandbox allows beyond its needs ★

The spike found wineserver needs five rules (reading and writing
`/private/tmp/.wine-<uid>`, `system-socket` for `AF_UNIX`, `network-bind`
and `network-outbound` of a unix socket there, `mach-register` and
`mach-lookup` of names starting `/tmp/.wine-<uid>/`), and the mac driver
the window server's services; the protocol's needs can't say any of it,
though isolation.md says a step reaches a started process "as the
process's command runner allows". **Recommended: the wine module's work
asks for them through the core-only context (D3), not a need: wineserver's
rules for every Wine program, and the window server's (as narrowed in M6e's
slot check) for any Wine program at build**; isolation.md lists them under
§ "Executable handlers' sandbox" as what a core module's runner allows,
and says a third party's runner can't, in v1. They aren't recorded in the
plan. Blocks M6e.

### Q8. The null driver in tests

The spike: "a test setting the module has to take from its tests, not a
spec behaviour". **Recommended: `WRAPPA_TEST_WINE_GRAPHICS=null`, read by
debug builds only** (builder and launcher), seeding
`HKCU\Software\Wine\Drivers\Graphics=null` before `wineboot`, written into
implementation-notes.md as a test hook (D10). Blocks M6e.

### Q9. Unsandboxed programs from a core module's code ★

implementation-notes.md § "Code instructions" (agreed): "programs it starts
run under `sandbox-exec` with the profile its needs make". But `hdiutil`
can't run in a step's sandbox, and packing and attaching are "wrappa's own
unsandboxed code" (spike), and shutting Wine down signals processes from
outside any sandbox. **Recommended: an exception, named in the note and in
isolation.md: a core module may run `hdiutil` and signal its own Wine
processes from wrappa itself; every Wine program still runs sandboxed at
build.** Blocks M6d.

### Q10. The runner's wait at build, "with a limit"

wine.md: "In a build, it waits its programs out itself… with a limit, then
ends what's left". The limit, and whether reaching it fails the step, aren't
said. **Recommended: the limit is Second Chance's, read from its shutdown
code (the one place it's consulted), written into wine.md as a number; the
`RUN`'s `--timeout` still bounds the whole step; reaching the limit ends
what's left and doesn't fail the step** (an installer that hands off to a
child that never ends is the case it's for). Blocks M6e.

### Q11. The runner's options: what each does ★

wine.md lists `--display-mode` (build and launch), `--graphics=direct-draw|direct-3d`,
`--window=…` (its values not listed), `--mouse=grab-early|free`,
`--quit-key`, `--quit-confirm-key`, `--clean-exit-log`, `--clean-exit-line`,
`--fullscreen-setting=<file>:<key>` and `--clear=<path>`, each with a few
words. Not enough to build or to write fixtures from: what each sets (the
registry, an environment variable, a Wine virtual desktop?), and how a
quit key works when the module has "no in-process helpers" and the quit
watch is listed as one. **Recommended: a spec pass before M6e (for
`--display-mode`) and M6g (the rest) writing each down from Second Chance's
documented behaviour (its `docs/wine.md`, not its code), as the first draft
copies Second Chance; any that only an in-process helper can do is raised
with Callum rather than invented.** Blocks M6e (one) and M6g.

### Q12. Wine's environment, exactly

"The library paths, MoltenVK's and GStreamer's settings" aren't listed.
**Recommended: written into wine.md § "Running programs" from
`wine-mac-builds`' own docs for the archive's layout**, in M6d's spec
pass, so the `wine/environment-…` fixtures can be written from the spec.
Blocks M6d.

### Q13. Wine's entitlements, and Wine's own signatures

"`allow-unsigned-executable-memory`, `allow-dyld-environment-variables`
for its library paths, and what else the hardened runtime refuses Wine".
**Recommended: those two and `com.apple.security.cs.disable-library-validation`**
(an app signed with an identity would otherwise refuse Wine's ad hoc
libraries), listed exactly in wine.md, checked by a `--sign` hand check.
**And to confirm with `wine-mac-builds`**: its files are signed ad hoc
with exactly that set, or every app re-signs ~960 MB and loses the APFS
sharing cli.md § "Signing" is written for. Blocks M6e.

### Q14. The prefix record's JSON, and the image's hash

wine.md names what the record holds, not its shape. **Recommended**, in
wine.md § "Packing":
`{"format": 1, "wine": {"version": "macfixes-11.23-build4", "has": […]}, "image": {"sha256": "<hex>"}, "drives": [{"letter": "d", "path": "/Volumes/Drift", "cdrom": true, "label": …, "serial": …}]}`,
the hash the SHA-256 of `wine-prefix.dmg`'s bytes. Blocks M6d.

### Q15. Which registry keys are per-session or per-Mac

Packing removes "the builder's fonts and `/Users/<name>` paths, the host
name, devices, `MachineGuid`"; the shadow keeps "fonts, displays, audio
devices, mounted devices, the host name, `Volatile Environment`".
**Recommended: an exact list of keys, written into wine.md from what a
real `wineboot` and a launch write** (M6d, checked against M6e's real
prefix), so the fixtures can name them. Blocks M6d.

### Q16. Who takes `prefix-data`'s lock at launch

wine.md § "At launch" step 1: "Takes the `prefix-data` store's lock", but
the library "knows nothing of wrappa's stores", and wrappa's launcher locks
a runner's `stores` need before the first step. **Recommended: step 1 is
the caller's** (wrappa's launcher through the need; a caller's own through
`WrappaRuntime`); `WineKit` is given the store's folder with its lock
held. wine.md says so. Blocks M6g.

### Q17. A file-pattern link's target the build left there ★

wine.md says a folder link seeds an empty store from the folder, but not
what a file-pattern link (`target="C:\Iji\*.ini"`) does with a matching
file the build left in the prefix, nor which copy wins when both exist.
Second Chance lost players' saves here (the in-progress sketch
`.local/plans/in-progress/2026-12-10-store-links-explicit-seeding.md`).
**Recommended for v1: as a folder link does, a matching file seeds the
store when the store has no file of that name, and otherwise the store's
copy always wins; dates are never compared.** If Callum prefers the
sketch's "linking never copies; a target that exists is an error", that's a
change to the folder link's seeding too, and is decided before M6f.
Blocks M6f.

### Q18. Splitting under "a lock and compare-and-set"

**Recommended: an `flock` on a lock file beside the layer's `.reg` (in its
store), and compare-and-set by the file's SHA-256 read before the split**,
retried once from a fresh read; written into wine.md § "Registry layers".
Blocks M6d.

### Q19. `WINE::CPU-IDLE` and `WINE::BUSY-SIGNAL`

"Wine has used no CPU for a while" can't mean zero (the server ticks), and
the watchable's arguments and data aren't given. **Recommended: idle is
Wine's processes in the prefix together using under 2% of one core over
each second, for the whole `--idle-after` (10 s by default); the watchable
takes `--for=<duration>` as `STALLED` does; its data is empty.** Written
into wine.md § "Signals". Blocks M6f.

### Q20. The tools' output, the lock, and "an app here"

Neither tool's `returns` is given; `shadows --remove` "holding the
`prefix-data` store's lock" would wait for ever while the app is open; and
"whether that image is in an app here" doesn't say how apps are found.
**Recommended**: `shadows` returns `[{hash, size, path, "in-app": bool,
attached: bool}]`; `audit` returns `{files: [{path, change:
"added"|"changed"|"removed"}], registry: [{key, value?, change}]}`, made by
attaching the image read-only without the shadow and then with a copy of
it, so the person's is never written; both try the lock and fail at once,
naming its holder, when it's held; "an app here" is the app given and any
other copy Launch Services knows by the same bundle id. Written into
wine.md § "Tools". Blocks M6g.

### Q21. `cabextract` ★

wine.md: "Homebrew's bottle, downloaded by the step". Homebrew's bottles
come from `ghcr.io`, which answers an anonymous download only with an
`Authorization: Bearer QQ==` header, which wrappa's downloads don't send.
**Recommended: check first; if a bottle can't be fetched plainly, use the
"Not decided yet" alternative: a stand-in `cabextract` over libarchive
(which reads `.cab`, and wrappa already links), taking the flags winetricks
passes** (a spec change, as wine.md names the bottle). Blocks M6f.

### Q22. When DXMT and DXVK warn

"Without `view-layer`, the program's windows stay Wine's own, and planning
warns" is about host mode, which wrappa's launch doesn't use. **Recommended:
plan warns whenever `WINE::DXMT` or `WINE::DXVK` is used with a version
lacking `view-layer`**, as wrappa can't know whether a caller's launcher
uses host mode. Blocks M6f.

### Q23. Opening the helper without AppKit

rosetta.md: "opens the helper through Launch Services (`NSWorkspace`)". Only
the launcher's target may use AppKit, and `RosettaKit` must serve a
caller's own launcher. **Recommended: `RosettaKit` opens it through Launch
Services' CoreServices API (`LSOpenFromURLSpec`), with no AppKit**; a
failed open is "the person declined". rosetta.md says "Launch Services"
rather than `NSWorkspace`. To confirm in the VM: that the call returns an
error when the person declines, rather than succeeding. Blocks M6c.

### Q24. Building the helper

"It's built in wrappa's CI and ships prebuilt in the module". wrappa has no
CI building it. **Recommended: `Scripts/rebuild-rosetta-helper` builds it
from `Modules/rosetta/helper/` (with Xcode's tools, as Scripts may), and
the generator embeds its bytes and `Info.plist` in Swift, not as a SwiftPM
resource (implementation-notes.md: "Not SwiftPM resources"); a test checks
it's current and x86_64 only.** rosetta.md says "built by a script when
wrappa is". Blocks M6c.

### Q25. WineHostKit's scope ★

The strategy names `WineHostKit` in M6, but wine.md specs only the wiring
and says the host's behaviour "is written down then", "with Second
Chance's `docs/wine.md` … as the reference"; wrappa's own launcher doesn't
use it in v1. The feature freeze builds what's specced, and lets in what
Second Chance needs to move onto wrappa. **Recommended: build it in M6i,
last, after a spec pass that copies Second Chance's documented host
behaviour into wine.md** (as the first draft copies Second Chance),
because Second Chance's launcher needs it to move. Alternative: v1.x, and
Second Chance keeps its own host until then. Blocks M6i only.

### Q26. The attach lock's name

implementation-notes.md § "Attaching disk images": "A name shared with
Second Chance's lock is pending"; the spike ran under Second Chance's
(`/tmp/disk-image-attach-{0,1}.lock`). **Recommended: keep
`/tmp/wrappa-disk-image-attach.lock` in `DiskImages`; Second Chance takes
it up when it moves onto `WineKit`**, and until then the two may attach at
once (each serialised only against itself), noted as a known risk. Blocks
M6d.

### Q27. Disk-image tests by default?

M3 skipped its dmg fixture (diskarbitration stalled); the spike found
images quick and reliable. **Recommended: opt-in
(`WRAPPA_TEST_DISK_IMAGES=1`)**, run in each part's done pass and in a
slot, as a stuck attach wedges every later attach on the Mac, and the
folder stand-in covers the logic by default. Blocks M6d.

### Q28. Retrying "no display"

wine.md § "Running programs" says a step with no display is "tried again
once (on a Wine without `cocoa-start-wait`, a loaded Mac can cause it)";
every listed version has `cocoa-start-wait`. **Recommended: retried once
whatever the version**, as it costs nothing when it doesn't happen. Blocks
M6e.

### Q29. wine.md's "Not decided yet"

Real-Mac checks "any of which could change the design". **Recommended: M6g's
hand checks cover the ones a slot can (attach time, quarantined, owner,
writes through links, translocated); Wine's DLLs in each image, disc
labels, discs in the image or beside it, and the `USER` name are checked
with M6e's real prefix and recorded; `cabextract` is Q21; a `--sign` build
notarizing with a nested `.dmg` needs Callum's identity and is theirs.** None
blocks M6 unless it fails; one that fails comes back to Callum.

### Q30. Where the build session's temp folder is

wine.md: at build, `C:\windows\temp` and the user's `Temp` link "to a
temporary folder of the session's own, removed when it closes", and "a
link out of the tree is allowed while it's open". Every Wine `RUN` beside a
server writes there, and a step's sandbox writes only its tree, its own
temporary folder and its stores. **Recommended: the folder is in the tree
(`SharedSupport/.wine-session/temp`), removed when the session closes**,
which keeps it out of every layer as the spec wants (no layer is kept while
a server lives, and a `RUN`'s own session closes before its step ends).
wine.md says where. Blocks M6f.

### Q31. "Wine's session" as a term

wine.md uses "Wine's session" throughout (opened, closed, its links), and
the glossary's [session](../glossary.md#session) means a
build's or launch's own. **Recommended: a glossary entry, "Wine session"**,
linked from wine.md where it's first used. Blocks nothing.

## Risks

- **The Mac's load and disk.** Real Wine costs 15 s to unpack and
  Rosetta's translation at each new path (+4-14 s), a prefix 330 MB and
  7-25 s; a run peaks near 1.5 GB. D11 keeps these tests few and serial;
  the strategy's "no large downloads" holds, as the archive is local.
- **Disk images wedging the Mac.** A stuck attach (diskarbitration) holds
  up other work; hence D6, Q27, the attach lock, the 150 s limit and
  deferred, escalating detaches.
- **In-process code can't be killed.** A core module's work that hangs
  hangs the build or launch; every WineKit loop checks cancellation, and
  every program it waits on has a limit or is the launch's own wait.
- **The window server in a build's sandbox.** The spike's working set was
  every `mach-lookup`; narrowing it may not be possible, and the fallback
  (allow them all for a Wine step at build) weakens isolation for those
  steps. Settled in M6e's slot check and written into isolation.md either
  way.
- **The launcher's quit grace vs Wine's shutdown.** A quit gives programs
  ten seconds; Wine's shutdown, the registry split and the detach must
  finish after the programs end, and before logout gives up. The logout
  hand check is the test.
- **Wine's first window.** Wine's explorer and a hidden or tiny window may
  close the loading window early (M4's risk); settled in M6g's slot check.
- **Upstream pins.** Seven Wine builds, DXMT 0.80, DXVK-macOS 1.10.3, a
  winetricks release and `cabextract` bottles need real URLs and
  checksums, fetched once by hand (tests never reach the internet); a
  build missing upstream blocks its stage (Q6).
- **Signing size.** Signing walks Wine's ~960 MB tree; an entitlement
  mismatch with `wine-mac-builds`' signatures re-signs it all in every app
  (Q13).
- **Second Chance's shutdown code** is the one place read; copying its
  structure is allowed there, but its periods were tuned for its own
  launcher, and wrappa's quit and step limits differ.
- **WineHostKit's size.** The protocol's `.h` is 600 lines and the host's
  behaviour isn't in wrappa's spec yet (Q25).
- **Parallel work.** M6b touches the planner, executor, launcher and
  `Wrappa`; M6d is independent; M6c–M6h touch the same handler target.
  Worktrees for M6d (and M6i), merged with `Scripts/format`,
  `Scripts/rebuild-core-modules`, `Scripts/rebuild-launcher` and
  `Scripts/rebuild-revision` after.

## What can only be checked by hand

In a Screen Slots login (never Callum's screen), recorded in the run log,
per part:

- **M6b**: a launch code instruction in an app opened from Finder (carried
  over from M5): it runs, a failure shows the error window, the log has the
  handler's output.
- **M6c**: Rosetta's prompt, declined and accepted, and the loading
  window's text (a Mac or VM without Rosetta).
- **M6e**: a Wine installer's windows at build in the step's sandbox with
  the narrowed rules; no Dock icon or front for it; `wineboot` with the mac
  driver not hanging.
- **M6f**: one real winetricks verb against the network.
- **M6g**: a Wine app from Finder: the loading window and the first real
  window; going to Finder while it loads; **Callum's M4 checks, with a Wine
  app**: ⌘-Tab, the two Dock icons, App Nap, logging out; the quits; a
  second open waiting; wine.md's "Not decided yet" (Q29).
- **M6i**: the host's windows, input and fullscreen (if built).
- **Callum's**: a `--sign` build with the nested image, notarized and
  stapled.

## Checklist (from AGENTS.md)

- [x] Each part: its Questions ruled and written into the spec
  ("clarified <date>"), fixtures (a separate pass), the code, a review,
  fixes, and its "Decided in M6x" entries here
- [x] Full tests for every requirement, citing their sections; real-Wine
  and disk-image suites run once and recorded
- [x] modules/wine.md, modules/rosetta.md, modules/overview.md: rulings,
  status notes removed; extension-points.md and extension-protocol.md's
  wine examples (Q3); isolation.md (Q7, Q9); swift-api.md (Q2, Q4);
  app-runtime.md if the loading window's text changes; cli.md § "Check ids"
  (D12)
- [x] implementation-notes.md: § "Core modules: generated Swift" pointing
  at this plan (Q1), § "Testing Wine" and § "Attaching disk images" marked
  agreed as built, § "Code instructions"' in-process rule's exception (Q9),
  the test hooks (D10)
- [x] glossary.md: "Wine session" (Q31), and any term a ruling adds
- [x] AGENTS.md: the new targets and products in the table and the layout
  (`WineKit`, `WineHostKit`, `RosettaKit`, `DiskImages`, `WrappaWine`,
  `WrappaRosetta`, the handler targets, `WrappaCoreModules`), a `Modules/`
  row, `Scripts/rebuild-core-modules` and `Scripts/rebuild-rosetta-helper`
  in the commands; Tests/Fixtures/README.md: the `wine/` area, the fake
  Wine, `WRAPPA_TEST_WINE_ARCHIVE` and `WRAPPA_TEST_DISK_IMAGES`
- [x] The hand checks done in a slot and recorded (those a slot can do; the rest
  are left for Callum, under "Decided in M6j")
- [x] This plan moved to `docs/historical-plans/2026-12-11-m6-core-modules.md`

### Critical files

- /Users/callumgare/repos/wrappa/Package.swift, /Users/callumgare/repos/wrappa/cli/Package.swift: the new targets and products
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Modules/Program.swift (`filePath(of:)`), `Planning+Modules.swift`: `USE` of a core module
- /Users/callumgare/repos/wrappa/Sources/WrappaCoreInstructions/Handlers/HandlerImplementation.swift: `.core`
- /Users/callumgare/repos/wrappa/Sources/Wrappa/Handlers.swift, `Configuration.swift`, `Modules.swift`: in-process serving, `coreModules:`, `.core` tools
- /Users/callumgare/repos/wrappa/Sources/WrappaExtensionKit/Kit/ (`HandlerServer`, `KitContexts`), `WrappaInstruction.swift` (`CoreStepContext`): in-process execute, the core-only context
- /Users/callumgare/repos/wrappa/Sources/WrappaExecutor/Handlers/, `SandboxProfile.swift`: in-process work, Wine's sandbox rules
- /Users/callumgare/repos/wrappa/Sources/WrappaLaunch/LaunchSession+Handlers.swift, `LaunchUI.swift`, /Users/callumgare/repos/wrappa/Sources/wrappa-launcher/: core handlers at launch, the waiting text, Wine's windows
- /Users/callumgare/repos/wrappa/Sources/WrappaPlanner/Plan+StepParts.swift, `Plan+Decoding.swift`, /Users/callumgare/repos/wrappa/Sources/WrappaLaunch/LaunchDocument.swift: the `{"core", "path", "revision"}` handler
- /Users/callumgare/repos/wrappa/Sources/Wrappa/Signing.swift: the helper and Wine's entitlements
- /Users/callumgare/repos/wrappa/Scripts/rebuild-revision, `rebuild-launcher`: hashing `Modules/` and the new targets
- /Users/callumgare/repos/wrappa/Tests/PackageTests/BoundaryTests.swift, /Users/callumgare/repos/wrappa/Tests/WrappaTests/FixtureTests.swift, /Users/callumgare/repos/wrappa/Tests/Fixtures/README.md
- Read before M6d's shutdown code: Second Chance's `Packages/Modules/wine/Sources/WineKit/WineServer.swift` and `docs/historical-plans/2026-11-02-wine-hangs-under-load.md` (the one permitted reading)
- For M6i: /Users/callumgare/repos/wine-mac-builds/docs/app-embedded-protocol.md and `.h`

## Rulings (2026-12-11, the lead session, under the autonomous run)

Every question's recommendation is taken, except where a ruling below says otherwise. The ones Callum may want to look at are in `.local/autonomous-run-log.md`.

- **Q5: `--version` stays optional.** With no `--version`, the newest build not marked a preview is installed, and the plan shows which one. The signature keeps its brackets, as the spec has them, and it's what "preview" is for. wine.md says so (clarified).
- **Q6: the pins are copied from Second Chance's `Modules/wine/module.yaml`.** That's data, not code: its URLs, SHA-256s and sizes for the builds wine.md lists. A build module.yaml lacks is checked against `wine-mac-builds.cals.cafe/v1/builds.json` by Callum, and offered only once pinned.
- **Q13: Wine's signatures are checked against a local build's archive in M6e.** If they're short of the entitlements, it goes to Callum, as `wine-mac-builds` is theirs.
- **Q21: not Homebrew's bottle.** `cabextract` is `wine-mac-builds`' own standalone build, `cabextract-1.12-buildN-macos-x86_64`, from `ghcr.io/callumgare/wine-mac-builds/cabextract`, as Second Chance's module uses. The registry needs its anonymous `Authorization: Bearer QQ==` header. The wine module downloads it through its code's declared download, and a declared download may carry headers. If the protocol's download has no headers, that's added to extension-protocol.md as a clarification (the module needs it to download what Second Chance does). wine.md names the build, not the bottle. A libarchive stand-in isn't built.
- **Q25: WineHostKit is built, in M6i,** after the spec pass, because Second Chance's launcher needs it to move onto wrappa (the freeze's exception).
- **Q11: the spec pass copies only what Second Chance's `docs/wine.md` documents.** Anything that needs an in-process helper is listed for Callum, and isn't invented.

## Decided in M6b

- **A core module's manifest is `module.json`** beside its Wrappfile, with `handlers` (the handler target's folder) and `revision-sources` (other folders its revision covers, the kit always among them). The revision is a 16-hex-digit hash of the module's folder, the handlers' folder and those sources.
- **The generated files**: `Sources/WrappaCoreModules/CoreModuleTable.swift` (the launcher's table; the M6 plan called it `CoreHandlerTable.swift`, renamed since the type `CoreHandlerTable` lives in `WrappaCoreInstructions`) and each module's `CoreModule` type (`Sources/Wrappa<Name>/<Name>.swift`; testcore's in `Sources/Wrappa/CoreModules/Testcore.swift`). implementation-notes updated to match.
- **`USE <core> DIRECTLY` is `wrong-argument-count`, `USE <core> --checksum=…` is `unknown-option`** (neither means anything for a module compiled in). (Callum?)
- **A bare name the program doesn't include gets one message**, "X is a core module's name, and the program using wrappa doesn't include a core module X" (plus "a module's file is written ./X" when X looks like a file), whether or not any wrappa ships a module of that name: the library knows only the modules it's given. The CLI's old test expecting "this wrappa has no core module wine" was changed to this. (Callum?)
- **testcore is in `Wrappa` and `WrappaCoreModules` under `#if DEBUG`**, so `Wrappa` (and the launcher, through `WrappaCoreModules`) depend on the target `WrappaTestcoreHandlers`, whose code is all `#if DEBUG`: a release build compiles it empty. BoundaryTests checks the launcher's closure and that testcore is in debug builds alone. (Callum?)
- **Held to needs by code: only at build** (and planning), where a step's sandbox applies; at launch, unsandboxed, the context isn't held, as a third party's program isn't.
- **What a core handler has beyond the kit**: `CoreModuleStepContext` with `startProgram` (a process started into the step's container, sandboxed as a third party's programs are) and `log`. Nothing else was needed for testcore.
- **In-process, the kit's server is called directly** (`HandlerServer.answer`), with a peer that forwards `call`/`download` to the same responder the descriptor-3 channel uses, so both paths share one implementation. `HandlerChannel` is the common protocol of `HandlerProcess` and the new `CoreHandlerSession`.
- **A core module's files are read at a synthetic folder** `/wrappa-core-modules/<name>/` (messages show `<name>:<line>`); its `./Handlers/` is the `.core` implementation, any other `REGISTER` path in it, or a `--checksum`, is `handler-unusable`.
- **A started program, sandboxed, is waited for until it has exec'd past `sandbox-exec`** before it's reported started, as container membership is by the profile's rules.
- **A core handler's programs get the handler's environment merged with what's given**, as a third party's handler's child would inherit it.
- **Runner lint fix**: a command runner asked in `lint` that answers without steps is a handling with no steps, not "its handler answered with no steps" (affected program runners too; found by the core runner lint fixture).
- **Fixture `build/core-build-runner-start-stop`** now waits for the started server's ready file before `STOP`: SIGTERM could arrive before the helper installed its handler (a race in the fixture, not the code).
- **`LaunchFailure`/`ExecuteFailed` for a core handler at launch** name the module, path and both revisions, and say "rebuild the app"; a module missing from the launcher's table says the same.
- **The CLI ships `shippedCoreModules = []`** for now (none ship yet); a debug CLI adds `Testcore` while `WRAPPA_TEST_ROOT` is set.
- **`Scripts/format` runs `Scripts/rebuild-core-modules`** before the builder's revision; `Scripts/rebuild-launcher` covers `Sources/WrappaCoreModules` and `Tests/WrappaTestcoreHandlers`.

## Decided in M6c

- **RosettaKit's type is `RosettaInstaller`**, not `Rosetta`: the generated core module type is `Rosetta` (`WrappaRosetta`), and a caller importing both would see a clash. (Callum?)
- **The kit gained `step.states` and `step.set(_:to:)`** (public, on `StepContext`, with defaults), answered as `sets` in `describe`. Needed so `ROSETTA::REQUIRE` in a build can record that the helper was added. Recorded in executable-handlers.md § WrappaExtensionKit, marked clarified. (Callum?)
- **A launch's `plan` phase sends a module handler its own module's states** at the build's end values, and only those (a Wrappfile's `SET` in a launch doesn't change planner slots). extension-protocol.md clarified. (Callum?)
- **The module state is `helper-added`** (`STATE helper-added = false` in rosetta.wrappfile); a launch use with it false fails the plan with `rosetta-helper-missing` (new check id in cli.md).
- **Core handlers can fail with a check id** (`CoreRefusal(check, message)`, package-only), so a core module's refusals carry ids like any wrappa check.
- **Helper**: bundle id `cafe.cals.wrappa.rosetta.install-rosetta`, `LSUIElement` true, `LSMinimumSystemVersion` 11.0, an x86_64 `main` returning 0, 4192 bytes (the plan said "a few hundred"; that's what clang + strip give). Built by `Scripts/rebuild-rosetta-helper`, checked in under `Modules/rosetta/Install Rosetta.app`, with a `built-from` hash a test checks. Unverified: that macOS offers Rosetta for an `LSUIElement` app (needs a Mac without Rosetta). (Callum?)
- **The helper reaches the handler through an `embed` key in module.json**: `Scripts/rebuild-core-modules` writes the folder as base64 into a generated Swift file (`RosettaHelperFiles.swift`), kept out of the module's revision hash.
- **The build check runs on the real Mac** (sandboxed `/usr/bin/arch -x86_64 /usr/bin/true`), not the plan's platform facts; a restored layer makes no check (rosetta.md clarified).
- **Test stand-ins**: `WRAPPA_TEST_ROSETTA` (present, missing, declined, installs-after=<n>, intel), debug builds only, given to in-process core work through `Configuration.coreModuleEnvironment` (package) and the fixture key `core-environment`.
- **The loading window's waiting text** goes through a new `LaunchUI.showWaiting(_:)` (nil clears it); recorded headless as `{"kind": "waiting", "text": …}`. AppKit shows it under the spinner in secondary colour.
- **Checks every second** at launch (100 ms with a stand-in, so tests are quick).
- **A helper gone at launch** (taken out, or a use in a stage the app isn't built from) fails the launch naming `Contents/Helpers/Install Rosetta.app` (rosetta.md clarified).
- **`Scripts/rebuild-revision` doesn't hash `Modules/`**: the generated Swift under `Sources/` carries the module's content, so it's covered already.
- **Hand checks on a Mac without Rosetta are blocked**: no VM may be started and nothing downloaded, so rosetta.md's "Not decided yet" stays, with "Not yet checked: M6c had no VM to check in."

## Decided in M6c's review

Decisions the rulings left open, made while fixing M6c's review findings
(2026-12-11).

- **A skipped code use is still checked.** Where there's no tree, a use's
  execute step is still planned (its needs and calls checked, as before),
  then dropped with the use's node, and its `sets` aren't applied. A use
  with no execute step (all its steps instructions, expanded) still applies
  its `sets`: the ruling covers a use "whose step is dropped", and an
  expanded use's steps are each skipped or taken as written. Its signals are
  still declared, as before. (Callum?: whether an expanded use whose tree
  steps are all skipped should set nothing too.)
- **How wrappa knows a bundle is its own: its bundle identifier.** A nested
  bundle whose `Info.plist`'s `CFBundleIdentifier` starts
  `cafe.cals.wrappa.` (the Rosetta helper's is
  `cafe.cals.wrappa.rosetta.install-rosetta`) is signed with no
  entitlements, and so is every file inside it. Chosen over a list of paths
  a core module declares (which needs the generator script, being changed
  in parallel) and over hard-coding the helper's path in `Wrappa` (which
  doesn't depend on RosettaKit). A Wrappfile could give its own bundle that
  prefix, which only takes entitlements from it. Written in docs/cli.md §
  "Signing". (Callum?: a declared list instead, once the generator settles.)
- **A set before the work is refused at build and launch too.** A body is
  run from its start when it's built, so a `step.set` before its first
  `step.work` (as a plan's code would be) throws at build and launch, not
  only one in the work. As ruled ("refused at build and launch"); the doc
  now says a body that sets a state does so only when `step.phase` is
  `.plan`, as the rosetta handler does. (Callum?: ignoring a set before the
  work at build, as calls before it are, would let plan code be shared with
  the build the way the ruling lets it be shared with lint.)
- **Only `declined` is checked again.** After the helper's open fails with
  `RosettaError.declined`, Rosetta is checked once more; a missing helper
  (`helperMissing`) is thrown at once, as checking can't change it.
- **The `--sign` case of the helper's signature isn't tested**: tests have
  no signing identity. The code path is the same as ad hoc's but for the
  hardened runtime and timestamp, which every file gets either way.

# M6b's review: decisions the rulings didn't settle

## Decided in M6b's review

1. **Ending a core session waits for its work a program's grace, then leaves it** (ruling 1). `endChannel` cancels the answering tasks and waits at most `Container.grace` (10 s, what a program gets between SIGTERM and SIGKILL) for them, logging "its work didn't stop when it was cancelled" when they don't, then ends its programs. A time limit resolves the waiting request at once (a one-shot outcome resumed by the answer, the deadline or cancellation, as `HandlerProcess.send` does) and ends the session in the deadline's own task, so the caller never waits for stubborn work. A cancelled request still awaits `endChannel` (bounded now), as before.
2. **The same task-group bug elsewhere, fixed too**: `CoreHandlerSession`'s SIGTERM→SIGKILL wait (`exited(within:)`, awaiting `SpawnedProcess.exit()`, which isn't cancellable, so a program ignoring SIGTERM was never SIGKILLed) and `HandlerWatch.within` (awaiting a `Task`'s value) both raced a sleep in a task group, which waits for its slower child. Both now use `RunnerProcess.within` (a one-time event with a deadline).
3. **A bare program name in-process is the folder's, not a `PATH`'s** (ruling 2): to behave as `ChildProgram.run` (`posix_spawn`, no `PATH` search), the session runs `<folder>/<name>`, refusing "couldn't start <name>: No such file or directory" when it isn't an executable there, sandboxed or not (sandbox-exec would have found it on a default `PATH`).
4. **The both-ways player in-process** (ruling 3): `CoreSessionChannel` sends each of the exchange's requests through `CoreHandlerSession.request` (so `server.answer` with `CorePeer`, as production), answers the handler's own requests (`h<n>`) from the exchange through a responder, reports each response under the exchange's id (the session numbers its own `r<n>`; an `unwatch`'s `watch` is mapped to the session's id), and leaves out the exchange's `hello` lines, as in-process has none. Its session is given a non-empty environment (`PATH`, and a variable of its own) that the work's programs mustn't get. `HostedPeer` and `HandlerConnection(server:host:)` are removed; `HostingPeer` stays, as `CorePeer` is one.
5. **Generated-file leftovers** (ruling 6): a leftover is any `Sources/*/*.swift` or `Sources/Wrappa/CoreModules/*.swift` starting "// Written by Scripts/rebuild-core-modules" that the script no longer writes. `--check` names each; writing removes it (and its folder when empty). The test runs the script on a copy of `Scripts/`, `Sources/`, `Tests/CoreModules`, `Tests/WrappaTestcoreHandlers`, `Modules/`, `Package.swift` and `.swift-format`.
6. **The raw string's `#`s** (ruling 4): one more than the longest run of `#` after a `"` or a `\` in the Wrappfile; testcore's Wrappfile has a comment holding `\#n`, `\#(x)`, `"""#` and `\##t`, so it's now embedded with `###`, and a test compares `Testcore.source.wrappfile` with the file (less its final line break, which a multi-line literal drops).
7. **`revision-sources` checked** (ruling 5) in a new `Tests/PackageTests/CoreModuleManifestTests.swift` (not BoundaryTests, to keep away from M6c's edits there): each target in the handler target's closure must be at or under a `revision-sources` folder. The same file checks a module under `Modules/` names `Sources/Wrappa<Name>Handlers` (vacuous until M6c adds rosetta). `Package.swift` is hashed whole into each module's revision. **(Callum?)** whole, not just the handler targets' part: any Package.swift edit moves every module's revision, so layers with core steps are rebuilt more often than they'd need, but parsing out a target's part in zsh is fragile.
8. **A core watchable's held context** (ruling 7): `Watching` gets a package-only `held: (any CoreModuleStepContext)?`, a `HeldWorkContext` whose granted needs are the watchable's own static `needs` (the watch request carries no `granted`), with no tree, held at build only as a step's is. It's nil in a program (the sandbox holds it), so a core watchable writes `try await watching.held?.fsAccess(…)`. Not public kit API. testcore gained the watchable `REACHES <program>` (needs only `true`) to test it, and the tool `fail` for the CLI's exit code. **(Callum?)** whether a core watchable's needs should be the plan's granted form (with `found`) rather than its declaration; the declaration is all the watch request has.
9. **A store granted read-only** (ruling 9): `HeldWorkContext.store(_:write:…)` refuses `write: true` at build when the granted `stores` entry has no `"write": true`. isolation.md says so, and that a core watch is held to its watchable's needs (both "clarified 2026-12-11").
10. **The held context's tests** are unit tests through `CoreHandlerSession` (`Tests/WrappaTests/CoreHandlerSessionTests.swift`), with a test-only core set (`REACH`, `STALL`, `STALLS`) beside testcore: undeclared URL and program refused, declared allowed, a read-only store refused a write, testcore's `PEEK --directly` reading a declared path.
11. **The launch runner case**, `launch/core-launch-runner-start-stop`: START through testcore's runner in a LAUNCH block, `started` accepted (the pid found as the step's through `WRAPPA_LAUNCH`, there being no handler pid), ready, STOP's stop ending it (its SIGTERM recorded). Checked to fail when the marker isn't passed.
12. **`eachCoreModuleLintsClean`** takes its arguments from `CoreModuleTable.handlers.sets` and looks each up in a name→`CoreModule` map in the test, failing ("add <name>'s CoreModule type here") for one it lacks: the table has handler sets, not Wrappfiles, and the WrappaTests target can't import a module product it doesn't depend on.
13. **The sandboxed caller** (ruling 9): a CLI test runs `wrappa lint` and `wrappa plan` of a testcore-only Wrappfile under `sandbox-exec` with `(deny process-fork)`; both must succeed, while a Wrappfile with a program's handler, linted under the same profile, says "Operation not permitted" (so the profile bites). Not `(deny process-exec)` but the CLI's own binary, as the ruling suggested: macOS checks that rule for `access(2)`'s `X_OK` too, so `echo` (STAMP's declared program) looked missing from the `PATH` and lint failed, which a real App Sandbox, letting a child exec system programs, wouldn't do. It shows no program is started, not the App Sandbox's own check (`callerIsSandboxed`), which a `sandbox-exec` profile doesn't trigger. `runWrappa` gained `sandbox:`.
14. **Not done**: `Scripts/rebuild-launcher`'s `source_folders` is hand-kept as `revision-sources` was; when rosetta's handlers join the launcher's closure it must list them. **(Callum?)** a package test like ruling 5's for it.

- Update (merging M6c): item 14 is now checked. `Tests/PackageTests/CoreModuleManifestTests.swift` `theLaunchersRevisionCoversWhatItsBuiltFrom` fails when `Scripts/rebuild-launcher`'s `source_folders` leaves out a target the launcher is compiled from. The revision-sources and naming checks cover rosetta, and `eachCoreModuleLintsClean` now runs over `CoreModuleTable`.

## Decided in M6d

- **Wine's environment (Q12)** is written from `wine-mac-builds`' own docs and a local archive's listing: the build finds every library it bundles through `@loader_path` run paths (so no `DYLD_*` is set at all), Wine's own ntdll points `VK_DRIVER_FILES` at the build's `share/vulkan/icd.d` (so "MoltenVK's settings" are nothing, and the three Vulkan variables are left out), and GStreamer gets `GST_PLUGIN_SYSTEM_PATH` and `GST_PLUGIN_SCANNER` in the build's framework plus `GST_REGISTRY=<store>/registry.x86_64.bin`. What's left out of the inherited environment: `DYLD_*`, any `WINE*` the module doesn't set, the Vulkan three, `GST_PLUGIN_PATH`, `GST_PLUGIN_SYSTEM_PATH`, `GST_PLUGIN_SCANNER`, `GST_REGISTRY*`. A caller's variables are added last but never replace `WINEPREFIX` or `USER`. **(Callum?)** With no library paths at all, wine.md's `allow-dyld-environment-variables` entitlement "for its library paths" may be unneeded; that's Q13's, checked in M6e against the archive's signatures.
- **Reading a command** is specced exactly (wine.md § "Running programs", clarified): words split at spaces, `'…'` and `"…"` with no escapes inside, joined within a word, `\` always ordinary; a Windows program runs as `wine start /wait /unix <Mac path through dosdevices>`; anything else after `wine` as written; `wine64` only when `bin/wine64` ships (it doesn't in the 11.x x86_64 archives), and then it's run as `bin/wine`.
- **The prefix record (Q14)**: as the plan recommended, with `label`/`serial` only when given, `has` sorted, and the error text "wine-prefix.json is format 2, and this WineKit reads format 1".
- **Per-session and per-Mac keys (Q15)**: a table in wine.md, written from wine.md's words and what Wine is known to write, marked "to be checked against a real prefix once wrappa runs Wine" (M6e). Packing also removes any value holding the builder's home folder (as `/Users/<name>`, `Z:\Users\<name>`, `\\?\unix\Users\<name>`, whole folder only). **(Callum?)** The device keys are a guess at what's per-Mac (`Enum\DISPLAY`, `PCI`, `HID`, `USB`, `WINEBUS`, `SCSI`, `STORAGE`, leaving `Enum\Root`, which wineboot fills once).
- **A layer and per-session keys**: wine.md's own example owns `{key: "HKLM\SYSTEM\MountedDevices", value: "\DosDevices\C:"}`, a per-session key, so the rule is that a per-session key is never taken by a layer owning it only through a key above it; a layer naming it (or a value in it) takes it, as `identity.reg` names `MachineGuid`.
- **Splitting (Q18)**: `flock` on `<layer>.lock`, held from read to write; compare-and-set by SHA-256 just before the rename; retried once from a fresh read, then fails naming the file. A split writes deletions (`"name"=-`, `[-key]`) for what Wine removed, and "what came from where" is the composed owned state, updated after each split.
- **Composing writes only what the layer owns** from its file; a key in the file the layer doesn't own is left out (and logged).
- **Scratch folders are emptied, not removed** (`windows\temp`, `users\wrappa\Temp`, `users\wrappa\AppData\Local\Temp`), so Windows programs still find them. **(Callum?)** wine.md said "removes the scratch folders".
- **A drive's registry type**: `HKLM\Software\Wine\Drives` `<letter>:`=`cdrom` with `--cdrom`, nothing otherwise. `.windows-label` and `.windows-serial` are written with no line break, the serial as eight upper-case hex digits.
- **Shutting Wine down's periods** follow Second Chance's `WineServer.shutDown` (5 s grace, 5 s after `-k`, 5 s after `-k9`), each three times as long on a heavily loaded Mac, as Second Chance's quit does. **(Callum?)** "heavily loaded" is defined as the one-minute load average at or above the active core count (Second Chance's `SystemLoad.isHeavy` wasn't read, being code outside the one exception).
- **The attach lock for a long-lived attach**: held across the attach, across the detach, and across `hdiutil create -srcfolder` (which attaches internally), not for the whole session (implementation-notes.md § "Attaching disk images").
- **Wine's processes are found by executable and working folder only**: the executable (proc_pidpath) under `SharedSupport/wine`, the working folder at or under the prefix's parent folder (wine.md now says "at any depth", as a Wine program's folder is e.g. `drive_c/windows/system32`). The plan's "and by files mapped from the Wine folder" (the spike's `lsof -d txt`) isn't added: proc_pidpath already gives the Wine executable for every one of Wine's programs, and `lsof` is a separate program. The Windows name is argv[0]'s last part (KERN_PROCARGS2), lower-cased. **(Callum?)** to be checked against real Wine in M6e (Rosetta-translated programs' proc_pidpath).
- **"Server running" is `wineserver -k0`** (exit 0 only when it signalled a server); the grace period's `-w` is ended as soon as only system programs and leftovers are left. `clearLeftovers` kills programs only with no server running (at build a started `wineserver` from the Wrappfile isn't touched); `clearKilledSession` (launch step 2) does `-k`, waits, then kills by process.
- **`WineProgramRunner`** is `start(WineProgramLaunch) -> RunningWineProgram` (pid, exit status, signal), with `run(_:timeout:)` and `wait(until:)`/`end()` built on it; `PlainWineProgramRunner` gives the environment exactly as given (no merge) and sends output to a file or nowhere.
- **`HDIUtilImaging.makeImage`**: `hdiutil create -srcfolder … -fs APFS -volname "Wine prefix" -format UDSP -size 64g` under the attach lock, then `hdiutil convert -format ULFO` (no lock, it attaches nothing), the scratch sparse image removed. Attaching adds `-mountpoint`, and read-only (`-readonly`) when there's no shadow (unpacking).
- **Detaching an APFS image** finds two whole devices (the image's and the synthesized container); each is detached only while still listed, and success is "no device listed" (found by the opt-in run: the container's detach failed after the image's took it with it). `DiskImages.isAttached(device:)` was added for this; the launcher was rebuilt.
- **`--unpack`** copies the image out read-only (no shadow) and removes the volume's own files (`.metadata_never_index`, `.fseventsd`, `.Trashes`, `.Spotlight-V100`), then the image and record.
- **File-pattern links (Q17)** take the recommendation, plus two things the recommendation didn't say, now in wine.md: each matching file the store holds is linked even when the folder lacks it (else a save made last launch is invisible after the shadow is renewed), and at close a matching file that isn't a link replaces the store's copy (a program that saves by writing a new file over its link would otherwise lose the save). **(Callum?)**
- **wrappa's set-aside is done by `WineLink` itself** into a folder the caller gives, so a caller's own launcher gets it too; the module may hand it wrappa's mount-type set-aside folder in M6f.
- **The session's temp links** go to `windows` and `user` folders in the temp store (or the build's temporary folder), unseeded (wine.md clarified).
- **`WineSession`** keeps `attached`, `links` (each with its set-aside), `drives`, `registrySaved` (the `.reg` files' modification times, for D7's polling) and `registry` (the composition) in `session.json`, under `flock` on `session.lock`; `close` removes links (collecting new files), drives, then detaches, keeping whatever failed for the next try. `WineLaunchPlace(appID:caches:)` takes the caches root, so tests never touch `~/Library/Caches/wrappa`.

## Decided in M6d's review

Decisions the rulings (2026-12-11) didn't settle, made while fixing them.

### A Wine session's close (rulings 1, 6, 8c)

- **A link's stage, not its put-back names.** `WineLink` gains `stage`
  (`placing`, `placed`, `removing`; nil reads as placed). The session records
  `placing` before anything moves, `placed` after, and `removing` (saved) once
  the link's new files are collected and its links removed, before what it
  set aside is put back. Nothing is collected from a link that's `placing` or
  `removing`: in `removing`, everything a program wrote was collected before
  the stage was recorded, so skipping the whole link is exact, and it holds
  when the set-aside is on another volume (where a file's inode identity
  would change on the move). The ruling's "e.g. record the put-back names"
  is met by the stage rather than a list.
- **Only through `WineSession`.** A caller that uses `WineLink.remove()`
  directly, with no session record, gets no crash safety: the probe's exact
  sequence ("remove, then collect from a fresh session whose record still
  says placed") can't be caught without the record. Through
  `WineSession.close` the record says `removing` before any put-back.
  **(Callum?)** if direct `WineLink` users need the same (an on-disk marker
  beside the set-aside would do it).
- **`update` and a failed save**: the change's error is thrown; when saving
  after a failed change also fails, one `WineError` joins both. Every step of
  `close` and `recover` saves with `try`, so a failed save stops the close at
  once (the record on disk is then the last one saved).
- **`close` splits the registry itself** (before, it only dropped the
  composition): with a prefix, `RegistryLayers.splitIntoFiles` on the
  prefix's files, the composition dropped only once that succeeds. With no
  prefix (`prefix: nil`), the composition is kept, silently, for the next
  launch's recovery; the drives are dropped as before.
- **`recover(prefix:wine:)` is new**: the same steps as `close` but the
  detach (split, collect, links, drives), leaving `attached` as the launch
  has just made it. It fails, after saving, naming what's left.
- **Refusing, not shutting down.** `close` and `recover` refuse at once
  while any of Wine's processes is in the process list, naming them; the
  caller shuts Wine down first (`WineServer.shutDown`), which ends by killing
  what's left. No wait inside `close`. A process killed but not yet reaped
  by its parent isn't listed (`proc_pidpath` fails for a zombie, checked:
  it returns 0 with `ESRCH`), so a killed child of the launcher doesn't
  hold a close up.
- **A split that keeps failing** (a `.reg` file missing for good) keeps the
  composition, and so fails every later recovery too; what a launch does
  then (carry on without the layers' changes, or stop) is the launcher's,
  M6g's. **(Callum?)**
- **Failures are collected and thrown at the end**, after the state is
  saved: a split, a collect, a link's removal or put-back, a drive, the
  detach ("can't tell"). A detach that answers false (still attached) is
  still the return value, not an error, as before.

### File-pattern and folder links (rulings 7, 8a)

- **Collecting matches without case too**: a file the program wrote under
  the build's case (`IJI.INI`) replaces the store's copy under the store's
  name (`iji.ini`), and the link is made under that name.
- **A folder a program put in place of a folder link is merged into the
  store**, item by item, each replacing the store's item of that name
  (matched without case); the store's items the program's folder lacks are
  kept, as a deletion can't be told from a folder written afresh. Then the
  link is made again (when collecting) or the build's folder is put back
  (when removing). **(Callum?)** the alternative is replacing the store's
  contents whole.

### Finding Wine's processes and its server (rulings 3, 8b)

- **A server** is a process run from this app's Wine whose first argument's
  last part is `wineserver`, or whose executable is named `wineserver`
  (Wine starts its server with `argv[0] = "wineserver"`; to be confirmed in
  M6e against real Wine, as Rosetta-translated programs' `proc_pidpath`
  is). No socket check under `/private/tmp/.wine-<uid>/`: one app has one
  prefix, so its Wine's server is the prefix's. **(Callum?)** if a build
  could ever run two prefixes from one tree's Wine, the socket check would
  be needed.
- **`WineProcesses.prefix` and `prefixParent` are kept** (unused for
  finding processes) so the public API doesn't change; `WineProcess.workingFolder`
  is now empty when it can't be read rather than the process left out.
- **"Not another app's Wine"** is the real path of the executable at or
  under the real path of this app's `SharedSupport/wine` (a sibling
  `wine2`, another app's `wine`, a copy elsewhere are each left out; tested).
- **The fake server in tests** is a daemonized helper copy named
  `wineserver`; the fake `wineserver -k` kills it with `SIGKILL`, as the
  daemon started from the test ignored `SIGTERM`.

### Detaching (ruling 5)

- **`DiskImaging.detach(_:image:) throws -> Bool`** is the requirement;
  `detach(_:) -> Bool` stays as an extension (false when it can't tell).
  `isAttached(at:)` answers true when it can't tell.
- **Found by the image's path too**: this also finds the same image file
  attached anywhere else by anyone (an unpack of that very file). Each
  app's image has its own path, and the build's tree is a different path,
  so it's only the app's own; accepted.
- **`DiskImages.detach(device)` checks `hdiutil info` after each try that
  exits 0**, and goes on escalating while the device is listed or it can't
  tell; true only once it's gone. The unpacker's detach gains those
  `hdiutil info` calls.
- **`DiskImages.Tools`** (paths of `hdiutil` and `diskutil`) is a parameter
  of every `DiskImages` function that runs them, `.system` by default;
  `HDIUtilImaging` has a `package init(tools:)`. The fake pair is
  `FakeDiskTools` in `WrappaTestSupport`; `DiskImagesTests` now depends on
  `WrappaTestSupport`.

### The registry (rulings 2, 4)

- **A "composed root"** is one holding any owned value or key, or anything
  written, in the composition. A layer that composed nothing into a missing
  file doesn't refuse (else a layer over an empty `HKLM` would refuse
  forever). The check is `RegistryLayers.checkComposedFiles`, run by
  `splitIntoFiles`; the pure `split` is unchanged.
- **Lone surrogates** are held while read as the stand-ins U+10F800 to
  U+10FFFF (the end of Supplementary Private Use Area-B) and written back as
  the `\x` escape they were read from. A real character in that range would
  be written as a lone surrogate. **(Callum?)** accepted as never seen in a
  registry.

### API changes (for M6e)

- `WineSession.close(prefix:imaging:)` is now
  `close(prefix:imaging:wine:)` (a `WineProcesses`), refuses while Wine
  runs, and splits the registry; new `WineSession.recover(prefix:wine:)`.
- `WineLink.stage` (`WineLink.Stage`), `WineLink.removeLinks()`,
  `WineLink.putBack()`; `remove()` is the two.
- `DiskImaging`'s requirement `detach(_:image:) throws -> Bool` (the old
  `detach(_:)` is an extension method); `HDIUtilImaging.init(tools:)`
  (package).
- `WineProcesses.isServer(_:)`; `list()` no longer filters by working folder.
  `WineServer.isRunning()` keeps its signature and no longer runs
  `wineserver`.
- `RegistryLayers.checkComposedFiles(_:from:)`; `splitIntoFiles` now throws
  for a missing composed file.
- `DiskImages` (package only): `Tools`; `info`, `attachedDevices(of:)`,
  `attachedDevices(mountedAt:)` and `isAttached(device:)` now throw.

### The opt-in disk-image run (2026-12-11)

`WRAPPA_TEST_DISK_IMAGES=1 swift test --filter "DiskImageTests|DetachingTests"`: 5 tests passed in 18.7 s (pack, attach with a shadow, write, detach, re-attach, a busy detach, unpack). `hdiutil info` before and after list the same images (the Mac's own simulator and Metal images and two Docker installers), so nothing was left attached.

## Decided fixing loose threads (2026-12-11)

### Thread 4: the `known-when-reached` arms in Planning+Control and Planning+Values

1. **`Planning.known(_:schema:slot:at:)`'s `.reached` arm (Planning+Values) is reachable**, and
   rightly so: a kind's option on a declaration in a `LAUNCH` block reading a value known only
   when reached (`STATE renderer --one-of=${platform.arch} = …` in a launch) reaches it, as the
   plan records a kind as a schema. It now has a fixture
   (`lint/flow-error-launch-kind-option-known-when-reached`), and its message no longer says
   "a build's step", which was wrong there. types.md § "Kinds" says a kind's options are
   known when planned, even in a launch (clarified 2026-12-11), and cli.md's check id row
   names it.
2. **The IF and FOR arms (Planning+Control) were reachable only through a bug**: a block path
   scheme's download was planned (its steps, as a build's) even where the download is then
   refused. A one-program `LAUNCH tool://bin/game` through a block scheme planned the block
   with `scope.inLaunch` set, so an `IF ${platform.arch} == …` in the block gave a spurious
   "a build's IF is decided when planned" beside the real `wrong-kind`. Fixed in
   `Planning.resolve`: a block's download is planned only where it can be taken (a path read
   from, `use == .source`, in a build); elsewhere a handling with no steps is returned, which
   the callers refuse as before (a path in the app; a launch's code download or bind, which
   only a scheme's program makes). Fixture: `plan/scheme-plan-error-launch-program-block-scheme`
   (one problem, `wrong-kind`).
3. **With that fixed, the IF and FOR arms are `preconditionFailure`s**, each with a comment
   saying why: a build's IF/FOR (and an ON body's IF where the run order reaches what it
   hears) are planned in a build's scope, where `Scope` refuses every read known only when
   reached first. The full suite runs clean with them. (Callum?) A precondition crashes the
   process that plans (Second Chance, through the library) if the reasoning is ever wrong; the
   alternative was keeping the defensive report untested.

### Thread 5: the concurrent set-aside recovery test

4. **A test hook rather than more contenders**: `SetAsides.recover` takes
   `beforePuttingBack: () -> Void = {}`, called once a claimed record is known to have
   something to put back. The test (`launchesRecoveringAtOnceLoseNothing`) runs 4 threads a
   round, 10 rounds, holding each at the hook until all have got there or finished, then
   letting them on one at a time. With claims only one gets there; without, all do, and the
   second removes what the first put back. Proven: the pre-7239c8f recovery (with the hook at
   the same point) failed 10 runs out of 10, every round lost; restored, it passes in ~0.05 s.
   Threads, not `concurrentPerform`, so a held contender can't starve one not yet started.

### Thread 3: the unpacker of a nested or scheme-downloaded archive

5. **Named in `step-finished`, not `step-started`.** (Callum?) `step-started` comes before the
   step's work, and these archives exist only once the step has unpacked the outer one or
   run the scheme's download (whose steps are the step's own, with their own output events),
   so their unpacker can't be known then without moving step work ahead of the event. The
   spec said so already ("isn't named there"). `step-finished` now carries `handled-by` too:
   `step-started`'s names first, then those chosen as the step ran, de-duplicated; on every
   `step-finished` of a step that was run (ran, failed, cancelled, and the one emitted when
   choosing the first level before the step fails), never on a restored one. Additive within
   `wrappa-events/1` ("the list grows"). Collected through a task-local
   (`HandledAsItRan.names`) set around the step's task, so no signature changed.
6. **Only the case where the level is decided when built changes.** A nested archive whose
   name decides its unpacker when planned (`--unpack=Drift/inner.pak` with `--extension`) was
   already named in `step-started` (`unpacker-build-two-levels`); the new fixtures use a
   `--magic` unpacker so the level is chosen as the step runs.

### Thread 2: `--monitor-process` on steps a handler runs

7. **What was armed before**: a runner's `RUN` process in a build (fixture
   `runner-build-process-end-code`) and in a launch (code there, untested); a `START` a runner
   runs, in both. A code instruction's `--monitor-process` was armed in neither: the planner
   gave its execute step no signals in a build and no options in a launch (and the plan's
   execute-step JSON had nowhere to carry them). And no handler-run process ever wrote its
   `stdout`/`stderr`/`output` files, so a `LOG` on `${param.p.output}` never heard a line,
   though executable-handlers.md § "As a process" says the work's output is the process's.
8. **Fixed as the spec says, no deviation**: a code use's process step is armed like a runner's
   `RUN` process (the builder's `runCodeProcess`, the launcher's `runRunnerProcess` with no
   runner); every handler-run process (code, runner `RUN`, runner `START`) writes its output
   files, in the build under `work/handler-processes/`. In a launch, the process step carries
   `"options": [{"name": "monitor-process", "value": {"value": <signal>}}]`, now in
   planning.md's execute-step schema (clarified 2026-12-11).
9. (Callum?) A code signature may declare `--ready-when`, `--fail-when`, `--done-when` and
   `--timeout` too, but only `--monitor-process` makes the use a process; those others are
   still passed to the handler as options and not acted on by wrappa. Left as is.
10. Not investigated, seen in a log: in a launch, a runner `START` whose step gave no `stop`
    still logged "the command runner's stop failed" at `STOP` (a `stop` request with input
    null reached the rules handler). The plan and launcher code read as if it shouldn't;
    it's a warning only, and every fixture passes. Worth a look.

### Thread 1: a custom instruction's PARAM given a value known only when reached

11. **A new expression form, `{"given": <expression>, "schema": <kind>, "param": "<INSTR>
    <name>", "folder": "<folder>"}`** (folder only for a kind that holds a path), made where
    the use is planned (`params(of:given:folder:)`, the folder captured before the scope
    moves into the definition's file, so a module's instruction resolves from its caller's
    folder). `TaggedValues` (WrappaValues) works it out: evaluates, checks
    (`wrong-kind`, "PICK mode = \"gamma\": expected one of …"), resolves paths through a
    `PathResolver` hook the callers pass as `GivenPaths.full` (WrappaValues doesn't link
    WrappaCoreInstructions, and the boundary stays), then fills defaults. The launcher
    (`LaunchScope.evaluate`) and the builder (`ReachedValues`) both pass the hook. The
    launcher gains no parser or planner. Documented in planning.md's expression table and a
    paragraph after the `folder` one, and in types.md § "Text with a meaning" (clarified
    2026-12-11).
12. (Callum?) **It's checked where the body reads it, each time, not once at the use.** The
    planner splices a reached param's expression into each read in the body, so a param the
    body never reads is never checked, and one read twice is worked out twice. Doing it once
    at the use would need a launch node that declares the param's value (a hidden CONST) and
    reads of it, a bigger change to how expansion works in a launch. The same splicing
    means (already, before this change) a body that SETs a state its param's expression
    reads sees the param change between reads; worth deciding whether a param should be
    fixed where it's given, as the spec's "worked out there" suggests.

### Housekeeping

13. SwiftLint's length rules failed on thread 2's (and thread 4's) additions; split into
    `Planning+CodeProcess.swift`, `Builder+CodeProcess.swift`, the launch's process output
    files beside its other processes' (`LaunchSession+Processes.swift`), no behaviour change,
    in a commit of its own.

# M6e decisions

## Decided in M6e

### Found

- **`wineserver -k0` on real Wine (checked 2026-12-11, slot-3, the local
  macfixes-11.23 quick build, a WINEPREFIX of my own):** it does enter kill mode,
  sending signal 0. With no server: exit 1, no output, and no server is started
  (no socket, no process afterwards); `wineserver -k` with none is also exit 1.
  With a server running (`wineserver -p`): exit 0, no output, and the server is
  still there afterwards (same pid, socket kept); a second `-k0` again exit 0.
  So the reviewer's suspicion (that `-k0` acts like a plain `wineserver`) doesn't
  hold for this build; it's a valid liveness check. A process-list lookup works
  too; the readiness of a started server is the socket file either way.
- **Q13, entitlements (Callum?):** the local build's archive is signed ad hoc
  (flags 0x2, no hardened runtime) with no entitlements at all (checked bin/wine,
  bin/wineserver, lib/wine/x86_64-unix/{wine,ntdll.so}, lib/libMoltenVK.dylib).
  So the three entitlements wine.md lists are the ones the app is signed with
  (allow-unsigned-executable-memory, allow-dyld-environment-variables,
  disable-library-validation), from Second Chance's docs, not from the build.
  Shortfall: wrappa signs the tree's executables with the APP's entitlements, so
  every app re-signs Wine's ~960 MB, losing APFS sharing between apps' trees.
- **Q11, `--display-mode` at build (Callum?):** Second Chance's docs say it's
  set by `display_mode.exe`, a MinGW-built Windows program; there's no MinGW
  here, so it can't be built. The option is taken and checked at plan (sizes
  320-8192, depth 8/16/32) and in the step's key, and a build with it fails,
  saying it isn't built yet. No in-process helper invented.
- **Q10, the wait limit:** from Second Chance's docs (wrapp-build.md) and
  WineServer.swift: the step's `--timeout` else 5 minutes, a second counting as
  half while heavily loaded; past it, logged, Wine shut down, the step carries
  on.

### Decided while building it

- **The module's internal code instructions are visible to its importers
  (Callum?):** `WINE::PREFIX` is a block in wine.wrappfile (it registers an
  `ON BUILD END`, which a code instruction can't), so its work is done by
  `PREFIX-FORM`, `PREFIX-CREATE`, `PREFIX-PACK`, `PREFIX-UNPACK` and
  `PREFIX-DELETE`, registered at the module's top level. A Wrappfile could
  write `WINE::PREFIX-CREATE` itself; nothing marks them private, as the
  language has no private registration. A v1.x idea if it matters.
- **A plan's nodes from a module's own file keep its un-namespaced keywords**
  (`INSTALL`, `PREFIX-CREATE`; the user's `WINE::INSTALL` call to
  `ROSETTA::REQUIRE` shows as `WINE::ROSETTA::REQUIRE`), as the planner
  already did for any module; the fixtures expect that.
- **A core handler's refusal at plan is located at the outermost use** (the
  user's Wrappfile line, not the module's block line), and its describe context
  gets that `at`. A third party's handler is unchanged.
- **A module's handler names its module's stores by their short names,
  wherever it's used** (`store://gstreamer-build` from a user's RUN): the
  planner resolves an execute step's needs in the module's own scope. Recorded
  in executable-handlers.md (clarified 2026-12-11).
- **The kit's command-runner recorder now gives a runner's body the use's
  states and context** (it gave none), a bug fix the runner needed to see
  `wine.version`.
- **`START` by the wine runner is for `wineserver` alone**; any other Wine
  program started fails the plan, as only the server has a known ready signal
  (its socket) and stop (`wineserver -k`).
- **The runner refuses in a launch** for now (M6f's).
- **A started server is stopped by the runner's `stop` running `wineserver -k`
  unsandboxed (Callum?)**, as `stop` has no step to sandbox it in; the server
  is found from the pid's executable, or for a script (the fake) its argument.
- **Wine's desktop before a program is `wine wineboot`** (starts the
  explorer/desktop without re-initialising), skipped beside a started server.
- **`WINE::INSTALL`'s `APP --entitlement`s set the app's entitlements, not a
  plan step:** wine.md lists the APP among its steps, but APP is not a step in
  wrappa's plans; the fixtures check `app.entitlements`.
- **Two forms on one `WINE::PREFIX` is a plan error, not a lint error:** the
  forms reach the module only through the block's PARAMs, which lint can't
  read; the fixture moved from lint/ to plan/.
- **States are set only when planned:** the kit refuses a set when built, so
  every wine handler sets through `setWhenPlanned`.
- **`--unpack` registers its own `ON BUILD END` pack**, as a build FROM an
  older app runs none of that app's ON BUILD ENDs (wine.md: "so the end packs
  it again").
- **Test versions have no stage:** `WRAPPA_TEST_WINE_VERSIONS` adds to the
  table `WINE::INSTALL --version` reads, but stages are the module file's,
  fixed; the fake-Wine fixtures install in their own stage instead of
  `FROM wine::fake-…`.
- **A folder standing in for the disk image (`WRAPPA_TEST_WINE_IMAGES=folder`)
  can't pass `codesign --verify --strict`**: its blocked letters are links to
  a name nothing has, which strict verification rejects. In a real app they're
  inside the disk image, a plain file to codesign. The create-and-pack fixture
  no longer checks codesign.
- **A Wine program's failure ends with the last lines it wrote**, as its
  output otherwise goes nowhere at build.

### Found in the slot (real Wine, slot-3)

- **msync needs Mach names starting `wine-`** (`wine-<hash>-msync`), which the
  spike's rules (`/tmp/.wine-<uid>/` only) refused: `wineboot` exited 1 with
  `bootstrap_register2 failed with 1100`. Added to Wine's server rules and
  wine.md.
- **The window-server rules, narrowed (Callum?):** `iokit-open` held to the
  graphics/window-server user clients and `ipc-posix-shm` to `wine…`/`/wine…`
  and three macOS names: with them, `wineboot` with the Mac driver finishes
  and Notepad shows its window, takes typing and quits, in the step's sandbox.
  `mach-lookup` couldn't be narrowed: a list of ~45 AppKit services let
  `wineboot` finish but Notepad ran with no window (hung until killed). No
  installer was available, so the GUI check was Wine's own Notepad. A real
  installer using Direct3D may need more iokit classes.
- Sandbox reports (`(with report)`) weren't readable from `log show` here, so
  narrowing was by trial.
- **The real-Wine tests use folder images**, not hdiutil, as this Mac's disk
  image service is known to stall (see unpack-dmg); packing with hdiutil was
  not exercised with real Wine.
- **The CLI ships wine now** (`shippedCoreModules = [Rosetta, Wine]`), so its
  "core module this wrappa doesn't have" test names `steam` instead of `wine`.
  `wrappa module wine audit|shadows` answer "the module has no tool audit":
  the tools aren't built in M6e.

## Decided in M6e's review (2026-12-12)

### Running programs

- **A RUN run as a process (`--monitor-process`, `--fail-when`, `--done-when`)**: START
  is decided by `process["started-by"] == "START"`. A RUN-as-process takes the ordinary
  path (desktop, program, no-display retry, leftover wait, shutdown), its one step marked
  as the process by the kit (the recorder marks it from `process`). The process is the
  program's **first** run (`started` is sent once, with `bin/wine`'s path and pid); a
  "no display" retry is part of the step, not a second process, as `started` can only
  name one program. wine.md says so (clarified 2026-12-12).
- **The process's program is held at its start until `started` is answered**: wrappa
  refuses `started` for a pid that has already ended (the fake's quick program raced it
  under load in the full run). The runner starts `/bin/sh -c 'wait for a file; exec
  "$0" "$@"' <wine> <args>`, tells wrappa the pid, then writes the file
  (`<prefix>/.wrappa-go-<uuid>`, removed after), so the pid is the program by `exec`.
  A protocol-level answer (wrappa accepting a pid of its container that has already
  exited) would be cleaner for every runner (Callum?).
- **`--timeout` and the leftover wait (Callum?)**: wired as a protocol property, not a
  core-only side channel: a command runner's `execute` at build is sent `time-left`
  (seconds the step's `--timeout` leaves, as the request is sent) when its RUN has a
  `--timeout`; none otherwise, nor for a START or a launch. The kit exposes it as a new
  public `CommandUse.timeLeft: TimeInterval?`. The builder carries the deadline in a task
  local (`Builder.deadline`) set by `within`. The wine runner's wait is its own limit
  (5 min, a loaded second counting half) and stops at the deadline; it doesn't stop
  early to leave time for shutting Wine down, so running out of `--timeout` during the
  wait fails the step as a timeout, which is the ruling. Documented in
  extension-protocol.md (actions table + "Running a command") and wine.md.
- **`WRAPPA_TEST_WINE_WAIT=<seconds>`**, a new debug-only test hook for the leftover
  wait's limit, so a fixture reaches it in a second (implementation-notes.md § "Testing
  core modules").
- **Beside a started server, only the RUN's programs are ended**: the non-system
  programs that weren't alive before the program started (by pid), on reaching the limit
  and on a second "no display". Before, every non-system program was killed.
- **A second "no display" doesn't wait for leftovers**: what's left is ended at once
  (Wine shut down alone, or the RUN's programs beside a server), then the step fails.
- **`WINE::PREFIX --create`'s `wineboot --init` runs through the runner's `runProgram`**
  with no desktop first (it's what makes one), the no-display retry, the leftover wait
  (its own 5-minute limit; `--create` has no `--timeout`), and Wine shut down after and
  when it throws (not once cancelled: then nothing more is started). Its failure still
  reads "wine wineboot --init exited N: the prefix wasn't made" with 20 lines.
- **A Wine RUN or START needs `prefix == created`**, `prefix-not-created` otherwise: it
  says "add WINE::PREFIX --create" for `none`, or names where it was packed. This covers
  `RUN wineserver …` too, as every runner command runs in the prefix.

### Cancellation

- **WineKit's `RunningWineProgram.wait(until:)` ends the program when its task is
  cancelled** and returns (Callum?): a behaviour change of a public WineKit API, which a
  caller's own launcher also gets. `end()` now waits with a pause that ignores
  cancellation, so it neither spins nor skips its `SIGKILL`. `WineServer`'s wait loops
  stop when cancelled. `WineAtBuild.run` throws `CancellationError` after a cancelled
  wait, so `runProgram`/`PrefixCreate` go no further; on cancellation, Wine isn't shut
  down by the runner (that would start programs): the step's session ends what's left.
- **`CoreHandlerSession.spawn` refuses once the session has ended**, now atomically: the
  check is made again as the program is recorded, and one that started in the race is
  killed and refused.

### The server

- **`--foreground` is prepended** to `START wineserver`'s arguments unless they hold
  `--foreground`, `-f`, or `f` in a run of short options before one that takes a value
  (`k`, `p`, `d`).
- **`stop` and a pid that isn't the server**: if the pid is gone (`ESRCH`), the stop
  succeeds; if it's alive but no longer Wine's `bin/wineserver` (by its executable, or a
  script's argument), the stop fails without signalling it, so wrappa ends its own process
  by the identity it tracks. The wait after `-k` is "until the pid is no longer that
  wineserver", not `kill(pid, 0)`. The old `SIGTERM` fallback is gone.
- **8b, `stop` begins at `wineserver -k`**: the code ran the grace period (`wineserver
  -w`, up to 5 s) first. I followed the spec, and I think the spec is right: a
  `--persistent` server never ends by itself, and the session's programs are the
  server's, so the grace only delayed `-k`. `WineServer.shutDown(fromKill:)` is the new
  parameter.
- **msync's `wine-` Mach rule only with `msync`**: `WineAtBuild.rules(for:)` takes the
  version's features (every version in versions.json has `msync` today).

### Windows paths

- **Once packed, a path is refused when it resolves into the prefix's folder (Callum?)**,
  not only for the letter C: a drive whose folder is in the prefix (`WINE::DRIVE d
  "C:\discs\disc-1"`) is refused too, as it's a path into the packed prefix; a drive whose
  folder is elsewhere in the app resolves as ever. The ruling said "only for the letter
  c"; this is that plus the in-prefix drive, which the spec's "a path into C:\" covers.
- **The build's end is recorded by `PREFIX-PACK --at-build-end`**, which the module's
  two `ON BUILD END`s give; `packed-at` is then "the build's end". The option is visible
  to importers as the other `PREFIX-*` are (part of the logged design question).

### Tests

- **The fake Wine gained `*nodisplay.exe`, `*runs.exe <name> …` and `*spawns.exe <name> …`**;
  the last two run `SharedSupport/wine/lib/fake/<name>`, a copy of the test helper a case
  `ADD`s from `$HELPER`, so the runner's process list finds it as one of Wine's
  programs (run from Wine's folder, named by its first argument). The archive was rebuilt
  (sha256 28ffedeb…) and every case updated.
- New fixtures: plan `wine-plan-runner-run-as-process`, `wine-plan-error-run-without-prefix`,
  `-start-without-prefix`, `-run-after-pack`, `-run-after-delete`, `-drive-after-pack`;
  build `wine-build-fake-run-monitor-process`, `-run-fail-when`, `-no-display-twice`,
  `-leftover-wait`, `-belongs-to`, `-server-foreground`, `-timeout`;
  `wine-plan-error-launch-path-packed` now needs "the build's end". Unit tests:
  `WineHandlersTests` (foreground, msync rule, packed paths, stop refusing a foreign
  pid), `CoreHandlerSessionTests.anEndedSessionStartsNoProgram`,
  `WineProgramRunnerTests.aCancelledWaitEndsItsProgram`.
- **`RealWineTests`** now also checks the profile is `wrappa` (none under
  `NSUserName()`), no link in the packed prefix leads out of it (blocked letters aside),
  `Hostname`/`NV Hostname` and the Mac's short host name are gone from the packed
  `system.reg`, and `wine cmd /c echo …`'s output reaches the build's output events.
- **Packing missed the host name under `ControlSet001`** (found running `RealWineTests` in
  a Screen Slots slot): Wine's `system.reg` keeps `HKLM\System\CurrentControlSet\…` as
  `HKLM\System\ControlSet001\…`, so the per-session list (written as `CurrentControlSet`)
  matched nothing there, and `Hostname`, `ComputerName` and the display/device keys were
  packed. `PerSessionKeys` now matches `CurrentControlSet` as `ControlSet001` (matching
  only; registry layers' own key names are unchanged). Fixture
  `pack-registry-current-control-set-is-control-set-001`; wine.md § "Per-session and
  per-Mac keys" clarified 2026-12-12. A fix to M6d's packing. Only `ControlSet001` is
  mapped, not whatever `HKLM\System\Select\Current` names, as Wine always uses 001.
  (Callum?)

## Decided in M6f

### Protocol
- **A declared download may carry headers** (built in a worktree of its own, merged): `{"path", "checksum"?, "headers"?}`, http/https only, sent only to the URL's own origin (dropped on a redirect to another), never to mirrors, not in the step's key, visible in the plan (so in launch.json) — fine for an anonymous `Bearer QQ==`, not for secrets (Callum?).
- **A describe's `warnings` in `plan`** become the plan's `warnings` (`handler-warning`), for any handler; the kit gives a core module `CorePlanContext.warn(_:)` (package). Needed for Q22's warning. extension-protocol.md clarified.

### Signals (Q19)
- **`WINE::CPU-IDLE` takes its duration as an argument, not `--for`** (Callum?): a registered watcher's signature gives no options (extension-points.md § "REGISTER WATCHABLE"), so Q19's `--for=<duration>` would be `unknown-option`. instructions.md's busy-signal example and syntax.md's `ON WINE::CPU-IDLE process` changed to match.
- **CPU-IDLE must be armed with a process** (Callum?): a watch has no tree (its context is used-in/stage/folder), so Wine's processes are found from the process's program (its path, `…/SharedSupport/wine/bin/wine`). Armed with none, the watch fails what armed it.

### Spec choices
- **Winetricks' pinned script is Sikarugir's macOS fork as Second Chance uses it (WINETRICKS_VERSION=20260125-next, sha256 24d4ce89…) (Callum?)**: wine.md said "a tagged release"; there was no network to fetch and hash one, so the pin is the bytes Second Chance ships, at a URL on the fork's branch. Callum: give it a commit or tag URL (the checksum stays).
- **DXMT/DXVK layout assumed (Callum?)**: DXMT's archive's one top folder becomes SharedSupport/dxmt; DXVK's x64/d3d11.dll and x64/d3d10core.dll. Not checked against the real archives (no network); Second Chance's functions weren't read beyond their URLs.
- **DXMT and DXVK URLs/SHA-256s** came from Second Chance's `Modules/wine/functions/dxmt` and `dxvk` (Wrappfile data; module.yaml doesn't hold them, only cabextract's).
- **BUILTIN-DIRECT3D is `builtin,native`** for d3d8, d3d9, d3d10core, d3d11, dxgi, through five EDIT --registry lines.

### Drives, links and layers
- **WINE::DRIVE with a store as its folder fails the plan at build, cache and session stores included (Callum?)**: wine.md said a *kept* store fails; a build's drive is kept in the prefix and packed, and a store's folder isn't at a fixed relative place from the tree at build, so any `store://` is a launch's.
- **WINE::DRIVE needs nothing of Wine's alive (`wine-alive`)**, as wine::drive does, since it writes the registry; `--label`/`--serial` on a Mac path fail naming the option.
- **A drive at a path of the Mac's is linked per session at build too, reaching only what the step's sandbox lets Wine read (Callum?)**: so one the build may not read is empty while Wine runs; it's recorded in a new module state `mac-drives`, which packing writes into the record.
- **A build session's Mac-drive links are made directly by the module, not as WineSession drives**: WineSession.close would remove the drive's registry type, which at build is the prefix's for good.
- **wine::link at build sets its target aside with WineLink's own set-aside**, into `SharedSupport/.wine-mounts/<id>/` (not wrappa's `set-aside`), so a file-pattern target is set aside the same way; `replaces-target` stays false. Its writes is that folder.
- **wine::drive's and wine::registry's `writes` exclude the registry's `.reg` files** (and wine::registry's is `.wine-layers/<id>` rather than the shared record), so two of them on one step don't collide (`mounts-collide`). wine.md fixed to say so.
- **A build's wine::registry layer is cleared from the tree when removed**: split into its file, then what it owns removed from the prefix's registry, so the app never holds a sign-in. WineKit gained `RegistryLayers.clear(_:in:)` (public).
- **The editor's regedit file is named by the first 16 hex digits of the SHA-256 of its options as written**, and the regedit-or-not decision is carried from the plan to the build (a build's context has no `alive`).

### Winetricks
- **A download winetricks asks for that's refused or fails fails the step** (as the protocol says for any unlisted download), after the stand-in curl exits 22; wine.md said only that curl exits 22. A URL is allowed by its SHA-256 on its line in the script, or `--allow-net-req`.
- **The stand-ins talk to the handler through request and status files in `SharedSupport/.wine-winetricks/requests`**, polled by the handler, as the stand-ins run in the step's sandbox with no other way back.
- **cabextract is unpacked with macOS's `/usr/bin/tar`** by the handler (in-process code, as `hdiutil` is run by DiskImages), since a fetch mount can't carry headers.
- **`--script` without `--checksum` (or the reverse) fails the plan.**

### Kit and planner fixes found by the fixtures
- **An editor's and a mount type's describe body is now told the states, the request's context and the environment**, as an instruction's and a runner's were (they got none, so `requireInstalled` failed).
- **A mount type's repeating setting**: the kit's signature no longer marks it `wrappa:repeat` (which the planner refused for settings: an array setting is a list however often it's given), and a list given is filled item by item.
- **A module's handler's needs find a store the module doesn't have where the use is** (an importer's `source=store://saves`), the module's own names first. executable-handlers.md clarified.

## Decided in M6f's review (2026-12-12)

### Mount types' removal (finding 1)

- **A `MOUNT`'s removal is described again where it's removed, as a check (Callum?)**: at its
  `UNMOUNT`, or at its stage's end for one still in place, wrappa sends the type's `describe`
  once more with `"part": "remove"` and the context there (states; `alive` without the mount
  itself; at a stage's end only what's older than the mount, as what's in place is removed
  newest first). The kit runs only the type's `remove` body and answers `place: []`. An error
  fails the plan at the `UNMOUNT` (or at the `MOUNT`, at a stage's end). The remove steps that
  *run* are still the first describe's: replacing them would mean the `UNMOUNT` carrying its
  own `handled-by` through the plan, the builder and the launcher, and rewriting the `MOUNT`
  step's key after later steps were keyed. The ruling said "described with the context"; this
  is described-and-checked, and extension-protocol.md says a type's remove steps shouldn't
  depend on the context.
- **A `RUN --mount`'s removal isn't asked again**: it's removed in its own step, beside what
  was alive as it was placed, so its one describe is its removal's.
- **Not in `lint`, not in a launch**: a launch's context has no `alive`; a launch's type checks
  at its remove step (as wine.md already said: "failing the step at launch").
- `wine::registry` and `wine::drive` call `refuseAlive` in `remove` too (it only acts in `plan`).

### Drives (finding 2)

- **A `wine::drive` mount on a letter in `drives` or `mac-drives` fails the plan** (`refused`),
  `c` and `z` already did (`d`–`y` only).
- **A `path=` mount sets aside the label/serial files it's about to write**, into
  `SharedSupport/.wine-drives/<letter>/lent-labels`, removes its own on removal and puts back
  the folder's own. Only the files of the options given (`label` → `.windows-label`, `serial`
  → `.windows-serial`). Its `writes` now include `.wine-drives/<letter>` for `path` too, as the
  spec already said.
- **Removing any drive blocks its letter again (Callum?)**: found while fixing
  `BuildSession.open`: every letter but C: is a link to `blocked` after `WINE::PREFIX --create`,
  and removing a drive (a `wine::drive` mount, a build session's Mac drive, `WineDrive.remove`
  at launch too) left the letter with no link at all, so Wine could map it. `WineDrive.remove`
  now re-links it to `blocked` (`WineDrive.block`). Three fixtures expected the letter absent;
  they now expect `blocked`.
- **`BuildSession.open` replaces only the letter's `blocked` link or a link to the drive's own
  path** (a crash's leftover); anything else at the letter fails the session's open, naming it.

### Windows paths (finding 3)

- **One reader, `WineKit.WindowsPath.read`**: `.` and `..` worked out, `\` and `/` both
  separators, and a `..` above the drive's root refused (`WineError`). Used by `WineScheme.inTree`
  (so `wine://` paths and `WINE::DXVK --into`), `WINE::DRIVE`'s folder, and
  `WineCommand.macPath` (so `wine::link`'s target via `WineLink(windowsTarget:)`, and a Windows
  program a runner runs). `macPath` and `WineLink.init(windowsTarget:)` now throw.
- **Refused above the drive's root, not merely outside the prefix**: on C:, climbing above
  `drive_c` would still be in the prefix (`C:\..\dosdevices`), but no Windows path means that,
  and Windows itself treats `C:\..` as `C:\`. Simpler and stricter.
- `wine::link`'s target is checked at plan (known when planned at build), and again when
  placed.
- `WineLink.sessionTemp` builds its two fixed targets as Mac paths directly (no throwing).

### Links (finding 4)

- **`WineLink.collects` (`Bool?`, nil = true)**: false for a folder in the app; `collectNewFiles`
  does nothing then, so `remove()` never moves a program's files into the app's folder.
- **Read-only isn't enforced (Callum?)**: a step's sandbox writes its whole tree, and the
  protocol has no deny-write need for a mount type to add. wine.md § "Links" now says what's
  true: the link itself never writes into the app's folder (nothing collected), but a program
  writing through a folder link writes the linked folder, which at build is in the tree.
  Enforcing it would need a new need (`deny-write`?) in the protocol and the runner's sandbox.

### The build session (finding 5)

- **`startServer` closes the session once the server's program has exited** (by its stop or by
  itself); closing waits for Wine's processes to go. A close that fails there is logged, not
  thrown, so a `STOP` racing it doesn't fail the server's work; the stop's own close follows.
- **`BuildSession.close` is idempotent and serialized**: an `flock` on the session folder's
  descriptor; a close that finds the folder gone does nothing.
- **`stop()` for a pid that's gone closes the session** when the server's start is known in
  this process (`WineRunner.serverSessions`, pid → installation, kept while `startServer`
  runs). Core handlers run in-process, so that's always, today; an out-of-process stop knows
  no tree (the protocol's `stop` has `input` and `pid` only), and the start's own close covers
  it.
- **`runner.start` throwing closes the session it opened.**
- **The fake `wineserver` exits by itself after `.fake-server-lifetime` seconds** when the
  prefix holds that file. The fake archive was rebuilt (sha256 108661dc…), and every case's
  pin updated.
- `BuildSession.close`'s wait is a `while` with a counter (finding 8b).

### The editor (findings 6, 7)

- **Through regedit only when the target is the module's prefix** (`SharedSupport/wine-prefix`,
  `./` and a trailing `/` allowed) and a Wine process is alive; another target is written
  directly.
- **The regedit file is `Windows Registry Editor Version 5.00`, UTF-16LE with its BOM, CRLF**
  (WineKit's `RegistryFile.data` for `.regedit5`, which already existed). Imported entries keep
  their data types; `hex(2)`/`hex(7)` are re-encoded as UTF-16 by the writer.
- The fake `wine regedit /S` appends the file (iconv'd to UTF-8, `\r` dropped) to
  `SharedSupport/regedit.log`, so the beside-server case checks the files' contents and order.

### Minor (finding 8)

- **CPU-IDLE counts CPU time per pid** (`WineProcesses.cpuTimes()`, `WineProcesses.used(from:to:)`):
  a process still there, what it used since; one new, all it used; one gone, nothing.
- **The stand-in curl's checksum lookup matches the URL as a whole word** on a line (split at
  spaces, tabs and quotes), then the first 64-hex word after it.

### Tests (finding 9)

- `wine-build-fake-registry-layer`: the program (`check sed:user.reg:…`) changes `Token` and
  deletes `Gone` under the layer's key; the store's `.reg` is checked for `"Token"="refreshed"`,
  `"Gone"=-` and no `secret`, and the packed `user.reg` for no `Fixture`.
- New `wine-build-fake-registry-layers-stacked`: a second layer owning a key inside the first's;
  the second's values win when composed, and the change goes to the second's file alone.
- `wine-build-fake-editor-beside-server`: two `EDIT`s (one with a set and a key removal, `Café`
  in it); `regedit.log` checked in full, in order.
- A `check` script's new `sed:<file>:<script>` action is per case (two cases have it).

### Real Wine

- `RealWineTests.theEditorsValuesAreReadBackByWine` now also edits `Wide=written-Café-東京`
  beside the server and expects `reg query` to print it. **Not run in this review** (optional;
  the repo's screen-slots.yaml sends only the GUI check, so a run needs Xcode's toolchain and
  the worktree set up in a slot). The UTF-16 regedit file is checked byte by byte by
  `WineExtrasHandlersTests.theFileForRegeditIsUTF16WithItsByteOrderMark`. (Callum?) run it
  once in a slot.

# M6g decisions

## Decided in M6g

### The spec pass (Q11, Q16, Q20)

- **Q11, the runner's launch options**, written from Second Chance's docs
  (wrappfile.md § "The launch, volumes and app", wine-in-process-helpers.md):
  - built: `--clean-exit-log`/`--clean-exit-line` (together; a non-zero exit is
    clean if the log, a Windows path in the attached image, was written since
    the program started and has a line holding the text), `--clear` (`;`-split
    Windows paths on C:, no `.`/`..`, not `C:\`; removed before the program).
  - checked, recorded, do nothing, the plan warns (`handler-warning`), as each
    arms one of Second Chance's in-process helpers: `--window` (native
    fullscreen), `--mouse` (`grab-early`: cursor lock; `free`: an EDIT of
    cnc-ddraw's `ddraw.ini`, whose place SC's docs don't give), `--quit-key`,
    `--quit-confirm-key` (the quit watch presses keys in-process),
    `--fullscreen-setting` (only the native fullscreen helper sees the
    choice). **(Callum?)** each of these.
  - `--graphics`: checked (`direct-draw`, `direct-3d`), changes nothing, no
    warning (it's a fact about the program). **(Callum?)** SC also has
    `unknown`; wine.md lists two, kept to two.
  - `--display-mode` at launch: as at build, fails the step when run
    (no display_mode.exe).
  - Any option on `START wineserver` fails the plan; a launch option on a
    build's RUN fails the plan naming it as a launch's.
  - `--quit-key`'s key notation isn't checked (SC's KeySequence would be
    invention without the helper). **(Callum?)**

### Implementation

- **Drive letters `a` and `b` at launch.** wine.md said `d`–`y` at launch, but
  its own example (`WINE::DRIVE a store://saves …`) and Webmaster use `A:`. A
  launch's `WINE::DRIVE` and `wine::drive` mount take `a`, `b` and `d`–`y`
  (a build still `d`–`y`). Doc clarified (2026-12-12). **(Callum?)**
- **A launch's drive over the image's drive puts it back.** `WineDrive` gained
  `replaced`/`replacedCDROM`; removal restores the image's link and CD-ROM type
  rather than blocking the letter.
- **One combined warning** for the helper options (`--window, --mouse,
  --quit-key, --quit-confirm-key and --fullscreen-setting do nothing`), as the
  planner shows one `handler-warning` per check per line.
- **Runner `describe` warnings**: the kit's command-runner server now passes
  `warnings` through, and the planner shows them as `handler-warning`; specced
  in extension-protocol.md (clarified 2026-12-12). Third parties get it too.
- **Module states for a runner's/mount type's describe at launch**: a module's
  own registration is given the module's states at launch (as its
  instruction's is), so `wine` at launch knows the prefix was made.
- **`atLaunchEnd(key, body)`**, a package-only core hook (`CoreLaunchHooks`):
  the wine session registered once per key, closed after the launch's
  processes are stopped and mounts removed, newest first.
- **A core module's programs are its step's roots at launch**
  (`CoreProgramRoots`). Found while fixing `START wineserver` at launch: macOS
  27 returns no environment in `KERN_PROCARGS2` for platform binaries
  (`/bin/sh`, `/bin/sleep`), even the account's own, so `WRAPPA_LAUNCH` can't
  find a script's process. Real Wine isn't a platform binary, so it was only
  the fake, but any core-module program that's a script would hit it.
  **(Callum?)** — this also means a `RUN` step's `/bin/sh` daemons are found
  only by session/parent, not marker, on this macOS (pre-existing; not changed).
- **`WrappaWineHandlers` depends on `WrappaRosettaHandlers`** to require Rosetta
  when the session opens, rather than duplicating the check; wine's
  `revision-sources` now lists `WrappaRosettaHandlers` and `RosettaKit`.
  **(Callum?)**
- **The tools compute store paths directly** (`~/Library/Application
  Support/<id>/stores/cafe.cals.wrappa.wine.prefix-data`), from `HOME`, not
  through wrappa's store machinery, since a tool runs outside any build or
  launch. Store key is the store's shared-by-app default.
- **Audit with no record** says the app "hasn't been opened" (the spec's
  wording), as does one whose shadow isn't there.
- **The leftover wait at launch is unlimited** (a game's own helpers may outlive
  its first program for as long as the person plays); the build's 5 minutes
  stays a build's.
- **Fixture placeholders**: STORE in launch fixtures given `--key=` so the
  store's folder name is checked exactly.
- **A top-level LAUNCH block lost the top level's names** (found by the new real-Wine
  launch test): with no stages, the launch was planned with `scope.names` after the
  build-end blocks, which left the wine module's file's names in scope, so
  `type=wine::link` wasn't found. Fixed to take the top level's names at its end; new
  plan fixture `wine-plan-launch-top-level-mount`. Pre-existing bug, not wine-specific.
- **`theEditorsValuesAreReadBackByWine` failed on real Wine** (first run of M6f's
  `Café-東京` check): the value was stored right, but `reg query` prints in the console's
  code page (`written-Caf\xe9-??`). The test now reads the `Wide` line from the user.reg
  Wine saved (its `\x` escapes) instead. **(Callum?)** whether a Wine program's output
  should be decoded from the console code page rather than UTF-8 in step logs.

- **Signing removes Finder information and resource forks first (clarified docs/cli.md § "Signing")**: a real `wine-prefix.dmg` made by `hdiutil` carries `com.apple.FinderInfo`, and codesign then fails sealing the bundle ("resource fork, Finder information, or similar detritus not allowed"; when signing the launcher it printed only "replacing existing signature" and exit 1). It's why real-image app builds in the slot failed most times. Signing now removes `com.apple.FinderInfo` and `com.apple.ResourceFork` from everything in the app before signing, for any file a step leaves with them, not only Wine's image. (Callum?) The alternative was to strip it only from the prefix image when packing.

### Hand checks (slot-1, 2026-12-12, real Wine 11.23 macfixes, notepad, real disk image)

The slot's Mac was under memory pressure throughout (macOS's "run out of application memory" dialog was up), so the timings are slow.

- **The loading window, then the real window in front**: failed at first. The loading window stayed up in front of Notepad. There were two causes, both fixed (commits a7c8ae2 and 18e4fc2):
  - a `RUN` run by a command runner never started the watch for the first window;
  - Wine's programs weren't the launch's to the window check. Wine overwrites its programs' environment, so `notepad.exe`'s `WRAPPA_LAUNCH` can't be read, and its parent is launchd. Only its session, `start.exe`'s, which a core module started, ties it to the launch.

  After the fixes, the loading window closed and Notepad came to the front, with "Wine" in the menu bar, about 25 s after opening.
- **The Dock icons**: two, as app-runtime.md § "The Dock" says. One is the launcher's ("Built", the generic icon) and one is Wine's.
- **Clicking the launcher's Dock icon** with Finder in front brought Notepad forward, with Wine frontmost.
- **⌘-Tab**: not done literally. Screen Slots' `key` lets go of ⌘ after each press, so the switcher can't be held open to pick the launcher, and System Events Apple events aren't authorised in the slot. Activating the launcher by an Apple event (`tell application id … to activate`) did bring Wine to the front, but `osascript` never returned (stopped after 2 min).
- **App Nap**: Activity Monitor's Energy tab showed "App Nap: No" for Built while it was in the background.
- **Quit from the Dock menu** (while Notepad was showing): the session closed and the launch ended 14 s later, with exit 0, nothing attached and no Wine left.
- **⌘Q while the loading window was up**: ended 13 s later, cleanly.
- **The quit Apple event from inside the slot** (`osascript … to quit`):
  - On a waiting second instance, it ended that instance at once, with exit 0.
  - On the running one, the session closed and the launch ended 8 s later, cleanly. `osascript` returned.
- **The loading window's Quit**: ended about 19 s later ("still running 10 s after the quit: killing what's left", as Wine's server took more than 10 s to go). Nothing was left.
- **A second open waits for the first** (`open -n`): it logged "waiting for the lock cafe.cals.wrappa.wine.prefix-data … held by app … (pid …)" and showed the loading window. Once Notepad was closed and the first launch ended, the second opened the session and showed Notepad. Closing the program's window ended the first launch with exit 0, and Wine's session closed.
- **Logout with the app open**: not a real test of wrappa's handling. Releasing with `log_out` runs Screen Slots' clean before logging out. The clean force-detached `wine-prefix.dmg` and killed wineserver and 8 Wine processes, so the launcher never saw a logout. Afterwards nothing was attached and no Wine process was left, but that's the clean's doing. (Callum?) A logout test needs a slot logged out without the clean, which Screen Slots doesn't offer.
- **"Not decided yet" items**:
  - Attaching with a shadow is part of the ~12 s from "opening Wine's session" to the window; it wasn't timed alone.
  - Wine's writes through links on the mounted image: the real-Wine launch test (`wine::link` into a store) passed.
  - The others (notarizing, quarantine, ownership on the volume, placeholder DLLs, disc labels, `USER`, `cabextract`) weren't checked in this slot.

## Decided in M6g's review (2026-12-12)

### Recovery against the killed session's own image (finding 1)

- **Recovery comes before the app's image is attached**: wine.md § "At launch"'s
  steps now read 2 (clear Wine's processes), 3 (recover on the killed session's own
  image and shadow, then detach), 4 (attach the app's image), 5 (place). The record's
  references to "step 4" became "step 3".
- **Always a separate attach for recovery**, even when the killed session's image and
  shadow are the app's current ones (the common case after a kill with no rebuild):
  attach the recorded pair, recover, detach, then attach the app's. One extra attach
  and detach, only after a killed launch, for one code path instead of two.
  **(Callum?)** if the extra few seconds after a kill matter, the same-image case could
  recover on the current attachment.
- **"The old image still exists"** means the file at the recorded image path is there
  *and* the prefix record beside it (`wine-prefix.json`) names the recorded shadow.
  An app rebuilt in place keeps the image's path, so the path alone can't tell; the
  shadow is named by the image's hash, so the record beside it can. No hashing of the
  image at launch.
- **`WineSession.State.leftOn`** (new): when a close detaches the image with links,
  drives or the registry's composition left undone, it records the attachment they
  belong to, so the next launch recovers against it rather than finding "no image
  recorded" and dropping. Cleared once nothing is left. A record with leftovers and
  neither `attached` nor `leftOn` (only from before this change) is dropped.
- **"Put back the set-asides" when dropping**: the set-asides are in the session's
  folder, outside the image, and their targets are in the old image, which is gone or
  can't be attached, so there's nowhere to put them back. They're removed instead (what
  they held was the old image's, and seeding copied anything the store lacked).
  **(Callum?)** the ruling said "put back"; the alternative is keeping them in a
  `dropped/` folder for a person to look through.

### A recovery that keeps failing (finding 3b)

- **Retried once in the same launch**, not across launches: two failed recoveries, then
  whatever the record still lists (links, drives, the registry composition) is dropped,
  logged ("its recovery failed twice"), its files left in the shadow and stores. This
  replaces the earlier registry-only drop. A failure because Wine is running is never
  dropped; it's thrown, as before.
- **Its links' set-asides are removed with the drop** too (as above). **(Callum?)**

### A failed open (finding 3a)

- On any failure from attaching on (attach, owner, `app` link, the session's links,
  drives, `identity.reg`, composing), `WineSession.close` is run (split, collect,
  remove links and drives, detach), then the `app` link and owner file removed; a
  failure of that close is logged, and its leftovers stay in the record (`leftOn`) for
  the next launch.
- A failure in recovery itself (before attaching) detaches the recovery's attachment,
  best effort, and rethrows.

### Holding and closing (findings 2, 4, 9)

- `WineLaunchSessions` got key-based core methods (`hold(_:key:opening:watcher:)`,
  `release(_:key:closing:)`, `close(key:closing:)`) so the bookkeeping is unit-tested
  without a step context.
- **A close under way is waited for** by a hold that arrives during it (a `closing`
  entry per key), so a hold never opens a session another task is still closing. Not
  in the ruling; it's the same race as finding 2, from the other side.
- **A failed close leaves the session closed** in the actor (finding 4); `closeAtEnd`
  no longer needs to clear it.

### `--clear` (finding 5)

- Built in WineKit as `WineCommand.clear(_:in:)`: the path is walked from the prefix's
  own `drive_c` (not through `dosdevices/c:`, which is itself a link), `lstat`ing each
  part, the last included. A link anywhere, the last part included (a `wine::link`'s
  target), fails the step. A part that's missing means nothing to clear.

### `shadows --remove` (finding 6)

- **Any attachment at the app's mount point refuses every removal**, not only the
  shadow of the image attached there: `DiskImaging` can't say which image or shadow a
  mount point has, and holding the lock means no launch is open, so the attachment is
  a killed launch's, gone at the app's next open and quit. **(Callum?)** the narrower
  alternative needs `hdiutil info`'s shadow path, which `DiskImaging` doesn't expose.
- **Plain `shadows` reads the session record with `WineSession.peek()`** (new): no
  lock, no folder made.

### `audit`

- **Sequential**: each attachment is read into memory (entries, with each file's
  SHA-256, and the registry's keys) before it's detached, so contents are compared by
  hash, not by reading both trees at once. Every file is hashed on both passes, which
  for a large prefix takes some seconds. **(Callum?)** if that's too slow, hash only
  files whose size and modification time match.
- **"Attached by a running launch"**: the lock already fails while a launch is open,
  so the check is for an attachment at the app's mount point (a killed launch's); it
  fails at once, saying so, before attaching anything.

### Test isolation (finding 7)

- `WineTree.home(_:)` takes `HOME` from the environment given (the launch's, or the
  tool's process's), refusing it missing or relative, never falling back to the
  account's home. The launcher's own `LaunchRoots.home` still falls back to the
  account's home; so a launch with no `HOME` fails its first Wine step rather than
  writing where the launch roots don't. **(Callum?)** whether the launcher should put
  its roots' `HOME` into the environment it gives core modules instead.
- `checkRealHome` checks `~/Library/Caches/wrappa/wine/<app id>` is absent after a
  fixture's run, rather than all of `~/Library/Caches/wrappa`, which exists on any Mac
  that has built anything (and other sessions' builds write to it); the app's own
  folder never exists before its fixture runs, so absence after is the before/after
  comparison.

### Drives (finding 8)

- `WineLaunchSession.place(_ drive:)` refuses a letter the session's record holds (the
  record's drives at a path of the Mac's, or another launch drive), failing the step;
  wine.md § "Drives" says so for `WINE::DRIVE` and the `wine::drive` mount at launch.

# M6h decisions

## Decided in M6h

- **(Callum?) `WineKit` takes no store lock, anywhere.** The caller holds
  `prefix-data`'s lock through `WrappaRuntime` and gives `WineKit` the store's
  folder. `WineAppPrefix` is now `init(app:prefixData:caches:)` (it used to
  find the store and take the lock itself). The module's tools
  (`wrappa module wine shadows`/`audit`) find the store and take its lock in
  the module (`WineTools.takeLock`), with the same brief non-blocking `flock`
  `WrappaRuntime` uses. I kept `WrappaRuntime` out of `WrappaWineHandlers` so
  the handlers still depend on the kit alone (the boundary test's rule).
  A package test now checks that `WineKit`, `RosettaKit` and `DiskImages`
  import nothing of wrappa's and no AppKit, and don't contain wrappa's store
  layout.
- **`WineKit` doesn't check Rosetta.** The caller does that through
  `RosettaKit` before opening a session. rosetta.md and wine.md now say so.
- **(Callum?) What the API looks like for running programs.** `WinePrograms`
  holds the session, the gstreamer folder, the environment passed on, the
  caller's variables, plugins, a runner and an output folder. It has
  `environment(accessory:)`, `start(_:options:accessory:) -> WineRun`,
  `startDesktop()`, `processes(named:)`, `waitForProcess(named:until:)`,
  `waitForPrograms(leftovers:until:)`, `prepare(_:)` and
  `shutDown(leftovers:)`. `WineRun` has `output: AsyncStream<String>`,
  `wait()`, `end()`, `quitCleanly(status:)` and `foundNoDisplay`. Second
  Chance would build on this.
- **Output is streamed by tailing a file.** The runner writes the program's
  output to a file, polled every 50 ms. This works with any
  `WineProgramRunner`, including the module's, and the file is removed when
  the `WineRun` goes away.
- **(Callum?) The caller's API doesn't retry when Wine finds no display.**
  The module's runner retries. `WineRun.foundNoDisplay` tells the caller, and
  the caller decides.
- **(Callum?) A program can be made an accessory in two ways.** One is per
  run: `start(..., accessory: true)` sets `WINEMAC_ACTIVATION_POLICY=accessory`
  for that program and what it starts. The other is per exe:
  `session.keepAsAccessories(["overlay.exe"])` writes Wine's AppDefaults
  `Mac Driver` `ActivationPolicy` into `user.reg`, which goes in the shadow.
  Both are refused without `activation-policy`, and the second also while
  Wine runs.
- **(Callum?) How migration works.** The record is migrated in memory when
  it's read (`PrefixRecord.read(from:migrations:)`, `migratedFrom`). The
  prefix is migrated once per shadow, after it's attached: a
  `.wine-prefix-format` marker in the prefix stops it being migrated twice,
  and `unpack` migrates then removes the marker. Format 1 has no migrations
  (`PrefixRecord.migrations` is empty). A format it can't migrate (0, or 2
  and up) is refused, naming both formats. `WineLaunchSession` gained a
  public `migrations` property so tests can inject steps.
- **The launch options are values.** `WineLaunchOptions` reads the runner's
  options from text with the module's messages. `inert` lists the options a
  plain `wine` command ignores, and the module warns about those from it.
  `--display-mode` is still refused by `prepare`, as the module refuses it.
- **A drive's launch form is a call.** `WineLaunchDrive` does what
  `WINE::DRIVE` does at launch: it checks the letter and serial, seeds a
  store's drive, and places and removes the drive. The module's
  `LaunchDrives` now parses the text and calls it.
- **Links and layers are calls.** `session.placeLink(from:to:fromStore:)`,
  `removeLink(at:)`, `addLayer(_:log:)` and `removeLayer(file:log:)`. A link
  that sets something aside now names it after a hash of the source path
  and the target, `link-<sha256 prefix>`. The module's mounts call these.
- **The module's build-and-launch `RUN` path wasn't moved into `WineKit`.**
  The module shares the environment, server, `prepare` and clean-exit logic
  with the caller's API, but still runs its own `RUN`s through the step, so
  the launch finds them as the step's processes.
- **The tools' wording changed slightly.** A `shadows --remove` on a
  `prefix-data` store that was never made now reports "no shadow" rather
  than a lock error.

## Decided in M6h's review (2026-12-12)

### Streaming a program's output (findings 1, 7, 8)

- `WineRun` moved to its own file (`Sources/WineKit/Session/WineRun.swift`). `output` is a
  computed property: the first access makes the stream and starts following; every later
  access returns the same stream (one reader). Asked for late, it gives the file from its
  start.
- The stream buffers `.bufferingNewest(WineRun.bufferedLines)` (4096). An internal `buffered`
  init parameter lets the test use 10.
- The following task holds the `WineRun`, so its `deinit` (which removes the file) can't run
  until reading has finished. A run let go by the caller keeps its file until the program
  has ended and the file has been read. **(Callum?)** A caller that drops a `WineRun` whose
  program never ends, having asked for `output`, keeps the run and its file until Wine is
  shut down.
- Following stops early when the reader goes (`yield` returns `.terminated`).
- When `bin/wine` exits, the loop already read the exit status before reading the file, so
  the last read drains everything written before the exit. That order is now commented and
  tested. Output a child writes after that isn't streamed, but it's still in the file
  `foundNoDisplay` reads.

### Drives (finding 2)

- `WineLaunchDrive.check()` refuses, for the folder and for the seed:
  - an `.image` path on another drive, or whose `..` climbs above `C:\` (read by
    `WindowsPath`). `.image` now takes either a path below `C:\` or the whole `C:\…`
    path;
  - a `.mac` path that isn't absolute;
  - an `.app` path whose `..` leaves the app, that's absolute, or that's `Contents/` itself
    (empty after `.`/`..` are worked out). `a/../b` is allowed.
- `place(in:)` calls `check()` again and uses the worked-out paths, so a caller that
  mutates the public vars after init is still checked.
- New `WindowsPath.isWritten(_:)` tells the form without reading it. The module's
  `LaunchDrive.folder` now only sorts the text into a form (Windows path, `store://`, other
  scheme refused, `/`, else app) and passes it raw. The refusals of a store with no name and
  of other schemes stay in the handler, as they're about the Wrappfile's text, not a folder
  the library takes.

### The doc example (finding 3)

- `wine::temp` and `wine::gstreamer` are made with `make()`, and the `saves` store is shown
  being found too. `holder: .app(prefixData.appID)`.

### Accessories (finding 4)

- `keepAsAccessories`' read, edit and write are inside `state.update { _ in … }`. The
  Wine-running check stays outside it, as `addLayer`'s does.

### Migration (finding 5)

- The marker is written after each step (`step.from + 1`).
- `PrefixMigration.migrate`, and `steps`, take an internal `to target:` (default
  `currentFormat`), so the test can run two fake steps 1 → 2 → 3.
- `.wine-prefix-format` is in `WineAudit.leftOut`.

### The tools' lock (finding 6)

- **(Callum?) `WrappaWineHandlers` now depends on `WrappaRuntime`.** This shares the
  implementation rather than copying it. `WrappaRuntime` is a public product with no
  dependencies, made for exactly this ("what a program running an app must do exactly as
  wrappa's builds do"), so the handlers still depend only on what a third party's program
  could. This reverses M6h's choice to keep it out. The boundary test now lists
  `WrappaRuntime` in the core-modules table's closure and checks `WrappaWineHandlers`'
  closure explicitly.
- **(Callum?) New public API: `StoreLock.tryTakeForAMoment(for:)`.** It tries once, follows
  stores.md's "to take it" (open with `O_CREAT`, mode 0644, through the link; device and
  inode check; `LOCK_EX | LOCK_NB`), and empties the holder rather than writing one. It
  makes nothing of the store: a missing link fails, and so does a link whose lock folder is
  gone. `swift-api.md` § "WrappaRuntime" documents it.
- `WineTools.location(appID:home:)` builds the store's `StoreLocation` through
  `WrappaRuntime` (a `package` init with `Roots(home:)`), so the tools no longer hand-write
  the store's path.
- **A store whose folder doesn't exist still takes no lock** (returns nil). There's nothing
  in it, so `shadows --remove` still says "no shadow" and `audit` says the app hasn't been
  opened (M6h's wording kept). Every other failure to open the lock fails the tool.

### The own-launcher test (finding 9)

- `BoundaryTests.theOwnLauncherTestUsesNothingOfWrappaLaunch`:
  - it finds no `import WrappaLaunch`;
  - none of WrappaLaunch's top-level type names (found by a regex over its sources) appears
    as a word in `OwnLauncherTests.swift`.
- `WinePrograms.shutDown(leftovers:periods:)` and `server(leftovers:periods:)` gained
  `periods: WineServer.Periods = WineServer.Periods()`, the spec's defaults. The test passes
  `grace: 120`, a longer grace period than the default, so that waiting for the named
  leftover would show.

### Design questions

- **(a)** The ruling's rule now lives in one place, `WineLaunchPlace.caches(environment:)`.
  - **(Callum?)** `WineLaunchPlace.init(appID:caches:)` now takes a non-optional URL.
  - **(Callum?)** A new `init(appID:environment:) throws` reads `HOME`.
  - `WineLaunchSession(app:caches:nil)` and `WineAppPrefix(caches:nil)` use the rule.
  - The module's `WineTree.home` keeps its own copy of the same rule, as it also finds the
    stores.
- **(b)** `placeLink(from:to:fromStore:)` has no default.
  - With `fromStore: true`, a source inside the app's bundle is refused. The check follows
    links and compares path components with the bundle's (`Contents/`'s parent).
- **(c)** The behaviour was already right; it's now documented in DocC (`WinePrograms.variables`,
  `WineEnvironment.make`) and wine.md, and tested.

### Follow-on

- Since the wine handlers now depend on `WrappaRuntime`, `Sources/WrappaRuntime` was added to
  `Modules/wine/module.json`'s `revision-sources`. The first full test run caught this. A
  change to `WrappaRuntime` now changes the wine module's revision.

## Decided in M6i

### The spec pass

- **wine.md § "A program's windows in the app's own" now has the host's
  behaviour**, copied from Second Chance's `docs/wine.md` § "A program's
  windows in the wrapp's own" (and its § "Metal views", § "The pointer",
  § "The close button", § "Host events hours old"), in subsections: The
  service, The host's windows, Fullscreen Spaces, The pointer, The close
  button, The Window menu, A display unplugged, Input methods, Metal views,
  Event times, What the host leaves to its caller.
- **(Callum?) What Second Chance's launch options and in-process helpers arm
  in its host isn't `WineHostKit`'s**: `--wine.window=fullscreen`
  (`startsFullScreen`), `--wine.resize=scale` (`scalesFixedSize`,
  `scaledOwner`, `toldMoves`), `--wine.focus=keep` (`keepsFocus`),
  `--wine.picture` (`scaledWindow`, `picturePart`, the 1.5 s `beingPlaced`),
  cnc-ddraw's `keepsPictureShape` (with `QUERY_RESIZE_SIZE`,
  `learnedMinimum`) and `holdsCoveringWindows`, `grabsPointerEarly`, the
  quit and close keys, puppet control (`WineHostPuppet`), and the notch
  strip (`WineHostDisplays.strip`, which exists because of the display below
  the notch helper). The module has no in-process helpers (Callum,
  2026-11-15), and the runner's matching options are inert, so these are
  listed as the caller's to build on `WineHostKit`, and recorded as a
  deviation row ("Proposed in M6i ... for Callum to confirm"). The protocol
  plumbing for `QUERY_RESIZE_SIZE` (the answers kept for the wait) is in and
  tested, so `keepsPictureShape` can be built on it.
- **(Callum?) The close button's default**: Second Chance's wrapp always sets
  `onCloseRequested` to its "Quit (the game)?" sheet. `WineHostKit` makes it
  the caller's (`onCloseRequested`), offers the same sheet as
  `askToQuit(_:name:)`, and with no handler closes the window at once (as
  Windows would). Recorded in the same deviation row.
- **(Callum?) A display unplugged, simplified**: Second Chance's kept Space
  shows "the part of the window the program's views take up"
  (`keptThroughDisplayChange`, `picture(of:)`). The spec says the program's
  later frames are scaled into the Space (the scaled-fullscreen mechanism)
  until the program gives the window a title bar, hides it, or the person
  takes it out. Simpler, and the same in the case documented (White Wolf).
- **`APP_DEACTIVATED` isn't sent**, as Second Chance's host doesn't (its
  "Not done yet" list), though the protocol has it. Likewise `CURSOR_GET`,
  `window_get_frame`, `FOCUS_REJECTED`, Retina mode.
- **Quitting**: Second Chance's "without quit keys it sends Wine's quit
  request" became `WineWindowHost.requestQuit()`, `APP_QUIT_REQUESTED` to
  every connection.

### The service

- **A `hello` of another version is answered with version 0** (a refusal,
  no port), rather than the host's own version, so no connection port is
  made for a process that won't use it. The driver falls back either way.
- **The service name** defaults to `<bundle id>.wine-host.<pid>`
  (`wine-host.wine-host.<pid>` with no bundle id); the caller can name it.
- **A `hello` must name its sender's own pid** (the header says "the host
  checks it against the audit token's").
- **Replies keep the calls' order**: an unknown or short call is answered
  through the main queue too, behind any call the host is still answering
  (found by the tests: answered on the receiving queue, it overtook an
  `ime_key` waiting on the main actor).
- **The header is a C target, `WineHostProtocol`**, the `.h` copied byte for
  byte as `app_embedded_protocol.h` (Swift imports it directly: the structs,
  the anonymous enums as `Int`, the `#define`s as `UInt32`), with a small C
  file for one message's send and receive (port descriptors, the audit
  trailer), `bootstrap_check_in`/`look_up`, dead-name notifications and
  `proc_pidpath`. It links `libbsm` (in `/usr/lib`). Compiled when the
  package is built, so nothing needs developer tools at runtime.
- **A connection ends on a dead-name notification** for the driver's port
  (requested at `hello`), on the connection's own port, so it arrives in
  order after the process's last message.
- **`sendWindowsToHost` is in `WineKit`** (a new file,
  `WineLaunchSession+HostWindows.swift`, so the parallel M6h review's merge
  stays easy), and `WinePrograms.hosted(by:)` is in `WineHostKit`, adding the
  two variables to the caller's.

### The host, as built

- **(Callum?) Scroll units**: a precise (trackpad) scroll is sent as its
  points × 12, a wheel's lines × 120 (one notch, `WHEEL_DELTA`), horizontal
  negated. Second Chance's docs don't give the numbers.
- **`QUERY_RESIZE_SIZE` isn't sent** while a window is dragged larger or
  smaller; AppKit's own live resize is followed with `FRAME_CHANGED`, as
  Second Chance's docs describe. The connection can ask it (`answer(to:)`)
  when a caller wants it.
- **The test host app is `Tests/WineHostCheck/`**, a package of its own
  (depends on the root package's `WineHostKit`, never built by `swift test`),
  with `make-app.zsh` to bundle and ad-hoc sign it.

### Hand checks (2026-12-12, slot-1, real Wine: wine-mac-builds macfixes-11.23 quick20261210T034657, Notepad)

The host app's service: features 11111 (all five), `notepad.exe` connected.

- **Its windows appear as the host's**: pass. Notepad's window was the host
  app's own (title "Untitled - Notepad", traffic lights, the host's menu
  bar), the picture upright and sharp; its popup menu (Help) and the About
  dialog opened as windows of their own, the dialog key with its owner
  disabled.
- **Input reaches it**: pass. Typed text and clicks reached Notepad. The
  first capital of the first typed string was lost once ("hello" for
  "Hello"); `shift+a shift+b` then gave "AB", so shift works. Likely the
  slot's first synthetic keystroke, not seen again; worth a look on a real
  keyboard.
- **Fullscreen**: pass. ⌃⌘F (Window ▸ Enter Full Screen) took the window
  into a Space of its own (menu bar, title bar and Dock hidden), Notepad
  redrawn at the screen's size with no frame; ⌃⌘F again brought it back to
  its old frame.
- **The close button**: pass. The About dialog's close button closed it at
  once. The main window's showed the "Quit Notepad?" sheet; Quit asked
  Notepad to close, Notepad asked its own "save changes?" (as a Windows
  program does), No ended it: the connection ended and the program exited 0.
- Seen in passing: after leaving the Space the pointer was at the screen's
  corner (5,5), moved by the app or Wine. A warp in a slot lands at the corner (a Screen
  Slots limit), so it's likely a warp from Wine's side; not looked into.

## Decided in M6i's review (2026-12-12)

### The Mach plumbing (WineHostProtocol.c)

- **A dead-name notice is honoured only when every one of these holds**: it came on a
  connection's port (`wmh_receive` is given that connection's driver; the service's port
  passes none, so a notice there is always destroyed), the trailer's audit pid is 0 **and**
  its security token is the kernel's (both, not either: a root process with gid 1 could
  forge the token alone), it isn't complex, its size is exact, and `not_port` is the driver.
  Anything else is destroyed and `wmh_receive` returns `KERN_FAILURE` (logged, passed over).
  `KERNEL_SECURITY_TOKEN` isn't exported by libSystem, so the check uses
  `KERNEL_SECURITY_TOKEN_VALUE`.
- **Every received message ends in `mach_msg_destroy`**, on every path (protocol message,
  short message, foreign msgh_id, refused descriptors, notices); the first descriptor's right
  is taken out first (its name zeroed in the buffer) when it's kept.
- **A descriptor that isn't a send right** (`MACH_MSG_TYPE_PORT_SEND`) refuses the whole
  message, whatever its kind (every port the protocol carries is a send right), returning
  `KERN_INVALID_RIGHT`. A null descriptor name is let through.
- **The hello's executable comes from `proc_pidpath_audittoken`** with the message's audit
  token (now in `wmh_received.sender_token`); `wmh_process_path` takes a token, and
  `wmh_own_process_path` serves the tests' `FakeDriver.runnerFolder`.
- **The dead-name request uses sync 1**, and its result is checked as well: anything but
  success ends the connection at once (after `connected`, so `disconnected` follows it).
  The test (a driver gone before its hello is read) passes either way.

### The connection and the service

- **`driver` is released only in the connection's `deinit`**; `end()` destroys the host's
  own port only. A dead name is held until the connection goes, so its name can't be
  reused under a racing send.
- **`end()` returns whether it ended the connection**; only that caller tells the delegate,
  so a service released while a cancel handler runs never loses or doubles `disconnected`.
  A service released without `stop()` ends its live connections in `deinit` and tells the
  delegate (held weakly, carried to the main queue in an `@unchecked Sendable` box).
- **Answers**: a serial is waited on from the moment its question is sent (`send(_:serial:)`
  with a nonzero serial, `send(_ drag:)`) until `answer(to:within:)` returns (found or not);
  `keep` drops an answer to any other serial and says so. A question that fails to send is
  forgotten at once.
- **The wait**: on the main thread, `CFRunLoopRunInMode` in a private mode
  (`WineHostAnswerWait`) holding one version-0 source that `keep` (and `end`) signal, in
  slices of at most 50 ms; off the main thread, an `NSCondition` in slices of at most 5 ms.
  No 200 ms threshold any more: every main-thread wait is the private mode.
- **(Callum?) The drag's wait runs no driver messages**, as ruled (c). It works: the answer is
  kept by the receiving queue, never via the main thread. The cost: a call the driver makes
  during a step (`displays_get`, `ime_key`, the only two it implements) waits until the step
  ends, and the driver falls back after its 2-second call timeout (its design doc,
  § "Calls and timeouts"); during a drop that's up to 180 s of fallbacks. The plain driver
  services its main-thread requests in its own wait mode, so it differs there. Recorded in
  wine.md and as a deviation row (Second Chance runs the main loop meanwhile).
- **Main-thread send timeout: 10 ms** (the top of the allowed 0–10), for events, drags and
  surface releases sent from the main thread; replies to calls and anything sent off the main
  thread keep 1 s. A dropped event isn't retried. Documented in wine.md § "The service"
  ("A full queue").
- **(d) A second `hello` from a pid with a live connection is refused** (version 0). The
  check is by pid among connected connections only, so a process whose connection has ended
  may connect again. No cap on connections.

### The window host

- **(a) Resizable only when the program asks**: `.resizable` with `WMH_WF_RESIZABLE` or
  `WMH_WF_MAXIMIZE_BUTTON`. Second Chance's docs agree (its `--wine.resize=scale` is what
  makes a fixed-size window resizable). A style change now re-applies whenever the mask
  differs (not only the title bar), never in a Space or on the way into one; leaving a Space
  re-applies the features for every window, not only a covering one.
- **(Callum?) A fixed-size titled window still offers a fullscreen Space** (as the spec and
  Second Chance say), though it's no longer `.resizable`. Not hand-checked: if AppKit refuses
  `toggleFullScreen:` for a non-resizable window, the green button and ⌃⌘F stop working for
  such windows. Worth a look in a slot.
- **(b) `QUERY_RESIZE_SIZE` at each step of the person's live resize**
  (`windowWillResize(_:to:)`), only between our `QUERY_RESIZE_START` and the resize's end,
  not maximised, not in a Space or its transition. The edges dragged come from where the
  pointer is at the start relative to the frame's middle (left half: left edge; top half: top
  edge), and an edge counts only along an axis whose size changed. The proposed content
  rect keeps the opposite edges fixed. The answer's size is used (its origin isn't: AppKit's
  `windowWillResize` takes a size only).
- **(Callum?) A process that lets one `QUERY_RESIZE_SIZE` go unanswered isn't asked again**
  for the rest of its connection, as Second Chance's `keepsPictureShape` does, so a driver
  that doesn't answer costs one 0.1 s stall rather than one per step. A single slow answer
  under load turns it off for good.
- **(Callum?) Asking every window's program at each step deviates from Second Chance**, which
  asks only for cnc-ddraw games (`keepsPictureShape`). Recorded as a deviation row.
  `learnedMinimum` stays the caller's.
- **Finding 4: a maximised window's live resize** sends `WINDOW_RESTORE_REQUESTED`, flags 1,
  with the window's current content frame (not the program's last frame), and no
  `QUERY_RESIZE_START`; its end sends no `WINDOW_RESIZE_ENDED`, which now goes only after a
  `QUERY_RESIZE_START` the host sent.
- **Finding 3: the cursor's name**: an ASCII identifier (letters, digits, `_`) ending in
  `Cursor`, that `NSCursor` (the class) responds to, whose class method takes no arguments
  (`method_getNumberOfArguments == 2`) and returns an object (`@`), and whose result is an
  `NSCursor`; else the arrow. Underscored private cursors (`_moveCursor`) are allowed, as the
  plain driver names some.

### Tests

- **`wine-host-test-driver`** (`Tests/WineHostTestDriver/main.c`), a new test-only C
  executable depending on `WineHostProtocol`, rather than a mode of `wrappa-test-helper`
  (which links only libSystem). The out-of-process tests use its own folder as Wine's.
  Added to AGENTS.md's table and the boundary test of test executables.
- **The send-once count** is read in the driver after it receives the send-once
  notifications the host's destroys send back (a queued notification still holds the right).
  Both rights tests were checked to fail with the old behaviour put back.
- **Headless window tests ran under `swift test`** (windows made, never ordered front);
  nothing had to be left untested. The live resize is driven by calling the window
  delegate's methods directly, as `inLiveResize` can't be faked.
- **`HandshakeTests.stoppingEndsEveryConnection` moved to `RightsTests`** with two outside
  drivers, as two in-process drivers now share a pid and the second is refused.

# M6j decisions

## Decided in M6j

### The opt-in suites (slot-3, 2026-12-12)

The package was built in the slot from a copy of the worktree at 6b61e77 (a folder named
`wrappa`, with a `screen-slots.yaml` of its own sending the sources, the GUI check's
prebuilt apps and the local Wine archive
`wine-macfixes-11.23-quick20261210T034657-macos-x86_64.tar.xz`).

- **The launcher's GUI checks** (`Scripts/check-launcher-gui --in-slot
  --prebuilt=.local/gui-check`, built on this Mac with `--build-to`): every automated
  check passed (0 failed): window, exits, detached, exits-after-window, ignores-term
  (killed about 11 s after the quit, 10 expected). The script has no Wine app; the Wine
  app's GUI checks are the hand checks below.
- **Real disk images** (`WRAPPA_TEST_DISK_IMAGES=1 swift test --skip-build --filter
  "DiskImageTests|DetachingTests"`, the one variable the code reads for it): 5 tests in 2
  suites passed in 41.3 s. `hdiutil info` listed the same 4 images before and after (the
  Mac's simulator and Metal images and two Docker installers), so nothing was left
  attached.
- **Real Wine** (`WRAPPA_TEST_WINE_ARCHIVE=<the archive> swift test --skip-build --filter
  RealWineTests`): all 5 passed, the suite in 651.7 s (load average about 11 on 8
  performance cores): `aPrefixIsMadeProgramsRunAndItsPackedAtTheEnd` (106.5 s),
  `anInstallerOnlyBuildDeletesThePrefix` (82.7 s), `theEditorsValuesAreReadBackByWine`
  (96.7 s; its non-ASCII `Wide=written-Café-東京` extension from M6f's review, never run
  before, passes), `aProgramWritesThroughALinkIntoAStore` (75.9 s) and
  `anAppOpensWineInItsImageAndClosesItAtTheEnd` (290.0 s). No Wine process was left
  afterwards.

### Hand checks (slot-3, 2026-12-12, real Wine 11.23 macfixes quick20261210T034657, Notepad)

The app was built in the slot by a test file never committed (`M6jHandCheckBuild`, the
real-Wine suite's build with the Mac driver and a real `hdiutil` image, not the folder
stand-in): `WINE::PREFIX --create`, a `WINE::DRIVE d SharedSupport/disc --cdrom
--label=M6JDISC --serial=1234ABCD`, `RUN wine cmd /c vol d:`, `RUN wine cmd /c echo
user=%USERNAME%`, and `LAUNCH` running `wine notepad`. The slot's Mac was under memory
pressure throughout (macOS's "run out of application memory" dialog was up, as in M6g),
load average about 11 on 8 performance cores.

- **Going to Finder while a Wine app loads** (the one M6g check not done): pass. Opened
  from Launch Services, the loading window showed; I clicked Finder in the Dock while it
  was up. Notepad's window opened about 15 s later *behind* Finder's window, the loading
  window closed, and Finder stayed in front (app-runtime.md § "Launching", item 4).
  Clicking the app's Dock icon then brought Notepad forward with Wine frontmost.
  Closing Notepad ended the launch with exit 0, Wine's session closed and the image
  detached, no Wine left.
- **Disc labels** (wine.md "Not decided yet"): pass, for this build. `vol d:` printed
  "Volume in drive d is M6JDISC" and "Volume Serial Number is 1234-abcd": Wine reads
  `.windows-label` and `.windows-serial` at the drive's root. (Only this Wine version
  was checked; the item says "each Wine version".)
- **The Windows user from `USER`** (wine.md "Not decided yet"): pass, for this build.
  `echo %USERNAME%` printed `user=wrappa` (and RealWineTests checks the profile is
  `wrappa`, with none under the Mac user's name).
- **Attach time with a shadow** (wine.md "Not decided yet": under a second): pass.
  `hdiutil attach -nobrowse -shadow` of the app's 112 MB `wine-prefix.dmg`: 0.70 s with
  a new shadow, 0.45 s with the shadow kept. The launch's whole open (attach, links,
  identity, recompose, starting the runner) to `wineboot` was 13.3 s, as M6g saw.
- **Files on the volume appear owned by the person**: pass. The image mounts with
  `noowners`; its files list as the slot user's uid (503).
- **A read-only copy of the app works**: pass. The app copied onto a read-only APFS
  image (`hdiutil create -format UDRO`, attached `-readonly`, where `touch` failed
  "Read-only file system") opened, showed Notepad, and ended with exit 0 and its prefix
  detached.
- **A quarantined (and so translocated) app's image attaches**: not checkable without
  notarizing. The app cloned into `~/Downloads` with a `com.apple.quarantine` attribute
  was refused by Gatekeeper before the launcher ran ("“M6jQ” Not Opened: Apple could not
  verify…"; `spctl -a` says rejected), as an ad hoc signed app is. It goes with the
  `--sign`, notarize and staple check, which is Callum's. **(Callum?)**
- **Seen in passing**: Wine moved the pointer to the screen's corner (5,5) while Notepad
  had its window, as M6i saw with the host; not looked into.
- The slot also held stale windows from an earlier claim (Core OK, Core Fail, Program
  OK, Program Fail, Rosetta Wait: M6b/M6c's hand-check apps), which the release's clean
  quit. The build's app, caches, stores and logs I removed from the slot's home.

### Left for Callum (not doable in a slot, or needing what only Callum has)

- ⌘-Tab to a Wine app, and logging out with one open (M6g's: Screen Slots can't hold ⌘,
  and its clean kills Wine before a logout).
- Rosetta's prompt, declined and accepted (M6c: needs a Mac or VM without Rosetta).
- One real winetricks verb, and `cabextract` extracting the `.cab`s the verbs ask for
  (the network).
- A `--sign` build with the nested image, notarized and stapled; with it, a quarantined
  and translocated copy's image attaching.
- Random reads on a large game from the image (no game here).
- wine.md's two design questions: Wine's placeholder DLLs in the image instead of
  `wineboot`'s copies, and discs in the image or cloned beside it.
- Disc labels and `USER` on the other Wine versions the table lists (only the local
  quick build was checked).

### The docs pass

- **Status notes**: wine.md says built (M6d–M6i), but for `--display-mode` at build and
  its "Not decided yet"; modules/overview.md and app-runtime.md say built (app-runtime's
  said the windows, stores and `LAUNCH` blocks weren't built, all of which M4–M6 built).
  **(Callum?)** Many other docs still open with "Status: draft spec, nothing implemented
  yet" (cli.md, swift-api.md, isolation.md, execution-model.md, the wrappfile/ pages,
  extension-points.md, executable-handlers.md, caching.md), though M1–M6 built most of
  what they say. I left them: saying exactly what each has built is a pass of its own,
  beyond M6's.
- **"Wine session"** is in the glossary (Q31): Wine running for an app's prefix, from
  its opening to its close, a started `wineserver` or a `RUN`'s own; linked where
  wine.md, cli.md, swift-api.md and rosetta.md first use it.
- **extension-points.md's command-runner example** "Part of the wine module" was a block
  runner with `PARAM display-mode`, which the module doesn't have (Q3: its examples
  should be its real lines). It's now the module's real `REGISTER COMMAND-RUNNER
  ./Handlers/`, and the block form's options are shown with a made-up `dosbox` runner.
  extension-protocol.md's "Part of a module for Wine" runner (`tools/wine-runner`) is a
  third party's, so it stays.
- **Check ids**: every id the code emits is in cli.md § "Check ids" but `fmt`'s note
  `signature-unknown` (since M5), now listed as a note, clarified 2026-12-12.
  (`in-process` is a handler's id, not a check's; `WrappaRuntime`'s `StoreError` kinds
  and `WrappaError`'s codes aren't check ids.) **(Callum?)** `StoreError.Kind`'s
  values (`declared-otherwise`, `lock-elsewhere`, `wrong-request`, …) are public and in
  no doc; they predate M6 (M3d).
- **implementation-notes.md**: § "Testing Wine" and § "Attaching disk images" marked
  agreed as built; § "Code instructions"' in-process rule names its one exception (Q9:
  `hdiutil` and Wine's shutdown from wrappa itself, through capabilities); § "Core
  modules: generated Swift" links the moved plan; "the rules … are M6's to narrow" now
  says what M6e narrowed. The test hooks (D10) were already there.
- **AGENTS.md** gained `WrappaWineHandlers`, `WrappaWine` and `Modules/wine/data/`; every
  other target, product, script and test-only executable, and every doc, was there.
- **Tests/Fixtures/README.md** gained `WRAPPA_TEST_WINE_GRAPHICS` (the real-Wine suite's)
  and `WRAPPA_TEST_HELLO_LIMIT` (the launch runner's). Every other `WRAPPA_TEST_*` the
  root package's code reads was there; `WRAPPA_TEST_ROOT` is the CLI's (implementation
  notes have it); `WRAPPA_TEST_HANDLER_ONLY` is a marker a test sets and checks nothing
  reads, and `WRAPPA_TEST_GIVEN` a fixture's own variable.
- **wine.md's "Not decided yet"** now records what's been checked (attach time, owners,
  links, a read-only copy, labels, `USER`) and what's still open (clarified 2026-12-12).

### The full check (2026-12-12, at 176df00)

- `Scripts/format`, `Scripts/rebuild-core-modules --check` (current) and
  `Scripts/rebuild-launcher`: no source changed. The launcher rebuilt to the same
  revision (6790959623a293c0) but different bytes, which moved the builder's revision;
  the checked-in launcher, already at that revision, was kept, rather than commit a
  binary that only churned. main had nothing new to merge.
- `Scripts/check`, run in an rsync copy named `wrappa` under the scratchpad: the CLI and
  both linters can't run from the worktree (the CLI's package names `wrappa`). Its root
  run failed 11 `plan/` fixtures only because the copy was under `/private/tmp`, which a
  plan names as `/tmp` while the case expects `/private/tmp` (an artifact of where the
  copy was, not of the code), so the script stopped there. Run in the worktree instead:
- **Root `swift test`** (the worktree): every suite passed but one case,
  `build/scheme-build-error-download-fails`, whose `ftp` handler was "exited (signal 9)
  before it answered hello": the memory-pressure kill seen before (M6b, M6h, M6i). It
  passed rerun alone 3 times out of 3: a **flake** under load (load average 13-17 on 8
  performance cores). The 11 `plan/` cases passed here.
- **CLI tests** (the copy): 43 tests in 7 suites passed.
- **`swift format lint --strict`** and **`swiftlint lint --strict`**: clean.
