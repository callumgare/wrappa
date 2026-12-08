# The wine module

A [core module](../glossary.md#core-module) for apps that run Windows
programs through Wine: it puts Wine in the app, makes a Windows prefix and
installs into it, runs Windows programs at build and at launch, and keeps
what a program writes out of the signed app, in
[stores](../glossary.md#store) and a disk image's shadow.

```dockerfile
USE wine

INPUT disc-1 --kind=host-relative-path
INPUT disc-2 --kind=host-relative-path
STORE saves --key=com.example.nancy-drew.saves
STORE settings --key=com.example.nancy-drew.settings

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

At the build's end, the game's `ON BUILD END` runs first, then the prefix
is packed into a disk image. The game reads disc 2 at launch, so both
discs are kept; a game that needs its discs only to install mounts them on
the installer's `RUN` instead
(`--mount=type=wine::drive,letter=d,cdrom,source=${input.disc-1}`), and
keeps nothing.

> **Status: draft spec, nothing implemented yet.** Planned in
> [historical-plans/2026-11-15-wine-module.md](../historical-plans/2026-11-15-wine-module.md).

## What it is

- **A core module**, `USE wine`: a Wrappfile, its code instructions, path
  scheme, editor, command runner, mount types and watchable, built into
  wrappa and into the launcher, and a product of the package of its own
  (`WrappaWine`) ([swift-api.md](../swift-api.md)).
- **A thin adapter over a library**: the code that manages Wine (prefixes,
  running programs and shutting Wine down, the registry, drives, the disk
  image, links and registry layers) is plain Swift that knows nothing of
  Wrappfiles or the protocol, a product of the package depending on none
  of wrappa's other targets. The module turns protocol requests into its
  calls. A caller's own launcher (`APP --executable`, Second Chance's)
  links the same library, so Wine behaves the same when an app is built
  and when it's opened, whoever opens it
  ([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)).
- **The library records its format in the prefix** (its own version, and
  Wine's), and checks it when it opens one, failing clearly on a mismatch
  rather than damaging a person's prefix.
- **It uses the [rosetta module](rosetta.md)**, as Wine is x86_64.
- **Its stores' keys start `cafe.cals.wrappa.wine.`**, wrappa's bundle id,
  so they're never the same as an app's own ([Its stores](#its-stores)).
- **Wine comes from `wine-mac-binaries`**: every Wine release built for
  macOS, pinned and never changed once published. One flavour carries
  every patch good for anyone running a program through wrappa. A patch
  for one program (to Wine's own DLLs, say) is that program's Wrappfile's,
  not the module's.

## Wine in the app

```dockerfile
WINE::INSTALL [--version=<version>]
```

- **Adds the version's build** of Wine, by its URL and checksum in the
  module's table of versions, with `ADD --checksum=… --unpack`, into
  `SharedSupport/wine` and `Frameworks`, then prepares what's left for
  the Mac that builds, if anything. What can be done once (the run paths,
  the 32-bit `ntdll`'s fix for Armadillo under Rosetta) is done in
  `wine-mac-binaries` instead.
- **Requires Rosetta** (`ROSETTA::REQUIRE`), straight after Wine's
  download, so a Mac without it fails before any Wine step.
- **Gives the app Wine's [entitlements](../wrappfile/instructions.md#app)**:
  `com.apple.security.cs.allow-unsigned-executable-memory`,
  `allow-dyld-environment-variables` for its library paths, and what else
  the hardened runtime refuses Wine.
- **The module has a stage for each version** to build `FROM`
  (`FROM wine::v10`, `FROM wine::v11-21`), so every Wrappfile's install is
  the same steps from the same start, and shares the layer.
- **Wine is in every app**, so the app is self-contained. Apps share Wine's
  blocks on disk through APFS clones (layers off layers, and the app off
  the last layer). Signing rewrites what it signs, so an ad hoc build
  leaves Wine's files, already signed ad hoc, as they are, and they stay
  shared ([cli.md § "Signing"](../cli.md#signing)).

## The prefix

```dockerfile
WINE::PREFIX --create
WINE::PREFIX --pack
WINE::PREFIX --unpack
WINE::PREFIX --delete
```

The prefix is an ordinary folder in the tree while the app is built,
`SharedSupport/wine-prefix`, so steps, layers and `C:\` paths work on it
as on any folder, and a Mac program can edit it by its path. At the
build's end it's packed into a disk image
([The prefix in a disk image](#the-prefix-in-a-disk-image)). The module's
state `prefix` says which it is: `none`, `created` or `packed`.

- **`--create`** makes a 64-bit (WoW64) prefix with `wineboot`, then:
  - **its defaults**, written directly rather than through winetricks:
    emulated display mode switches (`EmulateModeset`), no crash dialog,
    home folders not linked to the Mac's, no `winemenubuilder`;
  - **C: only**: every other letter, Z: included, is blocked at both `x:`
    and `x::`, so Wine can't hand a mounted Mac disk a letter;
  - **no link out of the app**: in the same step, it removes every link
    `wineboot` made out of the prefix (`dosdevices/z:` to `/`, the user's
    folders it links to `HOME`), as a link out of the app fails the build
    ([cli.md § "Signing"](../cli.md#signing));
  - **sets `prefix` to `created`**, and registers an
    [`ON BUILD END`](../wrappfile/instructions.md#on-build-end) that packs
    the prefix if `prefix` is still `created` then, so the Wrappfile never
    writes it, and nothing is packed once the prefix is packed or deleted.

  It's a block in the module's Wrappfile, its work done by code
  instructions it uses, as a code instruction can't register an
  `ON BUILD END`. Its layer is keyed on Wine's version.
- **`--pack`** packs the prefix into a disk image now, rather than at the
  end, and sets `prefix` to `packed`. A prefix that isn't `created` fails
  the plan. A later step that reaches into `C:\` fails, naming the line
  that packed it.
- **`--unpack`** turns a packed prefix back into a folder, for a build
  `FROM` an older app, and sets `prefix` to `created`, so the end packs it
  again.
- **`--delete`** removes the prefix, for a build that needs Wine only to run
  an installer, and sets `prefix` to `none`. It fails the plan while a Wine
  process is alive, naming its `START`. A prefix in a stage the app only
  copies from needs no delete: that stage's `ON BUILD END` never runs, and
  its steps stay cached.

### The Windows user

**The Windows user is `wrappa`**, fixed by the module: `--create` takes no
`--user`.

- **Every Wine process is given the same `USER`**, at build and at launch,
  as the name is only what `USER` says when `wineboot` makes the profile.
  Without it, Wine makes a second profile under the Mac account's name,
  which also puts that name in the prefix. The module sets it, as it
  starts every Wine process ([Running programs](#running-programs)).
- **A Wrappfile reads the name as `${wine::const.user}`** where it writes
  a path into a game's settings
  (`EDIT … --ini=Game.LoadSavePath=\users\${wine::const.user}\Documents`).
  It's substituted when planned, so the file holds the plain path.
- **A game that fills in a player name** from the Windows user shows
  `wrappa`.

## Running programs

A [command runner](../glossary.md#command-runner) runs a `RUN`'s or
`START`'s command when it's Wine's: one starting `wine`, `wine64` (if the
version ships it), `wineserver`, a Windows path (`C:\…`), or the module's
`wine` program by its path in the tree, so
`RUN SharedSupport/wine/bin/wine …` can't start Wine without its
environment.

```dockerfile
RUN wine 'C:\setup\setup.exe' /s
RUN C:\game\config.exe
RUN --display-mode=640x480 --colors=256 wine 'D:\setup.exe'
```

- **It reads the command its own way**: a Windows path, `\` and all, and
  Windows arguments, run with `start /wait /unix` so the program finds its
  own folder.
- **It gives every Wine process Wine's whole environment**, worked out for
  where it runs (the tree at build, the attached image at launch):
  `WINEPREFIX`, `USER`, `WINEDEBUG`, the library paths, msync, MoltenVK and
  GStreamer's settings, and nothing inherited from `DYLD_*`. wrappa has no
  `ENV`, and a build-wide one would reach steps that aren't Wine's.
- **It waits its programs out itself**, before its step ends, as a `RUN`'s
  leftovers get only ten seconds
  ([processes-and-mounts.md § "A `RUN`'s processes"](../wrappfile/processes-and-mounts.md#a-runs-processes)),
  with a limit, then ends what's left, found by its working folder (an
  installer hands off to a child). Beside a started server it waits until
  only Wine's own system programs are left (`services`, `winedevice`,
  `plugplay`, `svchost`, `rpcss`, `explorer`), as `wineserver -w` would
  wait for the server itself, which a `--persistent` one never ends.
- **No display** (`nodrv_CreateWindow`) fails the step, which is tried
  again once.
- **It starts the desktop first**, and waits as long as that takes.
- **`--monitor-process` works**, the program being the process.
- **Its options**, given on the `RUN` or `START`
  ([extensions/extension-points.md § "Its options"](../extensions/extension-points.md#its-options)):

  | Option | At | Is |
  | --- | --- | --- |
  | `--display-mode=<w>x<h>`, `--colors=<depth>` | build | The screen an installer sees, for installers that check |
  | `--graphics=direct-draw\|direct-3d`, `--window=…`, `--display-mode`, `--colors`, `--mouse=grab-early\|free` | launch | How the game is shown |
  | `--quit-key=<key>`, `--quit-confirm-key=<key>` | launch | A quit key for a game that ignores ⌘Q |
  | `--clean-exit-log=<file>`, `--clean-exit-line=<text>` | launch | A log line that says the game quit, rather than crashed |
  | `--fullscreen-setting=<file>:<key>` | launch | Where the person's fullscreen choice is written back into the game's settings |
  | `--clear=<path>` | launch | A file removed before the program starts (a lock file a game left) |

- **There's no `WINE::RUN`**: Wine is run by `RUN`.

### Sharing a Wine server

Sharing a server between steps is written, never implicit:

```dockerfile
START wineserver --foreground --persistent AS wineserver
RUN wine 'C:\setup\setup.exe' /s
RUN wine 'C:\setup\patch.exe' /s
STOP wineserver
```

- **A started `wineserver` is Wine's session**: ready once the server
  answers, and stopped gracefully, so its `.reg` files are written
  before the next [layer](../glossary.md#layer), as no layer is kept while
  it's alive
  ([processes-and-mounts.md § "Layers"](../wrappfile/processes-and-mounts.md#layers)).
- **A Wine `RUN` with no server alive** starts one around its program and
  shuts it down after, so each step stands alone, at the cost of the
  start-up. wrappa doesn't group neighbouring Wine steps by itself.
- **Wine's own services**, which a program starts but which serve the
  server, belong to the started server, not the `RUN`: the runner's work
  hands them over
  ([extensions/extension-protocol.md § "`belongs-to`"](../extensions/extension-protocol.md#belongs-to-a-started-processs-programs)),
  so the `RUN`'s clean-up leaves them, and they're stopped with the server.
- **Shutting Wine down** waits a grace period for its programs, telling
  Wine's own system programs from one still running, then
  `wineserver -k`, then `-k9`, then ends any process still in the prefix,
  found by its working folder
  ([implementation-notes.md § "Shutting Wine down"](../implementation-notes.md#one-place-that-second-chances-code-should-be-consulted-shutting-wine-down)).

At launch, Wine's session is a started server too, or a `RUN`'s own:

```dockerfile
LAUNCH
  MOUNT type=wine::link,source=store://saves,target="C:\users\wrappa\Documents"
  START wineserver --foreground --persistent AS wine
  RUN --graphics=direct-draw wine 'C:\Program Files (x86)\Nancy Drew\Game.exe'
END
```

- **Opening the session** requires Rosetta, attaches the prefix's image
  if it isn't, and makes the session's links
  ([Drives](#drives), [Links](#links)).
- **Closing it** shuts Wine down, splits the registry, removes the links,
  and detaches the image once nothing else of Wine's needs it: at a
  `STOP`, the launch's end, a failed step, or the person quitting.
- **A launch that never runs Wine** never asks for Rosetta or attaches the
  image.

## Windows paths

`wine://C:\…`, short form `C:\…` (any drive letter), is a
[path scheme](../glossary.md#path-scheme)
([wrappfile/paths.md](../wrappfile/paths.md)):

- **In a build, it resolves to the prefix in the tree** when planned:
  `C:\Program Files\Drift` is
  `SharedSupport/wine-prefix/drive_c/Program Files/Drift`, and another
  letter through the module's `drives` state, which `WINE::DRIVE` sets, so
  `D:\…` resolves from the line after it
  ([extensions/extension-protocol.md § "A path scheme that resolves from a state"](../extensions/extension-protocol.md#a-path-scheme-that-resolves-from-a-state)).
- **In a `LAUNCH` block, only the module's own slots take one**, as a
  launch is planned at build but runs when the prefix is the attached
  image: the runner's command, `wine::link`'s `target=`, and `WINE::DRIVE`'s
  folder and `--seed`. They take it as text, never resolved by wrappa, and
  resolve it when used, against wherever the prefix is then. Anywhere else
  in a launch, the scheme fails the plan once the prefix is packed, which it
  reads from the `prefix` state.

## Editing the registry

An [editor](../glossary.md#editor) for `EDIT`, whose default target is the
prefix, so an `EDIT` names none:

```dockerfile
EDIT --registry="HKCU\Software\Wine\AppDefaults\Game.exe\DllOverrides\comdlg32=native,builtin"
EDIT --registry-remove="HKCU\Software\Drift\LastRun"
EDIT --registry-remove="HKCU\Software\Drift\Cache\"
EDIT --registry-import=assets/settings.reg
```

- **`--registry=<key>\<name>=<data>`** is split at the last `\` before the
  first `=`: the key, then the value's name (`@` for the key's default),
  then its data, plain text for a string, and `.reg`'s prefixes (`dword:`,
  `hex:`) for the rest.
- **`--registry-remove=<key>\<name>`** removes a value, and `<key>\` the
  whole key. **`--registry-import=<file.reg>`** imports a file.
- **With nothing of Wine's alive**, it writes `user.reg` (`HKCU`) and
  `system.reg` (`HKLM`) itself, with no Wine, Rosetta or server. **With a
  Wine process alive**, it runs `wine regedit /S` with a `.reg` file of the
  change, so the running server takes it, and writes it when stopped. The
  plan shows which.

## Winetricks

```dockerfile
WINE::WINETRICKS <verb> [--script=<url> --checksum=sha256:<hash>]
```

Runs a [winetricks](https://github.com/Winetricks/winetricks) verb
(`cnc_ddraw`) on the prefix.

- **The script is pinned**: the module's URL and checksum for a tagged
  release, which `--script` and `--checksum` override.
- **wrappa makes every download**: winetricks is told to download with
  `curl`, and a stand-in `curl` first on its `PATH` hands each URL to the
  handler, which asks wrappa for it, declaring `unlisted-downloads`
  ([extensions/extension-protocol.md § "`download`"](../extensions/extension-protocol.md#download-getting-a-file)).
  So each request is checked against the build's rules and kept in the
  download cache, and the process itself has no network. Winetricks checks
  its own SHA-256s, which the handler passes on when it can read them.
- **A stand-in `wineserver`**, first on its `PATH` too, makes winetricks'
  `$WINESERVER -w`, which it runs after each verb, wait by Wine's process
  list beside a started server, as the runner does; every other call goes
  to Wine's own.
- **`cabextract`** is Homebrew's bottle, downloaded by the step for the
  Mac that builds, pinned by the module, kept in the download cache and
  never in the app: on an Intel Mac 1.11, the last with Intel bottles; on
  Apple silicon the newest the module pins, or 1.11 before macOS 15.
- **It's cached** on the verb and the script's checksum, as a `RUN` is on
  its text.

## Drives

A drive is a link in the prefix's `dosdevices` (`d:`) to a folder, and its
type in the registry. Its folder may be anywhere: in the prefix, elsewhere
in the app, a path of the Mac's, or a store.

```dockerfile
WINE::DRIVE <letter> <folder> [--cdrom] [--seed=<folder>] [--label=<text>] [--serial=<hex>]
```

```dockerfile
WINE::DRIVE d "C:\discs\disc-1" --cdrom           # in the prefix, packed into the image
WINE::DRIVE d SharedSupport/discs/disc-1 --cdrom   # elsewhere in the app
WINE::DRIVE d /Volumes/Drift --cdrom               # the Mac's: the author's lookout
LAUNCH
  WINE::DRIVE a store://saves --seed="C:\webmaster-a"   # a kept store, for each launch
  RUN wine 'C:\Webmaster\wm.exe'
END
```

- **In a build, it's kept**: recorded in the prefix's registry (a CD-ROM
  with `--cdrom`) and the `drives` state, and its link made each time
  Wine's session opens, at build and at launch, and removed when it
  closes. So a folder in the app is found wherever the app has moved to,
  and no link out of the app is left in the tree. A folder inside the
  prefix needs no remaking: its link is relative, inside the image.
- **In a `LAUNCH` block, it lasts for the rest of the launch**, and it's
  how a kept store becomes a drive, as a build never reaches one
  ([wrappfile/stores.md](../wrappfile/stores.md)). It writes the registry,
  so it's placed only while nothing of Wine's is alive.
- **It links, and never copies**. A folder that's there on the Mac that
  opens the app is the author's to choose, as a `RUN` of a path of the
  Mac's is. One that isn't there when the session opens leaves the drive
  empty, and the launch log says so.
- **A kept store as its folder in a build** fails the plan, as any
  `store://` path of one does. A path of the Mac's the build may not read
  is left out while Wine runs at build, and a launch makes it.
- **`--seed=<folder>`** fills an empty store from a folder in the app the
  first time.
- **`--label` and `--serial`** write the drive's `.windows-label` and
  `.windows-serial` at its root, which Wine reads for a drive that isn't
  a device. Where the folder can't be written when the drive is set up (a
  path of the Mac's, or a store at build), the plan fails, naming the
  option.
- **Its folder is an [any path](../glossary.md#any-path)**: relative, in
  the app; absolute, the Mac's; or a scheme's.
- **A drive is named by its letter**, so it returns no handle. One for some
  steps only is a mount, which is a handle already.

### A drive for some steps

The [mount type](../glossary.md#mount-type) `wine::drive` is a drive for as
long as the mount lasts, by a `RUN --mount` or a `MOUNT … AS <name>`:

```dockerfile
RUN --mount=type=wine::drive,letter=d,cdrom,source=${input.disc-1},source=${input.disc-2} \
    wine 'D:\setup.exe' /s

MOUNT type=wine::drive,letter=y,path=SharedSupport/her-download AS lent-y
RUN wine 'Y:\setup.exe'
UNMOUNT lent-y
```

| Setting | Is |
| --- | --- |
| `letter` | The drive's letter |
| `source` | A folder of the Mac's, a stage's or a store's (a `host-relative-path`, never a URL), cloned in as a `bind` mount's is. Several are merged into one drive, the first given winning where two have the same path |
| `path` | A folder already in the tree, instead of `source` (an installer that can't use `\\?\unix\` paths, lent a letter) |
| `cdrom` | `true` for a CD-ROM drive |
| `label`, `serial` | As `WINE::DRIVE`'s `--label` and `--serial` |
| `seed` | At launch, a folder in the app that fills an empty store the first time |

- **It writes the registry**, so it's placed and removed only while
  nothing of Wine's is alive: checked when planned at build, and failing
  the step at launch.
- **At launch**, its `source=` may be any store, a kept one included.

### Discs

Every disc a game has is an [input](../glossary.md#input), a folder the
caller copied from the disc before the build started
([wrappfile/input.md § "Giving one"](../wrappfile/input.md#giving-one)):
`INPUT disc-1 --kind=host-relative-path`, one for each disc. A build never
asks for one.

- **For an installer**, the discs are a `wine::drive` mount on its step,
  read straight from the inputs and kept nowhere, merged into one drive so
  an installer that asks for disc 2 in the same drive finds it.
- **For a game that reads its disc at launch**, each is `ADD`ed into the
  app and made a drive with `WINE::DRIVE`: a drive each, or one merged
  drive, as `ADD` merges a folder into one that's there, the later
  replacing the earlier (so the disc whose files should win is added
  last):

  ```dockerfile
  ADD ${input.disc-2} "C:\discs"
  ADD ${input.disc-1} "C:\discs"
  WINE::DRIVE d "C:\discs" --cdrom
  ```

- **A disc's label and serial**, which some games check, come with the
  caller's copy: a caller that copies a disc writes `.windows-label` and
  `.windows-serial` at the copy's root, and `ADD` carries them.
  `--label` and `--serial` set them otherwise.

## Links

The mount type `wine::link` puts a folder in place of a folder or files in
the prefix, so what a program writes there goes to a store:

```dockerfile
STORE saves --key=com.example.iji.saves
STORE iji-files --key=com.example.iji.files

LAUNCH
  RUN --mount=type=wine::link,source=store://saves,target="C:\users\wrappa\Documents" \
      --mount=type=wine::link,source=store://iji-files,target="C:\Iji\*.ini" \
      --mount=type=wine::link,source=store://iji-files,target="C:\Iji\*.sav" \
      wine C:\Iji\Iji.exe
END
```

- **`source=`** is a store's folder (`store://saves`, or a folder in one,
  `store://sign-in/config`), which the link writes to, or a folder in the
  app, linked read-only.
- **`target=`** is a Windows path, taken as text and resolved by the
  handler when the link is placed, against the prefix in the tree at build
  and the attached image at launch. It may exist, as the type replaces its
  target: wrappa sets the folder aside while the link is in place, and
  puts it back after
  ([extensions/extension-points.md § "REGISTER MOUNT-TYPE"](../extensions/extension-points.md#register-mount-type)).
- **A folder link** replaces the folder with a link to the store. What was
  in the folder seeds an empty store the first time, so defaults the build
  put there aren't lost.
- **A file-pattern link** (`target="C:\Iji\*.ini"`) links each matching
  file in the folder into the store. A pattern is the last segment only. A
  link can't catch a file the program makes new in the folder, so when the
  session closes, new files that match are moved into the store and
  linked; after a crash, the next launch does it first, from what the
  shadow kept.
- **At build**, a link takes a cache or session store, as a build never
  reaches a kept store, so the person's saves are linked at launch only.
- **At launch**, a link is made in the attached image, so it writes to
  the shadow, never the app, and it's made again at every launch.
- **A link may be placed while a Wine program runs**, which sees it from
  then on.

### The module's own links

Unless turned off, Wine's session links `C:\windows\temp` and the user's
`Temp` folder: at launch, to the module's `temp` store, which can be
wiped; at build, to a temporary folder of the session's own, removed when
it closes, so an installer's temp files never reach a layer.

These, and drives' links, are the session's: made when it opens and
removed when it closes. At build, a link out of the tree is allowed while
it's open, as a mount's is, as it's gone before any layer is kept
([cli.md § "Signing"](../cli.md#signing)); a store one reaches is
declared in the runner's `stores` need.

## Registry layers

Wine reads exactly three files (`system.reg`, `user.reg`, `userdef.reg`)
and writes them back whole. The mount type `wine::registry` layers a
store's `.reg` file over them, for the keys the layer owns:

```dockerfile
RUN --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\Her Interactive" \
    wine 'C:\Game.exe'

RUN --mount={type: "wine::registry", source: "store://settings/registry.reg", owns: ["HKCU\Software\Her Interactive", {key: "HKLM\SYSTEM\MountedDevices", value: "\DosDevices\C:"}]} \
    wine 'C:\Game.exe'
```

- **A layer is a `.reg` file and what it owns.** The file is regedit's
  format (`REGEDIT4`), which can express deletions (`[-key]`,
  `"name"=-`). `owns` is a key, given once for each, or, in the object
  form, a list of keys and `{key, value}`s, for a single value, whose name
  may hold `:` or `,`. Matched without case. Each key's 32-bit view is
  owned too, unless `include-32-bit=false`.
- **Only what matters gets a layer**: a Wrappfile declares the registry it
  cares about (a game's settings, a sign-in) as layers, as it links the
  folders it cares about. Everything else stays where Wine writes it, in
  the prefix's three files, in the shadow, and is dropped with it.
- **The stack**, bottom to top: the prefix's three files as they are (the
  image's, with what earlier launches left in the shadow), then each layer
  in the order placed.
- **Composing**, as a layer is placed, before Wine starts: what it owns is
  cleared, then its keys are written into the three files. So a layer has
  the final say on what it owns. What came from where is recorded.
- **Splitting**, as it's removed after Wine has stopped, and after each of
  Wine's saves (every 30 seconds), for a crash: each difference a layer
  owns goes to the topmost layer that owns it, written under a lock and
  compare-and-set, so two apps sharing a layer don't overwrite each other.
  A difference no layer owns stays in the files. A save found unsplit at
  the next launch is split first.
- **It's placed and removed only while nothing of Wine's is alive**, as
  edits to the files while a server runs aren't seen, and are overwritten
  at its next save: checked when planned at build, and failing the step at
  launch. What's alive is stopped newest first, so a server started after
  the layers has written its files before they're split.
- **Wine's own per-session keys** (fonts, displays, audio devices, mounted
  devices, the host name, `Volatile Environment`) stay in the shadow, and
  packing keeps them out of the image.
- **`MachineGuid` is the module's own layer**, in its `prefix-data`
  store, as a DRM check or a trial may key on it: the same for one person
  across rebuilds, and different between people. On the first launch,
  with none, the module makes a new GUID and writes it there before
  composing.
- **At build**, a step can have layers too, for a sign-in that serves
  every app and belongs in no layer or app (in a cache store, as a build
  never reaches a kept one). Without a layer, a build step's registry
  changes stay in the tree's registry.

## The prefix in a disk image

Nothing a program writes may go into the signed app. So at the build's end
the prefix is packed into a disk image, and at launch it's attached with a
shadow file, which takes every write: a safety net for whatever no link or
layer catches.

### Packing

`WINE::PREFIX --pack`, which the end of the build runs, uses `hdiutil`
only:

1. Removes Wine's per-session and per-Mac keys from the registry (the
   builder's fonts and `/Users/<name>` paths, the host name, devices,
   `MachineGuid`), and the scratch folders (`windows\temp`, the user's
   `Temp`).
2. Creates a sparse image with headroom (APFS, case-insensitive, as
   Windows is, a volume of 64 GB costing only what it holds), copies the
   prefix in, and writes `.metadata_never_index` and `.fseventsd/no_log`
   into the volume, so Spotlight and `fseventsd` leave it alone.
3. Converts it to a compressed read-only image (`ULFO`, lzfse) at
   `SharedSupport/wine-prefix.dmg`, and removes the folder. The free space
   compresses to almost nothing, but the volume keeps its size, so a
   shadow has room to write.
4. Records the image's hash. The app's signature covers the image.

### At launch

Opening Wine's session first requires Rosetta, then:

1. Takes the `prefix-data` store's lock, so a second launch of the app
   waits.
2. Clears what a killed session left: `wineserver -k` on the old mount,
   then programs found by their working folder, then
   `hdiutil detach -force` of any old attachment.
3. Attaches the image with
   `-shadow <prefix-data>/shadow/<image hash>.shadow -nobrowse -noautoopen`,
   at a fixed path for the app,
   `~/Library/Caches/wrappa/wine/<app id>/prefix`, so the Mac paths Wine
   writes stay the same between launches.
4. Places the session's links and the launch's Wine mounts.

Closing the session shuts Wine down, splits the registry, removes the
links, and detaches the image.

### Shadows

**A shadow only works with the image it was made against**: it's a record
of changed blocks.

- **It's named by the image's hash**, and a new image starts a new one.
  What ends a shadow is the image changing, not the app being rebuilt: a
  rebuild whose packing is restored from the
  [layer cache](../building/layers.md) keeps the same image, and the
  shadow.
- **Anything that packs again makes a new image**, as `hdiutil` writes
  new ids into each: the layer pruned, `--cache off`, a cleared cache, a
  rebuild on another Mac. The person's shadow starts fresh then, and the
  launch log says so. What they made survives only through stores and
  registry layers, which is why linking the folders a program writes to
  is the rule, and the shadow only the safety net.
- **Other images' shadows are left alone**, so two builds of one app side
  by side keep their own. They're removed by hand, with the store, or one
  by one with the module's `shadows` tool ([Tools](#tools)).

## Its stores

Declared at the module's top level, each with a
[store key](../glossary.md#store-key) of its own under `cafe.cals.wrappa.wine.`
(wrappa's bundle id, the reverse of its domain), so they're the same
whatever the importer calls the module, and never the same as an app's own
`temp` or `settings` ([wrappfile/stores.md](../wrappfile/stores.md)):

| Store | Key | Retention | Shared by | Holds |
| --- | --- | --- | --- | --- |
| `prefix-data` | `cafe.cals.wrappa.wine.prefix-data` | keep | app | What the person's copy of the prefix adds to the app's: `shadow/`, a shadow for each image, and `identity.reg`, the `MachineGuid` layer |
| `temp` | `cafe.cals.wrappa.wine.temp` | cache | app | `C:\windows\temp` and the user's `Temp`, at launch |
| `gstreamer` | `cafe.cals.wrappa.wine.gstreamer` | cache | app | GStreamer's plugin registry for the app's copy of Wine, at launch |
| `gstreamer-build` | `cafe.cals.wrappa.wine.gstreamer-build` | session | app | GStreamer's plugin registry for the build's copy of Wine, at build |

- **`prefix-data` is locked** (`--exclusive`), as a shadow can be attached
  only once. `wrappa store remove cafe.cals.wrappa.wine.prefix-data --app <id>`
  resets the person's prefix as a whole. Apart from `identity.reg`, nothing
  in it is of more than a cache's importance: what matters is in the
  Wrappfile's own stores. A lingering `wineserver` never holds its lock
  ([wrappfile/stores.md § "How a lock is held"](../wrappfile/stores.md#how-a-lock-is-held)).
- **The runner declares the stores it uses** in its `stores` need
  ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)),
  as the Wrappfile never names them: at launch, `prefix-data`, `temp` and
  `gstreamer`, which the launcher makes, checks and locks before the
  launch's first step; at build, `gstreamer-build` alone. At build,
  `C:\windows\temp` is a temporary folder of the session's own
  ([The module's own links](#the-modules-own-links)), not the `temp` store.
- **No store shared by the app is reached at build**, so Wine's install
  and `WINE::PREFIX --create` stay one layer for every app
  ([Wine in the app](#wine-in-the-app)): a step that reaches a store shared by app
  is keyed to that app ([wrappfile/stores.md](../wrappfile/stores.md)). A
  build's session stores have no app id, so `gstreamer-build` doesn't key a
  step to one.
- **GStreamer's registry** is its cache of what its plugins offer, rebuilt
  by loading every plugin when it doesn't match (about a minute under
  Rosetta). It's reused only for a plugin at the same path, with the same
  modification time and size, so the shared default,
  `~/.cache/gstreamer-1.0/`, never matches an app's copy of Wine at its own
  path. The runner points `GST_REGISTRY` into `gstreamer` at launch, where
  an app's Wine stays put, and warms it alongside the rest; and into
  `gstreamer-build` at build, as each build's tree puts Wine at a path of
  its own, so a registry kept between builds would be rebuilt anyway. A
  build that loads GStreamer rebuilds it once. At build it's declared with
  `"rebuild-on-contents-change": false`, as it only saves a rescan and
  changes nothing a step writes.

## Signals

```dockerfile
WINE::BUSY-SIGNAL [--idle-after=<duration>] AS <name>
```

- **`WINE::BUSY-SIGNAL`** returns a [signal](../glossary.md#signal) that
  triggers when Wine has used no CPU for a while (`--idle-after`, 10
  seconds by default), for `--fail-when` or `--done-when`:
  `WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy`.
- **`WINE::CPU-IDLE`** is the [watchable](../glossary.md#watchable) it's
  made of, for a signal of a Wrappfile's own.
- With `STALLED` on a log or folder, and `PROCESS … --window`, they tell a
  stuck installer from a slow one.

## Tools

Two [tools](../glossary.md#tool), run outside any build
([cli.md § "wrappa module"](../cli.md#wrappa-module)):

```text
wrappa module wine audit ~/Applications/Drift.app
wrappa module wine shadows ~/Applications/Drift.app
wrappa module wine shadows ~/Applications/Drift.app --remove=4c13…
```

- **`audit <app>`** lists what the app's shadow changes from its image,
  files and registry values, after playing, saving and changing a
  setting, so a porter can give what matters a link or a layer.
- **`shadows <app>`** lists the app's shadows on this Mac, each with its
  image's hash, its size, and whether that image is in an app here;
  `--remove=<hash>` removes one, holding the `prefix-data` store's lock,
  and refuses the shadow of an image that's attached.
- **They run unsandboxed**, as any tool does, and are the library's
  functions, which a caller's own tools can call too.

## What isn't the module's

- **Answer files and AutoIt scripts**: an installer module's.
- **A game's own rules and patches** (Nancy Drew's INI rules): a module
  for those games.
- **Patches to Wine's own DLLs for one program**: that program's
  Wrappfile's, with a code instruction of its own after `WINE::INSTALL`.
- **cnc-ddraw's settings** (`ddraw.ini`): core `EDIT --ini` with
  `--keys-must-exist`, after `WINE::WINETRICKS cnc_ddraw`.
- **Steam and Big Fish**: modules of their own, built on this one.
- **In-process helpers** (native fullscreen, the notch, the quit watch):
  what's good for everyone is patched into `wine-mac-binaries`; what's one
  program's is its Wrappfile's.

## Deviations from Second Chance

| Deviation | Decided |
| --- | --- |
| The prefix is packed into a compressed disk image at the build's end, attached at launch with a shadow file in the `prefix-data` store, so nothing writes into the signed app; what a person makes is kept through `wine::link` mounts and registry layers, and a new image starts a new shadow. In Second Chance, the prefix is written in place, in the app. | Callum, 2026-11-15; `ULFO`, Callum, 2026-11-22; a repacked image starting fresh accepted, Callum, 2026-12-04. |
| The Windows user is `wrappa`, read as `${wine::const.user}`. In Second Chance, it's `crossover`, from Wineskin's convention. | Callum, 2026-11-15. |
| Discs are inputs the caller copied before the build; a drive for some steps is a `wine::drive` mount, and one kept for launch an `ADD` and a `WINE::DRIVE`, which links to its folder wherever it is. There's no `WINE.KEEP-DISCS`. In Second Chance, a build asks for disc 2 mid-build, and `WINE.KEEP-DISCS` copies discs into the app. | Callum, 2026-11-22. |
| Links to stores and registry layers are mount types (`wine::link`, `wine::registry`), at build and launch, with a layer owning its keys and the rest left to the shadow. In Second Chance, a launch's `wine-documents` and `files=` link stores, and its registry plan had a catch-all layer with an override per value. | Callum, 2026-11-22. |
| Sharing a Wine server is written, with `START wineserver` and `STOP`. In Second Chance, its planner groups neighbouring Wine steps under one server by itself. | Callum, 2026-11-15. |
| There's no `WINE.REGISTRY` or `WINE.REGISTRY-IMPORT`: `EDIT --registry`, `--registry-remove` and `--registry-import`. | Callum, 2026-11-16. |
| There's no `WINE.RUN`: Wine is run by `RUN`, through the module's command runner, whose options replace `RUN --wine.*`. | Callum, 2026-11-16. |
| End-of-build work is `ON BUILD END`, which `WINE::PREFIX --create` registers. In Second Chance, it's the module's `finalize`. | Callum, 2026-11-22. |
| The module has no in-process helpers. | Callum, 2026-11-15. |
| Rosetta is asked for through the [rosetta module](rosetta.md), only when Wine is about to run. | Callum, 2026-11-15. |
| What a shadow holds is listed by the `audit` tool, read from the shadow after playing, and shadows are listed and removed by the `shadows` tool (`wrappa module wine …`). In Second Chance, a write audit records what a program writes while it runs. | Callum, 2026-12-04. |

## Not decided yet

To check on real Macs, any of which could change the design:

- **The image**: random reads on a large game, and attach time with a
  shadow (under a second); that a `--sign` build with a nested `.dmg`
  notarizes and staples; that a quarantined app's image attaches; that
  files on the volume appear owned by the person; that Wine's writes
  through links on the mounted image behave as on a folder; that a
  translocated or read-only copy of the app works.
- **Wine's own DLLs in each image**: whether the prefix can hold Wine's
  small placeholder DLLs instead of `wineboot`'s copies, Wine loading its
  own builtins from `SharedSupport/wine`; or else links to them through a
  fixed link beside the mount point.
- **Disc labels**: that each Wine version reads `.windows-label` and
  `.windows-serial` at a drive's root.
- **Discs in the image or beside it**: whether a 650 MB disc copy is
  better compressed into the image, or cloned in `SharedSupport/discs`.
- **The Windows user**: that Sikarugir's CrossOver-based Wine 10.0 takes
  the name from `USER`, as upstream does.
- **`cabextract`**: whether a stand-in on macOS's `tar` reads winetricks'
  `.cab`s.
- **Launches through Steam or Big Fish**, watching a different program from
  the one started: a runner option and a watchable for a Windows process.
