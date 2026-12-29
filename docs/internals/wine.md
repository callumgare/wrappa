# Wine inside wrappa

For people working on wrappa: how the wine module runs Wine, how host mode shows its
windows, and what the spikes behind them found. What an author writes is in
[wine.md](../modules/wine.md), and what a caller's launcher relies on in the articles
`OwnLauncher.md` (`WineKit`) and `HostMode.md` (`WineHostKit`). This page explains the
mechanics.

## Running Wine

`WineKit` holds what the wine module does with Wine, and leaves running programs to its
caller.

- **`WineKit` runs nothing without being told how**. Wine's programs run through a
  `WineProgramRunner` the caller gives. At build that's the step's sandboxed programs;
  at launch, and in a caller's own launcher, it's `PlainWineProgramRunner`, which runs
  them plainly. `hdiutil` runs through a `DiskImaging`.
- **A Wine session's state is on disk** (`WineSession`), in a folder the caller gives.
  At launch the folder is beside the mount point; at build it's the tree's session
  folder. The state is `session.json`, under an `flock` on `session.lock`.
- **`session.json` holds** what's attached, the links placed and what each set aside,
  the drives at a path of the Mac's, and what came from where in the registry.
- **Each request stands alone**
  ([extensions/protocol/messages.md § "Processes"](../extensions/protocol/messages.md#processes)).
  A `WineSession` read from the same folder by another process, or by the next launch
  after a crash, carries on or cleans up.

### Laying Wine in

`WINE::INSTALL` ([modules/wine.md § "Wine in the app"](../modules/wine.md#wine-in-the-app))
offers the versions of the module's `versions.json`. Each has an id, a URL, a SHA-256, a
size, its features (`has`) and whether it's a preview, copied from `wine-mac-builds`'
published releases.

- **Its steps, in order**: the `ADD`, `ROSETTA::REQUIRE`, then the module's step that lays
  the folder in. The `APP` giving the entitlements comes between the last two, and is no
  step of the plan. The version and its features go into the module's variables as it's planned.
- **The archive holds one folder**, `wine-<id>-macos-x86_64/`, with `bin/`, `lib/` and
  `share/`. It's unpacked into `SharedSupport/.wine-unpacked/`, and the module's step moves
  that one folder to `SharedSupport/wine`.
- **What can be done once is done in `wine-mac-builds`**: the run paths, and the fixes for
  Armadillo under Rosetta.
- **The builds are signed with a Developer ID**, their programs with the three
  entitlements the app is given and `com.apple.security.device.audio-input`. So an ad hoc build signs Wine's programs again, as it
  keeps only one signed ad hoc with exactly the app's entitlements. It leaves Wine's
  libraries, which are given none ([cli/build.md § "Signing"](../cli/build.md#signing)). Signing rewrites a file, so one
  signed again stops sharing its blocks with its APFS clones in other apps and layers.

### Wine's environment

`WineEnvironment` works out what a Wine process gets
([modules/wine/running-programs.md § "Running programs"](../modules/wine/running-programs.md#running-programs)).

- **No library path is set.** Every library the build bundles, GStreamer and MoltenVK among
  them, is found through its own `@loader_path` run paths, so no `DYLD_*` is needed.
- **For MoltenVK, nothing is set.** Wine itself points `VK_DRIVER_FILES` at the build's own
  `share/vulkan/icd.d`, when none of `VK_DRIVER_FILES`, `VK_ICD_FILENAMES` and
  `VK_ADD_DRIVER_FILES` is set. So none of those is passed on.
- **For GStreamer**, `GST_PLUGIN_SYSTEM_PATH` is
  `<wine>/lib/GStreamer.framework/Versions/1.0/lib/gstreamer-1.0`, `GST_PLUGIN_SCANNER` is
  that framework's `libexec/gstreamer-1.0/gst-plugin-scanner`, and `GST_REGISTRY` is
  `<store>/registry.x86_64.bin`. `GST_PLUGIN_PATH` and every `GST_REGISTRY*` are left out.
- **There's no `ENV`**, as a build-wide one would reach steps that aren't Wine's.

### GStreamer's registry

GStreamer rebuilds its registry by loading every plugin when it doesn't match, about a
minute under Rosetta. It's reused only for a plugin at the same path, with the same
modification time and size.

- **The shared default never matches** (`~/.cache/gstreamer-1.0/`), as each app's Wine is at
  its own path. So a launch keeps one in the `gstreamer` store, as an app's Wine stays
  put.
- **At build it's `gstreamer-build`.** Each build's tree puts Wine at a path of its own, so
  the registry a build finds doesn't match, and a build that loads GStreamer rebuilds it
  once, whichever build wrote it last.
- **It's declared with `"rebuild-on-contents-change": false`**, as it only saves a rescan and
  changes nothing a step writes. So a step restored from a layer doesn't run again because
  another build rewrote it.
- **It's a cache store rather than a session one.** A step that writes a session store is
  never restored, nor is anything after it in its stage
  ([building/what-builds-keep.md](../building/what-builds-keep.md#layers)), so with one, every Wine step would run on
  every build.

### A Wine program's run

`WineRunner.runProgram` runs a `RUN`'s program, `wineboot` and winetricks alike.

- **The desktop**: `wine wineboot` runs first, and is waited for with no limit. It starts
  Wine's services and its desktop (`explorer`). A `RUN` beside a started server skips it.
- **The leftover wait** counts from the program's end, reading the process list five times a
  second. A second counts as half while the Mac is heavily loaded
  ([Shutting Wine down](#shutting-wine-down)). It never goes past the time the step's
  `--timeout` has left. wrappa's own wait for a `RUN`'s leftovers, ten seconds, is too short
  for an installer that hands off to a child.
- **At its limit**, Wine is shut down. Beside a started server, only what the `RUN` started
  that isn't a system program is killed. The wait can't be `wineserver -w` there, as a
  `--persistent` server never ends.
- **"No display"** is the program's output holding `nodrv_CreateWindow`, whatever the
  version. Printed twice, what the `RUN` left is ended at once, not waited for. A started
  server and its session are left as they are.
- **The program's first run is the process** a `WITH` hears, so the second is part
  of the step.
- **Beside a server**, the system programs alive once the program has ended that weren't
  before it started are handed to the server (`belongs-to`).

### Starting a server

`RUN --detach wineserver` clears programs a killed session left, opens the session, then runs Wine's
`bin/wineserver`.

- **The runner puts `--foreground` first** unless the arguments keep it there already
  (`--foreground`, `-f`, or `f` among short options run together). A server that forks away
  leaves the process wrappa started ended and the server untracked.
- **It's ready once its socket is there**: `/private/tmp/.wine-<uid>/server-<device>-<inode>/socket`,
  by the prefix folder's device and inode, in hex, as Wine names it.
- **Its `stop` begins at `wineserver -k`**, with no grace period, and never signals a process
  that isn't still the server it started. The pid's executable, or for a script its
  argument, must still be Wine's `bin/wineserver`. A pid that has gone is stopped already.
  One that's something else fails the `stop`, so wrappa ends its own process itself
  ([extensions/protocol/actions.md § "Stopping a started process"](../extensions/protocol/actions.md#stopping-a-started-process)).

### Winetricks' stand-ins

`WINE::WINETRICKS` ([modules/wine/prefix.md § "Winetricks"](../modules/wine/prefix.md#winetricks))
runs `/bin/sh <script> -q <verb>` as a Wine program is run. Three stand-ins, first on its
`PATH`, let it work in a sandbox with no network and without the Command Line Tools.

- **What it's given** is laid in `SharedSupport/.wine-winetricks/`, removed when the step ends,
  so none of it reaches a layer: the script, `cabextract`, the stand-ins and winetricks' own
  cache (`XDG_CACHE_HOME`). `WINETRICKS_DOWNLOADER=curl` has it download with `curl`, and
  `WINETRICKS_LATEST_VERSION_CHECK=disabled` stops its check for a newer script.
- **The stand-in `curl`** takes curl's own options as winetricks passes them. The URL is its
  one argument that isn't an option's value, and `-o <file>` (or `--output`) says where it's
  written. It hands the URL to the handler, which asks wrappa for it as an unlisted download
  (`unlisted-downloads`), with the SHA-256 the script's line for that URL gives, if it gives
  one. A download refused or failing makes it exit 22, as curl does for an HTTP error, and
  fails the step.
- **The stand-in `wineserver`** makes `$WINESERVER -w`, which winetricks runs after each verb,
  wait by Wine's process list beside a started server, as the runner does. Every other call
  goes to Wine's own.
- **The stand-in `lipo`** answers `lipo -archs <file>`, with which winetricks finds what Wine
  is built for, with `x86_64`, as every Wine build is. macOS's own `lipo` needs the Command
  Line Tools. With no answer winetricks would run a `wine64`, which the builds don't have.
- **`cabextract`** is `wine-mac-builds`' standalone x86_64 build, from its package registry
  (`ghcr.io/callumgare/wine-mac-builds/cabextract`), which serves an anonymous download only
  with an `Authorization: Bearer QQ==` header.

### DXMT's and DXVK's archives

Each is unpacked by a `fetch` mount, for the step's length. DXMT's one top folder becomes
`SharedSupport/dxmt` (the archive's contents, when it holds more than one), laid out as
Wine's own DLLs are. DXVK's DLLs are those in its `x64` folder.

## The prefix

### Making a prefix

`WINE::PREFIX` ([modules/wine/prefix.md § "The prefix"](../modules/wine/prefix.md#the-prefix))
is a block in the module's `.wap` file, its work done by code instructions it uses, as a code
instruction can't register an `ON BUILD END`.

- **`wineboot`** is `wine wineboot --init`, run as any Wine program at build, except that no
  desktop is started first, as it's what makes one. Wine is then shut down, also when it
  fails, so its `.reg` files are written before the rest.
- **The defaults are written into the registry files directly**, not through winetricks.
  Wine reads `EmulateModeset` from `X11 Driver` whatever its driver.
- **A letter is blocked** by a link of its own name in `dosdevices`, at both `x:` and `x::`,
  to `blocked`, a name nothing has. Wine takes a letter whose entry is there as in use, and
  finds no drive at it.
- **Every link out of the prefix is removed**: one whose target, followed from where it is,
  leads outside the prefix's folder. They're `dosdevices/z:`, to `/`, and the folders of
  every profile (`users/Default/*` included) that `wineboot` links to `HOME`. One under
  `drive_c/users/` is replaced by an empty folder of its name, so a program still finds
  `Documents`.
- **The `app` link** is `SharedSupport/app`, a link to `..`, beside the prefix. A drive's link
  reaches the rest of the app through it. It stays inside the app, so signing allows it.

### Packing

[Packing](../modules/wine/prefix.md#packing) uses `hdiutil` only:

1. The per-session and per-Mac keys are removed, and the scratch folders emptied.
2. `.metadata_never_index` and `.fseventsd/no_log` are written into the prefix's folder, so
   Spotlight and `fseventsd` leave the volume alone. That's before the image is made, as
   `fseventsd` makes an attached volume's `.fseventsd` its own
   ([The prefix's disk image](#the-prefixs-disk-image)). Then a sparse image is created from
   the folder: APFS, case-insensitive, 64 GB.
3. It's converted to a compressed read-only image (`ULFO`, lzfse),
   `SharedSupport/wine-prefix.dmg`, and the folder is removed. The free space compresses to
   almost nothing.
4. The record is written beside it, where it's readable before the image is attached, as
   naming the shadow needs.

The record is `SharedSupport/wine-prefix.json`:

```json
{"format": 1,
 "wine": {"version": "macfixes-11.23-build4", "has": ["msync", "plugin-hook", "app-embedded"]},
 "image": {"sha256": "4c13…"},
 "drives": [{"letter": "d", "path": "/Volumes/GAME", "cdrom": true, "label": "GAME", "serial": "1A2B3C4D"}]}
```

- **`format`** is the library's format version. **`wine`** is the version packed with and its
  features, sorted. **`image`'s `sha256`** is that of `wine-prefix.dmg`'s bytes, in lower-case
  hex.
- **`drives`** lists the drives at a path of the Mac's, by letter, each with `cdrom`, and
  `label` and `serial` only when given. With none, it's an empty list.
- **One that isn't JSON, or lacks a field**, is refused, naming the file.

### Migrating a prefix

The library has a step from each older format to the next, changing the record and the
prefix's folder.

- **The record is migrated as it's read**, in memory, step by step to the library's format.
  It's refused, naming both formats, when a step is missing or it's newer.
- **The prefix is migrated once it's attached at launch**, so in its shadow, by the same
  steps. The shadow then holds `.wine-prefix-format`, the format it has reached, so it's
  migrated once per shadow, not at every launch.
- **That file is written after each step.** A migration that fails or is killed partway goes
  on from the step after the last one done, never running one twice.
- **`--unpack` migrates it too**, once copied out.

## Wine's session

### The session at launch

`WineLaunchSession` opens and closes the prefix for a launch
([modules/wine/prefix.md § "At launch"](../modules/wine/prefix.md#at-launch)), and for a
caller's own launcher. Its folder is `~/Library/Caches/wrappa/wine/<app id>/`, holding the
mount point (`prefix`), the `app` link, and the session's record with the launcher that
opened it (`session/`). Opening it:

1. **The lock is the caller's.** wrappa's launcher holds the `prefix-data` store's through the
   `stores` need of each of the module's steps, from before the launch's first step. The
   library is given the store's folder with its lock held, and takes no lock of its own. The
   prefix's record is read, and its format checked.
2. **What a killed session left is cleared**: `wineserver -k` on the old mount, then Wine's
   processes left ([Shutting Wine down](#shutting-wine-down)). A record whose
   launcher has gone is a killed session's.
3. **That session is recovered**, from its record
   ([Recovering a killed session](#recovering-a-killed-session)), and any old attachment is
   detached with `hdiutil detach -force`: the image the record says is attached, or anything
   attached at the mount point.
4. **The image is attached** with
   `-shadow <prefix-data>/shadow/<image hash>.shadow -nobrowse -noautoopen`, at the mount
   point. The `app` link beside it is remade, to the app's `Contents/`.
5. **The session's links are placed**: `C:\windows\temp` to the `temp` store's `windows` folder
   and the user's `Temp` to its `user` folder, then the record's drives at a path of the Mac's.
   GStreamer's registry is reached by the runner's environment, not a link. Then
   `identity.reg`, made on the first launch, is composed, and the launch's Wine mounts are
   placed.

While it's open, Wine's saves are watched. Every two seconds the three `.reg` files'
modification times are compared with the session's record, and a file newer than its last
split is split into the layers. That reads the files and writes only the layers' own, so it's
done while Wine runs.

Closing it shuts Wine down if any of it is left, splits the registry, removes the links and
drives, detaches the image and removes the `app` link. The record goes once nothing is left to
undo. Until then it keeps what came from where in the registry, and whatever link, drive or
attachment couldn't be undone, with the image and shadow they're on.

### Recovering a killed session

A killed session is recovered on its own image and shadow, never the image about to be
attached, which may be another build's. A split or a collect against another image would take
what's there for what Wine and its programs left.

- **In order**: its registry is split, the new files its links' folders hold are collected into
  their stores, then its links and drives are removed.
- **When its image is still attached**, that's done on it. When it isn't (the Mac restarted, or
  a close detached it with something left undone), the recorded image and shadow are attached
  again, then detached.
- **They're attached again only while both are there** and the image is the one the shadow was
  made against: the prefix's record beside the image names that shadow.
- **When they can't be**, nothing is recovered. The record's registry composition is dropped
  with no split, its links and drives with nothing collected, and what the links set aside is
  removed.
- **A recovery that fails is tried once more.** Then what's still in the record is dropped, its
  files left where they are, rather than failing every launch after.
- **An open that fails partway** leaves what it couldn't undo in the record, for the next
  launch's step 3.

### The session at build

`BuildSession` opens before a Wine `RUN`'s desktop when no server is alive, and before a started
`wineserver`. It closes once Wine is shut down after the `RUN`, at the server's `STOP`, or once
the server has ended by itself and Wine's processes are gone.

- **Its folder is `SharedSupport/.wine-session`**, in the tree, as a step's sandbox writes only
  its tree. It holds the record and the temporary folder the
  [module's own links](../modules/wine/drives-and-links.md#the-modules-own-links) go to
  (`temp/windows` and `temp/user`). It's removed as the session closes, so it's never in a
  layer: none is kept while a server lives, and a `RUN`'s session closes before its step ends.
- **It places the drives at a path of the Mac's**, from the `mac-drives` variable, replacing only
  the letter's blocked link, or one to its own path that a crash left. The letter is blocked
  again when it closes.
- **A link out of the tree is allowed while it's open**, as a mount's is.

### Drives

[A drive](../modules/wine/drives-and-links.md#drives) is a link in the prefix's `dosdevices`,
and its type in the registry: for a CD-ROM, the value `<letter>:`, `cdrom`, in
`HKLM\Software\Wine\Drives`.

- **A folder in the prefix** is linked inside it, and one elsewhere in the app through the `app`
  link: `d:` → `../../app/SharedSupport/discs/disc-1`. Those relative links are packed into the
  image and never remade, and the `app` link is remade beside the mount point at each launch.
- **A store's folder** is a relative link too, as it's at a fixed depth under the home folder
  ([wrapp/stores.md § "Where each lives"](../wrapp/stores.md#where-each-lives)).
- **A path of the Mac's** can't be reached by a relative link. So it's kept in the module's
  `mac-drives` variable, packed into the prefix's record, and linked as a session opens.
- **The `drives` variable** maps each letter to its folder, at build only, for `D:\…` to resolve
  through.
- **A `wine::drive` mount's `source`s at build** are `bind` mounts at
  `SharedSupport/.wine-drives/<letter>-<n>`. Its place step merges them into
  `.wine-drives/<letter>` as clones. A `path`'s own `.windows-label` and `.windows-serial` are
  kept there meanwhile, and put back.
- **Its `writes` are the drive's link and its folder there**, not the registry's files, which
  two drives on one step both change.

### Links

A [`wine::link`](../modules/wine/drives-and-links.md#links) sets its target aside itself, not
through wrappa's `set-aside`, as a file-pattern target is several files.

- **At build** that's into `SharedSupport/.wine-mounts/<id>/`, beside the link's record, its
  `writes`. `<id>` is the first 16 hex digits of the SHA-256 of its source and target.
- **A link is recorded before it's placed**, so one that fails partway is cleaned up. It's
  recorded as being removed before what it set aside is put back.
- **Nothing is collected from a link being placed or removed**, as what's in its folder then is
  the build's.
- **The record is saved after each step**, so a close killed at any point leaves the next launch
  what's left to do.

### The registry

- **Beside a started server**, an [`EDIT --registry`](../modules/wine/registry.md#editing-the-registry)
  is the call `RUN wine regedit /S 'C:\windows\temp\wrappa-registry-<hash>.reg'`. The step's work
  writes the file before it and removes it after. It holds the edits in order, and `<hash>` is
  the first 16 hex digits of the SHA-256 of the `EDIT`'s options as written.
- **That file is `Windows Registry Editor Version 5.00`**, in UTF-16 with its byte-order mark.
  Wine's regedit reads a `REGEDIT4` file in the Windows ANSI code page, and would garble text
  that isn't ASCII.
- **A [layer](../modules/wine/registry.md#registry-layers)'s file is written under a lock and a
  compare-and-set.** The lock is an `flock` on `<file>.lock`, held from reading the file to
  writing it. The write, a temporary file renamed over it, is made only if the file's SHA-256 is
  unchanged just before, so a writer that doesn't take the lock isn't overwritten. Otherwise the
  split is done again from a fresh read, once, and fails the second time, naming the file.
- **What came from where** is kept with the session: the composed files' owned keys and values
  as they were once every layer was written. A split updates it to Wine's files.
- **At build, the layers placed are recorded in `SharedSupport/.wine-layers/`**, which goes with
  the last of them. A mount's `writes` is `.wine-layers/<id>`, by its `source`, rather than the
  record they share or the prefix's `.reg` files. So two layers on one step don't collide
  (`mounts-collide`).
- **The warning of a build's edit that a layer overrides** comes from the module's
  `registry-edits` variable, which each set or remove is added to as it's planned.
- **`identity.reg`'s `MachineGuid`** is a new random GUID, lower-case with its dashes.

### The tools

- **`audit`** attaches the image alone, read-only, reads it and detaches it, then the image with
  a copy of the shadow. Each is detached by its own mount point alone, never by the image's
  path, so a launch's attachment of the same image is never touched.
- **`--remove` and `audit` take the store's lock** as something taking it for a moment does
  ([building.md § "The holder"](building.md#the-holder)), through `WrappaRuntime`. Its file's
  device and inode are checked against the lock's file, and its holder emptied.

## Disk images

The wine module keeps its prefix in a disk image, and `ADD --unpack` unpacks `.dmg`
files. Both attach images with `hdiutil`, through the `DiskImages` target.

- **`hdiutil attach`, never `diskutil image attach`**. A stuck `diskutil image attach`
  hangs for good. Its disk is served by `diskimagesiod`, which runs as
  `_diskimagesiod` and only root can stop, and it wedges every later attach on the Mac.
  A stuck `hdiutil attach` gives up after about two minutes and lets the disk go.
  wrappa gives it 150 s.
- **One image at a time on the Mac**, across processes. An `flock` on
  `/tmp/wrappa-disk-image-attach.lock` is held from before the attach until the detach
  has finished, the copy from the volume included. Three attaches at once have made
  diskarbitration lose a disk. A detach whose unmount stalls, with an attach in that
  window, has latched diskarbitration for 120 s, which a lock covering only the attach
  wouldn't stop.
- **The lock file** is opened without following a link, and only its owner makes it
  writable by everyone. Another image is waited for for 30 minutes at most. Another app
  that attaches images under a lock of its own may attach at the same time, as each is
  serialised only against itself. That's a known risk until such an app uses `WineKit`.
- **The code is the `DiskImages` target**: `hdiutil`'s `attach`, `create`, `convert`
  and the escalating detach, under the lock. It's named without wrappa and depends on
  no other target, so `WrappaCoreInstructions` (unpacking) and `WineKit` (the prefix's
  image) share one lock and one detach. It's no product.
- **An image attached for a session** (the wine module's prefix, attached for a whole
  launch) can't hold the lock for as long as it's attached. The lock is held across its
  attach and again across its detach. It's also held across `hdiutil create
  -srcfolder`, which attaches an image of its own while it copies. An unpack's attach,
  copy and detach hold it throughout.
- **Detaching is always deferred**, each try with a deadline: `hdiutil detach`, then
  `-force`, then `diskutil unmountDisk force` and `diskutil eject`. An attach given up
  on at its deadline has any disk `hdiutil info` lists from its image detached too.
  Three rules keep a detach honest:
  - A try that succeeds counts only once `hdiutil info` no longer lists the device, as
    an unmount alone leaves it attached.
  - `hdiutil info` failing is "can't tell", an error, never "detached".
  - An image attached for a session is found by its image's path as well as its mount
    point, so one whose volume has left the mount point is still detached.
- **A disk image's licence agreement is accepted only with `ADD --accept-license`**.
  Without it, an image that asks for one fails the step, naming the option. With it,
  `hdiutil` is given `/bin/cat` as its pager and a "Y" on standard input for each
  question.
- **Tests that make or attach real images are opt-in** (`WRAPPA_TEST_DISK_IMAGES=1`),
  as a stuck attach wedges every later attach on the Mac. CI runs them on each push to
  `main`, on a fresh runner of their own (`Scripts/check --part disk-images`).
  `WineKit`'s folder stand-in ([Testing Wine](../testing.md#testing-wine)) covers the
  logic by default.
- **Those tests run `hdiutil` carefully**: with a deadline, `-nobrowse`, mount points
  inside the test's own folder, and under the attach lock. They detach everything they
  attached.
- **The dmg fixture (`build/unpack-dmg`) is skipped by default** and checked by hand. On
  a Mac whose disk image service is stuck, images can't be made or attached reliably
  (diskarbitration stalls on an earlier image), and a test attaching them holds up
  other work on the Mac.

## Shutting Wine down

wrappa ends Wine itself when it's done with it, rather than waiting for Wine to end on
its own.

- **Wine's server lingers a few seconds** after its last program ends, so a program
  that ends and starts another doesn't take the server down in between. That's right
  while Wine is in use. When wrappa knows it's done with Wine (a person quitting an
  app, or a build step whose session ends), it shouldn't wait the linger out.
- **So it shuts Wine down on purpose, more forcefully at each stage**, and watches for
  it to end. First it waits a grace period for Wine's programs to end. The grace period
  ends early once only Wine's own system programs are left (`services`, `winedevice`,
  `plugplay`, `svchost`, `rpcss`, `explorer`, `lsass`). Then it runs `wineserver -k`,
  then `wineserver -k9`. Last it kills any of Wine's processes still running, as `-k9`
  kills only the server.
- **Wine's processes are found by their executable**: one run from the app's own Wine, by its
  real path, wherever it works, as one app has one prefix. A program on a drive works through
  the `app` link or under `/Volumes`. They're found from the Mac's process list, never by
  asking the server, so they're found when it has gone. A program's name is its Windows one
  (`C:\windows\system32\services.exe` is `services.exe`), matched without case.
- **A server is running** when that list holds Wine's `wineserver`. `wineserver` itself is never
  asked, as it may start a server when it finds none.
- **A caller can name leftovers**: programs that outlive the one that matters and never
  end by themselves, such as Steam's overlay and web helper. `WineKit` takes their exe
  names. A session counts as done once only system programs and named leftovers remain,
  then shuts down as above. The wine module names none
  ([modules/wine/running-programs.md § "Sharing a Wine server"](../modules/wine/running-programs.md#sharing-a-wine-server)).
- **The grace period**, 5 seconds, waits for whichever comes first: the server ending
  (`wineserver -w`) or only system programs and leftovers being left. The second, routine,
  goes straight on to `wineserver -k`. After `-k`, and again after `-k9`, the server has 5
  seconds to end.
- **On a heavily loaded Mac** (the one-minute load average at or above its number of active
  cores), every period is stretched three times.
- **At build, `wineserver -k`, `-k9` and `-w` run outside the step's sandbox.** Each of Wine's
  programs at build runs in a sandbox of its own, and a sandbox may signal only processes in
  the same one (`(allow signal (target same-sandbox))`). A `wineserver -k` in a sandbox of
  its own exits 1 and leaves the server running. The server then ends only when the
  shutdown's last stage kills it, without saving its registry, so the prefix keeps what
  its last periodic save wrote, or a save cut short. A started server's `STOP` runs them
  outside it too ([Starting a server](#starting-a-server)).
- **A save cut short fails the step.** Wine writes each `.reg` file to
  `reg<pid><count>.tmp` (in hex), then renames it. One left in the prefix after the
  shutdown means Wine was stopped while saving, and the prefix's registry is incomplete:
  a `system.reg` missing or old, and a later installer failing in ways that don't name it
  (.NET's exits 243, as RpcSs isn't registered).
- **Before a session opens**, programs a killed session left in the prefix are killed,
  when no server is running, so nothing takes one of them for its own.

## What the spike found

Spikes with a real Wine measured what the wine module's tests can do without downloading a
Wine of their own ([Testing Wine](../testing.md#testing-wine)), what the prefix's disk image needs, and how far Wine
can be sandboxed. They ran on macOS 27.2; times varied up to three times with the Mac's
load.

### The cost of a real Wine

- **One Wine takes about 15 s to unpack**: a 276 MB `.tar.xz` becomes 960 MB, 432 MB of
  it Mono and Gecko. A clone of the unpacked tree takes about a second and ~25 MB, so
  layers off it are cheap.
- **Rosetta translates again at every new path**. The first Wine process from a fresh
  clone, or a moved copy, took 6-16 s rather than 2 s, and every build's tree pays it
  once. So the real-Wine tests are few and run one at a time. They share one download
  cache and layer cache for the run, so `WINE::INSTALL` and `WINE::PREFIX --create` are
  each done once.
- **A prefix is ~330 MB of real disk** and 7-25 s of `wineboot`. `wineboot` copies
  Wine's PE DLLs into `system32` and `syswow64` byte for byte, not as clones. A clone of
  a made prefix is ~1 MB. A run of real-Wine tests peaks near 1.5 GB: Wine, a prefix,
  its 115 MB image and a 150 MB shadow.
- **Mono and Gecko never prompt**: they're in the build, and `wineboot` installs them
  from `share/wine` in place (+6 MB). `WINEDLLOVERRIDES=mscoree,mshtml=` skips them.

### The null driver

- **Headless is Wine's null display driver**. It's chosen by
  `HKCU\Software\Wine\Drivers\Graphics=null` in a `user.reg` written into the prefix
  folder before `wineboot`, which keeps it. No window opens, explorer starts, and it
  works in a step's sandbox.
- **It's a test setting, not spec behaviour**: the wine module takes it from
  `WRAPPA_TEST_WINE_GRAPHICS=null`.
- **With the mac driver, `wineboot` shows a dialog** ("The Wine configuration is being
  updated") for 5-18 s, even with `WINEMAC_ACTIVATION_POLICY=accessory`. Console
  programs (`cmd /c echo`, `reg query`, `hostname`) never opened a window with any
  driver, and their output reads from standard output.
- **Disabling the driver** (`winemac.drv=d`) also shows nothing. Explorer then fails to
  start, and `wineboot` is slower.

### The sandbox's rules

- **Under a [step's profile](sandbox-and-processes.md#a-steps-profile), Wine's server
  needs five rules more**, all for `/private/tmp/.wine-<uid>`:
  - reading and writing it;
  - `system-socket` for `AF_UNIX`;
  - `network-bind` and `network-outbound` of a unix socket in it;
  - `mach-register` and `mach-lookup` of names starting `/tmp/.wine-<uid>/`, as
    wineserver registers its server folder's path as a bootstrap name;
  - for a Wine with msync, its Mach names (`wine-<hash>-msync`).

  With those and the null driver, Wine works.
- **The mac driver needs the window server's services**. Denied them, `wineboot` exits 53 in
  under 2 s, and the next program **hangs** ("boot event wait timed out") until killed. So
  every Wine program at build is given three rules more, as any may show a window:
  - every `mach-lookup`. A list of the services an AppKit program looks up (the window
    server's, Launch Services', preferences', fonts', the pasteboard's, input methods' and
    audio's among them) let `wineboot` finish, and left Notepad running with no window. So it
    isn't narrowed;
  - `iokit-open` of the graphics' and window server's user clients: `IOSurfaceRootUserClient`,
    `AGXDeviceUserClient`, `AGXSharedUserClient`, `IOAccelerator`,
    `AppleGraphicsControlClient`, `IOFramebufferSharedUserClient`,
    `AppleMGPUPowerControlClient`, `RootDomainUserClient` and `IOHIDParamUserClient`;
  - `ipc-posix-shm` named starting `wine` or `/wine`, and macOS's
    `apple.shm.notification_center`, `apple.cfprefs.…` and `com.apple.AppleDatabaseChanged`.

  With them, `wineboot` with the mac driver finishes, and Notepad shows its window, takes
  typing and quits. What Direct3D through DXMT or DXVK needs hasn't been worked out: a program
  that needs more may show what's missing, to be added here.
- **`hdiutil` can't run in a step's sandbox** ("Device not configured" at once, for
  `create` and `attach`). Packing and attaching are wrappa's own unsandboxed code.
- **Unsandboxed, `wineboot` gives drive letters to the Mac's mounted disks**, other
  accounts' disc images included; sandboxed, it gave only `z:`. `hostname` gives the
  Mac's real name. `--create` and [packing](../modules/wine/prefix.md#packing) remove both, so
  tests can check them.

### The prefix's disk image

- **The disk image works, quickly**, with `hdiutil` under the
  [attach lock](#disk-images), `-nobrowse` and a mount point inside the test's folder.
  Creating a sparse image took about 6 s and converting it to ULFO about 6 s (115 MB).
  Attaching took under 1.5 s, copying a 337 MB prefix in under 2 s, and detaching 1-3 s.
  No attach hung.
- **Attaching with a shadow** took 0.70 s with a new shadow and 0.45 s with one kept,
  for a 112 MB image. A value written through the shadow survived detaching and
  re-attaching twice.
- **A shadow is 45 MB once attached, ~150 MB after the first Wine program**, though
  only the `.reg` files changed (3.4 MB). It then grows by what's written, 3.5 MB a
  launch (`system.reg`).
- **`.fseventsd/no_log` can't be written into the attached volume**: `fseventsd` has
  made `.fseventsd` already, root's and mode 700. Made in the source folder first, with
  the image created from it (`hdiutil create -srcfolder`), it's kept.
- **Files on the volume appear owned by the person**, as it's mounted `noowners`.
- **Wine's writes through links** on the mounted image reach the store, as on a folder.
- **A read-only copy of the app** (on a read-only volume) opens Wine and ends cleanly.
- **Disc labels**: `vol d:` shows the drive's `.windows-label` and `.windows-serial`.
- **The Windows user** is `wrappa`, from `USER`.
- **Every `hdiutil` verb prints a deprecation warning** (`create`, `attach`, `convert`,
  `detach`) naming `diskutil image …`. They still work, and the hang described under
  [Disk images](#disk-images) is why wrappa keeps `hdiutil`.

### Stopping Wine's processes

- **`wineserver -k` ended all nine of a fresh prefix's processes** in 0.2-0.4 s. Left
  alone, the server ends 3.1-3.2 s after its last program, the linger
  [Shutting Wine down](#shutting-wine-down) cuts short.
- **A Wine command killed by a timeout leaves the server and its programs running.**
- **Wine's programs show in `ps` as `C:\windows\system32\…`**, not by a path, and `ps`
  shows no environments. So wrappa finds them by their executable's real path, in the
  app's Wine.
- **Wine leaves `/tmp/.wine-<uid>/server-<dev>-<ino>/`** (a lock file) per prefix,
  forever. A test removes its own.
- **Detaching with Wine still running fails at once** ("Resource busy", wineserver
  holding 73 files). `-force` detaches in 1 s, Wine's programs carry on, and
  `wineserver -k` can no longer find its server, its prefix gone. Re-attaching at the
  same mount point let `-k` reach it again, as the server's folder is named by the
  volume's device and the root's inode. So Wine is shut down before the detach, and
  leftovers are found by process, not through the server.

### Sandboxing Wine itself

These findings come from a spike with Wine 11.0.

- **A prefix can show its program only its own world.** A prefix with a C: drive and no
  other (Z: removed too), and its user folders not linked to the person's, keeps a
  program from the Mac's files by accident. A Windows program can still name a Mac path
  through Wine (`\\?\unix\`), so this only guards against accidents.
- **A sandbox can refuse what Wine's drives can't.** Wine runs under a deny-by-default
  `sandbox-exec` profile once it may use local sockets and `mach-register`. The sockets
  need `network-bind`, `network-inbound` and `network-outbound` for Unix sockets, for
  `wineserver`. It also needs `mach-lookup`, `ipc-posix-shm`, `iokit-open` and
  `file-ioctl`.
- **A write through `Z:` to the home folder was refused** ("Access denied"), and a ping
  failed.
- **Its one distributed notification is refused.** `WineAppWillActivateNotification`,
  posted with its PID, prefix and config folder, asks the prefix's other Wine processes
  to give up the front on macOS 14 and later. A sandboxed process may post only a bare
  name, so it's dropped. One program is unaffected; Wine programs passing focus to each
  other may not be. `distributed-notification-post` can be allowed. It takes no name
  filter, so allowing it allows every notification, to any listener.
- **Not tried**: audio, controllers, or the network.

## Host mode

How `WineHostKit` shows a program's windows. What a caller relies on is in its article,
`Sources/WineHostKit/WineHostKit.docc/HostMode.md`, and the messages' layout is in the
protocol's header, `app_embedded_protocol.h`.

### The service's messages

- **Who sent a `hello` is found from its audit token** (`proc_pidpath_audittoken`), so a process
  id reused since it was sent finds nothing. Any process in the login session can look the
  service's name up. Wine re-parents its processes to launchd and rewrites their argument area,
  so neither the parent nor the environment can be checked.
- **A `hello` that's refused is answered with version 0**: one from another process, of a version
  other than 1, or a second from a process already connected.
- **The driver's answers to the host's own questions** (a drag's steps, a resize's sizes) are
  kept where the main thread's wait reads them, never through the main queue, which is waiting.
  Only an answer still waited on is kept, and a late or unknown one is dropped.
- **A message shorter than its kind's struct** is dropped and logged.
- **What a message brings is the host's to destroy.** Only the one right the protocol hands on
  (the driver's port in `hello`, an IOSurface's) is kept. Everything else is destroyed, a reply
  right included, so a driver can leave no names behind in the host. A message whose port
  descriptor isn't a send right is destroyed whole and refused.
- **On a full queue**, a reply to a call waits up to a second for room, as does anything sent off
  the main thread. An event, a drag's step or a surface given back, sent from the main thread,
  waits 10 ms and is dropped, rather than stall the app's every window behind a driver that
  isn't reading.
- **A process's end is the kernel's dead-name notice** for the driver's port, on the connection's
  own port. A notice any other process sends (anyone may send a message with that id) is
  destroyed, and lets go of nothing.

### The windows

- **A view's bottom-up picture (OpenGL's) is flipped about its centre**, its contents layer
  anchored there, its bounds and position set rather than its frame. Flipped about its
  origin, Core Animation doesn't move it back, so it lands wholly above the container, which
  clips it, and the window stays black.

- **AppKit never places a program's window**, as a window it pushed below the menu bar, reported
  to Wine, put a game's every click 66 points off.
- **A key change the program asked for isn't told back to it**: told, one game's runner focused
  its other window in answer, the two taking key from each other 130 times a second.
- **A focus asked for while a window waits to be shown** is kept for when it shows. The wait is
  up to 0.25 s, for a window without a title bar that would show mostly off the screen.
- **A minimised window's frame goes to Wine as it's restored**, even unchanged: Wine restores the
  window's rect from the minimised one's, which has no title bar.
- **Each step of a live resize** (`QUERY_RESIZE_SIZE`) waits up to 0.1 s for the program's answer.
  A process that lets one go unanswered isn't asked again.
- **A drag's steps wait** as the plain driver does (0.1 s, 3 s, 180 s for the drop). Meanwhile
  the main run loop runs in a mode of the wait's own, with nothing in it but what wakes the wait.
  So no AppKit event, timer or main-queue block runs inside AppKit's dragging callbacks. A call
  the driver makes meanwhile may go to its 2-second fallback.
- **A surface is given back** once a newer picture has replaced it on screen and the compositor is
  done with it. A frame whose size isn't its surface's is dropped, and the surface given back.
- **An owned window gets no fullscreen Space**: a game's window, owned by its engine's hidden 1×1
  one, went into a Space its owner kept switching away from.
- **A program's Space survives its display going**, as Wine shrinks a game's window to a mode of
  its own then. Taken as the game asking for a window, that took it out of its Space and left it
  half off the screen. A display gone is one missing from `CGGetOnlineDisplayList`.
- **AppKit's overlay for a Space**, left where the display that went had it, is ordered out as the
  window moves or the displays change. It goes on showing a blurred picture of the game otherwise.
- **The sheet taking key isn't told to the program**, as one told so minimised itself.
- **The pointer's hold is the window's mouse confinement**, which macOS keeps without warping. The
  arrow is set outright, as a cursor the program hid otherwise stays hidden over the menu bar.
- **A system cursor the driver names** (`cursor_set`) is `NSCursor`'s class method of that name. It's
  called only when it's an identifier ending in `Cursor` that `NSCursor` answers with an object,
  and kept only when that's a cursor, as the name comes from another process. Any other name shows
  the arrow.
- **A Metal view is shown with a `CALayerHost`**, Core Animation's class for another process's layer
  tree, as the one sublayer of the view's layer. Its context is the id `view_layer` brings, its
  origin its top left and its bounds the view's size in points. A new `view_layer` replaces it, and
  context 0, or the view, window or connection going, ends it.
