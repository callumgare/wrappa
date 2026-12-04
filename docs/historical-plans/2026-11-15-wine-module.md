# The wine module: needs and a proposal

Status: decided (Callum, 2026-11-15 to 2026-12-04), and specified on
2026-12-04 in [docs/modules/wine.md](../modules/wine.md),
[docs/modules/rosetta.md](../modules/rosetta.md) and the
general features it needed ([When it's decided](#when-its-decided)).
Nothing is implemented yet.

## What was reviewed

- Every Second Chance Wrappfile that uses Wine (39: 26 Nancy Drew games,
  Icy Tower, Iji, LaserTank, SkiFree, Bioscopia, Webmaster, and seven
  ScummVM games that use Wine only to install), and the modules they use
  (`nancy-drew`, `installer`, `her-download`, `steam`, `big-fish`).
- The wine module (`Modules/wine/`), its Swift (`WineKit`, `WineExecutor`,
  `WineRuntime`), its in-process helpers, `docs/wine.md`,
  `docs/wine-in-process-helpers.md`, and the plans
  `.local/plans/wine-registry-sources.md` (a registry built from sources,
  very close to what's asked for here) and
  `.local/plans/wine-changes-into-our-builds.md`.
- On 2026-11-22, wrappa's `docs/` as they stand after the spec review, the
  Swift API and the store changes, the Second Chance parity review
  (`.local/reviews/2026-11-16-second-chance-parity.md`, its `GAP-<n>`s), and
  the notes on a Wine library
  (`.local/notes/2026-11-21-wine-library-approach.md`, kept locally).

Second Chance's code was read only to find out what its Wine support is
for, as Callum asked. Nothing below copies its design.

## What changed on 2026-11-22

The spec moved on since this plan was written. What that changed here:

- **Names use `::`**, as the spec settled (`WINE::INSTALL`, `wine::v10`,
  `${wine::const.user}`). The needs tables still quote Second Chance's own
  names (`WINE.REGISTRY`, `--wine.busy`) as evidence, in its `.` form.
- **Discs are copied before the build** (Callum, 2026-11-22): the caller
  copies each CD or DVD to the Mac and gives the build the copies as
  inputs before it starts, as
  [input.md § "Giving one"](../wrappfile/input.md#giving-one)
  already says. Nothing asks for a disc mid-build, so D1 and D2 are
  rewritten ([Discs and drives](#discs-and-drives)), and so is the disc
  part of the design ([Discs as drives](#discs-as-drives)). This settles
  the parity review's GAP-7 for discs. A drive's folder may be anywhere
  (the app, the Mac's, a store), not only `C:\…`, a drive is named by its letter, with no handle, and
  a drive for some steps is a mount of a type the module registers, a new
  extension point ([A language addition: mount types](#a-language-addition-mount-types),
  Callum's suggestion). `WINE::KEEP-DISCS` is dropped: a disc kept for launch is an
  `ADD` and a `WINE::DRIVE`, and a merged view of several folders, if
  wrappa wants one, is a general feature (decision 15).
- **Long-lived processes are the spec's `START`/`STOP`**
  ([processes-and-mounts.md](../wrappfile/processes-and-mounts.md)),
  so the "sessions" proposals are replaced, at build and at launch
  ([Sharing a Wine server](#sharing-a-wine-server)). Wine's launch session
  is a started `wineserver` (decision 4).
- **Stores** are shared by `app` or `module`, and a module that declares
  one states its id with `MODULE`
  ([stores.md](../wrappfile/stores.md)). The module's stores and
  the Steam example are rewritten for that, and the `prefix` store is
  renamed `prefix-data`, as the spec's examples use `wine::prefix` for a
  stage.
- **What the spec now has that this plan asked for**: a mount's target may
  be a scheme's path; `EDIT --registry` is the spec's own example of an
  editor; `APP --entitlement` (Wine's entitlements, declared by the
  module); a code instruction can make a mount or start a process and
  return it; `REGISTER WATCHABLE`; `STALLED`, `--fail-when`, `--done-when`
  and `--timeout`; `EDIT --ini` keeping encodings and ignoring case.
- **What the spec now asks of the module**: a symlink out of the app fails
  the step that made it, so the prefix's `z:` and wineboot's links to
  `HOME` are removed in the same step ([cli.md § "Signing"](../cli.md#signing));
  a `RUN`'s leftovers get ten seconds, so the runner waits Wine out itself;
  a mount's target mustn't exist; options are quoted with double quotes
  only.
- **Second Chance keeps its own launcher for now** (`APP --executable`,
  [app-runtime.md § "Another executable"](../app-runtime.md#another-executable)),
  and starts Wine itself after its save warning. So the Wine work is a
  library both it and the module use ([Shape](#shape)), and the build side
  of the module matters first.
- **Smaller fixes**: `INPUT … --kind=host-relative-path`, not `path`; a
  condition is bare and compares with `==` (`IF state.prefix == "created"`);
  links' file patterns no longer use `:`, which clashed with `C:`
  (GAP-22).
- **A store's path is `store://<store>/<path>`**, a path scheme of
  wrappa's own proposed for the spec, used by the module's mounts and
  registry layers (Callum's suggestion,
  [A language addition: `store://`](#a-language-addition-store)).
- **A build never reaches a kept store** (Callum, 2026-11-22, now in the
  spec): no mount, seed or snapshot of one. So build-time links and
  registry layers use cache or session stores, and the person's saves are
  linked only at launch.
- **Links are a mount type** (`wine::link`), not a runner option, and
  `RUN --mount` stays, as mounts at launch are expected later (Callum,
  2026-11-22) ([Links: stores in the prefix](#links-stores-in-the-prefix)).

## What changed on 2026-12-04

The review's open items decided (Callum, 2026-12-04,
[To decide](#to-decide) 9 and 18–27):

- **Windows paths at launch are the module's**: a `LAUNCH` is planned at
  build, so the module's own slots take a `C:\…` path as written and
  resolve it when used, against the attached image (18).
- **A kept store becomes a drive in the `LAUNCH` block**, by `WINE::DRIVE`
  there or, later, a `wine::drive` mount (19).
- **A mount type may replace its target**, which wrappa moves aside and
  back (20); **a mount can be written as an expression**, so a setting may
  hold a comma or a colon (21).
- **End steps may change states**, and a launch sees them after (22).
- **Beside a started server, Wine is waited for by its process list**, not
  `wineserver -w` (23).
- **A repacked image starts a new shadow**, accepted and logged (24).
- **A session's links out of the tree are exempt at build**, as a mount's
  are (25).
- **New files matching a file-pattern link are swept into the store** when
  the session closes (26).
- **`ROSETTA::REQUIRE` checks when the build reaches it**, not when
  planned (27).
- **The Wine library is a product of this package** (9).
- **Then the last three** (Callum, 2026-12-04): a handler may declare a
  cache store out of a step's key, for the `gstreamer` store (28); a
  disc's label and serial come with the caller's copy, with options to
  override (10); and modules may add CLI commands, so the module offers
  `wrappa module wine audit` and `wrappa module wine shadows` (29).

## The needs

Numbered so each can be answered by number. **B** is build time, **L** is
launch time, and the count says how many of the 39 need it. The evidence
column names Second Chance's own instructions and options, written as
Second Chance writes them.

### Getting Wine

| # | Need | When | Evidence |
| --- | --- | --- | --- |
| W1 | Choose a Wine version for each program, with several available at once. A module built on Wine (Steam, Big Fish) can choose its own. | B | Every file pins one: `wine@10` in 37, `wine@11.21` in LaserTank and SkiFree. Iji can't move, because every Wine from 11.6 crashes it. |
| W2 | Download Wine pinned by a checksum (166–225 MB), plus the frameworks it needs (MoltenVK, GStreamer). | B | `module.yaml` `versions:` |
| W3 | Prepare it once for each version: fix run paths, patch the 32-bit `ntdll` for Armadillo under Rosetta, and sign it. This must use nothing from Xcode (Swift Mach-O and PE patching). | B | `WineBuild.prepare`, `RosettaFaultFix` |
| W4 | Patch Wine's own DLLs for one program, tied to a version, and fail on code a patch doesn't recognise. | B | Icy Tower: `keep-thread-handles`. Iji: `skip-synth-playout`. |
| W5 | Wine travels in each app, so the app is self-contained. It's x86_64 and runs under Rosetta. | B/L | `SharedSupport/wine`, `Frameworks` |
| W6 | Use Wine only to produce files, and leave it out of the app. | B | The 7 ScummVM games throw away their Wine stage |

### The prefix

| # | Need | When | Evidence |
| --- | --- | --- | --- |
| P1 | Make a 64-bit (WoW64) prefix with wineboot, under a fixed Windows user name. | B | `crossover` is written into Wrappfiles and into `nancy-drew/ini.yaml` (`LoadSavePath=\users\crossover\Documents`) |
| P2 | Default settings for every prefix: emulated display mode switches (`EmulateModeset`), no crash dialog, home folders not linked to the Mac's (`isolate_home`), and no `winemenubuilder`. | B | `functions/prefix-settings`, `Wine.swift` |
| P3 | No drive but C:. Every other letter, Z: included, is blocked at both `x:` and `x::`, so mountmgr can't hand a mounted Mac disk a letter. | B/L | `WineDrives.showOnly`. Iji's app picked up `y:` → `/dev/rdisk5` when one letter was missed. |
| P4 | Keep the Mac's details out of layers and apps: the builder's fonts and `/Users/<name>` paths, the host name, devices, `MachineGuid`. | B | registry-sources plan, "Why" |
| P5 | Winetricks verbs: `cnc_ddraw` (9 files), `nocrashdialog` and `isolate_home` (all). It needs `cabextract` and downloads from the network. | B | `WINE.WINETRICKS` |
| P6 | Edit INI files inside the prefix, with "key must exist" as a check that the right version is installed. | B | cnc-ddraw's `ddraw.ini` (9 files), Nancy Drew's game INIs (26) |
| P7 | Set and remove registry values: driver settings, per-exe `AppDefaults` (`DllOverrides`, `LeftCommandIsCtrl`). | B | `WINE.REGISTRY`. No bundle has a `.reg` file. |

### Discs and drives

Rewritten 2026-11-22: every disc reaches the build as an input, a folder the
caller copied from the disc before the build started. Second Chance asked
for disc 2 mid-build, only if the installer wanted it, and copied it then
(`WINE.KEEP-DISCS`, with progress and retries for a disc that reads
badly); wrappa never asks during a build, so that copying, and its
retries, are the caller's.

| # | Need | When | Evidence |
| --- | --- | --- | --- |
| D1 | Keep the disc copies a game reads at launch in the app: data only, no xattrs or modes, `._` files skipped. | B | `WINE.KEEP-DISCS`, in 17 files |
| D2 | Show disc copies as CD-ROM drives from D: onwards: at build, for an installer, straight from the inputs, without keeping them; at launch, from the copies the app keeps. Several discs can be one merged drive, so an installer that asks for disc 2 in the same drive finds its files there, and a game that wants disc 2 "in the drive" has it. | B/L | The games check for their disc. Bioscopia needs disc 2 "in the drive". |
| D3 | Lend a drive letter to a folder outside the prefix while an installer runs, because some installers can't handle `\\?\unix\` paths. | B | Y: is lent for Her downloads and Steam's installer |
| D4 | A folder in the tree as a drive, kept at launch. | B/L | `WINE.MOUNT`, which nothing uses yet |
| D5 | Start a program by its C: path. Webmaster runs from the disc copy, through C:. | L | Webmaster |
| D6 | A store as a drive letter at launch, its first contents seeded from the app. | L | Webmaster's edition that saves to A: (GAP-23) |

### Running programs at build time

| # | Need | When | Evidence |
| --- | --- | --- | --- |
| R1 | Run a Windows program given as a C: path or a Mac path, with Windows arguments, using `start /wait /unix` so it can find its own folder. | B | Every installer |
| R2 | Wait for every program it started (`wineserver -w`), with a limit, then kill them, finding them by working folder. InstallShield hands off to a child. | B | `runProgram`, leftovers 300 s |
| R3 | Tell when the step is stuck: Wine using no CPU, a log or folder not growing, or a window open and waiting for someone. | B | `WATCH --wine.busy`, `installer.alive` |
| R4 | No display ("nodrv_CreateWindow"): fail the step, and try it again once. | B/L | `noDisplay` |
| R5 | Start the desktop before the program, and wait as long as it takes. | B/L | `WineDesktop` |
| R6 | An installer's screen: display mode and colour depth, for installers that check. | B | `RUN --wine.display-mode`, `--wine.colors` |
| R7 | Mount files and downloads into the prefix for one step: answer files, AutoIt scripts, patches. | B | `--mount=type=bind,…,target=C:/…`, `type=fetch` |
| R8 | End the session before a layer is kept, so the `.reg` files are written. | B | `checkpoint()` |
| R9 | Run Mac programs on files in the prefix by their Mac path. | B | Webmaster's `perl alert-hook.pl SharedSupport/prefix/drive_c/…` |

### Launching

| # | Need | When | Evidence |
| --- | --- | --- | --- |
| L1 | Start a C: exe in its own folder, with the environment (`WINEPREFIX`, `USER`, `WINEDEBUG`, `DYLD_FALLBACK_LIBRARY_PATH`, msync, MoltenVK, GStreamer) and nothing inherited from `DYLD_*`. | L | `Wine.swift` |
| L2 | Clear out programs left by a session that was killed, and shut down cleanly at quit: `-w`, then `-k`, then `-k9` plus killing by working folder. | L | hang-under-load plan |
| L3 | Tell a crash from a quit: the routine `err:` lines to ignore, a clean-exit log line, and the quit watch. | L | `routine-errors.yaml`, 6 Nancy Drew files |
| L4 | Display options for each game: graphics (DirectDraw or Direct3D), window mode, display mode, colours, mouse (`grab-early`, `free`). | L | `--wine.*` launch options |
| L5 | A quit key for a game that ignores ⌘Q, and a confirm key. | L | Iji, Icy Tower |
| L6 | Write the person's fullscreen choice back into the game's own settings file. | L | Icy Tower |
| L7 | Remove a file before each launch: a lock file a game left behind. | L | Webmaster's `wmLaunch.tmp` |
| L8 | A launch through a launcher or DRM (Steam, Big Fish), watching a different exe from the one it starts. | L | 31 Steam and 25 Big Fish launches. Out of scope for now, but the design mustn't rule it out. |
| L9 | In-process helpers: native fullscreen, display below the notch, quit watch, Cocoa start wait, mode scaling, cursor lock, screen depth. They're a prebuilt dylib that winemac weak-loads, and they need `clang` to build. | L (some B) | about 6.4k lines of Objective-C, being moved into Wine builds (`wine-changes-into-our-builds.md`) |
| L10 | A GStreamer registry for each copy of Wine, kept outside the app. Without it, the shared one is rebuilt and a game stalls for a minute. | L | `GStreamerCache` |
| L11 | Turn App Nap off, and set the notch variable on the launcher before Wine starts. | L | `WineRuntime` |

### Where a program's writes go (the reason for the disk image)

| # | Need | When | Evidence |
| --- | --- | --- | --- |
| S1 | Nothing writes into the signed app. Today the prefix is written in place: `.reg` files every 30 s and at exit, `dosdevices`, temp files, files beside the exe, and Steam's updates. | L | `getWinePrefix` |
| S2 | Saves and settings go to stores, through folders linked into the prefix: Documents (26), A: (26, legacy), and files beside the exe (Icy Tower, Iji, LaserTank, Bioscopia). | L | `wine-documents`, `files=` |
| S3 | Temp folders that can be wiped. | L | `windows/temp`, `AppData/Local/Temp` |
| S4 | Registry writes kept per person, and parts of the registry owned by a store: Steam's `AutoLoginUser`, and Big Fish's 6 sign-in values. | B/L | `steam:sign-in`, `big-fish/sign-in.reg` |
| S5 | A build step whose files and registry values go to a store, not the app. For example Steam's sign-in at build time. | B | `STEAM.SIGN-OUT`, `BIG-FISH.SIGN-OUT` |
| S6 | Anything else a program writes is kept, so nothing is lost, and can be found, so a porter can give it a proper store. | L | the changes store and write audit, in the registry-sources plan |

### Finishing the app

| # | Need | When | Evidence |
| --- | --- | --- | --- |
| F1 | Clean-up that must run last, on the finished tree: remove installer leftovers, strip sign-ins, take out Wine's per-session keys, and pack the prefix. | B | `REMOVE C:/icy-tower-setup`, `SIGN-OUT`s, `finalize` |
| F2 | Update an app built before: a rebuild `FROM` the old app finds its prefix packed, and has to work on it. | B | Second Chance's updates (GAP-13) |

## What wrappa already gives

- **Code instructions** (Swift, in a core module, run inside wrappa and by
  the launcher), which can make a mount or start a process among their
  steps and return it
  ([executable-handlers.md § "What it may call"](../extensions/executable-handlers.md#what-it-may-call)).
- **Command runners** that read a `RUN`'s or `START`'s command their own
  way (`wine C:\setup.exe`, `\` and all), with options of their own given
  on the `RUN` ([extension-points.md § "Its options"](../extensions/extension-points.md#its-options)),
  running it as a process that says when it's ready and how to stop it
  gracefully, and allowing what steps beside it need to reach it
  ([executable-handlers.md § "As a process"](../extensions/executable-handlers.md#as-a-process)).
- **Path schemes** (`wine://C:\…`, short form `C:\…`), taken wherever a
  path in the app is, a mount's target included
  ([paths.md § "Where a path can have a scheme"](../wrappfile/paths.md#where-a-path-can-have-a-scheme)),
  and resolved from a state by an executable handler, for drives added as
  the build goes
  ([extension-protocol.md § "A path scheme that resolves from a state"](../extensions/extension-protocol.md#a-path-scheme-that-resolves-from-a-state)).
- **Editors**: `EDIT --registry=…` is the spec's own example, writing the
  `.reg` files itself or, while Wine is alive, through `regedit`
  ([executable-handlers.md § "Editors"](../extensions/executable-handlers.md#editors)).
- **Watchables** (`REGISTER WATCHABLE`), for the module's own: Wine busy,
  a Windows process.
- **`START`, `STOP`, `WAIT`, `MOUNT`, `UNMOUNT`**, with no layer kept while
  a process is alive, and `--fail-when`, `--done-when`, `--timeout` and
  `STALLED` for a step that's finished or stuck
  ([processes-and-mounts.md](../wrappfile/processes-and-mounts.md)).
- **Stores** with retention and locks, a module's owned by its `MODULE` id.
  `${store.<name>}` can be read in a `LAUNCH` block, and the launcher makes
  and locks what a launch reads.
- **`ON`/`SIGNAL`** for progress and for watching a process's log.
- **`APP --entitlement`**, adding up through `FROM`, for what Wine needs
  under the hardened runtime.
- **Signing at the build's end**, which macOS needs, and which makes S1 a
  requirement rather than a nicety.
- **`APP --executable`** and `WrappaRuntime`, for a caller's own launcher
  (Second Chance's), and a product for each core module (`WrappaWine`)
  ([swift-api.md](../swift-api.md)).

What's missing, and now decided (2026-11-22): steps that run after the
last step (F1, `ON BUILD END`), mount types and mounts at launch,
`store://`, a handler declaring the stores it reads as needs, one of
them out of a step's key, and CLI commands from modules
([To decide](#to-decide)).

## The proposal

### Shape

`wine` is a **core module** (`USE wine`): a Wrappfile plus Swift code
instructions, built into wrappa and into the launcher, and a SwiftPM
product of its own (`WrappaWine`). It needs Swift for the registry, the
disk image, drives and process handling, and a core module's code runs in
the launcher without being copied into each app
([modules/overview.md § "Core modules"](../modules/overview.md#core-modules)).
Wine comes from Callum's own builds (`wine-mac-binaries`: every Wine
release built for macOS, pinned and never changed once published). One
flavour carries every patch that's good for anyone running a program
through wrappa. What's specific to one program (Second Chance's in-process
helpers, `WINE.PATCH`es) is its Wrappfile's, not the module's (Callum,
2026-11-15).
It `USE`s a second core module, `rosetta` ([below](#rosetta-a-core-module-of-its-own)).

**A library under it** (from the 2026-11-21 notes, decided since): the
code that manages Wine (prefixes, running programs and shutting Wine down,
the registry, drives, the image, links and registry layers) is plain Swift
that knows nothing of Wrappfiles or the protocol. The module is a thin
adapter, protocol requests turned into library calls. Second Chance's
launcher links the same library, so Wine behaves the same when an app is
built and when Second Chance opens it, until wrappa's launch can do what
Second Chance's does. So:

- **Everything the module does at launch is a library call**, so a
  launcher that isn't wrappa's can do it too: attach the image, compose and
  split the registry, make the links, shut Wine down. Second Chance's
  launcher gives the links and registry layers itself, as an app with
  `APP --executable` has no `LAUNCH`.
- **The library writes a record into the prefix** (its format's version,
  and Wine's), and checks it when opening one, failing clearly on a
  mismatch rather than damaging a person's prefix.
- **The build side comes first**: it's what Second Chance needs of wrappa
  now. The launch side's runner options and launch session can follow.
- **It's a product of this package** (Callum, 2026-12-04), depending on
  none of wrappa's other targets, with a name that doesn't say wrappa, so
  it's kept in step with the module and protocol while both change, and
  can move to a repo of its own if someone outside wants it.

### A language addition: `ON BUILD END`

```dockerfile
ON BUILD END
  <steps>
END
```

These steps run once the target's last step has run, on the finished tree,
before the app is signed.

Decided (Callum, 2026-11-22): the name, last-registered first, inherited
through the target's `FROM` chain only, and cached, all as below.

- **Where it can be written**: anywhere a step can, including a
  `REGISTER INSTRUCTION` block. This is the point of it: `WINE::PREFIX --create`
  registers its own packing step, and the Wrappfile never mentions it.
- **It belongs to the stage it's reached in, and is inherited through
  `FROM`**, as other declarations are. Only the target's chain counts, so a
  stage built just to be `ADD`ed from contributes nothing. For example, a
  ScummVM game's Wine stage has its prefix packed into an image by nobody
  (W6).
- **They run last-registered first**, as Swift's and Go's `defer` do. A
  game's clean-up of `C:\` (registered after `WINE::PREFIX --create`) runs before
  the prefix is packed (registered by `WINE::PREFIX --create`). This matches the
  order needed far more often than first-registered first.
- **When, exactly**: after what's still alive at the target's end is
  stopped or unmounted
  ([processes-and-mounts.md § "What ends them"](../wrappfile/processes-and-mounts.md#what-ends-them)),
  and before `APP`'s values are written into `Info.plist` and the app is
  signed. A process an end step starts is stopped when its body ends.
- **It's planned like any step**, shown in the plan under the stage's end.
  Its body may hold steps (`ADD`, `RUN`, `EDIT`, code instructions).
- **End steps may change states** (Callum, 2026-12-04, review F6), by `SET`
  or a code instruction's, as the run order carries on through them:
  `WINE::PREFIX --pack` sets `prefix` to `packed`, and an end step
  registered earlier, which runs later, reads it. A `LAUNCH` starts from
  after the last end step, so it sees the states they leave.
- **It isn't `ON`'s usual meaning.** Elsewhere in a build, an `ON`'s body
  may only `TRIGGER`, as nothing a step reads may depend on when a trigger
  comes. `BUILD END` isn't a trigger that comes at an unknown time: it's a
  fixed point in the run order, so steps there keep a build deterministic.
  `ON` is always followed by a keyword, and `BUILD END` would be one more,
  so the forms still don't overlap. Another keyword (`FINALLY`, `ATEXIT`) is
  possible. I'd avoid `FINALLY`, since it suggests running on failure, which
  these steps don't.
- **`BUILD` is reserved**, as wrappa's own watchables' keywords are, so a
  Wrappfile's `REGISTER WATCHABLE BUILD` can't make `ON BUILD END`
  ambiguous; and `ON BUILD END` in a `LAUNCH` block fails the plan.
- **Caching** (Callum, 2026-11-22): the end steps keep one layer, of the
  finished app, keyed on the target's final key plus their own. Without
  it they'd run on every build, even one restored entirely from the
  cache, and packing a 1 GB prefix takes tens of seconds; and as
  `hdiutil` writes fresh ids into every image, an uncached pack would
  always change the image, dropping every person's shadow on every
  rebuild.

### Its launch twins, parked

`ON LAUNCH START` and `ON LAUNCH END`, the same shape for an app's
launches, were proposed 2026-11-15 for a module whose set-up belongs to
every launch. Parked (Callum, 2026-11-22): nothing needs them yet. The wine
module deliberately doesn't use them, as a launch that never runs Wine
mustn't ask for Rosetta or attach the image, and an app with
`APP --executable` has no launch of wrappa's to hook into. They're kept as
an idea in `docs/implementation-notes.md` § "Launch hooks", and the
proposal is in this file's history.

### A language addition: mount types

Decided 2026-11-22 (Callum): adopted, with mounts at launch specified at
the same time, though they may be built later. Today a mount's types are wrappa's own (`store`,
`bind`, `fetch`). A seventh extension point, `MOUNT-TYPE`, would let a
module add one, so a Wine drive for some steps is a mount like any other:

```dockerfile
# Part of the wine module
REGISTER MOUNT-TYPE drive --checksum=sha256:… bin/wine-handler
```

```dockerfile
USE wine
RUN --mount=type=wine::drive,letter=d,cdrom,source=${input.disc-1},source=${input.disc-2} \
    wine "D:\setup.exe" /s

MOUNT type=wine::drive,letter=y,path="SharedSupport/her-download" AS lent-y
RUN wine "Y:\setup.exe"
UNMOUNT lent-y
```

- **What it buys**: everything a mount already has, with nothing written
  for Wine. A mount's lifetime (`RUN --mount` for one step, `MOUNT` and
  `UNMOUNT` for several, its stage's end, a failed build), its handle, no
  layer while it's in place, its place in each step's key, the plan
  showing it beside each step, and lint's checks of its settings. Without
  it, the runner needs a `--cdrom` option for one step and `WINE::DRIVE`
  needs `AS` and its own unmounting for several, each a second way to do
  what mounts do.
- **Its name is the module's**, `type=wine::drive`, as an instruction's is,
  not global as a path scheme's is: nothing outside the Wrappfile names it.
- **Its settings are its own**, declared in its signature with kinds, as a
  code instruction's options are (`letter` text, `cdrom` a bool given bare,
  `source` a `host-relative-path` that may be repeated, `path` a
  `wrapp-relative-path`). `type=` is wrappa's. A type may declare a kind
  of its own for a setting (Callum, 2026-12-04, review F1): `wine::link`'s
  `target=` is a Windows path, declared as `text` (a `REGISTER KIND` kind
  is always an object, so a module can't declare a text kind), which wrappa passes
  to the handler as written, never resolving it, and the handler resolves
  when the mount is placed, against wherever the prefix is then.
- **A mount can be written as an expression** (Callum, 2026-12-04, review
  F4): `--mount=` takes an object when the value starts with `{`, and
  `MOUNT` one after `=` (`MOUNT = {…} AS <name>`), as any option's value starting with `{` already is
  ([syntax.md § "Options"](../wrappfile/syntax.md#options)). A
  setting may then hold a comma or a colon, and a repeated one is a list.
  The comma form stays, for a simple mount.
- **It's an executable handler**, asked when planned for what the mount
  needs and for the work that places and removes it, as an editor is. Its
  needs are wrappa's own mounts (`bind` of each `source=`, at a hidden
  path in the tree), so what it may read is allowed by the same rules, and
  its work makes and removes the drive's link and registry entry. Removing
  runs whatever happens, as a mount's removal does.
- **It's told what's alive** when it's planned and placed, as an editor
  is, so a type that touches what a running process holds (Wine's
  registry) can refuse, or make the change through that process.
- **wrappa's rules hold on what it expands to**: a source the build may
  read, and a target that mustn't exist, unless the type declares that it
  replaces its target (Callum, 2026-12-04, review F3). Then wrappa moves
  what's there aside while the mount is in place, and puts it back when
  it's removed, whatever happens, an exception to "a mount never hides a
  file" ([instructions.md § "RUN"](../wrappfile/instructions.md#run)).
  The handler says, when placing it, where its target resolved to, which
  at launch is outside the tree, in the attached image. A type with no `target=` (a drive
  has a letter instead) says where in the tree it writes, so two mounts
  can't collide.
- **At launch, later.** A launch mounts nothing today, as the mounts there
  are place things in the signed app. Mounts at launch are expected later,
  even if not in the first version (Callum, 2026-11-22), for a mount whose
  target isn't in the app: a Wine mount's is in the attached image, whose
  writes go to the shadow, outside the app. A type says whether it can be
  used at launch by its `used-in`, as any handler says where it can be
  used. Until then, the
  module's mounts are build-only, and a drive kept for launch is
  `WINE::DRIVE`.
- **`RUN --mount` stays** (Callum, 2026-11-22), for a mount of one step, at
  build and, once mounts are taken there, at launch, beside `MOUNT` and
  `UNMOUNT` for several. That settles the open question in
  [processes-and-mounts.md § "Not decided yet"](../wrappfile/processes-and-mounts.md#not-decided-yet),
  to be recorded there.
- **Other uses**: a disc image attached for some steps (`type=dmg`), a
  DOSBox drive, a store or folder shown to an emulator.
- **Cost**: a provider and its actions in the protocol, and a section in
  extension-points.md. It's a general feature, so it's decided with the
  spec, not the module.

### A language addition: `store://`

Decided 2026-11-22 (Callum's suggestion): adopted, and taken widely, as
below. A path scheme of wrappa's own,
as `stage://` is, for a path in a store:

```dockerfile
store://saves                         # the store's folder
store://settings/registry.reg         # a file in it
store://wine::temp                    # a module's store, by its namespace
```

- **The store's name ends at the first `/`**, as a stage's does in
  `stage://`, and is written as the store is named where the path is: its
  short name, or through a module's namespace. Like `stage`, `store` is
  wrappa's and can't be registered.
- **It resolves to the store's folder** on the Mac it's used on: the
  building Mac's in a build, and, at launch, the Mac opening the app,
  filled in when reached, as `${store.<name>}` is
  ([stores.md § "Where each lives"](../wrappfile/stores.md#where-each-lives)).
- **The store is always known when planned**, as a store is a handle, and
  a handle's name never comes from a value. So wherever a `store://` path
  is written, the plan knows which store is used, and treats it as used:
  made or checked, locked for as long as what uses it lasts, and, in a
  build, its contents fingerprinted into the step's key. A path that only
  a launch knows (from a state an `ON` sets) can't name a store.
- **What a use may do with it is the slot's**: a mount type says whether
  its source is read or written, as `bind` reads and a link writes. A
  build never reaches a kept store, whatever the slot, so a `store://`
  path naming one in a build fails the plan
  ([stores.md](../wrappfile/stores.md)).
- **Where it's taken**: wherever a `host-relative-path` is (something read
  from: `ADD`'s source, a `bind` mount's `source=`, a module's mount
  types' `source=`), in a handler's options typed as paths, such as
  a `wine::registry` mount's `.reg` file, and in a handler's `stores` need
  ([To decide](#to-decide), 4). Never in a `RUN`'s command, as no scheme is;
  a command still takes `${store.<name>}`, a real folder, which the shell
  can use.
- **What it buys**:
  - one way to name a store's folder or a file in it, in a build and a
    launch, where today a build mounts a store and a launch reads
    `${store.<name>}`;
  - a folder within a store (`store://sign-in/config`), with no setting
    for it on each mount type;
  - the launcher learns which stores a launch reads from every option that
    names one this way, not only from `${store.…}` in its words, which
    helps decision 4;
  - `ADD store://defaults/drift.ini …` reads a store at build. It may
    read only what a build step may already reach of a store by mounting it
    (Callum, 2026-11-22), with the same lock and the same fingerprint in
    the step's key
    ([stores.md](../wrappfile/stores.md)): a `cache` or
    `session` store, never a kept one, which a build doesn't reach (Callum,
    2026-11-22, now in the spec), so the person's data never gets into an
    app built on their Mac.
- **The core `store` mount** could take a `store://` path as its
  `source=` too (`type=store,source=store://sign-in/config,target=…`),
  mounting a folder within the store, while `source=<name>` keeps working.
- **Cost**: a section beside `stage://` in
  [paths.md § "wrappa's own schemes"](../wrappfile/paths.md#wrappas-own-schemes),
  rules for where a store path is taken, and a glossary entry. It's a general
  feature, decided with the spec.

### Sharing a Wine server

Replaced 2026-11-15, and settled by the spec since: what was proposed here
as "sessions" (steps opting in to share something, closed by wrappa) is now
`START`, `STOP` and `WAIT`
([processes-and-mounts.md](../wrappfile/processes-and-mounts.md),
planned in [2026-11-15-long-lived-processes.md](../historical-plans/2026-11-15-long-lived-processes.md)).
The earlier proposals (a "more to come" flag, sessions, flush hooks, an
explicit block) are in this file's history.

**At build**, sharing is written, never implicit:

```dockerfile
USE wine
START wineserver --foreground --persistent AS wineserver
RUN wine C:\setup\setup.exe /s
RUN wine C:\setup\patch.exe /s
STOP wineserver
```

- **The runner runs `wineserver`** as a process: ready once the server
  answers, stopped gracefully by the shutdown in
  [implementation-notes.md § "Shutting Wine down"](../implementation-notes.md#one-place-that-second-chances-code-should-be-consulted-shutting-wine-down),
  so the `.reg` files are written before the next layer (R8). No layer is
  kept while it's alive, so a Wrappfile that wants one between stops and
  starts it again, which says plainly what it costs.
- **A Wine `RUN` with no server alive** starts and shuts down a server of
  its own around its program, so each step stands alone, at the cost of
  the start-up. Second Chance's planner grouped neighbouring Wine steps
  under one server by itself; wrappa doesn't, and doesn't need to
  (Callum's question of 2026-11-15, "whether it groups neighbouring Wine
  steps with nothing written", answered no).
- **Wine's own services**, which a program starts but which serve the
  server, belong to the started server, not the `RUN`: the runner's work
  reports their process ids, and wrappa hands them to the server, so the
  `RUN`'s clean-up leaves them and they're stopped with it (decision 16).
- **A Wine `RUN` waits its programs out itself** (R2), before its step
  ends, as a `RUN`'s leftovers get only ten seconds
  ([processes-and-mounts.md § "A `RUN`'s processes"](../wrappfile/processes-and-mounts.md#a-runs-processes)).
  Beside a started server it can't use `wineserver -w`, which waits for
  the server to exit, and a `--persistent` one never does. So it waits
  until only Wine's own system programs are left, the check Wine's
  shutdown makes (Callum, 2026-12-04, review F8). The race between that
  check and Wine starting another program is the one Second Chance's
  shutdown handles, so its code is read for this too
  ([implementation-notes.md § "Shutting Wine down"](../implementation-notes.md#one-place-that-second-chances-code-should-be-consulted-shutting-wine-down)).
  With a server of its own, the wait is its shutdown's first stage.

**At launch**, Wine's launch session is a started server too (decided
2026-11-22, decision 4):

```dockerfile
LAUNCH
  MOUNT type=wine::link,source=store://saves,target="C:\users\wrappa\Documents"
  MOUNT type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\Her Interactive"
  START wineserver --foreground --persistent AS wine
  RUN --graphics=direct-draw wine "C:\Program Files (x86)\Nancy Drew\Game.exe"
END
```

(This needs mounts at launch, which the spec doesn't have yet:
[Links: stores in the prefix](#links-stores-in-the-prefix).)

- **The image is attached by the first thing that needs it** (a Wine
  mount, or a Wine process), with Rosetta required first, and detached
  after the last ends ([The prefix in a disk image](#the-prefix-in-a-disk-image)).
- **Starting the server opens the session**; **stopping it closes it**:
  Wine shut down, whether by a `STOP`, the launch ending, a step failing or
  the person quitting, as what's alive is stopped then.
- **Registry layers are mounts** (`wine::registry`, Callum, 2026-11-22):
  placing one composes it into the prefix's registry, and removing it
  splits it back out. Edits to the `.reg` files while a server runs aren't
  seen and are overwritten at its next save, so every Wine mount that
  writes the registry (`wine::registry`, `wine::drive`'s drive type) is
  placed and removed only while nothing of Wine's is alive (review F9). At
  build that's checked when planned, as what's alive is known then; at
  launch, it fails the step. What's alive is stopped newest first, so a server started after
  the mounts is shut down, and has written its `.reg` files, before the
  layers are split and the links removed.
- **A launch of one program needs no `START`**: a Wine `RUN` with no server
  alive opens and closes a session of its own around its program, and its
  `--mount`s are placed before its program starts and removed after its
  server stops.
- **A Wine mount placed while a Wine program runs** is allowed for a link
  (the program sees it from then on), and refused for a drive or a
  registry layer, as above.
- **A launch that never runs Wine never asks for Rosetta** or attaches the
  image (Callum, 2026-11-15), with no hook.

### Instructions

Written as a person using the module would see them. `C:\…` paths use the
module's path scheme, which resolves to the prefix in the tree when
planned. A `LAUNCH` block is planned at build but run when the prefix is
the attached image, so there a Windows path is taken only by the module's
own slots, which take it as written (as `text`) and
resolve it when used (Callum, 2026-12-04, review F1): the runner's command,
`wine::link`'s `target=`, and `WINE::DRIVE`'s folder and `--seed`. A core
slot can't take one in a launch: the path scheme, which reads the `prefix`
state, fails the plan for a launch's path once the prefix is packed.

| Instruction | When | Does | Needs |
| --- | --- | --- | --- |
| `WINE::INSTALL [--version=<v>]` | B | A block: `ADD --checksum=… --unpack <url>` of the version's build (from the module's version table, `CONST`s), then a code step that prepares what the build leaves to the Mac that builds (W3), if anything: what can be done once is done in `wine-mac-binaries` instead (the `ntdll` fix for Armadillo under Rosetta, run paths). Puts Wine in `SharedSupport/wine` and `Frameworks`, requires Rosetta (`ROSETTA::REQUIRE`), and gives the app Wine's entitlements (`APP --entitlement=com.apple.security.cs.allow-unsigned-executable-memory`, and what else the hardened runtime refuses Wine, such as `allow-dyld-environment-variables` for L1's library paths). Its result is cached as any layer is; the module's per-version stages (`FROM wine::v10`) let Wrappfiles share it. | W1–W3, W5 |
| `WINE::PREFIX --create` | B | wineboot, then the defaults (P2) written directly rather than through winetricks, and the drives: C: only (P3). In the same step, removes every link wineboot made out of the prefix (`dosdevices/z:` to `/`, the user folders it links to `HOME`, here the step's temporary folder), as a link out of the app fails the step that made it. Sets the module's `prefix` state to `created`, and registers `ON BUILD END` → `IF state.prefix == "created"` → `WINE::PREFIX --pack`, so the hook does nothing, and the plan shows nothing, once the prefix is packed or deleted. Its layer is keyed on the Wine version. `WINE::PREFIX` is a `REGISTER INSTRUCTION` block in the module's Wrappfile, its work done by code instructions it uses, as a code instruction can't register an `ON BUILD END` or an `IF` (review F7). | P1–P3, F1 |
| A command runner for `RUN wine …` (and `RUN C:\…`) | B/L | Runs the program with Wine's environment, `start /wait /unix`, waits out leftovers, retries once when there's no display (R1, R2, R4, R5). With no server alive, it starts and shuts one down around the program, so the `.reg` files are written (R8); a `START` of `wineserver` is the shared server, with ready and graceful stop ([Sharing a Wine server](#sharing-a-wine-server)). The `RUN`'s mounts are placed in the prefix (R7), and `--monitor-process` works. Its own options, given on the `RUN` or `START`: `--display-mode`, `--colors` (R6); at launch `--graphics`, `--window`, `--mouse`, `--quit-key`, `--quit-confirm-key`, `--clean-exit-log/-line`, `--fullscreen-setting`, `--clear` (L4–L7). Links and registry layers are the module's mounts (`wine::link`, `wine::registry`), not its options. There's no `WINE::RUN` (Callum, 2026-11-16). | R1, R2, R4–R8, L1–L7 |
| An editor for `EDIT`: `EDIT --registry=<key>\<name>=<data>`, `--registry-remove=<key>\<name>` or `<key>\` for the whole key, `--registry-import=<file.reg>` ([extension-points.md § "REGISTER EDITOR"](../extensions/extension-points.md#register-editor)) | B | Changes the tree's registry. Its default target is the prefix, so an `EDIT` names none. Split at the last `\` before the first `=`: the key, then the value's name (`@` for the key's default), then its data, plain text for a string and `.reg`'s prefixes (`dword:`, `hex:`) for the rest. With nothing of Wine's alive, it writes `user.reg` (`HKCU`) and `system.reg` (`HKLM`) itself, with no Wine, Rosetta or server; with a Wine process alive, it calls `RUN wine regedit /S` with a `.reg` file of the change, so the running server takes it and writes it at its `STOP` (Callum, 2026-11-16). Replaces `WINE::REGISTRY` and `WINE::REGISTRY-IMPORT`. Already the spec's example of an editor. | P7 |
| `WINE::WINETRICKS <verb>` | B | A code instruction that runs the module's pinned winetricks, declaring `unlisted-downloads` ([extension-protocol.md § "`download`"](../extensions/extension-protocol.md#download-getting-a-file)). Winetricks is told to download with `curl`, and a stand-in `curl` first on its `PATH` hands each URL back to the handler, which asks wrappa for it and writes it where winetricks asked. So wrappa makes every request, checked against the build's rules, and keeps each in the download cache (winetricks checks its own SHA-256s, and the handler passes them on when it can read them from the verb). The process itself has no network. The step is cached on the verb and the script's checksum, as a `RUN` is on its text. Works for any verb, with no list of verbs' downloads to keep. Winetricks calls `$WINESERVER -w` after each verb, which never returns beside a started server, so a stand-in `wineserver` first on its `PATH` waits by Wine's process list instead while one is alive, and passes every other call through to Wine's (Callum, 2026-12-04, review F8). | P5 |
| `WINE::DRIVE <letter> <folder> [--cdrom] [--seed=<folder>] [--label=<text>] [--serial=<hex>]` | B/L | D2 at launch, D4, D6: any folder as a drive: in the app (`C:\…` or any other path), the Mac's, or a store (`store://…`). Linked, never copied, the link made each time Wine's session opens ([Drives' links](#drives-links)). In a build it's kept for every launch: recorded in the prefix's registry (a CD-ROM with `--cdrom`) and the module's `drives` state, which the path scheme reads, so `D:\…` resolves from the next line. In a `LAUNCH` block it lasts for the rest of that launch, written only while nothing of Wine's is alive, as it writes the registry, and it's how a kept store becomes a drive, as a build never reaches one: `WINE::DRIVE a store://saves --seed="C:\webmaster-a"` (Callum, 2026-12-04, review F2). `--seed` fills an empty store from a folder in the app the first time. `--label` and `--serial` write the drive's `.windows-label` and `.windows-serial` ([Discs as drives](#discs-as-drives)). No `AS`: a drive is named by its letter. A drive for some steps only (D2 at build, D3) is a `wine::drive` mount instead. | D2, D4, D6 |
| The mount type `wine::drive`: `type=wine::drive,letter=<letter>,source=<folder>…[,cdrom][,label=<text>][,serial=<hex>]` | B/L | D2 at build, D3: a folder as a drive for as long as the mount lasts, on a `RUN --mount` or a `MOUNT … AS <name>` ([A language addition: mount types](#a-language-addition-mount-types)). `source=` is a folder of the Mac's, a stage's or a store's (a `host-relative-path`, but not a URL), cloned in as a `bind` mount's is, several merged into one drive; `path=` (a `wrapp-relative-path`) names a folder already in the tree instead, for D3's lent letter. At launch, once mounts are taken there, `source=` may be a kept store, with `seed=<folder>` as `WINE::DRIVE`'s `--seed`, for a drive of some steps (review F2). | D2, D3, D6 |
| The mount type `wine::link`: `type=wine::link,source=<folder>,target=<Windows path>` | B/L | S2, S3: a store's folder (`store://…`), linked so writes go to it, or a folder in the app (`wrapp-relative-path`), linked read-only, in place of a folder or files in the prefix ([Links: stores in the prefix](#links-stores-in-the-prefix)). Its `target=` is a Windows path, resolved when placed, and may exist, as the type replaces its target. | S2, S3 |
| The mount type `wine::registry`: `type=wine::registry,source=<.reg file>,owns=<key>…`, or as an expression for a key with a comma or a single value | B/L | S4, S5: a registry layer, its `.reg` file a store's (`store://…`), composed when placed and split when removed, placed and removed only while nothing of Wine's is alive ([The registry, in layers](#the-registry-in-layers)). | S4, S5 |
| `WINE::PREFIX --pack` | B | See [The prefix in a disk image](#the-prefix-in-a-disk-image). `WINE::PREFIX --create`'s `ON BUILD END` runs it, and a Wrappfile may too, anywhere in a build. Sets `prefix` to `packed`, so the end's hook doesn't run after an earlier pack. A prefix that isn't `created` (never made, packed, or deleted) fails the plan. A later step that reaches into `C:\` fails, naming the line that packed it. | S1 |
| `WINE::PREFIX --unpack` | B | Turns a packed prefix back into a folder, for a build `FROM` an older app (F2), and sets `prefix` to `created`, so the end packs it again. | F2 |
| `WINE::PREFIX --delete` | B | Removes the prefix, for a build that needs Wine only to run an installer, and sets `prefix` to `none`, so nothing is packed. Fails the plan while a Wine process is alive, naming its `START`. A prefix in a stage the app only copies from needs no delete, as that stage's `ON BUILD END` never runs (W6); that also keeps the installer's steps cached as layers, which a delete in the app's own stage can't. | — |
| `WINE::BUSY-SIGNAL [--idle-after=<duration>] AS <name>`, and the watchable `WINE::CPU-IDLE` | B/L | A signal that triggers when Wine has used no CPU for a while, for `--fail-when` or `--done-when`; the spec already uses both as examples. With `STALLED` on a log or folder and `PROCESS … --window`, they cover R3, but for watching several at once (GAP-16). | R3 |

**The Windows user name is `wrappa`** (Second Chance's is
`crossover`, from Wineskin's convention). The name is only what `USER` says
when wineboot makes the profile, so:

- every Wine process, at build and launch, must be given the same `USER`.
  Without it, Wine makes a second profile under the Mac account's name, which
  also puts that name in the prefix (P4). **The module sets it, not the
  Wrappfile**: every Wine process is started by the module (its runner,
  its code instructions), which gives it the whole Wine
  environment (`WINEPREFIX`, `USER`, `WINEDEBUG`, the library paths) each
  time, worked out for where it runs: the tree at build, the mounted image
  at launch. wrappa has no `ENV`, and doesn't need one for this: a `RUN`'s
  environment has nothing of the builder's own, and a build-wide one would
  also reach steps that aren't Wine's, and `WINEPREFIX` differs between
  build and launch. The runner's patterns (review F18; `^wine\b` alone
  misses `wineserver`, as there's no word boundary inside it) are `wine`,
  `wine64` if a version ships it, `wineserver`, a Windows path
  (`[A-Za-z]:\\`), and the module's own `wine` binary by its path in the
  tree, so
  `RUN SharedSupport/wine/bin/wine …` can't start Wine without the
  environment;
- where a Wrappfile writes the path into a game's settings at build
  (`EDIT … --ini=Game.LoadSavePath=\users\${wine::const.user}\Documents`),
  it reads the constant rather than spelling the name out. The constant is
  substituted when the build is planned, so the file holds the plain path,
  and nothing interprets it later. A path the game writes itself is whatever
  Wine tells it, which is the same name. For the constant to always be
  right, the name is fixed by the module, and `WINE::PREFIX --create` takes no
  `--user`;
- a game that fills in a player name from the Windows user name shows
  `wrappa`;
- a prefix or registry carried over from a Second Chance app has `crossover`
  in its paths. Its saves are in stores, so they move regardless;
- to check: that Sikarugir's CrossOver-based 10.0 takes the name from `USER`
  as upstream Wine does, rather than assuming `crossover`.

Not in the wine module: AutoIt and answer files (an `installer` module), Nancy
Drew's INI rules and patches (a `nancy-drew` module), patches to Wine's own DLLs for one game (W4: Icy Tower's `keep-thread-handles`, Iji's `skip-synth-playout`), cnc-ddraw's settings (`ddraw.ini`: `windowed`, `maintas`, `hook`, each a core `EDIT --keys-must-exist` in the Wrappfile or a module that uses it, after `WINE::WINETRICKS cnc_ddraw`), Steam and Big Fish.

### Discs as drives

Rewritten 2026-11-22. Every disc is an input, a folder the caller copied
before the build: `INPUT disc-1 --kind=host-relative-path`, one for each
disc the game has, all given before the build starts. A Wrappfile never
learns mid-build that it needs another.

- **For an installer**, the discs are a drive for its step only, read
  straight from the inputs and never kept, through the module's mount
  type ([A language addition: mount types](#a-language-addition-mount-types)):

  ```dockerfile
  RUN --mount=type=wine::drive,letter=d,cdrom,source=${input.disc-1},source=${input.disc-2} \
      wine "D:\setup.exe" /s
  ```

  For several steps, the same as a `MOUNT … AS discs`, until
  `UNMOUNT discs`. Each `source=` is cloned into the tree, as a `bind`
  mount's is, which the input's path allows.
- **A merged drive** shows every disc's files in one drive, the first given
  winning where two have the same path, so an installer that asks for disc
  2 "in the drive" finds it there already. Second Chance's `--combined`
  worked this way for its games. Several `source=`s on one drive mount are
  merged; for a drive each, write a mount each. This merge is a stopgap,
  as a merged view isn't Wine's to own: if wrappa gets a merged
  view of its own (below), the merge could be the core `bind` mount's
  instead (`type=bind,source=…,source=…`), and `wine::drive` take the
  merged folder by `path=`.
- **For a game that reads its disc at launch**, the discs are added to the
  app with `ADD` and made drives with `WINE::DRIVE`, or not copied at all:
  `WINE::DRIVE` links to any folder, a store's included
  ([Drives' links](#drives-links)). There's no
  instruction for it of the module's own (`WINE::KEEP-DISCS` was dropped,
  Callum, 2026-11-22: all it did that `ADD` and `WINE::DRIVE` don't was
  the merged view, which isn't Wine's to own). A drive for each disc:

  ```dockerfile
  ADD ${input.disc-1} "C:\discs\disc-1"
  ADD ${input.disc-2} "C:\discs\disc-2"
  WINE::DRIVE d "C:\discs\disc-1" --cdrom
  WINE::DRIVE e "C:\discs\disc-2" --cdrom
  ```

  One merged drive, as `ADD` already merges a folder's contents into one
  that's there, file by file, the later replacing the earlier where two
  have the same path (so the disc whose files should win is added last):

  ```dockerfile
  ADD ${input.disc-2} "C:\discs"
  ADD ${input.disc-1} "C:\discs"
  WINE::DRIVE d "C:\discs" --cdrom
  ```

- **Both, separate drives and a merged one, without a second copy**, is the
  only case left that needs something new: a folder whose files are links
  to the files of several others, the first given winning. Nothing about
  it is Wine's (a merged view of DLC folders, of a game's patches over its
  base, of an emulator's discs), so it'd be wrappa's, or a small core
  module's, not this one's. Not for now (Callum, 2026-11-22,
  [To decide](#to-decide) 15). Until then, the two `ADD` forms above
  cover each need on its own, and APFS clones (`RUN cp -cR …`) make a
  merged copy cost nothing extra on disk, until the prefix is packed or
  the app copied to another volume.
- **What Second Chance's copy also did**: it left out extended attributes,
  modes and AppleDouble (`._`) files. A folder copied to the Mac's own
  disk has no `._` files, as APFS keeps a file's metadata itself; a hybrid
  disc's PC side can carry them, and a `RUN find … -name '._*' -delete`
  removes them, or an `ADD --exclude=<pattern>`, as Docker's `COPY` has,
  if more Wrappfiles need it. `ADD --chmod` sets modes.
- **Where the copies go is any path in the app**: in the prefix
  (`C:\discs`), compressed into the image; or outside it
  (`SharedSupport/discs`), plain files of the app, which clone from a layer
  and needn't be copied when the prefix is packed, at the cost of
  compression. Which suits a 650 MB disc better is to measure.
- **A drive is named by its letter**, as Windows names it, so `WINE::DRIVE`
  returns no handle. A drive that's only for some steps is a mount, which
  is a handle already.
- **What a copy loses**: a disc's volume label and serial number, which
  some games check. Wine reads a drive's label and serial from
  `.windows-label` and `.windows-serial` files at its root, for a drive
  that isn't a device (to check, on each Wine version the module offers).
  So (Callum, 2026-12-04, decision 10):
  - **the copy carries them**: a caller that copies a disc writes both
    files at the copy's root, as it reads the disc anyway, and `ADD`
    carries them with the rest;
  - **options override**: `WINE::DRIVE --label=<text> --serial=<hex>`, and
    the `wine::drive` mount's `label=` and `serial=`, write them at the
    drive's root, for a hand-made copy or a game whose label the Wrappfile
    knows. Where the folder can't be written when the drive is set up (a
    path of the Mac's, or a store at build), the plan fails, naming the
    option.

  ```dockerfile
  WINE::DRIVE d "C:\discs\disc-1" --cdrom --label=NANCY_DREW_6 --serial=1A2B3C4D
  ```

  If Wine doesn't read the files, this comes back for another way.
- **A disc swap a merged drive can't stand in for** (an installer that
  checks each disc's label in turn) would need the drive changed while the
  installer waits. Not proposed, and not known to be needed by any of the 39.

### Drives' links

A drive is a link in the prefix's `dosdevices` (`d:`) to its folder, and
its type in the registry. `WINE::DRIVE`'s folder may be anywhere (Callum,
2026-11-22): in the prefix, elsewhere in the app, a path of the Mac's, or a
store (`store://discs/disc-1`). The drive links to it; nothing is copied.
Picking a folder that's there on the Mac that opens the app is the
author's to get right, as it is for a `RUN` of a path of the Mac's.

```dockerfile
WINE::DRIVE d "C:\discs\disc-1" --cdrom          # in the prefix, packed into the image
WINE::DRIVE d SharedSupport/discs/disc-1 --cdrom  # elsewhere in the app
WINE::DRIVE d store://discs/disc-1 --cdrom        # a store, filled on each Mac
WINE::DRIVE d /Volumes/Drift --cdrom              # the Mac's: the author's lookout
```

- **The image records what the drive is** (its letter, its folder as
  written, its type), and the link itself is made when Wine's session
  opens and removed when it closes, at build and at launch. So no link out
  of the app is ever left in the tree, which signing would refuse
  ([cli.md § "Signing"](../cli.md#signing)), and a folder in the
  app is found wherever the app has moved to.
- **A folder inside the prefix** needs no remaking: its link is relative,
  inside the image.
- **A kept store is a launch's drive only**: a build never reaches one, so
  `WINE::DRIVE` naming one in a build fails the plan, as any `store://` path
  of a kept store does. It's written in the `LAUNCH` block instead (review
  F2).
- **A path of the Mac's the build isn't allowed to read** is left out while
  Wine runs at build. A launch makes it.
- **At build, a session's links out of the tree are exempt** from the link
  check, as a mount's are (Callum, 2026-12-04, review F11): they're made
  when the session opens and removed when it closes, before any layer is
  kept, as none is while Wine is alive. A store a link reaches is declared
  in the runner's `stores` need, so it's mounted for the session (a cache or
  session store, never a kept one). cli.md § "Signing" says so with the
  rule.
- **A folder that isn't there** when the session opens leaves the drive
  empty, and the launch log says so; it doesn't fail the launch.
- **Its kind**: relative in the app, absolute the Mac's, or a scheme's, the
  rule for any path ([paths.md](../wrappfile/paths.md)); no
  kind in [types.md](../wrappfile/types.md) names that yet
  (`APP --icon` takes the same), so one is added with the module.

### The prefix in a disk image

- **At build**, the prefix is an ordinary folder in the tree
  (`SharedSupport/wine-prefix`), so steps, layers and `C:\` paths work as
  they do today, and a Mac program can edit it by its path (R9).
- **`WINE::PREFIX --pack`** (at build end), using `hdiutil` only, which every
  Mac has:
  1. Removes Wine's per-session and per-Mac keys from the registry (P4) and
     scratch folders (`windows\temp`, the user's `Temp`).
  2. Creates a **sparse image with headroom** (APFS, case-insensitive, as
     Windows is, with a volume of, say, 64 GB that costs only what it holds)
     and copies the prefix in.
  3. Converts it to a **compressed read-only image** (`ULFO`, lzfse) at
     `SharedSupport/wine-prefix.dmg`, and removes the folder. The free space
     compresses to almost nothing, but the volume keeps its size, so a
     shadow has room to write. Without the headroom, a read-only image made
     straight from the folder is nearly full, and the program's first large
     write fails.
  4. Records the image's hash. The app's signature covers the image as a
     resource, so a changed image is noticed.
- **At launch**, opening Wine's session
  ([Sharing a Wine server](#sharing-a-wine-server)) first requires Rosetta,
  then:
  1. Takes the `prefix-data` store's lock.
  2. Clears what a killed session left (L2): `wineserver -k` on the old
     mount, then programs found by their working folder, then
     `hdiutil detach -force` of any old attachment.
  3. Attaches the image with
     `-shadow <prefix-data store>/shadow/<image hash>.shadow -nobrowse -noautoopen
     -mountpoint <fixed path for this app>`, under
     `~/Library/Caches/wrappa/wine/<app id>/prefix`. A fixed path keeps the
     Mac paths Wine writes stable between launches.
  4. Makes the links (its `wine::link` mounts, and the module's defaults)
     and composes the registry (its `wine::registry` mounts).
  5. Runs. Closing the session shuts Wine down gracefully, splits the
     registry, and detaches the image.
- **The shadow is a safety net, as Callum described**: whatever no link or
  registry layer catches still lands somewhere, out of the app.
- **A disk image in `SharedSupport/` is outside what `RUN` can reach once
  packed**, which is why a later step that reaches into `C:\` fails. An
  update (F2) unpacks it first with `WINE::PREFIX --unpack`.

**A shadow only works with the image it was made against.** It's a record of
changed blocks, so after a rebuild or update, the old shadow is meaningless
for the new image. Attaching it would corrupt what's read. So (decided,
Callum, 2026-11-15):

- the shadow is named by the image's hash, and a new image starts a new
  shadow. What invalidates a shadow is the image changing, not the app being
  rebuilt: a rebuild whose image is byte for byte the same keeps its shadow.
  That happens only if packing is restored from the layer cache (decision
  1), as `hdiutil` writes fresh ids into every image it makes. Anything
  that repacks (the layer pruned, `--cache off`, a cleared cache, a rebuild
  on another Mac) makes a new image, and the person's shadow starts fresh.
  Accepted (Callum, 2026-12-04, review F10): the launch log says a new
  shadow was started, and the module's doc says plainly that a repacked
  image starts fresh;
- other images' shadows are left alone, not deleted, so two builds of one app
  side by side each keep their own. The launch log says when a launch
  starts a new one. A shadow is only readable with its own image, so one
  whose app is gone is just space. `wrappa store list` sees only the
  `prefix-data` store as a whole. Shadows are removed only by hand, with
  the store (Callum, 2026-11-22), or one by one with the module's
  `wrappa module wine shadows` tool (decision 29);
- the person's data survives a rebuild only through stores and registry
  layers. That's what makes "link the folders a program writes to" the rule
  and the shadow only the safety net. Lint could warn when a launch has no
  `wine::link` at all.

Second Chance's plan chose per-file clones instead, which survive a rebuild
through a three-way diff. The image is simpler and needs no per-file
bookkeeping. The price is that a rebuild drops whatever was only in the
shadow.

Also to check on real Macs:

- **Notarizing.** That a `--sign` build with a nested `.dmg` in
  `SharedSupport/` notarizes, and staples.
- **Quarantine.** That a downloaded, quarantined app's image attaches,
  and Gatekeeper doesn't refuse what's on the volume.
- **Spotlight and fseventsd.** Packing writes `.metadata_never_index` and
  `.fseventsd/no_log` into the volume, so neither writes into the shadow
  or keeps the volume busy at detach; check that's enough.

- **Ownership.** wineserver refuses a prefix the account doesn't own.
  Attaching without owners should make every file appear as the person's.
- **Writes through the mount.** Wine's lack of `realpath` surprises
  (links to stores) behave as they do on a plain folder.
- **Attach time.** It should be under a second.
- **A copy of the app on a read-only volume or translocated.** This should
  now just work.
- **Wine's DLLs in the prefix, without a copy in each image** (decision 8),
  tried in this order:
  1. **Placeholders.** Replace wineboot's copies in `system32` and
     `syswow64` with Wine's small placeholder DLLs, which older Wine wrote,
     and check that Wine still loads its own builtins from
     `SharedSupport/wine`. Check this on each version the module offers, with
     a game that checks a DLL's version or size, and an installer that
     replaces a system DLL. If it works, the image needs no links.
  2. **Links**, if placeholders don't work: links through the fixed link
     beside the mount point, as decision 8 describes.
  3. **Neither**: each image keeps its own compressed copy, as now.

### Rosetta: a core module of its own

Wine is x86_64, so on Apple silicon it needs Rosetta. Second Chance builds
the whole app as x86_64 so that opening it makes macOS offer to install
Rosetta. Every app then needs Rosetta, Wine or not, and the launcher runs
translated. Instead (Callum, 2026-11-15):

- **The app is native**: the launcher is universal, as wrappa's release
  builds it
  ([implementation-notes.md § "The package's layers"](../implementation-notes.md#the-packages-layers)),
  and an app that needs no x86_64 code never needs Rosetta.
- **Starting an x86_64 program from a native one doesn't offer Rosetta**,
  as far as is known: `posix_spawn` fails with "Bad CPU type in executable"
  (`EBADARCH`). Only Launch Services, opening an app whose code is all
  x86_64, shows the prompt. To check on a Mac without Rosetta (a VM).
- **So a tiny x86_64-only app**, whose executable just exits, is opened
  through Launch Services when Rosetta is missing, to have macOS offer it.
- **That's a core module of its own, `rosetta`**, not the wine module's, so
  any module that runs x86_64 code uses it the same way (Callum,
  2026-11-15). The wine module `USE`s it.

**`ROSETTA::REQUIRE`**: "what follows needs Rosetta". A code instruction,
usable in a build and a launch, doing different things in each:

- **In a build**, it puts the helper in the tree, at
  `Contents/Helpers/Install Rosetta.app`, unless it's already there, so any
  number of modules can require it. On Apple silicon, it also checks the
  Mac that builds has Rosetta (`arch -x86_64 /usr/bin/true`, which fails
  without it), as the steps after it may run x86_64 code. The check is the
  step's work, run when the build reaches it, not when planned, as planning
  reads only the Mac's listed facts (`${platform.…}`), and Rosetta isn't one
  (Callum, 2026-12-04, review F26). A build never asks anything
  ([cli.md § "wrappa build"](../cli.md#wrappa-build)), so
  without Rosetta the step fails, saying
  `softwareupdate --install-rosetta --agree-to-license` installs it.
  `WINE::INSTALL` requires it straight after Wine's download, before any
  Wine step.
- **In a launch**, on Apple silicon, it checks for Rosetta. Without it:
  1. it opens the helper through Launch Services (`NSWorkspace`), which
     shows macOS's own "install Rosetta" prompt and asks for the admin
     password itself;
  2. the loading window says it's waiting for Rosetta, and the step waits
     until the check passes, with no time limit, as other launch waits;
  3. if the person declines (opening the helper fails), the launch fails
     with a message saying the app needs Rosetta, and how to get it.

  Used in a launch whose app has no helper (no `ROSETTA::REQUIRE` in its
  build), it fails the plan.
- **On an Intel Mac** it checks nothing, and does nothing at launch. The
  helper is still added, as the app may be opened on Apple silicon.
- **The helper is built in wrappa's CI** and ships prebuilt in the module:
  a few hundred bytes of x86_64 code that exits, and an `Info.plist`.
  Nothing on the building Mac compiles it. It's signed with the rest of the
  app, inside out. It can't be a slice of a system binary such as
  `/usr/bin/true`, as that's Apple's to distribute.
- **A caller's own launcher** (`APP --executable`) does the launch half
  itself, with the helper the build put in the app; the library could offer
  the check and the opening.

**In the wine module**: `WINE::INSTALL` uses `ROSETTA::REQUIRE` in the
build, which adds the helper and checks the building Mac. At launch, opening
Wine's session requires it, so a launch that never runs Wine never asks for
Rosetta (Callum, 2026-11-15). A Wrappfile never writes it for Wine. One
that runs some other x86_64 program can `USE rosetta` and write it itself.

### Links: stores in the prefix

Rewritten 2026-11-22 as a mount type, the module's `wine::link`, in place
of the runner's `--link` option
([A language addition: mount types](#a-language-addition-mount-types)):

```dockerfile
STORE saves
STORE iji-files

LAUNCH
  RUN --mount=type=wine::link,source=store://saves,target="C:\users\wrappa\Documents" \
      --mount=type=wine::link,source=store://iji-files,target="C:\Iji\*.ini" \
      --mount=type=wine::link,source=store://iji-files,target="C:\Iji\*.sav" \
      wine C:\Iji\Iji.exe
END
```

- **Why a mount**: a link is a store placed in the prefix for as long as
  something uses it, which is what a mount is. As one, it gets a mount's
  lifetime (one step, or `MOUNT` to `UNMOUNT`), its handle, its place in
  the plan and in each step's key, and the same syntax at build and launch.
  It also leaves the runner's options to running programs.
- **`source=` is a path**: a store's (`store://saves`, or a folder in one,
  `store://sign-in/config`), which links write to
  ([A language addition: `store://`](#a-language-addition-store)), or a
  folder in the app, linked read-only. A `store://` path names the store
  where the plan can see it, so the launcher knows from the launch which
  stores it reads, and makes, checks and locks them before the first step,
  which a folder's path given as `${store.saves}` couldn't tell it.
- **`target=` is a Windows path**, of the module's own kind, resolved by
  the handler when the link is placed, against the prefix in the tree at
  build and the attached image at launch (review F1). Unlike a core `store`
  mount's, it may exist: the type declares that it replaces its target, so
  wrappa moves the folder aside while the link is in place and puts it
  back after (review F3).
  Options are quoted with double quotes, as the line grammar takes no
  others.
- **A folder link** replaces the folder with a link to the store. What was
  in the folder seeds an empty store the first time (at launch, as a
  launch seeds a store itself), so defaults the build put there aren't
  lost.
- **A file-pattern link** (`target="C:\Iji\*.ini"`) links each matching file
  in that folder into the store. A link can't catch a file the program
  makes new in the folder, so when the session closes, new files that match
  are moved into the store and linked, as the registry is split. After a
  crash, the next launch sweeps first, from what the shadow kept (Callum,
  2026-12-04, review F13). Until then, a new file is in the folder, which
  at launch is the shadow. It replaces Second Chance's `files=`, for
  games that write beside their exe. A pattern is one segment, the last;
  the earlier `:*.ini;*.sav` form clashed with `C:` (GAP-22).
- **A store as a drive letter** (D6, GAP-23) is a `WINE::DRIVE` of the
  store in the `LAUNCH` block, as a kept store is a launch's only (review
  F2): `WINE::DRIVE a store://saves --seed="C:\webmaster-a"`, `--seed` the
  folder in the app that fills the store when it's empty. Once mounts are
  taken at launch, a `wine::drive` mount takes the same
  (`source=store://saves,seed=…`), for some steps only.
- **The module's defaults**, unless turned off: `C:\windows\temp` and the
  user's `Temp` go to the module's `temp` store (retention `cache`, so
  `wrappa store remove` or a janitor can wipe it), and nothing else. These
  are made by the session, not written as mounts. At build they link to
  a temporary folder of the session's own, removed when it closes, so an
  installer's temp files never reach a layer, and no store's contents enter
  a step's key.
- **At build**, the same mount works on the prefix in the tree, for a
  cache or session store; a kept store is never reached by a build
  ([stores.md](../wrappfile/stores.md)), so the links to the
  person's saves are a launch's only.
- **At launch**, the link is made in the attached image, so its writes go
  to the shadow, never the app, and it's made again at each launch, so it's
  always current. **This needs mounts at launch**, which the spec doesn't
  have yet ([A language addition: mount types](#a-language-addition-mount-types)).
  Until it does, the launch side of links waits, as the launch side does
  generally ([Shape](#shape)): Second Chance's launcher makes its links
  itself, through the library.

### The registry, in layers

Wine reads exactly three files (`system.reg`, `user.reg`, `userdef.reg`) and
writes them back whole. So the layering is done around it, as Second Chance's
registry-sources plan worked out:

- **A layer is a `.reg` file and what it owns.** It uses regedit's format
  (`REGEDIT4`), which can express deletions (`[-key]`, `"name"=-`), unlike
  Wine's own save format. "What it owns" is a list of keys, or
  values in a key, matched without case; a 32-bit view is included unless
  `include-32-bit=false`. A layer is a mount,
  `type=wine::registry,source=<file>,owns=<key>`, `owns=` given once for
  each key it owns (Callum, 2026-11-22). A key holding a comma, or a single
  value, takes the expression form (Callum, 2026-12-04, review F4): `owns`
  a list, each entry a key or `{key, value}`, so a value's name may hold
  `:`:

  ```dockerfile
  RUN --mount={type: "wine::registry", source: "store://settings/registry.reg", owns: ["HKCU\Software\Her Interactive", {key: "HKLM\SYSTEM\MountedDevices", value: "\DosDevices\C:"}]} \
      wine 'C:\Game.exe'
  ```
- **Only what matters gets a layer, as with files** (Callum, 2026-11-15). A
  Wrappfile declares the registry it cares about (a game's settings, a
  sign-in) as layers in stores, as it links the folders it cares about.
  Everything else stays where Wine writes it, in the prefix's three files,
  which are in the shadow, and is of the shadow's importance: kept between
  launches, and dropped with the shadow when the image changes. There's no
  catch-all layer.
- **The stack, bottom to top**: the registry files as the prefix holds them
  (the image's, with whatever earlier launches left in the shadow), then
  each `wine::registry` mount in the order placed.
- **Composing**: before wineserver starts, each layer's keys are written into
  the three files in the mounted prefix. A layer has the final say on what
  it owns: what it owns is cleared first, so a value it doesn't hold is
  gone, whatever the shadow had. What came from where is recorded.
- **Splitting**: after the session ends (and after each of Wine's 30 s saves,
  for crash safety), the three files are compared with what was composed.
  Each difference a layer owns goes to the topmost one that owns it, written
  under a lock and compare-and-set, so two apps sharing a layer don't
  overwrite each other. Differences no layer owns aren't split at all: they
  stay in the files, in the shadow. A save found unsplit at the next launch
  (after a crash) is split first, which works because the shadow kept it.
- **What this saves**: Second Chance's plan needed rules for a rebuild that
  changed a value the person had also changed (an override per value, with
  a hash of the base it replaced). Here a declared layer always wins, and
  everything else is reset along with the shadow, so there's nothing to
  reconcile.
- **Wine's own per-session keys** (fonts, displays, audio devices, mounted
  devices, host name, `Volatile Environment`) are rewritten by Wine at every
  start. They stay in the shadow like any other undeclared change, and
  `WINE::PREFIX --pack` keeps them out of the image (P4).
- **`MachineGuid` is the module's own layer**, in `wine::prefix-data`, as a
  DRM or trial may key on it. So it stays the same for one person across
  rebuilds, and differs between people. A layer clears what it owns, so
  an empty one would remove the value: on the first launch, when
  `identity.reg` is missing, the module makes a new GUID and writes it
  there before composing.
- **Finding what matters**: a porter can't declare a key they don't know
  about. The module's `wrappa module wine audit <app>` tool lists what's in an
  app's shadow and differs from its image, both files and registry values,
  after playing, saving and changing a setting (Callum, 2026-12-04,
  decision 29). It's like Second Chance's write audit, but read from the
  shadow afterwards. Anything listed that matters gets a link or a layer.
  The work is the library's, so Second Chance's tools can show the same.
- **At build** a step can have layers too, which is the Steam case (S5).
  In a Steam module, whose sign-in serves every game that imports it:

  ```dockerfile
  # modules/steam.wrappfile
  MODULE com.example.steam
  STORE sign-in --retention=cache --shared-by=module --exclusive

  REGISTER INSTRUCTION install-client
    RUN --network=default \
        --mount=type=wine::link,source=store://sign-in/config,target="C:\Program Files (x86)\Steam\config" \
        --mount={type: "wine::registry", source: "store://sign-in/registry.reg", owns: [{key: "HKCU\Software\Valve\Steam", value: "AutoLoginUser"}]} \
        wine "C:\Program Files (x86)\Steam\steam.exe" -silent
  END
  ```

  The step's value is merged in before it runs, and taken out of the tree's
  registry into the store after it, so no layer and no app holds it. At
  launch, the same mount and layer are written again. With `store://`,
  the store holds Steam's `config` folder and the layer's `.reg` file side
  by side, with no second mount of it, and no file of wrappa's among
  Steam's.
- **A build never reaches a kept store**, so a sign-in a build uses has
  to be a cache store, which can be cleared, signing the person out
  (GAP-3). That's the stores' rule, not the module's to change.
- **Without** a `wine::registry` mount, a build step's registry changes stay in
  the tree's registry as today, so the base layer is simply what the build
  made.

### Stores the module declares

The module states its id with `MODULE` (chosen when it's written, as a
module's author chooses one), and declares these at its top level, so
they're owned by that id, one for each app, whatever an importer calls the
module ([stores.md](../wrappfile/stores.md)). A store declared in
one of its instructions' bodies would be the app's instead.

| Store | Retention | Shared by | Holds |
| --- | --- | --- | --- |
| `wine::prefix-data` | keep | app | What the person's copy of the prefix adds to the app's: `shadow/` (a shadow for each image, named by its hash, holding every change nothing declared, registry included) and `identity.reg` (the `MachineGuid` layer) |
| `wine::temp` | cache | app | `C:\windows\temp` and the user's `Temp` |
| `wine::gstreamer` | cache | app | GStreamer's plugin registry for the app's copy of Wine (L10) |

- **One `prefix-data` store**, with a lock (`--exclusive`, as a shadow can
  only be attached once; a second launch of the app waits for it, as any
  launch waits for a lock, with no limit
  ([stores.md § "How a lock is held"](../wrappfile/stores.md#how-a-lock-is-held))). `wrappa store remove <module id>::prefix-data` resets the
  person's prefix as a whole. With no catch-all registry layer, nothing in
  it is of more than cache importance except `identity.reg`: what matters
  is in the Wrappfile's own stores. A lingering `wineserver` never holds
  its lock, as the lock's file is opened close-on-exec
  ([stores.md § "How a lock is held"](../wrappfile/stores.md#how-a-lock-is-held)).
- **The launch reads these without a `${store.…}`**: the runner's work
  uses them, not the Wrappfile. So the runner declares them among its
  needs, in a `stores` need (`store://prefix-data`, written to), and the launcher makes,
  checks and locks them before the first step, as for any store a launch
  names (decided, Callum, 2026-11-22; [To decide](#to-decide), 4).
- **GStreamer's registry** is GStreamer's cache of what its plugins offer.
  The GStreamer bundled with Wine plays a game's video and music (Wine's
  `winegstreamer`, behind DirectShow and Media Foundation). On first use, it
  loads every plugin to list its elements and formats, and writes the result
  to one file, with each plugin's path and modification time. By default
  that file is shared by the whole account
  (`~/.cache/gstreamer-1.0/registry.x86_64.bin`), so each app's copy, at
  its own path, finds the file doesn't match, and rescans. Under Rosetta that
  took about a minute inside the game. `GST_REGISTRY` gives each app its own
  file. It can't ship in the app, as its paths change when the app is
  moved, and it must be writable. So it lives in a cache store, keyed by
  the Wine copy's path within it, and it can be rebuilt at any time.
  It's warmed before the game starts, in parallel with the rest of the
  launch. **At build** too: a step's `HOME` is its own temporary folder, so
  each Wine step, wineboot included, would rescan for a minute under
  Rosetta. So the runner points `GST_REGISTRY` into the `gstreamer` cache
  store, mounted for each Wine step (review F17), declared in its `stores`
  need as out of the key, `{"path": "store://gstreamer", "write": true,
  "in-key": false}` (Callum, 2026-12-04, decision 28): its contents aren't
  fingerprinted into the step's key, as the registry only saves a rescan
  and changes nothing a step writes. Only a `cache` store, and only through
  a handler's `stores` need, may be out of the key; a Wrappfile's own
  mount of a store never is.
- **No store of prepared Wine**: the download cache keeps each Wine
  archive, and the layer cache keeps `WINE::INSTALL`'s result. To share
  that layer between Wrappfiles, whatever they do first, the module
  offers a stage for each version to build `FROM` (`FROM wine::v10`), so the
  install is the same steps from the same start in every Wrappfile. The
  spec's examples build `FROM wine::prefix`; they follow the module's stage
  names once its doc is written.

### How a Wrappfile reads

```dockerfile
USE wine

INPUT disc-1 --kind=host-relative-path
INPUT disc-2 --kind=host-relative-path
STORE saves
STORE settings

STAGE game FROM wine::v10
  WINE::PREFIX --create
  ADD ${input.disc-2} "C:\nancy-drew-disc"
  ADD ${input.disc-1} "C:\nancy-drew-disc"
  WINE::DRIVE d "C:\nancy-drew-disc" --cdrom
  RUN --mount=type=bind,source=assets/disc.iss,target="C:\setup.iss" \
      wine 'D:\setup.exe' /s /f1'C:\setup.iss'
  EDIT --registry="HKCU\Software\Wine\AppDefaults\Game.exe\DllOverrides\comdlg32=native,builtin"

  ON BUILD END
    RUN rm -rf "SharedSupport/wine-prefix/drive_c/Program Files (x86)/Nancy Drew/Setup Files"
  END

  LAUNCH
    RUN --graphics=direct-draw --mouse=grab-early \
        --mount=type=wine::link,source=store://saves,target="C:\users\wrappa\Documents" \
        --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\Her Interactive" \
        wine 'C:\Program Files (x86)\Nancy Drew\Game.exe'
  END
END
```

At the end of the build, the game's `ON BUILD END` runs first, and then the
prefix is packed. The game reads disc 2 at launch, so both discs are kept;
a game that needs its discs only to install mounts them on the installer's
`RUN` instead (`--mount=type=wine::drive,…`), and keeps nothing.

### Mapping

| Needs | Met by |
| --- | --- |
| W1–W3, W5 | `WINE::INSTALL` |
| W4 | Not the module's: a Wrappfile or another module patches Wine's DLLs in the tree after `WINE::INSTALL`, with a code instruction of its own |
| W6 | `ON BUILD END` is inherited only through `FROM` |
| P1–P3, P4 | `WINE::PREFIX --create`, `--pack` |
| P5, P6, P7 | `WINE::WINETRICKS` (`cnc_ddraw` among its verbs), core `EDIT --ini` with the path scheme, `EDIT --registry` |
| D1, D2 | Inputs the caller copied; a `wine::drive` mount at build; `ADD` and `WINE::DRIVE` for launch, a merged drive by `ADD`ing each disc into one folder. "Data only" is only partly met: `ADD --chmod` sets files and folders alike (`644` makes folders untraversable, `755` makes every file executable), and what `ADD` does with extended attributes isn't specified |
| D3 | A `wine::drive` mount with `path=` |
| D4 | `WINE::DRIVE` |
| D5 | The runner, given a C: path |
| D6 | `WINE::DRIVE` of a store in the `LAUNCH` block, with `--seed` |
| R1, R2, R4–R8 | The command runner and its options, `START wineserver` |
| R3 | `WINE::BUSY-SIGNAL`, `STALLED`, `PROCESS --window`, with `--fail-when` and `--done-when` |
| R9 | The prefix stays a folder until the build's end |
| L1–L7, L10 | The command runner at launch, and its options |
| L11 | App Nap is already the launcher's ([app-runtime.md § "Launching"](../app-runtime.md#launching)). The notch variable is set on the process that shows the game's window: a runner can't set anything on the launcher, so it's the library's to set where Wine starts, and Second Chance's launcher's for an app with `APP --executable` |
| L8 | Not yet. The runner would need a "watch this exe instead" option, and a watchable for a Windows process (GAP-2, 17); side-by-side launch steps are a `START` in the `LAUNCH` block. |
| L9 | Not the module's: what's good for everyone is patched into the `wine-mac-binaries` flavour the module uses; what's one program's is its Wrappfile's |
| S1–S5 | The image and shadow, `wine::link` mounts, registry layers, the module's stores |
| S6 | The shadow keeps everything, and the module's `wrappa module wine audit` tool finds it, through tools, a new extension point (decision 29) |
| F1 | `ON BUILD END` |
| F2 | `WINE::PREFIX --unpack` |

## To decide
1. ~~**`ON BUILD END`**~~: decided (Callum, 2026-11-22): `ON BUILD END`,
   last-registered first, inherited through the target's `FROM` chain
   only, and cached as one layer
   ([A language addition: `ON BUILD END`](#a-language-addition-on-build-end)).
   Its launch twins are parked.
2. ~~**A rebuild drops the shadow's contents.**~~ Accepted (Callum,
   2026-11-15), with links and layers as the rule. The shadows are named by
   image hash inside the app's `prefix-data` store, as above; the old
   option of a store shared by each build went with the stores' rewrite,
   which shares by `app` or `module` only.
3. ~~**The image's format**~~: decided (Callum, 2026-11-22): sparse with
   headroom, then compressed read-only (`ULFO`, lzfse). To measure still:
   random reads on a large game, and attach time with a shadow.
4. ~~**Wine's launch session**~~: decided (Callum, 2026-11-22): a started
   `wineserver`, as in [Sharing a Wine server](#sharing-a-wine-server),
   with links and registry layers as mounts. The module's own stores it
   reads (`prefix-data`, `temp`, `gstreamer`) are declared among the
   handler's needs, in a need of their own, `stores`, as `fs-access` only
   reads and runs: `{"stores": [{"path": "store://prefix-data", "write": true}]}`.
   The launcher makes, checks and locks them as it does any store a launch
   names. At launch only for a kept store, as a build never reaches one;
   `temp` and `gstreamer`, cache stores, may be declared at build too,
   where they're mounted (review F12).
5. ~~**Registry layers**~~: decided (Callum, 2026-11-22): a mount type,
   `wine::registry`, at build and launch
   ([The registry, in layers](#the-registry-in-layers)).
6. ~~**In-process helpers**~~: left out of the module (Callum, 2026-11-15).
   The changes good for everyone go into the `wine-mac-binaries` flavour it
   uses, and the rest are a Wrappfile's.
7. ~~**Winetricks**~~: the module runs the pinned script, its downloads made
   by wrappa through a stand-in `curl` and `unlisted-downloads` (Callum,
   2026-11-15; the protocol change is in the spec). The script is
   downloaded by the step, pinned: the module's default URL and checksum
   for a tagged release, which a Wrappfile can override with `--script=`
   and `--checksum=` (Callum, 2026-11-15). `cabextract` is Homebrew's
   bottle, chosen for the Mac that builds (Callum, 2026-11-15): on an Intel
   Mac, 1.11 (the last with Intel bottles); on Apple silicon, the latest
   (1.12 now). The module pins each bottle's SHA-256, so "latest" means the
   newest the module pins, moved on with its releases. Of a version, the
   bottle used is the one for the newest macOS not newer than the Mac's
   (`arm64_sequoia` on macOS 15, `arm64_tahoe` on 26). 1.12 has none
   before macOS 15, so an Apple silicon Mac on macOS 11 to 14 takes 1.11's.
   It's downloaded by the step, kept in the download cache, and never in the
   app. What was found:
   - **Homebrew's bottles can be downloaded without `brew`**: anonymous
     token from `ghcr.io/token?scope=repository:homebrew/core/cabextract:pull`,
     then the blob by its SHA-256 (checked 2026-11-15). Each is a `.tar.gz`
     with `cabextract/<version>/bin/cabextract`, linking only `libSystem`
     and `libiconv`, ad hoc signed, `any_skip_relocation` (no paths to
     rewrite). GPL-3.0, its `COPYING` inside. The blob wants an
     `Authorization` header, which `ADD` can't send (GAP-10), so the module
     downloads it through its own handler, or a path scheme for `ghcr`.
   - **Which**: 1.12's are arm64 only, for macOS 15 and later. 1.11 has
     arm64 from macOS 11 (`arm64_big_sur`) and Intel from macOS 11
     (`big_sur`) to 14. So 1.11's `arm64_big_sur` and `big_sur` bottles,
     pinned, cover every Mac from Big Sur. Homebrew keeps old bottles, but
     doesn't promise to.
   - **Second Chance's**, from the Sikarugir template: x86_64 only, macOS
     10.14 and later. It runs on Apple silicon only under Rosetta, which Wine
     needs anyway.
   - **MacPorts** publishes binary archives too (`packages.macports.org`),
     not checked: the listing refused a script.
   - **Building it in wrappa's CI** (universal, from cabextract.org.uk's
     pinned source) is the fallback that depends on nobody.
   - **A stand-in on macOS's `tar`**: still to test that libarchive reads
     the `.cab`s winetricks verbs fetch, and that the options winetricks
     passes can be mapped: mostly `-d <folder>` (about 230 uses), then `-F
     <pattern>`, `-q` and `-l`. `ADD --unpack` already claims `.cab` as one
     of macOS's own formats, untried.
8. ~~**Wine in every app, or one shared copy?**~~ In every app (Callum,
   2026-11-15), relying on APFS clones (layers off layers, and the finished
   app off the last layer) so apps share Wine's blocks on disk. The 250 MB
   is the download. Webmaster's app holds 1.1 GB of Wine (754 MB
   `SharedSupport/wine`, 348 MB `Frameworks`) and a 790 MB prefix. Where
   clones stop sharing:
   - **Signing rewrites every Mach-O file** it signs, so those blocks become
     the app's own. That's about 320 MB of Webmaster's Wine, the
     programs and libraries. The PE DLLs (the rest) aren't signed, and
     stay shared. With ad hoc signing, files `WINE::INSTALL` already signed
     ad hoc could be left as they are, and sharing kept. That would differ
     from [cli.md § "Signing"](../cli.md#signing)'s "a file
     that's already signed is signed again", for ad hoc only, and the
     entitlements would have to be the same ones the files were signed
     with. A `--sign <identity>` build has to sign them again. Decided
     (Callum, 2026-11-22): an ad hoc build skips them when their
     entitlements match, an exception to that rule, recorded in cli.md's
     deviations when this is specced.
   - **The prefix image shares nothing**: packing copies and compresses the
     prefix. 339 MB of Webmaster's prefix is `drive_c/windows`, mostly
     wineboot's copies of Wine's own DLLs, so each app carries its own,
     compressed. To find out: whether the prefix can leave those out of the
     image and reach Wine's own (as links into `SharedSupport/wine`) without
     Wine noticing, or whether Wine accepts its old small placeholder
     DLLs there and loads its own builtins anyway. If links: the image is
     mounted outside the app, so a link can't be relative to the app, and
     the app can move. So every link in the image points through one
     fixed link beside the mount point
     (`~/Library/Caches/wrappa/wine/<app id>/wine`), which each launch
     points at its app's `SharedSupport/wine` before attaching. Nothing in
     the image or the shadow changes when the app moves. Two copies of one
     app at different paths can't run at once (the `prefix-data` store's
     lock), so the one launching owns that link.
   - **Another volume, a copy or a download** is full size, as any copy is.
9. ~~**The library**~~: decided (Callum, 2026-12-04): a product of this
   package, depending on none of wrappa's other targets
   ([Shape](#shape)). When: the build side first (Callum, 2026-11-22): the library
   gets its launch-time functions now, for Second Chance's launcher, and
   the module's launch side waits for launch mounts.
10. ~~**Disc labels**~~: decided (Callum, 2026-12-04): the caller's copy
    carries `.windows-label` and `.windows-serial`, and `--label` and
    `--serial` override ([Discs as drives](#discs-as-drives)). Still to
    check: that each of the module's Wine versions reads the files.
11. ~~**The module's id**~~: decided (Callum, 2026-11-22): the module's
    author chooses it, in any scheme; now in the spec
    ([instructions.md § "MODULE"](../wrappfile/instructions.md#module)).
    The wine module's own is chosen when it's written.
12. ~~**Mount types**~~: decided (Callum, 2026-11-22): adopted, with mounts
    at launch, for a target outside the app, specified at the same time
    ([A language addition: mount types](#a-language-addition-mount-types)).
    How a type says it can be used at launch is the `used-in` every
    handler declares
    ([executable-handlers.md § "Where it can be used"](../extensions/executable-handlers.md#where-it-can-be-used)).
    Quoting is decision 21. The protocol provider is designed with the
    spec.
13. ~~**Where kept discs go**~~: decided (Callum, 2026-11-22): wherever
    the author chooses. `WINE::DRIVE` links to its folder, in the app, the
    Mac's or a store, and never copies it; a folder that isn't on the Mac
    that opens the app is the author's mistake, as a `RUN` of a path of
    the Mac's can be ([Drives' links](#drives-links)). The module's docs
    show the patterns: `ADD` into `SharedSupport/discs/` for a disc bundled
    in the app, a store for one supplied on each Mac.
14. ~~**`store://`**~~: decided (Callum, 2026-11-22): adopted, taken in
    every `host-relative-path` slot, in handlers' path options and as the
    core `store` mount's `source=`; a build reads a store with it only as a
    mount of it could, so never a kept store
    ([A language addition: `store://`](#a-language-addition-store)).
15. ~~**A merged view, generically**~~: not for now (Callum, 2026-11-22):
    `ADD`ing each disc into one folder is enough. If a need appears, a
    merged `bind` mount first.
16. ~~**Wine's services and a `RUN`'s clean-up**~~: decided (Callum,
    2026-11-22): the runner's work reports the process ids of what a
    command started that belongs to a started process (Wine's services,
    to the started `wineserver`), and wrappa hands them over to it: the
    `RUN`'s clean-up leaves them, and they're stopped with the process.
    It's a protocol message, specified with
    [processes-and-mounts.md § "Not decided yet"](../wrappfile/processes-and-mounts.md#not-decided-yet)'s
    question.
17. ~~**Steam's sign-in at build**~~ (GAP-3): accepted (Callum,
    2026-11-22): it lives in a cache store, and a person whose cache is
    cleared signs in again.
18. ~~**`C:\…` at launch**~~ (review F1): decided (Callum, 2026-12-04):
    the module's own slots take a Windows path as written, a kind the
    module reads its own way, declared as `text`, and resolve it when used,
    against wherever the prefix is then; a core slot given one in a launch
    fails the plan ([Instructions](#instructions)).
19. ~~**A kept store as a drive**~~ (review F2): decided (Callum,
    2026-12-04): a launch's only, by `WINE::DRIVE` in the `LAUNCH` block
    (Callum's note) or, once mounts are taken at launch, a `wine::drive`
    mount there with `seed=` ([Drives' links](#drives-links)).
20. ~~**A link's target that exists**~~ (review F3): decided (Callum,
    2026-12-04): a mount type may declare that it replaces its target,
    which wrappa moves aside while the mount is in place and puts back,
    recorded as an exception in instructions.md § "RUN" and
    processes-and-mounts.md
    ([A language addition: mount types](#a-language-addition-mount-types)).
21. ~~**Quoting in mount settings**~~ (review F4): decided (Callum,
    2026-12-04): `--mount=` and `MOUNT` also take an expression, an object;
    `owns` entries are a key or `{key, value}`, and the 32-bit view is
    `include-32-bit` ([The registry, in layers](#the-registry-in-layers)).
22. ~~**States in `ON BUILD END`**~~ (review F6): decided (Callum,
    2026-12-04): end steps may change states, in run order, and a launch
    sees them after the last end step
    ([A language addition: `ON BUILD END`](#a-language-addition-on-build-end)).
23. ~~**`wineserver -w` beside a persistent server**~~ (review F8): decided
    (Callum, 2026-12-04): the runner waits by Wine's process list, as the
    shutdown checks, with Second Chance's shutdown code read for the race
    it handles; `WINE::WINETRICKS` gets a stand-in `wineserver` whose `-w`
    does the same ([Sharing a Wine server](#sharing-a-wine-server)).
24. ~~**Shadows and the layer cache**~~ (review F10): accepted (Callum,
    2026-12-04): a repacked image starts a new shadow; the launch log says
    so, and the module's doc says it plainly
    ([The prefix in a disk image](#the-prefix-in-a-disk-image)).
25. ~~**Links out of the tree at build**~~ (review F11): decided (Callum,
    2026-12-04): a session's links are exempt from the link check, as a
    mount's are, with the stores they reach declared in the runner's
    `stores` need and mounted. The temp defaults link at build to a
    temporary folder of the session's own, so no store's contents enter a
    step's key ([Drives' links](#drives-links)).
26. ~~**New files matching a file-pattern link**~~ (review F13): decided
    (Callum, 2026-12-04): swept into the store when the session closes,
    and after a crash at the next launch's start
    ([Links: stores in the prefix](#links-stores-in-the-prefix)).
27. ~~**Rosetta and the plan**~~ (review F26): decided (Callum,
    2026-12-04): `ROSETTA::REQUIRE` checks when the build reaches it, as
    the step's work ([Rosetta](#rosetta-a-core-module-of-its-own)).
28. ~~**The `gstreamer` store in a step's key**~~: decided (Callum,
    2026-12-04): a handler's `stores` need may declare a cache store out
    of the key (`"in-key": false`), so it's mounted but not fingerprinted
    ([Stores the module declares](#stores-the-module-declares)).
29. ~~**Seeing what a person's prefix holds**~~ (S6, and listing shadows):
    decided (Callum, 2026-12-04): a way for modules to add CLI commands, a
    new extension point, so the module offers `wrappa module wine audit <app>`
    (what the shadow changes from the image, files and registry values)
    and `wrappa module wine shadows <app>` (each shadow, its size, whether its
    image is in an app here, and removing one under the store's lock). The
    work is library functions, which Second Chance's tools can call too.
    Designed (Callum, 2026-12-04): `REGISTER TOOL`, run as
    `wrappa module <module> <tool>` (a core module's name or a path, as
    `USE` names it), unsandboxed as a launch is, its arguments, options
    and returned value given by a signature, so the CLI parses and prints
    them and the Swift API returns the value. So the wine module's are
    `wrappa module wine audit` and `wrappa module wine shadows`.

## When it's decided

As [AGENTS.md](../../AGENTS.md) asks of a plan, with the spec changes
the decisions need (review F20):

- [x] `docs/modules/wine.md` and `docs/modules/rosetta.md`, each with a row
  in AGENTS.md's table; `wine://` given a row in paths.md's "Schemes the
  core modules add".
- [x] Mount types: `REGISTER MOUNT-TYPE` in
  `docs/extensions/extension-points.md` ("six extension points" becomes
  seven, and the `REGISTER` keyword list), its provider and actions in
  `extension-protocol.md` and `executable-handlers.md`, a glossary entry.
  A type's own kinds for its settings (decision 18), and a type that
  replaces its target, an exception to instructions.md § "RUN"'s "a mount
  never hides a file" and processes-and-mounts.md's (decision 20).
- [x] A mount as an expression: `--mount={…}` and `MOUNT = {…}` in
  syntax.md and instructions.md (§ "RUN", "MOUNT") (decision 21).
- [x] Mounts at launch, which the spec now refuses everywhere:
  instructions.md (§ "LAUNCH", "The block form", "MOUNT", "RUN"),
  stores.md § "At launch", app-runtime.md's deviations row,
  executable-handlers.md § "In a launch" ("It mounts nothing") and
  processes-and-mounts.md § "In a `LAUNCH` block".
- [x] `RUN --mount` staying, in processes-and-mounts.md § "Not decided
  yet" and instructions.md § "RUN"; and decision 16's protocol message
  for handing a process's children to a started process.
- [x] `store://`: beside `stage://` in `docs/wrappfile/paths.md`, `store`
  reserved in extension-points.md § "Its name and forms", stores.md,
  isolation.md (`ADD store://…`), the `stores` need in the protocol's
  needs table, a glossary entry.
- [x] `ON BUILD END`: instructions.md (§ "ON"), blocks-and-scope.md,
  layers.md (its layer), planning.md (how the plan shows it),
  execution-model.md (where it is in the run order), states-and-signals.md
  (end steps may change states, and a launch sees them after, decision
  22), `BUILD` reserved, a glossary entry, a row in second-chance.md's
  deviations.
- [x] A store out of the key: the `stores` need's `in-key`, for a cache
  store only, in stores.md, layers.md and the protocol's needs table
  (decision 28).
- [x] Module commands, as tools (`REGISTER TOOL`, `wrappa module`): a new extension point, in extension-points.md,
  extension-protocol.md, executable-handlers.md and cli.md, a glossary
  entry (decision 29).
- [x] types.md: a kind for "any path" (`WINE::DRIVE`'s folder, and
  `APP --icon`'s).
- [x] cli.md § "Signing": the ad hoc exception (decision 8), with a row in
  its deviations; and a Wine session's links out of the tree exempt from
  the link check while it's open, as a mount's are (decision 25).
- [x] swift-api.md's public products: the Wine library, a product of the
  package depending on none of wrappa's other targets (decision 9).
- [x] New terms (shadow, registry layer) in `docs/glossary.md`; the
  launch session is called Wine's session in wine.md, not a term of the
  spec's.
- [x] The spec's Wine examples brought in line with the module: its stage
  names (`wine::prefix` vs `wine::v10`), the path scheme's `--to` (spec
  `SharedSupport/prefix/drive_c`, plan `wine-prefix`), its stores
  (`wine::prefix-cache` vs `prefix-data`), extension-protocol.md's
  `WINE::MOUNT-DRIVE`, which copies a drive where `WINE::DRIVE` links,
  and `docs/building/planning.md`'s `WINE::RUN`, which doesn't exist.
- [ ] Tests for every requirement the docs state, citing them, when the
  module is implemented.
- [x] This plan copied to `docs/historical-plans/YYYY-MM-DD-wine-module.md`.
