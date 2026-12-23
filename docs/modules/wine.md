# The wine module

A [core module](../glossary.md#core-module) for apps that run Windows
programs through Wine. It puts Wine in the app, makes a Windows prefix and
installs into it, and runs Windows programs at build and at launch. It keeps
what a program writes out of the signed app, in
[stores](../glossary.md#store) and a disk image's shadow.

```wrapp
USE wine

INPUT disc-1 --kind=host-relative-path
INPUT disc-2 --kind=host-relative-path
STORE saves --key=com.example.windows-game.saves
STORE settings --key=com.example.windows-game.settings

STAGE game FROM wine::macfixes-11.23-build4
  WINE::PREFIX --create
  ADD ${input.disc-2} "C:\game-disc"
  ADD ${input.disc-1} "C:\game-disc"
  WINE::DRIVE d "C:\game-disc" --cdrom
  RUN --mount=type=bind,source=assets/disc.iss,target="C:\setup.iss" \
      wine 'D:\setup.exe' /s /f1'C:\setup.iss'
  EDIT --registry="HKCU\Software\Wine\AppDefaults\Game.exe\DllOverrides\comdlg32=native,builtin"

  ON BUILD END
    RUN rm -rf "SharedSupport/wine-prefix/drive_c/Program Files (x86)/Game/Setup Files"
  END

  LAUNCH
    RUN --graphics=direct-draw --mouse=grab-early \
        --mount=type=wine::link,source=store://saves,target="C:\users\wrappa\Documents" \
        --mount=type=wine::registry,source=store://settings/registry.reg,owns="HKCU\Software\Game" \
        wine 'C:\Program Files (x86)\Game\Game.exe'
  END
END
```

At the build's end, the game's `ON BUILD END` runs first, then the prefix
is packed into a disk image. The game reads disc 2 at launch, so both
discs are kept; a game that needs its discs only to install mounts them on
the installer's `RUN` instead
(`--mount=type=wine::drive,letter=d,cdrom,source=${input.disc-1}`), and
keeps nothing.

## What it is

- **A core module**, `USE wine`: a `.wap` file, its code instructions, path
  scheme, editor, command runner, mount types and watchable, built into
  wrappa and into the launcher, and a product of the package of its own
  (`WrappaWine`) ([swift-api.md](../swift-api.md)).
- **A thin adapter over a library**, `WineKit`
  ([The libraries](#the-libraries)). The module turns protocol requests
  into its calls. A caller's own launcher (`APP --executable`, Second
  Chance's) links the same library, so Wine behaves the same when an app
  is built and when it's opened, whoever opens it
  ([A caller's own launcher](#a-callers-own-launcher)).
- **The library records its format beside the prefix's image**, in
  `SharedSupport/wine-prefix.json` ([Packing](wine/prefix.md#packing)), and checks it
  when it opens a prefix, failing clearly on a mismatch rather than
  damaging a person's prefix.
- **It uses the [rosetta module](rosetta.md)**, as Wine is x86_64.
- **Its stores' keys start `cafe.cals.wrappa.wine.`**, wrappa's bundle id,
  so they're never the same as an app's own ([Its stores](#its-stores)).
- **Wine comes from `wine-mac-builds`**: our builds of WineHQ's releases
  with CrossOver's, Sikarugir's and our own Mac fixes, each pinned and
  never changed once published. Their patches are in `wine-mac-binaries`.
  One flavour carries every patch good for anyone running a program
  through wrappa. A patch for one program (to Wine's own DLLs, say) is
  that program's `.wap` file's, not the module's.

### The libraries

The code that manages Wine is in two libraries. Both are plain Swift that
knows nothing of `.wap` files or the protocol, depend on none of wrappa's
targets, and are products of the package named without "wrappa"
([swift-api.md § "Where it lives"](../swift-api.md#where-it-lives)).

- **`WineKit` manages Wine in general**: prefixes, running programs and
  shutting Wine down, the registry, drives, the disk image and its record,
  links and registry layers, and acting on a version's
  [features](../glossary.md#wine-feature)
  ([Versions and their features](#versions-and-their-features)). It has no
  AppKit. It also offers what a caller's own launcher needs and the module
  doesn't use:
  - a program's output, streamed as it runs;
  - Windows processes, found by their exe's name;
  - the caller's environment variables and in-process plugins for a
    program;
  - shutting Wine down with leftovers the caller names
    ([Sharing a Wine server](wine/running-programs.md#sharing-a-wine-server));
  - drives at launch ([Drives](wine/drives-and-links.md#drives));
  - finding a shadow ([Shadows](wine/prefix.md#shadows));
  - keeping programs other than the main one as accessories, with no Dock
    icon (with `activation-policy`);
  - migrating a prefix of an older format.
- **`WineHostKit` manages Wine's windows**: it depends on `WineKit`, and
  adds Wine's [host mode](../glossary.md#host-mode), which shows a
  program's windows as the app's own
  ([A program's windows in the app's own](wine/running-programs.md#a-programs-windows-in-the-apps-own)).
  It needs AppKit, so the module never links it.

A caller's own launcher can link both. wrappa's own launcher links
`WineKit`, and would link `WineHostKit` too once its launch shows Wine's
windows.

## Wine in the app

```wrapp
WINE::INSTALL [--version=<version>]
```

- **Adds the version's build** of Wine, by its URL and checksum in the
  module's table of versions, with `ADD --checksum=… --unpack`, into
  `SharedSupport/wine`, then prepares what's left for the Mac that builds,
  if anything. What can be done once (the run paths, the fixes for
  Armadillo under Rosetta) is done in `wine-mac-builds` instead.
  `--version` is a build's id (`macfixes-11.23-build4`)
  ([Versions and their features](#versions-and-their-features)). Exactly:
  - **without `--version`**, it lays in the newest build the table
    doesn't mark a preview (the first such in the table, which lists the
    newest first). The plan shows which, in the `ADD`'s URL and the
    version the module records. A version the table doesn't have fails
    the plan, naming the versions it has;
  - **the archive holds one folder**, `wine-<id>-macos-x86_64/`, with
    `bin/`, `lib/` and `share/` (GStreamer's framework is in `lib/`, found
    through Wine's run paths, so nothing goes in `Frameworks`). It's
    unpacked into `SharedSupport/.wine-unpacked/`, and the module's step
    after it moves that one folder to `SharedSupport/wine`, removing
    `.wine-unpacked`;
  - **its steps, in order**: the `ADD`, `ROSETTA::REQUIRE`, then the
    module's step that lays the folder in. The `APP` giving the
    entitlements comes between them, as an `APP` does, as the app's
    entitlements rather than a step of the plan. The version and its
    features are recorded in the module's own states as it's planned.
- **Requires Rosetta** (`ROSETTA::REQUIRE`), straight after Wine's
  download, so a Mac without it fails before any Wine step.
- **Gives the app Wine's [entitlements](../wrapp/instructions/app.md)**:
  `com.apple.security.cs.allow-unsigned-executable-memory`,
  `allow-dyld-environment-variables` for its library paths, and what else
  the hardened runtime refuses Wine. Exactly, with
  one `APP --entitlement` each:
  `com.apple.security.cs.allow-unsigned-executable-memory`,
  `com.apple.security.cs.allow-dyld-environment-variables` and
  `com.apple.security.cs.disable-library-validation` (Wine loads its own
  ad hoc signed libraries, which an app signed with an identity would
  otherwise refuse). `wine-mac-builds`' archives are signed ad hoc with
  none of them today, so an ad hoc build signs Wine's files again rather
  than leaving them shared ([cli.md § "Signing"](../cli.md#signing)), until
  its builds are signed with exactly this set.
- **The module has a stage for each version** to build `FROM`, named by
  its build id (`FROM wine::macfixes-11.23-build4`), so every `.wap` file's
  install is the same steps from the same start, and shares the layer.
- **Wine is in every app**, so the app is self-contained. Apps share Wine's
  blocks on disk through APFS clones (layers off layers, and the app off
  the last layer). Signing rewrites what it signs, and Wine's files,
  signed ad hoc without the app's entitlements, are signed again with
  them, so for now an ad hoc build re-signs Wine's files, and they aren't
  shared between apps ([cli.md § "Signing"](../cli.md#signing)), until
  `wine-mac-builds` signs them with exactly the set above.

### Versions and their features

A version is named by its `wine-mac-builds` build id: the release
`wine-macfixes-11.23-build4` is the version `macfixes-11.23-build4`, and
its stage `wine::macfixes-11.23-build4`. The release's platform suffix
(`-macos-x86_64`) isn't part of the id: the module only offers x86_64
builds, as Wine runs under Rosetta, though `wine-mac-builds` also
publishes arm64 ones. A build missing from the
table (`macfixes-11.23-build2`) isn't offered. The module offers:

| Version | Preview | What it is |
| --- | --- | --- |
| `macfixes-11.23-build7` | yes | Build 6's, and a screen given 8 bits a pixel by `ColorDepth` is a palette device, as 8-bit screens are on Windows |
| `macfixes-11.23-build6` | yes | Build 5's, and a window resized without a redraw keeps its picture |
| `macfixes-11.23-build5` | yes | Build 4's, gdiplus makes a picture of a DirectDraw surface, and the fixes otvdm's 16-bit programs need |
| `macfixes-11.23-build4` | | Build 3's, and a program's sound follows a changed output |
| `macfixes-11.23-build3` | yes | Build 1's, view layers, and a fix for a fault as Rosetta delivers a signal |
| `macfixes-11.23-build1` | | WineHQ's 11.23 with the Mac fixes, host mode among them |
| `macfixes-11.22-build1` | | The same from WineHQ's 11.22 |

- **Only exact builds have stages, for now.** There's no stage for a major
  version that picks its newest build. It may come later.
- **A version may be marked a preview**: the build is still being tried.
  `WINE::INSTALL` with no `--version` never picks one, and nor would a stage for a major version, once one comes.
- **The table is the module's `versions.json`**, each version's id, URL,
  SHA-256, size, whether it's a preview and its features, the pins copied
  from `wine-mac-builds`' published releases.
- **A version lists its features** (`has`), by name, so nothing guesses
  what a Wine has from its version number. Every version has every
  feature below but these: `macfixes-11.22-build1` lacks `host-event-time`
  and `view-layer`, and `macfixes-11.23-build1` lacks `view-layer`.

  | Feature | What the Wine has | What acts on it |
  | --- | --- | --- |
  | `msync` | CrossOver's msync and esync | The runner sets `WINEMSYNC` and `WINEESYNC` only with it |
  | `plugin-hook` | Wine's Mac driver loads each dylib `WINEMAC_PLUGINS` names, before Cocoa starts | `WineKit` loads a caller's in-process plugins through it; without it, a program runs with none |
  | `app-embedded` | Wine's Mac driver has host mode | `WineHostKit` ([A program's windows in the app's own](wine/running-programs.md#a-programs-windows-in-the-apps-own)) |
  | `view-layer` | Host mode shows a program's Metal and Vulkan views as layers | Host mode for DXMT and DXVK ([Direct3D 10 and 11](wine/running-programs.md#direct3d-10-and-11)) |
  | `host-event-time` | Host mode turns an event's time, on `-[NSEvent timestamp]`'s clock, into Wine's ticks | `WineHostKit` sends times on that clock, and otherwise on the clock Wine's ticks count on |
  | `activation-policy` | Wine's Mac driver reads `WINEMAC_ACTIVATION_POLICY` and `ActivationPolicy` (`accessory`: no Dock icon, never brought to the front) | The runner at build ([Running programs](wine/running-programs.md#running-programs)), and `WineKit` keeping programs other than the main one as accessories |
  | `color-depth` | Wine tells one program the screen has the depth `AppDefaults\<exe>\Mac Driver\ColorDepth` names (`8`, `16`), and the rest of Wine stays at 32 | An `EDIT --registry` of that value |
  | `gdi-scaled-centred` | Wine's Mac driver centres a GDI picture scaled up from an emulated mode, with black bars | Nothing of the module's |
  | `cocoa-start-wait` | Wine waits for a program's main thread to start Cocoa for as long as it takes | Without it, a loaded Mac can leave a program with no display, which the runner tries again once |
  | `rosetta-fs-addr32`, `rosetta-softice-probes` | Wine works around what Armadillo does that Rosetta faults on | Nothing of the module's: they let Armadillo-wrapped programs run |

- **`WineKit` acts on them**: given them by the module at build, and
  reading them from the prefix's record at launch ([Packing](wine/prefix.md#packing)).
- **The module's instructions check them when planning**, knowing the
  version `WINE::INSTALL` laid in: a step that needs a feature the version
  lacks fails the plan, naming it, such as an `EDIT --registry` of
  `ColorDepth` without `color-depth` (`feature-missing`). The version and
  its features are the module's own states, which `WINE::INSTALL` sets as
  it's planned; a Wine step with no `WINE::INSTALL` before it fails the
  plan, saying so (`wine-not-installed`).
- **An update moves an app only to another Wine of the same major
  version**, naming the new build exactly: `WINE::PREFIX --unpack` takes
  a prefix whose record names the same major version as the Wine laid in,
  and fails otherwise. Crossing major versions builds the app afresh.

## Its stores

Declared at the module's top level, each with a
[store key](../glossary.md#store-key) of its own under `cafe.cals.wrappa.wine.`
(wrappa's bundle id, the reverse of its domain), so they're the same
whatever the importer calls the module, and never the same as an app's own
`temp` or `settings` ([wrapp/stores.md](../wrapp/stores.md)):

| Store | Key | Retention | Shared by | Holds |
| --- | --- | --- | --- | --- |
| `prefix-data` | `cafe.cals.wrappa.wine.prefix-data` | keep | app | What the person's copy of the prefix adds to the app's: `shadow/`, a shadow for each image, and `identity.reg`, the `MachineGuid` layer |
| `temp` | `cafe.cals.wrappa.wine.temp` | cache | app | `C:\windows\temp` and the user's `Temp`, at launch |
| `gstreamer` | `cafe.cals.wrappa.wine.gstreamer` | cache | app | GStreamer's plugin registry for the app's copy of Wine, at launch |
| `gstreamer-build` | `cafe.cals.wrappa.wine.gstreamer-build` | cache | key | GStreamer's plugin registry for the build's copy of Wine, at build |

- **`prefix-data` is locked** (`--exclusive`), as a shadow can be attached
  only once. `wrappa store remove cafe.cals.wrappa.wine.prefix-data --app <id>`
  resets the person's prefix as a whole. Apart from `identity.reg`, nothing
  in it is of more than a cache's importance: what matters is in the
  `.wap` file's own stores. A lingering `wineserver` never holds its lock
  ([wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held)).
- **The runner declares the stores it uses** in its `stores` need
  ([extensions/protocol/needs.md § "What it needs"](../extensions/protocol/needs.md#what-it-needs)),
  as the `.wap` file never names them. At launch, they're `prefix-data`,
  `temp` and `gstreamer`, which wrappa's launcher makes, checks and locks
  before the launch's first step (a caller's own launcher does so itself:
  [A caller's own launcher](#a-callers-own-launcher)). At build, it's
  `gstreamer-build` alone. At build,
  `C:\windows\temp` is a temporary folder of the session's own
  ([The module's own links](wine/drives-and-links.md#the-modules-own-links)), not the `temp` store.
- **No store shared by the app is reached at build**, so Wine's install
  and `WINE::PREFIX --create` stay one layer for every app
  ([Wine in the app](#wine-in-the-app)): a step that reaches a store shared by app
  is keyed to that app
  ([building/layers.md § "Build layers"](../building/layers.md#build-layers)).
  `gstreamer-build` is shared by key, so it doesn't key a step to an app.
  It's a cache store rather than a session one, as a step that writes
  a session store is never restored, nor is anything after it in its stage
  ([building/layers.md](../building/layers.md)): with it, every Wine step
  at build would run on every build.
- **GStreamer's registry** is its cache of what its plugins offer, rebuilt
  by loading every plugin when it doesn't match (about a minute under
  Rosetta). It's reused only for a plugin at the same path, with the same
  modification time and size, so the shared default,
  `~/.cache/gstreamer-1.0/`, never matches an app's copy of Wine at its own
  path. The runner points `GST_REGISTRY` into `gstreamer` at launch, where
  an app's Wine stays put, and warms it alongside the rest; and into
  `gstreamer-build` at build. Each build's tree puts Wine at a path of its
  own, so the registry a build finds there doesn't match, and a build that
  loads GStreamer rebuilds it once, whichever build wrote it last. At build
  it's declared with `"rebuild-on-contents-change": false`, as it only
  saves a rescan and changes nothing a step writes, so a step restored
  from a layer doesn't run again because another build rewrote it.

## A caller's own launcher

An app with `APP --executable` has no launch of wrappa's
([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)),
so its own launcher does Wine's launch half, through `WineKit` (and
`WineHostKit`, for host mode). It finds the module's stores by the names
the `.wap` file gives them on `APP`, or by their fixed keys
([Its stores](#its-stores)), and does through the library what a `.wap`
file would at launch: `wine::link` and `wine::registry` mounts, the
runner's launch options, and `WINE::DRIVE` in a `LAUNCH`.

```wrapp
APP --executable=MacOS/my-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

Exactly what the library does, with an example launcher, is in `WineKit`'s
article
[*A caller's own launcher*](../../Sources/WineKit/WineKit.docc/OwnLauncher.md).

## What isn't the module's

- **Answer files and AutoIt scripts**: an installer module's.
- **A game's own rules and patches** (the settings one game series keeps
  in its INI files): a module for those games.
- **Patches to Wine's own DLLs for one program**: that program's
  `.wap` file's, with a code instruction of its own after `WINE::INSTALL`.
- **cnc-ddraw's settings** (`ddraw.ini`): core `EDIT --ini` with
  `--keys-must-exist`, after `WINE::WINETRICKS cnc_ddraw`.
- **Steam and Big Fish**: modules of their own, built on this one.
- **In-process helpers** (native fullscreen, the notch, the quit watch):
  what's good for everyone is patched into `wine-mac-builds` (its patches
  in `wine-mac-binaries`); what's one program's is its caller's, loaded
  through the library ([A caller's own launcher](#a-callers-own-launcher)).
- **Watching a Windows process, and a program's own environment
  variables**: the library's, for a caller's own launcher, not a build's
  ([A caller's own launcher](#a-callers-own-launcher)).
