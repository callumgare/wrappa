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

STAGE game FROM wine::macfixes-11.23-build4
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

> **Status: built (M6d–M6i, 2026-12-12)**, `WineKit` and `WineHostKit`
> included, but for `--display-mode` at build (below) and the checks on
> real Macs that are still open ([Not decided yet](#not-decided-yet)).
> Planned in
> [historical-plans/2026-11-15-wine-module.md](../historical-plans/2026-11-15-wine-module.md),
> built from
> [historical-plans/2026-12-11-m6-core-modules.md](../historical-plans/2026-12-11-m6-core-modules.md).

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
  `SharedSupport/wine-prefix.json` ([Packing](#packing)), and checks it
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
    ([Sharing a Wine server](#sharing-a-wine-server));
  - drives at launch ([Drives](#drives));
  - finding a shadow ([Shadows](#shadows));
  - keeping programs other than the main one as accessories, with no Dock
    icon (with `activation-policy`);
  - migrating a prefix of an older format.
- **`WineHostKit` manages Wine's windows**: it depends on `WineKit`, and
  adds Wine's [host mode](../glossary.md#host-mode), which shows a
  program's windows as the app's own
  ([A program's windows in the app's own](#a-programs-windows-in-the-apps-own)).
  It needs AppKit, so the module never links it.

Second Chance's launcher links both. wrappa's own launcher links
`WineKit`, and would link `WineHostKit` too once its launch shows Wine's
windows.

## Wine in the app

```dockerfile
WINE::INSTALL [--version=<version>]
```

- **Adds the version's build** of Wine, by its URL and checksum in the
  module's table of versions, with `ADD --checksum=… --unpack`, into
  `SharedSupport/wine`, then prepares what's left for the Mac that builds,
  if anything. What can be done once (the run paths, the fixes for
  Armadillo under Rosetta) is done in `wine-mac-builds` instead.
  `--version` is a build's id (`macfixes-11.23-build4`)
  ([Versions and their features](#versions-and-their-features)). Exactly
  (clarified 2026-12-11):
  - **without `--version`**, it lays in the newest build the table
    doesn't mark a preview (the first such in the table, which lists the
    newest first), and the plan shows which, in the `ADD`'s URL and the
    version the module records; a version the table doesn't have fails
    the plan, naming the versions it has;
  - **the archive holds one folder**, `wine-<id>-macos-x86_64/`, with
    `bin/`, `lib/` and `share/` (GStreamer's framework is in `lib/`, found
    through Wine's run paths, so nothing goes in `Frameworks`). It's
    unpacked into `SharedSupport/.wine-unpacked/`, and the module's step
    after it moves that one folder to `SharedSupport/wine`, removing
    `.wine-unpacked`;
  - **its steps, in order**: the `ADD`, `ROSETTA::REQUIRE`, then the
    module's step that lays the folder in; the `APP` giving the
    entitlements comes between them, as an `APP` does, as the app's
    entitlements rather than a step of the plan, and the version and its
    features are recorded in the module's own states as it's planned
    (clarified 2026-12-11).
- **Requires Rosetta** (`ROSETTA::REQUIRE`), straight after Wine's
  download, so a Mac without it fails before any Wine step.
- **Gives the app Wine's [entitlements](../wrapp/instructions.md#app)**:
  `com.apple.security.cs.allow-unsigned-executable-memory`,
  `allow-dyld-environment-variables` for its library paths, and what else
  the hardened runtime refuses Wine. Exactly (clarified 2026-12-11), with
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
  `wine-mac-builds` signs them with exactly the set above (clarified
  2026-12-12).

### Versions and their features

A version is named by its `wine-mac-builds` build id: the release
`wine-macfixes-11.23-build4` is the version `macfixes-11.23-build4`, and
its stage `wine::macfixes-11.23-build4`. The release's platform suffix
(`-macos-x86_64`) isn't part of the id: the module only offers x86_64
builds, as Wine runs under Rosetta, though `wine-mac-builds` also
publishes arm64 ones (clarified 2026-12-11). A build missing from the
table (`macfixes-11.23-build2`) isn't offered. The module offers:

| Version | Preview | What it is |
| --- | --- | --- |
| `macfixes-11.23-build7` | yes | Build 6's, and a screen given 8 bits a pixel by `ColorDepth` is a palette device, as 8-bit screens are on Windows (clarified 2026-12-11) |
| `macfixes-11.23-build6` | yes | Build 5's, and a window resized without a redraw keeps its picture |
| `macfixes-11.23-build5` | yes | Build 4's, gdiplus makes a picture of a DirectDraw surface, and the fixes otvdm's 16-bit programs need |
| `macfixes-11.23-build4` | | Build 3's, and a program's sound follows a changed output |
| `macfixes-11.23-build3` | yes | Build 1's, view layers, and a fix for a fault as Rosetta delivers a signal |
| `macfixes-11.23-build1` | | WineHQ's 11.23 with the Mac fixes, host mode among them |
| `macfixes-11.22-build1` | | The same from WineHQ's 11.22 |

- **Only exact builds have stages, for now.** There's no stage for a major
  version that picks its newest build. It may come later.
- **A version may be marked a preview**: the build is still being tried.
  `WINE::INSTALL` with no `--version` never picks one (clarified
  2026-12-11), and nor would a stage for a major version, once one comes.
- **The table is the module's `versions.json`**, each version's id, URL,
  SHA-256, size, whether it's a preview and its features, the pins copied
  from `wine-mac-builds`' published releases (clarified 2026-12-11).
- **A version lists its features** (`has`), by name, so nothing guesses
  what a Wine has from its version number. Every version has every
  feature below but these: `macfixes-11.22-build1` lacks `host-event-time`
  and `view-layer`, and `macfixes-11.23-build1` lacks `view-layer`.

  | Feature | What the Wine has | What acts on it |
  | --- | --- | --- |
  | `msync` | CrossOver's msync and esync | The runner sets `WINEMSYNC` and `WINEESYNC` only with it |
  | `plugin-hook` | Wine's Mac driver loads each dylib `WINEMAC_PLUGINS` names, before Cocoa starts | `WineKit` loads a caller's in-process plugins through it; without it, a program runs with none |
  | `app-embedded` | Wine's Mac driver has host mode | `WineHostKit` ([A program's windows in the app's own](#a-programs-windows-in-the-apps-own)) |
  | `view-layer` | Host mode shows a program's Metal and Vulkan views as layers | Host mode for DXMT and DXVK ([Direct3D 10 and 11](#direct3d-10-and-11)) |
  | `host-event-time` | Host mode turns an event's time, on `-[NSEvent timestamp]`'s clock, into Wine's ticks | `WineHostKit` sends times on that clock, and otherwise on the clock Wine's ticks count on |
  | `activation-policy` | Wine's Mac driver reads `WINEMAC_ACTIVATION_POLICY` and `ActivationPolicy` (`accessory`: no Dock icon, never brought to the front) | The runner at build ([Running programs](#running-programs)), and `WineKit` keeping programs other than the main one as accessories |
  | `color-depth` | Wine tells one program the screen has the depth `AppDefaults\<exe>\Mac Driver\ColorDepth` names (`8`, `16`), and the rest of Wine stays at 32 | An `EDIT --registry` of that value |
  | `gdi-scaled-centred` | Wine's Mac driver centres a GDI picture scaled up from an emulated mode, with black bars | Nothing of the module's |
  | `cocoa-start-wait` | Wine waits for a program's main thread to start Cocoa for as long as it takes | Without it, a loaded Mac can leave a program with no display, which the runner tries again once |
  | `rosetta-fs-addr32`, `rosetta-softice-probes` | Wine works around what Armadillo does that Rosetta faults on | Nothing of the module's: they let Armadillo-wrapped programs run |

- **`WineKit` acts on them**: given them by the module at build, and
  reading them from the prefix's record at launch ([Packing](#packing)).
- **The module's instructions check them when planning**, knowing the
  version `WINE::INSTALL` laid in: a step that needs a feature the version
  lacks fails the plan, naming it, such as an `EDIT --registry` of
  `ColorDepth` without `color-depth` (`feature-missing`). The version and
  its features are the module's own states, which `WINE::INSTALL` sets as
  it's planned; a Wine step with no `WINE::INSTALL` before it fails the
  plan, saying so (`wine-not-installed`; clarified 2026-12-11).
- **An update moves an app only to another Wine of the same major
  version**, naming the new build exactly: `WINE::PREFIX --unpack` takes
  a prefix whose record names the same major version as the Wine laid in,
  and fails otherwise. Crossing major versions builds the app afresh.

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

- **`--create`** makes a 64-bit (WoW64) prefix with `wineboot`, which
  installs the Mono and Gecko the build bundles, as Wine does by default
  (the runner doesn't turn off `mscoree` or `mshtml`; clarified
  2026-12-11), then:
  - **its defaults**, written directly rather than through winetricks:
    emulated display mode switches (`EmulateModeset`), no crash dialog,
    home folders not linked to the Mac's, no `winemenubuilder`;
  - **C: only**: every other letter, Z: included, is blocked at both `x:`
    and `x::`, so Wine can't hand a mounted Mac disk a letter;
  - **no link out of the app**: in the same step, it removes every link
    `wineboot` made out of the prefix (`dosdevices/z:` to `/`, and every
    profile's folders it links to `HOME`, `users/Default/*` included), as
    a link out of the app fails the build
    ([cli.md § "Signing"](../cli.md#signing));
  - **the `app` link**: `SharedSupport/app`, a link to `..`, beside the
    prefix, through which a drive's link reaches the rest of the app
    ([Drives](#drives)). It stays inside the app, so signing allows it;
  - **sets `prefix` to `created`**, and registers an
    [`ON BUILD END`](../wrapp/instructions.md#on-build-end) that packs
    the prefix if `prefix` is still `created` then, so the `.wap` file never
    writes it, and nothing is packed once the prefix is packed or deleted.

  It's a block in the module's `.wap` file, its work done by code
  instructions it uses, as a code instruction can't register an
  `ON BUILD END`. Its layer is keyed on Wine's version.

  Exactly (clarified 2026-12-11):
  - **`wineboot`** is `wine wineboot --init`, run as the runner runs any
    Wine program at build ([Running programs](#running-programs)), then
    Wine is shut down, so its `.reg` files are written, before the rest.
    Exactly (clarified 2026-12-12): with no desktop started first (it's
    what makes one), "no display" tried again once, what it leaves running
    waited for with the leftover wait's limit, and Wine shut down after,
    and also when it fails;
  - **the defaults** are written into the registry files directly:
    `HKCU\Software\Wine\X11 Driver` `EmulateModeset`=`"Y"` (which Wine
    reads whatever its driver), `HKCU\Software\Wine\WineDbg`
    `ShowCrashDialog`=`dword:0`, and `HKCU\Software\Wine\DllOverrides`
    `winemenubuilder.exe`=`""` (turned off); home folders not linked is
    the links' removal below;
  - **a letter is blocked** by a link of its own name in `dosdevices`,
    `x:` and `x::`, to `blocked`, a name nothing has: Wine takes a letter
    whose entry is there as in use, and finds no drive at it;
  - **every link out of the prefix** is one whose target, followed from
    where it is, leads outside the prefix's folder; each is removed, and a
    link `wineboot` made under `drive_c/users/` is replaced by an empty
    folder of its name, so a program still finds `Documents`.
- **Which form**: exactly one of the four is given, or the plan fails.
  `--create` of a prefix that's already `created` or `packed`, `--pack` or
  `--delete` of one that isn't `created`, and `--unpack` of one that isn't
  `packed`, fail the plan (`prefix-not-created`); so does each form before
  any `WINE::INSTALL` (`wine-not-installed`). `--pack`, `--unpack` and
  `--delete` fail the plan while a Wine process is alive, naming its
  `START` (`wine-alive`). (Clarified 2026-12-11.)
- **`--pack`** packs the prefix into a disk image now, rather than at the
  end, and sets `prefix` to `packed`. A prefix that isn't `created` fails
  the plan. A later step that reaches into `C:\` fails, naming the line
  that packed it.
- **`--unpack`** turns a packed prefix back into a folder, for a build
  `FROM` an older app, and sets `prefix` to `created`, so the end packs it
  again. A prefix of an older format is migrated when the library can, and
  fails the step clearly, naming both formats, when it can't.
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
- **A `.wap` file reads the name as `${wine::const.user}`** where it writes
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
RUN --display-mode=640x480 wine 'D:\setup.exe'
```

- **It reads the command its own way**: a Windows path, `\` and all, and
  Windows arguments, run with `start /wait /unix` so the program finds its
  own folder. Exactly (clarified 2026-12-11):
  - **Words** are split at spaces and tabs. `\` is an ordinary character
    everywhere. `'…'` and `"…"` quote, with nothing escaped inside either
    (a `"` is quoted with `'…'`, and a `'` with `"…"`), and a quoted part
    joins the rest of its word: `/f1'C:\setup.iss'` is `/f1C:\setup.iss`.
  - **The first word says what runs**: `wine`, `wine64` (when the version
    ships `bin/wine64`) or the tree's `wine` by its path is Wine's
    `bin/wine`; `wineserver` is Wine's `bin/wineserver`, given the rest as
    written; a Windows path (`C:\…`, any letter) is as if `wine` came
    before it.
  - **A Windows program**, the word after `wine` being a Windows path, is
    run as `wine start /wait /unix <its Mac path> <the rest>`, its Mac path
    through the prefix's `dosdevices`: `C:\setup\setup.exe` is
    `<prefix>/dosdevices/c:/setup/setup.exe`, so `D:\…` follows the
    drive's link. Anything else after `wine` (`wine regedit /S x.reg`,
    `wine cmd /c echo`) is given to `wine` as written.
  - **A command with no program** (only spaces, or a lone `wine`) fails
    the step, saying so.
- **It gives every Wine process Wine's whole environment**, worked out for
  where it runs (the tree at build, the attached image at launch), and
  nothing inherited from `DYLD_*`. wrappa has no `ENV`, and a build-wide
  one would reach steps that aren't Wine's. `SharedSupport/wine` is the
  build's archive as `wine-mac-builds` lays it out (`bin/`, `lib/`,
  `share/`), and every library it bundles, GStreamer and MoltenVK among
  them, is found through its own `@loader_path` run paths. It sets
  (clarified 2026-12-11, from `wine-mac-builds`' layout):
  - `WINEPREFIX`, the prefix's folder: `SharedSupport/wine-prefix` in the
    tree at build, the attached image's mount point at launch;
  - `USER=wrappa` ([The Windows user](#the-windows-user));
  - no library paths: no `DYLD_*` at all, as the run paths find the
    build's libraries;
  - for MoltenVK, nothing: Wine itself points `VK_DRIVER_FILES` at the
    build's own `share/vulkan/icd.d` when none of `VK_DRIVER_FILES`,
    `VK_ICD_FILENAMES` and `VK_ADD_DRIVER_FILES` is set, so none of those
    is passed on;
  - for GStreamer, its plugins and its scanner in the build's framework,
    `GST_PLUGIN_SYSTEM_PATH=<wine>/lib/GStreamer.framework/Versions/1.0/lib/gstreamer-1.0`
    and `GST_PLUGIN_SCANNER=<wine>/lib/GStreamer.framework/Versions/1.0/libexec/gstreamer-1.0/gst-plugin-scanner`,
    and its registry, `GST_REGISTRY=<store>/registry.x86_64.bin`, in the
    store that keeps it ([Its stores](#its-stores));
  - `WINEDEBUG=-all,err+all,trace+msgbox`, so a message box's text reaches
    the log;
  - `WINEMSYNC=1` and `WINEESYNC=1`, with `msync`;
  - `WINEDLLPATH_DXMT=<SharedSupport>/dxmt`, whenever `SharedSupport/dxmt`
    is there ([Direct3D 10 and 11](#direct3d-10-and-11));
  - at build, `WINEMAC_ACTIVATION_POLICY=accessory`, with
    `activation-policy`, as a build runs unattended: in Wine's processes
    only, so no installer takes a Dock icon or the front.

  Of the environment it would otherwise pass on (a step's, or the
  launch's), it leaves out every `DYLD_*`, every `WINE*` it doesn't set
  itself (a developer's own `WINEPREFIX`, `WINEDLLOVERRIDES`,
  `WINESERVER`, `WINELOADER`), the three Vulkan variables above, and
  GStreamer's `GST_PLUGIN_PATH`, `GST_PLUGIN_SYSTEM_PATH`,
  `GST_PLUGIN_SCANNER` and `GST_REGISTRY*`, so a Wine process sees the
  build's own of each (clarified 2026-12-11).

  A caller's own launcher adds its own variables and in-process plugins
  through `WineKit` (`WINEMAC_PLUGINS`, the plugins' paths joined by `:`,
  with `plugin-hook`); the module adds none. A caller's variables are
  added last, over the rest, but never replace `WINEPREFIX` or `USER`
  (clarified 2026-12-11).
- **In a build, it waits its programs out itself**, before its step ends, as a build's `RUN`'s
  leftovers get only ten seconds
  ([processes-and-mounts.md § "A `RUN`'s processes"](../wrapp/processes-and-mounts.md#a-runs-processes)),
  with a limit, then ends what's left of Wine's processes (an installer
  hands off to a child). At launch, a step already waits for
  everything its program started, with no limit, so it ends nothing early
  there
  ([processes-and-mounts.md § "In a `LAUNCH` block"](../wrapp/processes-and-mounts.md#in-a-launch-block)). Beside a started server it waits until
  only Wine's own system programs are left (`services`, `winedevice`,
  `plugplay`, `svchost`, `rpcss`, `explorer`, `lsass`), as `wineserver -w`
  would wait for the server itself, which a `--persistent` one never ends.
  The limit (clarified 2026-12-12, replacing 2026-12-11's, which took the
  `RUN`'s `--timeout` as the limit) is the runner's own: 5 minutes, a
  second counting as half while the Mac is heavily loaded (as
  [Sharing a Wine server](#sharing-a-wine-server) defines it), counted
  from the step's own program ending. The `RUN`'s `--timeout` stays
  wrappa's, for the whole step, as for any `RUN`: the runner is told the
  time the step has left
  ([extensions/extension-protocol.md § "Running a command"](../extensions/extension-protocol.md#running-a-command)),
  and its wait never goes past it. Reaching its own limit logs the Wine
  programs still running and ends them, Wine's own way (shutting Wine
  down, below), without a server of its own, or, beside a started server,
  by killing what's left that isn't a system program and that the `RUN`
  started; it doesn't fail the step, whose own program has finished. If
  the step's `--timeout` runs out first, the step fails, as any `RUN`'s
  timeout does, and what it was running is ended.
- **No display** (`nodrv_CreateWindow`) fails the step, which is tried
  again once (on a Wine without `cocoa-start-wait`, a loaded Mac can cause
  it). Exactly (clarified 2026-12-11): the program's output holding
  `nodrv_CreateWindow` is "no display"; a `RUN` whose program printed it
  is run once more, from its start, whatever the version, and fails the
  step if it prints it again, saying the program found no display. Failing
  so, what the `RUN` left running is ended at once, not waited for: Wine
  is shut down, or, beside a started server, only the programs the `RUN`
  started are ended, and the server and its
  [Wine session](../glossary.md#wine-session) are left as they are
  (clarified 2026-12-12).
- **It starts the desktop first**, and waits as long as that takes.
  Exactly (clarified 2026-12-11): before its program, the runner runs
  `wine wineboot`, which starts Wine's services and its desktop
  (`explorer`), and waits for it to end with no limit; a `RUN` beside a
  started server, whose desktop is up already, skips it.
- **In a build, each Wine program runs in the step's sandbox**, its needs
  the runner's (the `gstreamer-build` store), with the rules Wine's server
  and the window server need beside them, which only a core module's
  runner is given ([isolation.md § "Executable handlers' sandbox"](../isolation.md#executable-handlers-sandbox);
  clarified 2026-12-11): reading and writing `/private/tmp/.wine-<uid>`,
  `AF_UNIX` sockets, binding and connecting a unix socket there, and
  registering and looking up Mach names starting `/tmp/.wine-<uid>/`, and
  with `msync` those starting `wine-` (its `wine-<hash>-msync`), for the
  server; and for the window server, what a program that may show a
  window needs, as [Wine's window server rules](#wine-and-the-window-server)
  list.
- **`--monitor-process` works**, the program being the process. Exactly
  (clarified 2026-12-12): a `RUN` given a signal that takes its process
  (`--monitor-process`, `--fail-when`, `--done-when`) is run as any `RUN`
  is, the desktop first and its leftovers waited for, its one step marked
  as the process; the process is the program's first run (`wine start
  /wait /unix …`, or `wine` with what follows), so a "no display" retry
  is part of the step, not a second process. `--fail-when` or
  `--done-when` ends it, and what the step started, as for any `RUN` run
  as a process.
- **A Wine `RUN` or `START` needs the prefix `created`**: with it `none`
  (no `WINE::PREFIX --create` yet, or after `--delete`) or `packed`, it
  fails the plan (`prefix-not-created`), saying to create it or naming
  the line whose `--pack` (or the build's end) packed it, as there's no
  prefix folder to run in (clarified 2026-12-12).
- **Its options**, given on the `RUN` or `START`
  ([extensions/extension-points.md § "Its options"](../extensions/extension-points.md#its-options)):

  | Option | At | Is |
  | --- | --- | --- |
  | `--display-mode=<w>x<h>` | build | The screen an installer sees, for installers that check |
  | `--graphics=direct-draw\|direct-3d`, `--window=…`, `--display-mode`, `--mouse=grab-early\|free` | launch | How the game is shown |
  | `--quit-key=<key>`, `--quit-confirm-key=<key>` | launch | A quit key for a game that ignores ⌘Q |
  | `--clean-exit-log=<file>`, `--clean-exit-line=<text>` | launch | A log line that says the game quit, rather than crashed |
  | `--fullscreen-setting=<file>:<key>` | launch | Where the person's fullscreen choice is written back into the game's settings |
  | `--clear=<path>` | launch | A file removed before the program starts (a lock file a game left) |

- **`--display-mode=<w>x<h>[x<depth>]` at build** (clarified 2026-12-11,
  from Second Chance's documented behaviour): the screen an installer
  sees, as a launch's game would. Each size is 320 to 8192 and the depth,
  if given, 8, 16 or 32; anything else fails the plan, naming the option.
  It's set once Wine's desktop is up and before the program starts, in
  the session the program runs in, by a small Windows program the module
  carries, `display_mode.exe`, which calls `ChangeDisplaySettingsExW`
  without `CDS_FULLSCREEN`, so the mode lasts the session; with
  `EmulateModeset` the Mac's display is never touched. Being in the step's
  options, it's in its key. **Not built yet**: the module doesn't carry
  `display_mode.exe` (it's built with MinGW, which wrappa's development
  has no way to build yet), so a step given it plans, and fails when built,
  saying so.
- **The launch options, exactly** (clarified 2026-12-12, the M6 plan's
  Q11, from Second Chance's documented behaviour, its `docs/wrappfile.md`
  § "The launch, volumes and app" and `docs/wine-in-process-helpers.md`).
  Each is one word, `--<name>=<value>`, and its value is text the runner
  reads itself, so a Windows path in one is never resolved by wrappa. A
  launch option on a build's `RUN` fails the plan, naming it as a
  launch's, and so does any option on a `START wineserver`, which runs no
  program of the game's. In Second Chance, five of them arm the
  launcher's in-process helpers, code loaded into the game's own process
  through Wine's Mac driver; the module has none
  ([Deviations from Second Chance](#deviations-from-second-chance)), so
  those are read and checked, change nothing yet, and the plan warns
  (`handler-warning`) that they do nothing, saying why:
  - **`--graphics=direct-draw|direct-3d`** says what the program draws
    with. In Second Chance it chooses which helpers to arm, and whether a
    quit before the first frame is a failure (the quit watch's frames).
    Read and checked, any other value failing the plan; it does nothing
    else, and warns of nothing, as it's a fact about the program rather
    than something asked for.
  - **`--window=fullscreen|windowed`** overrides native fullscreen, the
    helper that puts the game's window in a fullscreen Space when it asks
    for fullscreen: `windowed` leaves it unarmed, `fullscreen` makes every
    window that can go fullscreen do so. A helper's: it warns.
  - **`--display-mode=<w>x<h>[x<depth>]`** is the build's, set before the
    program starts in its session, checked the same way, and, as at build,
    fails the step when it's run, as the module doesn't carry
    `display_mode.exe`.
  - **`--mouse=grab-early|free`** says what cnc-ddraw does with the mouse.
    `grab-early` is the cursor lock helper's (it has cnc-ddraw take hold of
    the mouse at the start, so the first click counts); `free` has
    cnc-ddraw never take hold, which Second Chance does with an `EDIT` of
    `devmode` in the exe's own section of its `ddraw.ini`, whose place its
    docs don't give. Neither is built: it warns.
  - **`--quit-key=<keys>`** has the app's Quit press those keys in the
    game's window instead, for a game that ignores Wine's quit, and
    **`--quit-confirm-key=<keys>`**, beside it, presses its keys at a
    second Quit within 10 seconds, for a game whose quit key asks first.
    Both are the quit watch helper's, which presses the keys inside the
    game's process: they warn. `--quit-confirm-key` without `--quit-key`
    fails the plan. The keys are text, not checked against Second Chance's
    key notation.
  - **`--clean-exit-log=<file>` and `--clean-exit-line=<text>`**, given
    together or the plan fails, are built: for a game whose exit status
    means nothing (Her Interactive's later engine), a program that exits
    with a status other than 0 has quit cleanly if `<file>`, a Windows
    path resolved against the attached image, was written since the
    program started and has a line holding `<text>`. The step then
    succeeds, and the launch log says so, naming the log; otherwise the
    status fails it as any `RUN`'s does.
  - **`--fullscreen-setting=<file>:<key>`** names where the game keeps its
    own fullscreen setting, so the person's last choice with the window's
    green button is written back into it once the game has quit. Only the
    native fullscreen helper sees that choice: it warns.
  - **`--clear=<path>[;<path>…]`** is built: each path, split at `;`, is a
    Windows path on `C:`, not `C:\` itself and with no `.` or `..` part,
    or the plan fails; each is removed, a file or a folder, from the
    attached image (so from the shadow) once the session has opened and
    before the program starts, at every launch, for a game that leaves a
    mark that stops its next start (Webmaster's `wmLaunch.tmp`). One
    that isn't there is passed over. One that passes through a symbolic
    link, or is one (a `wine::link`'s, say), fails the step, as removing
    it would reach outside the image or undo a link (clarified 2026-12-12).
- **A program that needs fewer colours** gets an `EDIT --registry` of its
  `ColorDepth`, which needs `color-depth`:
  `EDIT --registry="HKCU\Software\Wine\AppDefaults\wm.exe\Mac Driver\ColorDepth=8"`.
  Only that program sees the depth.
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
  ([processes-and-mounts.md § "Layers"](../wrapp/processes-and-mounts.md#layers)).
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
  `wineserver -k`, then `-k9`, then ends any of Wine's processes still
  running. A session counts as done once only system
  programs and the leftovers a caller of `WineKit` names (Steam's overlay
  and web helper) remain; the module names none
  ([implementation-notes.md § "Shutting Wine down"](../implementation-notes.md#one-place-that-second-chances-code-should-be-consulted-shutting-wine-down)).
  Exactly (clarified 2026-12-11, following Second Chance):
  - **Wine's processes in the prefix** are the programs run from the
    app's own Wine (their executable, by its real path, in the app's
    `SharedSupport/wine`, so never another app's), wherever they work, as
    a program on a drive works through the `app` link or under `/Volumes`:
    one app has one prefix (clarified 2026-12-11, M6d's review; the
    working folder was the test before). They're found from the Mac's
    process list, never by asking the server, so they're found when the
    server has gone. A program's name is its Windows one
    (`C:\windows\system32\services.exe` is `services.exe`), matched
    without case.
  - **A server is running** when that list holds Wine's `wineserver` (by
    its first argument or its executable's name), never by asking
    `wineserver` itself, which may start a server when it finds none
    (clarified 2026-12-11, M6d's review).
  - **The grace period**, 5 seconds, ends at whichever comes first: the
    server ending (`wineserver -w`), or only system programs and named
    leftovers being left. The second, routine, goes straight on to
    `wineserver -k` rather than waiting out the server's linger.
  - **Then `wineserver -k`**, and 5 seconds for the server to end; **then
    `wineserver -k9`**, every one of Wine's processes left in the prefix
    killed (`SIGKILL`), as `-k9` kills only the server, and 5 seconds
    more. However it ends, Wine's processes still in the prefix are
    killed last, as a server that has gone can leave programs that never
    notice.
  - **On a heavily loaded Mac** (the one-minute load average at or above
    its number of active cores), each of those waits is three times as
    long.
  - **Before a session opens**, at build or at launch, programs left by a
    session that was killed (with no server running) are killed first, so nothing takes one of them for its own.
  - **Beside a started server**, a `RUN`'s wait for its programs reads the
    same process list: it's done once only system programs are left.

Exactly, at build (clarified 2026-12-11):

- **`START wineserver …`** is the runner's process: it runs Wine's
  `bin/wineserver` with the arguments as written (programs left in the
  prefix by a killed session cleared first), and it's ready once the
  server answers, its socket there in its folder under
  `/private/tmp/.wine-<uid>/` (`server-<device>-<inode>/socket`, by the
  prefix folder's device and inode, in hex, as Wine names it). Its `stop`
  shuts Wine down as above, beginning at `wineserver -k`, as its
  programs are the session's. A `START` of any other Wine program fails
  the plan, as only the server says when it's ready and how it's stopped
  (clarified 2026-12-11). Exactly (clarified 2026-12-12):
  - **the runner adds `--foreground`** (first) when the arguments don't
    already keep it in the foreground (`--foreground`, `-f`, or `f` among
    short options run together), as a server that forks away leaves the
    process wrappa started ended and the server untracked;
  - **its `stop` begins at `wineserver -k`**, with no grace period first,
    and never signals a process that isn't still the server it started:
    the pid's executable, or for a script its argument, must still be
    Wine's `bin/wineserver`. A pid that has gone is stopped already; one
    that's something else fails the `stop`, so wrappa ends its own
    process itself
    ([extensions/extension-protocol.md § "Stopping a started process"](../extensions/extension-protocol.md#stopping-a-started-process)).
- **A `RUN` beside it** hands the server Wine's system programs that are
  alive once its own program has ended and weren't before it started
  (`belongs-to`), and waits for the rest as above.

### Wine and the window server

A Wine program at build may show a window, an installer's, through the
Mac driver, which needs the window server's services
([isolation.md § "Executable handlers' sandbox"](../isolation.md#executable-handlers-sandbox)).
The rules every Wine program at build is given for it (clarified
2026-12-11, from the spike and M6e's check in a Screen Slots login, where
denied them `wineboot` exits 53 and the next program hangs):

- **every `mach-lookup`**: a list of the window server's, Launch Services',
  preferences', fonts', the pasteboard's, input methods', audio's and
  the other services an AppKit program looks up let `wineboot` finish
  but left Notepad running with no window, so it isn't narrowed;
- **`iokit-open` of the graphics' and window server's user clients**:
  `IOSurfaceRootUserClient`, `AGXDeviceUserClient`,
  `AGXSharedUserClient`, `IOAccelerator`, `AppleGraphicsControlClient`,
  `IOFramebufferSharedUserClient`, `AppleMGPUPowerControlClient`,
  `RootDomainUserClient` and `IOHIDParamUserClient`;
- **`ipc-posix-shm`** named starting `wine` or `/wine`, and macOS's
  `apple.shm.notification_center`, `apple.cfprefs.…` and
  `com.apple.AppleDatabaseChanged`.

They're as narrow as M6e's check could make them: with them, `wineboot`
with the Mac driver finishes, and Notepad shows its window, takes typing
and quits, in the step's sandbox. A program that needs more (Direct3D
through DXMT or DXVK, an installer's own) may show what's missing, to
be added here.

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
  ([The module's own links](#the-modules-own-links)).
- **Closing it** shuts Wine down, splits the registry, removes the links,
  and detaches the image once nothing else of Wine's needs it: at a
  `STOP`, the launch's end, a failed step, or the person quitting. None
  of that is done while any of Wine's processes runs: closing then is
  refused, naming them (clarified 2026-12-11, M6d's review).
- **A launch that never runs Wine** never asks for Rosetta or attaches the
  image.

## Windows paths

`wine://C:\…`, short form `C:\…` (any drive letter), is a
[path scheme](../glossary.md#path-scheme)
([wrapp/paths.md](../wrapp/paths.md)):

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
- **Exactly** (clarified 2026-12-11): the short form is any letter, `:`
  and `\` (or `/`); `C:\a\b` is `SharedSupport/wine-prefix/drive_c/a/b`,
  `\` and `/` both separators, the letter in either case. A letter
  neither `C` nor in `drives` fails the plan, naming it and saying to add
  it with `WINE::DRIVE`. With the prefix `packed`, a path into `C:\` fails
  the plan, naming the line whose `WINE::PREFIX --pack` (or the build's
  end) packed it (`prefix-not-created`); with it `none`, it resolves into
  the tree as ever. Exactly (clarified 2026-12-12): what's refused is a
  path that resolves into the prefix's folder, so `C:\…`, and another
  letter whose drive's folder is in the prefix; another letter whose
  folder is elsewhere in the app resolves as ever once the prefix is
  packed. The build's end names itself as "the build's end", never the
  line of the `WINE::PREFIX --create` whose `ON BUILD END` it is. Exactly
  (clarified 2026-12-12): `.` and `..` are worked out within the path, and
  one whose `..` climbs above its drive's root (`C:\..\..\Users`) is
  refused, so a Windows path never leads out of the prefix, nor out of its
  drive's folder for another letter. That's every Windows path the module
  turns into a Mac path, in one place: a `wine://` path, `WINE::DRIVE`'s
  folder, `WINE::DXVK --into`, `wine::link`'s `target` and a Windows
  program a runner runs. It fails the plan where the path is known when
  planned, and the step otherwise. A path is resolved by the module's own handler,
  so it needs no `WINE::INSTALL` before it: `ADD setup.exe "C:\setup.exe"`
  ahead of `WINE::PREFIX --create` is the prefix's folder, made by the
  `ADD`.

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
- **Exactly** (clarified 2026-12-11):
  - a key starts with its root, `HKCU` or `HKEY_CURRENT_USER` (in
    `user.reg`), `HKLM` or `HKEY_LOCAL_MACHINE` (in `system.reg`),
    `HKU\.Default` or `HKEY_USERS\.Default` (in `userdef.reg`), or `HKCR`
    or `HKEY_CLASSES_ROOT` (`HKLM\Software\Classes`); any other root
    fails the plan, naming it. Keys and value names match without case;
  - `dword:` takes up to eight hex digits, and `hex:` and `hex(<type>):`
    bytes in hex separated by commas, as `.reg` writes them. Data in
    `"…"` is a string, the quotes removed, for a string that starts like
    a prefix (`"dword:1"`); anything else is a string as written;
  - a file imported is `REGEDIT4` or `Windows Registry Editor Version 5.00`
    (UTF-8, or UTF-16 with its byte-order mark), deletions (`[-key]`,
    `"name"=-`) included;
  - removing a value or key that isn't there changes nothing;
  - only what's edited changes: every other key and value, and Wine's own
    lines in the file (its header, a key's time and `#` lines), are written
    back as they were read, though not always byte for byte.
- **With nothing of Wine's alive**, it writes `user.reg` (`HKCU`) and
  `system.reg` (`HKLM`) itself, with no Wine, Rosetta or server. **With a
  Wine process alive**, it runs `wine regedit /S` with a `.reg` file of the
  change, so the running server takes it, and writes it when stopped. The
  plan shows which. Only the server's prefix is edited through regedit: a
  target that's another prefix's folder is written directly, alive or not,
  as the server doesn't hold it (clarified 2026-12-12).
- **Exactly, at build** (clarified 2026-12-12): its default target is
  the prefix's folder, `${wine::const.prefix}`
  (`SharedSupport/wine-prefix`); a target named is another prefix's folder
  in the app. It needs `WINE::INSTALL` before it (`wine-not-installed`) and
  the prefix `created` (`prefix-not-created`), as it edits the prefix's
  files. "Alive" is a Wine process in the step's `alive`: a started
  `wineserver`. With none, or with a target other than the prefix, the
  `EDIT` is one execute step, "edit the registry", which writes the files
  with no Wine. With one, and the prefix its target, it's a call,
  `RUN wine regedit /S 'C:\windows\temp\wrappa-registry-<hash>.reg'`,
  the file (`Windows Registry Editor Version 5.00`, in UTF-16 with its
  byte-order mark, as Wine's regedit reads a `REGEDIT4` file in the
  Windows ANSI code page and would garble text that isn't ASCII; the edits
  in order; `<hash>` the first 16 hex
  digits of the SHA-256 of its options as written) written there by the step's work first and removed
  after, so the plan shows the `RUN`. `--registry-import`'s file is read
  as the step's own, a path of the Mac's checked as an `ADD`'s source.
  An `EDIT` with the editor's options in a `LAUNCH` is the launch's, not
  built yet.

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
- **`cabextract`** is `wine-mac-builds`' own standalone build,
  `cabextract-1.12-buildN-macos-x86_64`, from its package registry
  (`ghcr.io/callumgare/wine-mac-builds/cabextract`), downloaded by the step
  as a declared download pinned by its SHA-256, with the registry's
  anonymous `Authorization: Bearer QQ==` header
  ([extensions/extension-protocol.md § "A download's headers"](../extensions/extension-protocol.md#a-downloads-headers)),
  kept in the download cache and never in the app. Its x86_64 build runs
  on any Mac that runs Wine, under Rosetta on Apple silicon (clarified
  2026-12-12, replacing Homebrew's bottle, which `ghcr.io` serves only
  with that header too).
- **It's cached** on the verb and the script's checksum, as a `RUN` is on
  its text.
- **Exactly** (clarified 2026-12-12):
  - it needs `WINE::INSTALL` and the prefix `created`, as a Wine `RUN`
    does, and runs as the runner runs a program
    ([Running programs](#running-programs)): Wine's environment, in the
    step's sandbox with Wine's rules, the desktop first unless a started
    server is alive, its leftovers waited for, and Wine shut down after
    (or, beside a server, its services handed over);
  - the script and `cabextract` (the one `bin/cabextract` in its archive)
    are laid in `SharedSupport/.wine-winetricks/`, removed when the step
    ends, so neither reaches a layer; winetricks runs as
    `/bin/sh <script> -q <verb>`, with `WINE` and `WINESERVER` (the
    stand-in), `WINETRICKS_DOWNLOADER=curl`,
    `WINETRICKS_LATEST_VERSION_CHECK=disabled`, its cache
    (`XDG_CACHE_HOME`) in that folder, and `PATH` the stand-ins, then
    `cabextract`'s folder, then macOS's own folders;
  - the stand-in `curl` takes curl's own options as winetricks passes
    them, the URL its one argument that isn't an option's value, and
    `-o <file>` (or `--output`) where it's written. It hands the URL to
    the handler, which asks wrappa for it as an unlisted download, with
    the SHA-256 winetricks gives the same URL on its line in the script,
    when that line holds one, and writes it to the file. A download
    refused or failing makes `curl` exit 22, as curl does for an HTTP
    error, and fails the step, naming it, as any download a handler asks
    for that's refused or fails does
    ([extensions/extension-protocol.md § "`download`"](../extensions/extension-protocol.md#download-getting-a-file)):
    a URL winetricks asks for is allowed when its line in the script
    gives its SHA-256, or by `--allow-net-req`;
  - with no `--script`, the module pins Sikarugir's macOS fork of
    winetricks, as Second Chance uses, by its URL and SHA-256.

## A program's windows in the app's own

Wine's Mac driver in our builds has a [host mode](../glossary.md#host-mode)
(`app-embedded`): it hands a program's windows to the app that started
Wine, instead of opening them itself, so the app owns real windows and
shows what the program draws in them.

- **The wiring**: the host checks in a Mach service, given to Wine as
  `WINEMAC_HOST_SERVICE`, with the app's process id as `WINE_HOST_PID`.
  The prefix's `HostWindows` value (in `HKCU\Software\Wine\Mac Driver`, or
  an `AppDefaults` key for one program) says which programs go to the
  host. A process whose host isn't listening is the plain driver. The
  messages are a protocol `wine-mac-binaries` defines.
- **`WineHostKit` holds it** ([The libraries](#the-libraries)): the
  service, and the AppKit host that shows a program's windows as the
  app's own.
- **It needs a Wine with `app-embedded`**, and `view-layer` for a program
  that draws through Metal or Vulkan ([Direct3D 10 and 11](#direct3d-10-and-11)).
- **Second Chance's launcher uses it.** wrappa's own launch shows Wine's
  own windows, until its launcher uses host mode.
- **The host's behaviour is Second Chance's**, copied from its
  `docs/wine.md` § "A program's windows in the wrapp's own" as the first
  draft copies Second Chance (clarified 2026-12-12, the M6 plan's M6i).
  What Second Chance's launch options and in-process helpers arm in its
  host isn't `WineHostKit`'s
  ([What the host leaves to its caller](#what-the-host-leaves-to-its-caller)).

```swift
import WineHostKit
import WineKit

try session.sendWindowsToHost(programs: ["Game.exe"])   // while Wine isn't running
let service = try WineHostService(wineFolder: session.installation.wine)
let host = WineWindowHost(service: service, clock: WineHostClock(features: features))
host.onCloseRequested = { window in host.askToQuit(window, name: "Iji") }
host.installWindowMenu()
let programs = WinePrograms(session: session, gstreamer: gstreamer).hosted(by: service)
let game = try await programs.start(#"C:\Iji\iji.exe"#)
```

### The service

`WineHostService` is what Wine's Mac driver connects to. Exactly
(clarified 2026-12-12):

- **It checks a Mach service in** (`bootstrap_check_in`) under a name the
  caller gives, by default the app's bundle id, `.wine-host.` and its
  process id; one name for each host. A name already checked in is
  refused.
- **The environment**: a program is given `WINEMAC_HOST_SERVICE`, the
  name, and `WINE_HOST_PID`, the app's process id (for in-process helpers
  that ask whether the app is in front). `WinePrograms.hosted(by:)` adds
  both to the caller's variables, so what a program starts reaches the
  same host.
- **Which programs go to the host** is the prefix's `HostWindows`:
  `WineLaunchSession.sendWindowsToHost` sets it to `y` (or `n`) for every
  program, or for the exes it names in their `AppDefaults` keys, in the
  prefix's registry (so in the shadow), while Wine isn't running; it's
  refused without `app-embedded`. Second Chance turns it on for the game's
  program alone, so a launcher that starts it (Steam, Big Fish's Game
  Manager) keeps Wine's own windows.
- **Who may connect**: any process in the login session can look the name
  up, so a `hello` is taken only from a process of the app's own user (its
  audit token's effective user), naming its own process id, whose
  executable lies inside the Wine folder the host was given
  (`SharedSupport/wine`), found from the message's audit token
  (`proc_pidpath_audittoken`), so a process id reused since it was sent
  finds nothing. Wine re-parents its processes to launchd
  and rewrites their argument area, so neither the parent nor the
  environment can be checked. Anything else, a `hello` of a version
  other than 1, and a second `hello` from a process already connected,
  is answered with version 0, and the process uses the plain driver
  (clarified 2026-12-12). There's no limit on how many processes connect.
- **Each process taken gets a port of its own**, and the features both
  offer: the host takes every feature of version 1, view layers only where
  it can show them ([Metal views](#metal-views)).
- **Its messages reach the host in order**, on the main actor. A call the
  host has no answer for, or of a kind it doesn't know, is answered
  unsupported, so the driver uses its fallback; replies keep the calls'
  order. A message shorter than its kind's struct is dropped and logged.
  The driver's answers to the host's own questions (a drag's steps, a
  resize's sizes) are kept where the main thread's wait reads them, never
  through the main queue, which is waiting; only an answer still waited on
  is kept, and a late or unknown one is dropped (clarified 2026-12-12).
- **What a message brings is the host's to destroy** (clarified
  2026-12-12): only the one right the protocol hands on (the driver's port
  in `hello`, an IOSurface's) is kept, and everything else is destroyed,
  a reply right included, so a driver can leave no names behind in the
  host. A message whose port descriptor isn't a send right (a receive or
  send-once right) is destroyed whole and refused.
- **A full queue**: a reply to a call waits up to a second for room in the
  driver's queue, as does anything sent off the main thread; an event, a
  drag's step or a surface given back, sent from the main thread, waits
  10 ms, and is dropped rather than stall the app's every window behind a
  driver that isn't reading (clarified 2026-12-12).
- **A connection ends when its process goes** (its port dies): the kernel's
  dead-name notice for the driver's port, on the connection's own port.
  A notice is the kernel's only: one any other process sends (anyone may
  send a message with that id) is destroyed, and lets go of nothing
  (clarified 2026-12-12). A process that went before its `hello` was read
  is connected and disconnected at once. Stopping the service, or
  releasing it without stopping it, ends every connection, the host is
  told of each, and each process's driver then asks its program to
  quit.

### The host's windows

`WineWindowHost`, on the main actor, shows one window of the app's for each
of a program's windows: its GDI surfaces as its picture, its OpenGL views as
layers over it, its Metal views as the layer trees they draw in, with input
and focus, the cursor and where the program confines it, minimising,
zooming and fullscreen in a Space (each asked of the program, which answers
with its window state, as the protocol's header lays out), files dragged
onto a window, typing through an input method, the keyboard's layout
changing, and quitting. The rules it keeps, each Second Chance's:

- **AppKit never places a program's window**: a frame the driver sets is
  taken as it is, and never sent back as a change. A window AppKit pushed
  below the menu bar, reported to Wine, put a game's every click 66 points
  off.
- **A window's own picture goes at its frame-ready rect's origin at its
  own size, over black**; a view covering the window hides the picture
  beneath it, and the window is black where nothing is drawn. A surface is
  given back once a newer picture has replaced it on screen and the
  compositor is done with it; a frame whose size isn't its surface's is
  dropped, and the surface given back.
- **A window without a title bar that would show mostly off the screen**
  waits up to 0.25 s for the program to move it before it's shown; a focus
  the program asks for meanwhile is kept for when it shows.
- **After the person restores a minimised window**, its frame goes to Wine
  even unchanged: Wine restores the window's rect from the minimised one's,
  which has no title bar.
- **A window with a title bar has the traffic lights**, whatever buttons
  the program gave it, the ones it lacks greyed. Minimise, zoom and close
  ask the program ([The close button](#the-close-button)).
- **The person can resize a window only when the program lets them**: it
  has a sizing border (`WMH_WF_RESIZABLE`) or a maximise box, as the plain
  driver decides (clarified 2026-12-12). A fixed-size window can still go
  into a fullscreen Space ([Fullscreen Spaces](#fullscreen-spaces)).
- **A live resize by the person** is the program's `WM_ENTERSIZEMOVE` to
  its end (`QUERY_RESIZE_START`, `WINDOW_RESIZE_ENDED`), and each step is
  asked of the program before it's applied (`QUERY_RESIZE_SIZE`, its
  `WM_SIZING`, the edge being dragged as `WMSZ_*`), which may keep a
  minimum size or a shape: the host waits up to 0.1 s for its answer and
  uses the size it proposed without one. A process that lets one go
  unanswered isn't asked again, as in Second Chance. A maximised window
  isn't asked: the person starting to resize it asks the program to
  restore it, keeping the frame it has (`WINDOW_RESTORE_REQUESTED`, flags
  1), as the protocol's header says (clarified 2026-12-12).
- **A window the program owns** (a dialog) is an AppKit child of its owner
  while both are shown and both are topmost or neither is, so it stays
  above it and in its fullscreen Space. A disabled window, or one the
  program keeps out of the foreground (a menu, a tooltip, a game's hidden
  owner window), takes neither key nor main unless the program focuses it.
- **Focus**: a focus the driver asks for brings the app forward only when
  it says so (`WMH_FOCUS_ACTIVATE`), as the plain driver decides. A key
  change the program asked for isn't told back to it as gaining or losing
  focus: told, Iji's runner focused its other window in answer, the two
  taking key from each other 130 times a second. A program's window that
  stops being key tells the program it lost focus, except when the program
  is focusing another of its own or a sheet of the app's takes key.
- **A drag onto a window** waits on the program's answer as the plain
  driver does (0.1 s, 3 s, 180 s for the drop). Meanwhile the main run
  loop runs in a mode of the wait's own, as the plain driver's wait does,
  with nothing in it but what wakes the wait when the answer comes: no
  AppKit event, timer or main-queue block, so none of the driver's other
  messages, runs inside AppKit's dragging callbacks. They wait until the
  step ends, so a call the driver makes meanwhile (`displays_get`,
  `ime_key`) may go to its 2-second fallback (clarified 2026-12-12).
- **The displays**: the host answers `displays_get` with the Mac's
  displays in the protocol's space, the primary first at the origin, each
  one's work area its part outside the menu bar and the Dock, and tells a
  process that asked when they change (`DISPLAYS_CHANGED`).
- **Quitting**: the caller's Quit (`requestQuit`) sends each process
  Wine's quit request, which the program answers as a program on Windows
  would; the caller then waits for it to go.
- **Not done yet**, each answered as unsupported or left to the driver's
  default, as in Second Chance: `APP_DEACTIVATED`, `CURSOR_GET` and
  `window_get_frame`, Retina mode's halved units, a rejected focus
  (`FOCUS_REJECTED`), and an owner in another process.

### Fullscreen Spaces

- **The person can put any window with a title bar in a fullscreen
  Space** (its green button, ⌃⌘F, or Window ▸ Enter Full Screen), unless
  the program owns it, as Wine's driver offers an owned window none (Iji's
  game window, owned by GameMaker's hidden 1×1 window, went into one its
  owner kept switching away from), or it's `MAXIMIZED` or `DISABLED`.
- **A window the program lets resize is given the screen's frame**: the
  host sends `WINDOW_FRAME_CHANGED` with `WMH_FRAME_FULLSCREEN` and the
  screen's frame on the way in, and the frame it had before, without the
  flag, on the way out.
- **One it doesn't** (a game's fixed 640x480 window) keeps its size as the
  program sees it: the host scales its picture to fit the screen, centred
  over black, and maps the pointer back to the program's points. The
  program is told nothing, and the window keeps the Space's frame whatever
  frame the program gives it; the way out goes back to the program's
  latest.
- **The move into or out of a Space isn't the person resizing the
  window**: AppKit runs it as a live resize, which the host doesn't pass on
  (no `WM_ENTERSIZEMOVE`, no frames marked as a resize's). Meanwhile the
  picture the program last drew is shown fitted to the changing window and
  centred, until a frame of the new size comes or a second has passed.
- **A program that makes itself fullscreen** (an unowned window without a
  title bar covering the main screen, drawn in) goes into a fullscreen
  Space, as native fullscreen puts Wine's own windows there, unless the
  caller turns that off (`takesCoveringWindowsToSpaces`). It's given a
  title bar and close button over its content for its Space (the content
  never changes size, so the program is told nothing), added just before
  the move and taken off as it leaves. It comes out once the window no
  longer covers the screen, but only once the program draws in it again
  (or after half a second without), and a window the program hides first
  closes in its Space. With the switch off, such a window gets the menu
  bar and the Dock hidden while the app is active, as the plain driver
  hides them.

### The pointer

A program confines the pointer with `ClipCursor` and hides the Mac's
cursor to draw its own. The host follows rules of its own for both,
decided again at every move, and every change of key, Space, activation,
clip or cursor:

- **In a window** the pointer is free, to leave the window as any Mac
  window's is. Over the window's content the program's cursor shows,
  anywhere else (its title bar included) the arrow. The program is still
  told the pointer is inside its clip, so its own cursor waits at the
  edge while the real one is outside.
- **Fullscreen** (in a Space, or covering the screen), over the picture,
  it's held at the picture's left and right edges, the screen's whole
  height, so it always reaches the menu bar and title bar at the top and
  the Dock at the bottom. Over anything that isn't the program's window
  (the revealed menu bar, the Space's title bar, the Dock, another
  window), it's free and the arrow shows; back over the picture, it's held
  again with the program's cursor.
- **The screen's top and bottom edges**, fullscreen, free the pointer but
  keep the program's cursor: macOS shows the menu bar or the Dock only for
  a pointer pushed against the edge.
- **Inactive, or the window not key**, nothing is held and the cursor is
  macOS's.
- **The program's warps** (`SetCursorPos`) are carried out only while the
  pointer is held, or over the window of a program that confines it
  nowhere; a drawing tablet's moves are never warped, as its pen puts the
  pointer where it is.
- **A key window too small to show anything stands in** for the program's
  biggest one shown: the pointer is decided for that one, and ⌃⌘F takes
  that one in or out of its Space.
- **The hold is the window's mouse confinement**, which macOS keeps
  without warping, and the arrow is set outright, as a cursor the program
  hid otherwise stays hidden over the revealed menu bar.
- **A system cursor the driver names** (`cursor_set`) is `NSCursor`'s
  class method of that name (`IBeamCursor`, `_moveCursor`), called only
  when it's an identifier ending in `Cursor` that `NSCursor` answers with
  an object, and kept only when that's a cursor; any other name shows the
  arrow, as the name comes from another process (clarified 2026-12-12).

### The close button

- **A program's own window's red button (or ⌘W) is the caller's to
  answer** (`onCloseRequested`): Second Chance asks first, as a game saves
  only from its own menu, with a sheet, "Quit (the game)?", saying to save
  from the game's menu, Cancel the default and a destructive Quit, which
  `WineWindowHost.askToQuit` shows. Quit closes the window as Windows
  would (`WINDOW_CLOSE_REQUESTED`, the program's `WM_CLOSE`), which the
  program answers as it always has. With no `onCloseRequested`, the window
  is closed so at once.
- **A dialog** (a window owned by a bigger one that's shown) closes at
  once; a window owned by a smaller one (GameMaker's game window, owned by
  a 1×1 one) asks.
- **The sheet taking key isn't told to the program** as its window losing
  focus: White Wolf, told so, minimised itself.

### The Window menu

`WineWindowHost.installWindowMenu()` gives the app's menu bar a Window menu
with Minimize (⌘M), Zoom and Enter Full Screen (⌃⌘F), acting on the key
window as its buttons do, so each is asked of the program.

### A display unplugged

- **A program's Space whose display goes** stays fullscreen on the display
  macOS moves it to, the program's later frames scaled into it, until the
  program gives the window a title bar or hides it, or the person takes it
  out of its Space: Wine shrinks a game's window to a mode of its own,
  which, taken as the game asking for a window, took White Wolf's out of
  its Space and left it a box half off the screen. A display gone is one
  missing from `CGGetOnlineDisplayList`.
- **AppKit's overlay for the Space**, left where the display that went had
  it, is ordered out as the window moves or the displays change, as it
  goes on showing a blurred picture of the game in front of it.
- **A window in a Space that AppKit refits** to the screen its Space moved
  to tells Wine its new frame as fullscreen, as on the way in; and one
  that's off its screen is put back over it, as AppKit keeps nothing on a
  screen for the host.
- **The displays' answer changes**, and a process that asked is told
  ([The host's windows](#the-hosts-windows)).

### Input methods

- **Keys reach the program as key presses and releases**; the host gives
  none to an input context itself.
- **When the program has an IME open** and the input source is an input
  method, the driver hands the host each key (`ime_key`): the host makes a
  key-down event from it, gives it to its key window's input context, and
  answers with what the input method composed (marked text and its
  selection) or committed, and whether it took the key (not when it asked
  for a command, as with the plain driver). Where the program shows its
  composition (`ime_rect`) is where the candidate window goes, mapped as
  the window's picture is; `ime_clear` discards the marked text.
- **The keyboard's layout changing** is sent as `KEYBOARD_CHANGED`
  whenever the input source changes, as macOS's own notice doesn't reach
  the driver in host mode.
- **Input methods only work in an app Launch Services opened**: a host
  run from a shell, even inside an app bundle, gets every key swallowed.

### Metal views

A program drawing through Metal (DXMT's Direct3D 11, or Vulkan through
MoltenVK: DXVK, vkd3d) presents to a `CAMetalLayer`, not through surfaces.
A Wine with `view-layer` offers view layers in its `hello`, and a host
that takes them is sent `view_layer` for such a view: the id of a Core
Animation context the program's process exports the layer with.

- **The host shows it with a `CALayerHost`** (Core Animation's class for
  another process's layer tree, which Wine's own driver uses too) whose
  context is that id, as the one sublayer of the view's layer, so it's
  placed, hidden, stacked over the window's own picture and older views,
  clipped and scaled as any view is. Its origin is its top left, its
  bounds the view's size in points, sized again whenever the view's frame
  changes.
- **A view with a layer tree counts as having its picture** from then on
  (the program draws without a message per frame). A new `view_layer`
  replaces the tree; context 0, `view_destroy`, `window_destroy` and the
  connection ending end it.
- **The host takes view layers only where `CALayerHost` exists** (logging
  when it doesn't), and the caller can turn them down: such a view then
  shows nothing, as it does on a Wine without `view-layer`
  ([Direct3D 10 and 11](#direct3d-10-and-11)).

### Event times

An event's time is sent on `-[NSEvent timestamp]`'s clock, which stops
while the Mac sleeps, when the Wine has `host-event-time` (it turns the
time into its ticks itself). Without it (`macfixes-11.22-build1`), the
driver takes the time as its ticks' own, which go on through sleep, so the
host sends each event's time on that clock, working the difference out for
each event, so a sleep while a program runs is covered too
(`WineHostClock`). Sent as they are, every click, key and move reached a
program on Second Chance's 11.22 host as old as the Mac's sleeps, and a
Nancy Drew game ignored every click.

### What the host leaves to its caller

Second Chance's host does more, armed by its launch options or done with
its in-process helpers; none of it is `WineHostKit`'s, as the module has
no in-process helpers and its runner's matching options do nothing
([Running programs](#running-programs)). A caller's own launcher builds
them on `WineHostKit`:

- a window made fullscreen as it's first shown (`--wine.window=fullscreen`),
  a fixed-size window the person resizes scaled (`--wine.resize=scale`),
  the program not told when another app takes key (`--wine.focus=keep`),
  and a picture a launch names (`--wine.picture`);
- cnc-ddraw's: a size the program puts back after the person resizes its
  window kept as the window's minimum from then on (Second Chance's
  `learnedMinimum`; asking the program at each step of a live resize is
  the host's, [The host's windows](#the-hosts-windows)), and a covering
  window held back until the game draws in it;
- cursor lock's middle clicks (`--wine.mouse=grab-early`), the launch's
  quit and close keys pressed into the window for the person's Quit, and
  puppet control;
- the strip above a notch hidden from Wine (Second Chance's display below
  the notch helper): the host's space starts at the top of the screen.

## Direct3D 10 and 11

Wine's own Direct3D offers at most feature level 9_3 on a Mac, so a
program that asks for 10_0 or more can't make its device. Three
instructions give it another:

```dockerfile
WINE::DXMT                                 # DXMT 0.80 into SharedSupport/dxmt
WINE::DXVK --into="C:\Program Files\Key Fairy"
WINE::BUILTIN-DIRECT3D                     # Wine's own d3d8/9/10core/11, dxgi first
```

- **`WINE::DXMT`** lays DXMT 0.80, its last MIT release, into
  `SharedSupport/dxmt/`, laid out as Wine's own DLLs are. The runner sets
  `WINEDLLPATH_DXMT` to it whenever that folder is there
  ([Running programs](#running-programs)), and our builds look up the
  DLLs their stubs name there first. Beside the program its DLLs don't
  work.
- **`WINE::DXVK --into=<folder>`** puts DXVK-macOS 1.10.3's 64-bit
  `d3d11.dll` and `d3d10core.dll` in the program's folder, a Windows path.
- **`WINE::BUILTIN-DIRECT3D`** sets the prefix-wide DLL overrides that put
  Wine's own `d3d8`, `d3d9`, `d3d10core`, `d3d11` and `dxgi` first, for a
  release that ships a DXVK of its own which can't make a device on a Mac
  (Her Interactive's Steam releases).
- **Each download is pinned** by its checksum, through a `fetch` mount
  ([wrapp/instructions.md](../wrapp/instructions.md)).
- **DXMT and DXVK draw into a Metal layer**, so with host mode the Wine
  version needs `view-layer`. Without it, the program's windows stay
  Wine's own, and planning warns.
- **Exactly** (clarified 2026-12-12, the M6 plan's Q22): planning warns
  (`handler-warning`) whenever `WINE::DXMT` or `WINE::DXVK` is used with
  a version lacking `view-layer`, as the module can't know whether a
  caller's launcher uses host mode. Both need `WINE::INSTALL` before them;
  `WINE::DXVK` and `WINE::BUILTIN-DIRECT3D` need the prefix `created`.
  The pins are DXMT's
  `https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz`
  and Gcenx's
  `https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/dxvk-macOS-async-v1.10.3-20230507-repack.tar.gz`,
  each by its SHA-256, unpacked by the `fetch` mount. DXMT's archive's one
  top folder becomes `SharedSupport/dxmt` (its contents, when it holds
  more than one); DXVK's `d3d11.dll` and `d3d10core.dll` are those in its
  `x64` folder, copied into `--into`, a Windows path resolved as any is
  ([Windows paths](#windows-paths)). `WINE::BUILTIN-DIRECT3D` is five
  `EDIT --registry`s of `HKCU\Software\Wine\DllOverrides`, each of
  `d3d8`, `d3d9`, `d3d10core`, `d3d11` and `dxgi` set to `builtin,native`.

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
  with `--cdrom`: the value `<letter>:`, `cdrom`, in
  `HKLM\Software\Wine\Drives`, which a drive without it doesn't have;
  clarified 2026-12-11) and the `drives` state, and its link made in the prefix
  then, a relative link that's packed into the image and never remade:
  - **a folder in the prefix** is linked inside it;
  - **a folder elsewhere in the app** is linked through the `app` link
    beside the prefix, which leads to the app's `Contents/`:
    `d:` → `../../app/SharedSupport/discs/disc-1`. At build that's
    `SharedSupport/app`, a link to `..` ([The prefix](#the-prefix)). At
    launch, `WineKit` places a link beside the attached image,
    `~/Library/Caches/wrappa/wine/<app id>/app`, to the app's `Contents/`,
    remade at each launch as attaching the image is
    ([At launch](#at-launch)). So the drive follows the app wherever it's
    moved, and the app holds no link out of itself.
  - **a path of the Mac's** (`/Volumes/Drift`) can't be reached by a
    relative link, so it's listed in the prefix's record
    ([Packing](#packing)), and its link made each time Wine's session
    opens, at build and at launch, and removed when it closes. Exactly
    (clarified 2026-12-12): at build, it replaces only the letter's blocked
    link (or one to its own path a crash left); the letter is blocked again
    when it's removed, as when any drive is.

  The `drives` state is kept at build only: `D:\…` paths resolve through
  it ([Windows paths](#windows-paths)), the record's Mac paths come from
  it, and a build's session places them from it while it's open.
- **In a `LAUNCH` block, it lasts for the rest of the launch**, and it's
  how a kept store becomes a drive, as a build never reaches one
  ([wrapp/stores.md](../wrapp/stores.md)). It writes the registry,
  so it's placed only while nothing of Wine's is alive.
- **A store as a drive** is a relative link too: a store's
  folder is at a fixed depth under the home folder
  ([wrapp/stores.md § "Where each lives"](../wrapp/stores.md#where-each-lives)),
  so a link from the attached image reaches it, as a store's lock link
  does.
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
  a device: the label as given, and the serial as eight upper-case hex
  digits, each with no line break (clarified 2026-12-11). Where the folder can't be written when the drive is set up (a
  path of the Mac's, or a store at build), the plan fails, naming the
  option.
- **Its folder is an [any path](../glossary.md#any-path)**: relative, in
  the app; absolute, the Mac's; or a scheme's.
- **A drive is named by its letter**, so it returns no handle. One for some
  steps only is a mount, which is a handle already.
- **Exactly, at build** (clarified 2026-12-12): the letter is one of
  `d` to `y` (`c` is the prefix's, `z` blocked), either case. The folder is
  read by its form: a Windows path (`C:\…`) is in the prefix; a path
  starting `/` is the Mac's; one with a scheme other than `wine://` is
  refused at build (a store as a drive is a launch's, kept or not); any
  other is a path in the app, from `Contents/`. It needs `WINE::INSTALL`
  and the prefix `created`, and nothing of Wine's alive (`wine-alive`), as
  it writes the registry. Its step places the link and the registry type
  and writes `--label` and `--serial` into a folder in the app; the
  `drives` state maps the letter to the folder as `D:\…` resolves it (the
  path in the app, or the Mac's path), and a drive at a path of the Mac's
  is also kept in the module's state `mac-drives`, which packing writes
  into the record. A drive at a path of the Mac's is made each time a
  session opens at build too, reaching only what the step's sandbox lets
  Wine read, so one the build may not read is empty. `--seed` in a build
  fails the plan, as it's a launch's.
- **Exactly, at launch** (clarified 2026-12-12): the letter is one of `a`,
  `b` or `d` to `y` (`a` and `b`, which a build blocks as any other,
  for a game that wants its saves on a floppy's letter, as Webmaster's on
  `A:`), and not one the record lists as a drive at a path of the Mac's,
  nor one another of the launch's drives holds now, which fails the step
  (clarified 2026-12-12); one the build gave the prefix (in the image) is
  replaced for the launch. The folder is read by its form, as at build: a Windows path on
  `C:` is in the attached image; a path starting `/` is the Mac's; a
  `store://` path is a store's folder, any store, a kept one included; any
  other is a path in the app. It's linked as a relative link from the
  attached image wherever it can be (a store's folder, the app through
  the `app` link) and by its path otherwise, with its registry type, and
  kept in the session's record, which removes it when the session closes
  at the launch's end. It's placed only while none of Wine's processes
  runs, or it fails the step. `--seed=<folder>`, a folder in the app or a
  Windows path in the attached image, copies that folder's contents into
  the drive's folder when it's a store's folder and empty, and fails the
  plan for any other folder. `--label` and `--serial` are written into a
  store's folder; for a folder in the app or the image they fail the plan,
  as the app is signed and the image's writes are the shadow's, and for a
  path of the Mac's as at build.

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
  nothing of Wine's is alive: checked when planned at build, its removal
  where it's removed (its `UNMOUNT`, or its stage's end; clarified
  2026-12-12), and failing the step at launch.
- **At launch**, its `source=` may be any store, a kept one included.
  Exactly (clarified 2026-12-12): a launch can't clone into the signed
  app, so at launch it takes one `source` (a store's folder, any store,
  a folder in the app or a path of the Mac's), or `path` (a folder in the
  app), and links the drive to it as `WINE::DRIVE` at launch does, with
  its registry type; several `source`s fail the plan. `seed` fills an
  empty store's folder from a folder in the app the first time, as
  `WINE::DRIVE --seed` does. `label` and `serial` are written into a
  store's folder only. Its letter is never one the record lists, nor one
  another of the launch's drives holds now (clarified 2026-12-12). It's
  placed and removed only while none of Wine's processes runs, failing the
  step otherwise, and its removal leaves the letter as the image has it.
- **Exactly, at build** (clarified 2026-12-12): exactly one of `source`
  and `path` is given. Each `source` is a `bind` mount of the step's own,
  at `SharedSupport/.wine-drives/<letter>-<n>`, and its place step merges
  them into `SharedSupport/.wine-drives/<letter>` (clones, the first given
  winning), writes `label` and `serial` there, and links the drive to it
  through the `app` link; `path` is linked as it is, through the `app`
  link, and given the label and serial. Its remove step removes the link
  (the letter blocked again, as `WINE::PREFIX --create` left it), the
  registry type and the merged folder; for `path`, the `.windows-label`
  and `.windows-serial` it wrote into the folder are removed, and any the
  folder had before put back (clarified 2026-12-12). Its `writes` are the
  drive's link and its folder under `.wine-drives` (where a `path`'s own
  label and serial are kept meanwhile), not the registry's files,
  which two drives on one step both change. `seed` at build fails the
  plan. Its letter is never one the prefix has already (clarified
  2026-12-12): `c` and `z` fail the plan, as `WINE::DRIVE`'s do, and so does
  a letter in the `drives` or `mac-drives` state, as removing the mount
  would remove that drive.

### Discs

Every disc a game has is an [input](../glossary.md#input), a folder the
caller copied from the disc before the build started
([wrapp/input.md § "Giving one"](../wrapp/input.md#giving-one)):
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
  app. Exactly (clarified 2026-12-12): a folder in the app is never written
  to by the link itself: what a program writes in place of the link isn't
  collected into it, and stays where the program wrote it. Nothing stops a
  program writing through a folder link into the linked folder, though,
  which at build is in the tree the step may write.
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
  shadow kept. Exactly (clarified 2026-12-11, the M6 plan's Q17): a
  matching file in the folder seeds the store when the store has no file
  of that name, and otherwise the store's copy always wins, dates never
  compared; each matching file the store holds is linked, whether or not
  the folder had one; and at close a matching file that isn't a link (one
  the program made, or wrote over its link) replaces the store's copy, as
  it's the newest the program saved. Names match without case: the
  build's `IJI.INI` and the store's `iji.ini` are one file, kept under the
  store's name, as the store's copy wins (clarified 2026-12-11, M6d's
  review).
- **A folder a program put in place of a folder link** (removing the link
  and writing a folder of its own) holds what it saved newest: at close,
  and after a crash, its contents go into the store, each replacing the
  store's copy of that name, as a file written afresh does, and the folder
  the build had is put back (clarified 2026-12-11, M6d's review).
- **A person's file is never overwritten by the build's** (clarified
  2026-12-11, M6d's review): a link is recorded before it's placed, so
  one that fails partway is cleaned up, and recorded as being removed
  before what it set aside is put back; nothing is collected from a link
  being placed or removed, as what's in its folder then is the build's.
  The session's record is saved after each step, so a close killed at
  any point leaves the next launch what's left to do.
- **At build**, a link takes a cache or session store, as a build never
  reaches a kept store, so the person's saves are linked at launch only.
  Exactly (clarified 2026-12-12): its target is set aside by the module's
  library into `SharedSupport/.wine-mounts/<id>/`, beside the record of
  the link (`<id>` the first 16 hex digits of the SHA-256 of its source and
  target), as at launch, rather than by wrappa's `set-aside`, so a
  file-pattern target, which is several files, is set aside the same way.
  It needs the prefix `created`. Its remove step collects what the program
  wrote, removes the links and puts back what was set aside. Its `writes`
  is that folder.
- **At launch**, a link is made in the attached image, so it writes to
  the shadow, never the app, and it's made again at every launch.
  Exactly (clarified 2026-12-12): its `source` is a store's folder, any
  store, a kept one included, or a folder in the app; it's placed through
  the session's record, so a crash's link is recovered at the next
  launch, and its removal (its `UNMOUNT`, or the launch's end) collects
  what the program wrote, removes it, and puts back what it set aside in
  the image.
- **A link may be placed while a Wine program runs**, which sees it from
  then on.

### The module's own links

Unless turned off, Wine's session links `C:\windows\temp` and the user's
`Temp` folder: at launch, to the module's `temp` store, which can be
wiped; at build, to a temporary folder of the session's own, removed when
it closes, so an installer's temp files never reach a layer. Each goes to
a folder of its own there, `windows` and `user`, and neither is seeded
(clarified 2026-12-11).

At build (clarified 2026-12-12, the M6 plan's Q30), that folder is
`SharedSupport/.wine-session/temp`, in the tree, as a step's sandbox
writes only its tree: a session opens before a Wine `RUN`'s desktop when
no server is alive, and before a started `wineserver`, and closes once
Wine is shut down after the `RUN`, or at the server's `STOP`, or once the
server has ended by itself and Wine's processes are gone (clarified
2026-12-12). Its record
is `SharedSupport/.wine-session`, removed with it when it closes, so it's
never in a layer, as no layer is kept while a server lives and a `RUN`'s
own session closes before its step ends.

These, and the links of drives at a path of the Mac's, are the
session's: made when it opens and removed when it closes. At launch, so
is the `app` link beside the attached image ([Drives](#drives)). At
build, a link out of the tree is allowed while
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
- **Only what matters gets a layer**: a `.wap` file declares the registry it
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
  the next launch is split first. One of Wine's three files that's
  missing, when something was composed into it, refuses the split, naming
  the file: it's never read as Wine having deleted everything in it, and
  the layers keep what they had (clarified 2026-12-11, M6d's review).
- **Exactly** (clarified 2026-12-11):
  - **a key owned** owns its subkeys and every value in them; a
    `{key, value}` owns that one value. A key under `<root>\Software\` has
    its 32-bit view under `<root>\Software\Wow6432Node\` (the view of
    `HKLM\Software\Drift` is `HKLM\Software\Wow6432Node\Drift`); any other
    key has none;
  - **composing writes only what the layer owns** from its file: a key or
    value in the file the layer doesn't own is left out, and the plan's
    or step's log says so. A deletion in the file deletes what it names;
  - **what came from where** is the composed files' owned keys and values
    as they were once every layer was written, kept with the session, so a
    split compares Wine's files with them, not with the layers' files;
  - **a split** writes each difference into the layer's file as `REGEDIT4`:
    a value changed or added is written; a value or key Wine removed is
    written as a deletion (`"name"=-`, `[-key]`), and a key or value the
    layer already had is replaced. Then what came from where is updated to
    Wine's files, so the next split takes only what's new;
  - **the lock** is an `flock` on a file beside the layer's,
    `<file>.lock` (`registry.reg.lock`), held from reading the layer's file
    to writing it. **The compare-and-set** reads the file's SHA-256 with
    it, and writes (a temporary file renamed over it) only if the hash is
    unchanged just before, so a writer that doesn't take the lock isn't
    overwritten; otherwise the split is done again from a fresh read,
    once, and fails the second time, naming the file;
  - **per-session and per-Mac keys**
    ([Per-session and per-Mac keys](#per-session-and-per-mac-keys)) are
    never composed from or split into a layer that owns them only through
    a key above them (one owning `HKCU\Software\Wine` doesn't take
    `HKCU\Software\Wine\Fonts\Cache`); a layer that names one itself, or
    a value in one, takes it.
- **It's placed and removed only while nothing of Wine's is alive**, as
  edits to the files while a server runs aren't seen, and are overwritten
  at its next save: checked when planned at build, its removal where it's
  removed (its `UNMOUNT`, or its stage's end; clarified 2026-12-12), and
  failing the step at launch. What's alive is stopped newest first, so a
  server started after the layers has written its files before they're
  split.
- **Wine's own per-session keys** (fonts, displays, audio devices, mounted
  devices, the host name, `Volatile Environment`) stay in the shadow, and
  packing keeps them out of the image. They're listed exactly in
  [Per-session and per-Mac keys](#per-session-and-per-mac-keys).
- **`MachineGuid` is the module's own layer**, in its `prefix-data`
  store, as a DRM check or a trial may key on it: the same for one person
  across rebuilds, and different between people. On the first launch,
  with none, the module makes a new GUID and writes it there before
  composing: a new random GUID, lower-case with its dashes, written as
  `REGEDIT4` owning that one value (clarified 2026-12-11).
- **At launch** (clarified 2026-12-12): `source` is a `.reg` file in any
  store, a kept one included, and the layers placed are the session's
  record's, beneath which `identity.reg` is always the first. Placing one
  splits the layers already placed, then composes them all with it;
  removing one splits them all, then composes the rest again; the
  session's close splits what's left. Placing or removing one while any of
  Wine's processes runs fails the step.
- **At build**, a step can have layers too, for a sign-in that serves
  every app and belongs in no layer or app (in a cache store, as a build
  never reaches a kept one). Without a layer, a build step's registry
  changes stay in the tree's registry. Exactly (clarified 2026-12-12):
  `source` is a `.reg` file in a cache or session store, `owns` a key or
  a list of keys and `{key, value}`s, `include-32-bit` a bool; the layers
  placed are recorded in `SharedSupport/.wine-layers/` (a session's
  record). Placing one first splits the layers already placed, then
  composes them all with it; removing one splits them all, then composes
  the rest again; once none is left the record goes. Its `writes` is
  `SharedSupport/.wine-layers/<id>`, the id 16 hex digits of a SHA-256 of
  its `source`, rather than the record they share or the prefix's `.reg`
  files, so two layers on one step don't collide (`mounts-collide`),
  placed and removed in turn. It needs the prefix `created`, and nothing
  of Wine's alive (`wine-alive`), as it writes the registry's files.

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
   `MachineGuid`; exactly, [Per-session and per-Mac keys](#per-session-and-per-mac-keys)),
   and empties the scratch folders (`windows\temp`, the user's `Temp`,
   `users\wrappa\AppData\Local\Temp`), leaving each folder there
   (clarified 2026-12-11).
2. Writes `.metadata_never_index` and `.fseventsd/no_log` into the
   prefix's folder, so Spotlight and `fseventsd` leave the volume alone,
   then creates a sparse image from the folder with headroom (APFS,
   case-insensitive, as Windows is, a volume of 64 GB costing only what
   it holds). They're written before the image is made, not into the
   attached volume, whose `.fseventsd` `fseventsd` has already made its
   own (clarified 2026-12-11).
3. Converts it to a compressed read-only image (`ULFO`, lzfse) at
   `SharedSupport/wine-prefix.dmg`, and removes the folder. The free space
   compresses to almost nothing, but the volume keeps its size, so a
   shadow has room to write.
4. Writes the prefix's record beside the image,
   `SharedSupport/wine-prefix.json`: the library's format version, Wine's
   version and its features
   ([Versions and their features](#versions-and-their-features)), the
   image's hash, and the drives at a path of the Mac's
   ([Drives](#drives)). It's readable before the image is attached, which
   naming the shadow needs, and it's the library's, so whoever opens the
   prefix reads the same record. The app's signature covers the image and
   the record.

The record is JSON (clarified 2026-12-11):

```json
{"format": 1,
 "wine": {"version": "macfixes-11.23-build4", "has": ["msync", "plugin-hook", "app-embedded"]},
 "image": {"sha256": "4c13…"},
 "drives": [{"letter": "d", "path": "/Volumes/Drift", "cdrom": true, "label": "DRIFT", "serial": "1A2B3C4D"}]}
```

- **`format`** is the library's format version, 1 for now. A record of
  another format, or none, is refused when the prefix is opened, naming
  both formats ("wine-prefix.json is format 2, and this WineKit reads
  format 1"), unless the library can migrate it
  ([The prefix](#the-prefix): `--unpack`). A record that isn't JSON, or
  lacks a field, is refused, naming the file. Migrating, exactly
  (clarified 2026-12-12): the library has a step from each older format
  to the next, changing the record and the prefix's folder; a record of
  an older format is migrated as it's read, in memory, step by step to
  the library's format, and refused, naming both formats, when a step is
  missing (or it's newer). The prefix itself is migrated by the same
  steps once it's attached at launch, so in its shadow, which then holds
  `.wine-prefix-format`, the format it has reached, so it's migrated once
  per shadow, not at every launch (the file is written after each step,
  so a migration that fails or is killed partway goes on from the step
  after the last one done, never running one twice; clarified
  2026-12-12); and by `--unpack`, once copied out,
  the end of the build packing it again in the library's format. Format 1
  is the first, so there are no steps yet, and any other format is
  refused.
- **`wine`** is the version packed with and its features, by name, sorted.
- **`image`'s `sha256`** is the SHA-256 of `wine-prefix.dmg`'s bytes, in
  lower-case hex.
- **`drives`** lists the drives at a path of the Mac's, by letter, each
  with `cdrom`, and `label` and `serial` only when given; an empty list
  when there are none.

### Per-session and per-Mac keys

What Wine writes about the Mac it runs on and the session it's in, which
packing removes, and which a registry layer takes only by naming it
([Registry layers](#registry-layers)), as `identity.reg` names
`MachineGuid` (clarified 2026-12-11;
written from what Wine is known to write, and to be checked against a
real prefix once wrappa runs Wine). Each key goes with its subkeys and,
under `Software`, its 32-bit view. A key under
`HKLM\System\CurrentControlSet` is matched as the
`HKLM\System\ControlSet001` key it links to, which is where Wine's
`system.reg` keeps it (clarified 2026-12-12: found in a real prefix):

| What | Keys, or values in a key |
| --- | --- |
| Fonts | `HKCU\Software\Wine\Fonts\Cache`, `HKCU\Software\Wine\Fonts\External Fonts`, `HKLM\Software\Wine\Fonts\External Fonts`; and, in `HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts` and `HKLM\Software\Microsoft\Windows\CurrentVersion\Fonts`, each value whose data is a path outside the prefix (starting `/`, `Z:\` or `\\?\unix\`) |
| Paths of the builder's | Any value whose data holds the home folder of the Mac that packs, as `/Users/<name>`, `Z:\Users\<name>` or `\\?\unix\Users\<name>` (matched without case, and only as a whole folder: `/Users/<name>2` isn't it) |
| The host name | `HKLM\System\CurrentControlSet\Control\ComputerName\ComputerName` and `…\ActiveComputerName`; the values `Hostname` and `NV Hostname` of `HKLM\System\CurrentControlSet\Services\Tcpip\Parameters` |
| Displays | `HKLM\System\CurrentControlSet\Control\Video`, `HKLM\System\CurrentControlSet\Enum\DISPLAY`, `HKLM\System\CurrentControlSet\Enum\PCI` |
| Audio devices | `HKLM\Software\Microsoft\Windows\CurrentVersion\MMDevices`, `HKCU\Software\Wine\Drivers\winecoreaudio.drv` |
| Mounted devices | `HKLM\System\MountedDevices`; `HKLM\System\CurrentControlSet\Enum\HID`, `…\Enum\USB`, `…\Enum\WINEBUS`, `…\Enum\SCSI`, `…\Enum\STORAGE` |
| The session | `HKCU\Volatile Environment` |
| The Mac's identity (packing only) | The value `MachineGuid` of `HKLM\Software\Microsoft\Cryptography`, which `identity.reg` gives back ([Registry layers](#registry-layers)) |

### At launch

Opening Wine's session first requires Rosetta, then:

1. Takes the `prefix-data` store's lock, so a second launch of the app
   waits, and reads the prefix's record, checking its format.
2. Clears what a killed session left: `wineserver -k` on the old mount,
   then Wine's processes left
   ([Sharing a Wine server](#sharing-a-wine-server)).
3. Recovers a session found unclosed (the launch before was killed),
   before anything else, from its record kept with the session, on that
   session's own image and shadow, never the image about to be attached,
   which may be another build's (clarified 2026-12-12): its unsplit
   registry is split first, then the new files its file-pattern links'
   folders hold are collected into their stores, then its links and
   drives are removed (clarified 2026-12-11). Then
   `hdiutil detach -force` of any old attachment.
4. Attaches the image with
   `-shadow <prefix-data>/shadow/<image hash>.shadow -nobrowse -noautoopen`,
   at a fixed path for the app,
   `~/Library/Caches/wrappa/wine/<app id>/prefix`, so the Mac paths Wine
   writes stay the same between launches, and remakes the `app` link
   beside it, `~/Library/Caches/wrappa/wine/<app id>/app`, to the app's
   `Contents/`, through which the image's drives reach the app
   ([Drives](#drives)).
5. Places the session's links, the drives at a path of the Mac's the
   record lists, and the launch's Wine mounts.

Closing the session shuts Wine down, splits the registry, removes the
links, and detaches the image. Its record keeps what came from where in
the registry until a split has succeeded, and whatever link, drive or
attachment couldn't be undone, with the image and shadow they're on, for
the next launch's step 3.

Exactly, in wrappa's launch (clarified 2026-12-12, the M6 plan's Q16):

- **It's opened by the first of the module's steps that needs the
  prefix**: a Wine `RUN` or `START`, a `wine::link`, `wine::registry` or
  `wine::drive` mount, or a `WINE::DRIVE`. A launch that has none never
  opens it. Once open, the next of them finds it open.
- **Rosetta** is required as a launch's `ROSETTA::REQUIRE` requires it:
  without it, the app's helper is opened and the launch's log says the
  launch waits for Rosetta ([rosetta.md](rosetta.md)).
- **Step 1's lock is the caller's**: wrappa's launcher holds the
  `prefix-data` store's lock through the `stores` need of each of the
  module's steps in the launch, before the launch's first step, so a
  second launch of the app waits there; a caller's own launcher holds it
  through `WrappaRuntime`. The library is given the store's folder with
  its lock held, and takes no lock of its own.
- **Its record**, the session's as `WineKit` keeps it, is in
  `~/Library/Caches/wrappa/wine/<app id>/session/`, beside the mount
  point, with the launcher that opened it. One found there that another
  launcher opened, now gone, is a killed session's (steps 2 and 3);
  one this launcher opened is open.
- **Step 3's old attachment** is the image the record says is attached,
  or anything attached at the mount point.
- **Step 3's image and shadow** (clarified 2026-12-12) are those the
  record names. When its attachment is still attached, the recovery is
  done on it, then it's detached. When it isn't (the Mac restarted, or a
  close detached it with something left undone), the recorded image and
  shadow are attached again for the recovery, then detached, as long as
  both are still there and the image is the one the shadow was made
  against (the prefix's record beside the image names that shadow). When
  either is gone (the app rebuilt or updated in place, the
  `prefix-data` store removed), or they can't be attached, nothing is
  recovered: the record's registry composition is dropped with no split,
  nothing is collected, its links' and drives' records are dropped, the
  links' set-aside copies are removed, and the launch log says what was
  dropped. Only then is the app's own image attached.
- **A recovery that fails** is tried once more; then whatever is still
  left in the record (a link or drive that couldn't be removed, a
  registry that couldn't be split) is dropped from it, logging so, its
  files left where they are, in the image's shadow or the stores, rather
  than failing every launch after (clarified 2026-12-12).
- **An open that fails partway** closes what it opened, as best it can:
  what it placed removed, the image detached, and the `app` link removed;
  what can't be undone stays in the record for the next launch's step 3
  (clarified 2026-12-12).
- **Step 5's links**: `C:\windows\temp` to the `temp` store's `windows`
  folder and the user's `Temp` to its `user` folder; GStreamer's registry
  is pointed into the `gstreamer` store by the runner's environment, not a
  link. The drives at a path of the Mac's the record lists are linked
  then; one whose folder isn't there is linked all the same, an empty
  drive, and the launch log says so. Then `MachineGuid`'s layer,
  `identity.reg` in the `prefix-data` store (made on the first launch),
  is composed, before any Wine program starts.
- **Wine's saves are watched** while the session is open: every two
  seconds the three `.reg` files' modification times are compared with
  the session's record, and a file newer than its last split is split
  into the layers, which reads the files and writes only the layers' own,
  so it's done while Wine runs.
- **It's closed once nothing of the module's needs it**: after a Wine
  `RUN` beside no started server, once Wine has been shut down after its
  program; at a started server's `STOP`, or its end by itself; or at the
  removal of the module's last mount, whichever comes last. A
  `WINE::DRIVE` in a `LAUNCH` block needs it until the launch's end, and
  so does a mount still in place. At the launch's end (by itself, by a
  failure, or by a quit), once its processes have been stopped and its
  mounts removed, whatever is still open is closed: Wine shut down if any
  of it is left, then the close above, the `app` link removed, and the
  record with it once nothing is left to undo. A close that fails leaves
  the session closed to the launch (clarified 2026-12-12): the next of the
  module's steps that needs the prefix opens it afresh, its step 3
  recovering what the failed close left.
- **A split that fails** (one of Wine's files missing) is logged, and the
  layers keep what they had; the record keeps what came from where for
  the next launch, and a recovery whose split fails again drops it,
  logging so, rather than failing every launch after, as a recovery that
  fails does.

### Shadows

**A shadow only works with the image it was made against**: it's a record
of changed blocks.

- **It's named by the image's hash**, read from the prefix's record
  ([Packing](#packing)), and a new image starts a new one.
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
  ([extensions/extension-protocol.md § "What it needs"](../extensions/extension-protocol.md#what-it-needs)),
  as the `.wap` file never names them: at launch, `prefix-data`, `temp` and
  `gstreamer`, which wrappa's launcher makes, checks and locks before the
  launch's first step (a caller's own launcher does so itself:
  [A caller's own launcher](#a-callers-own-launcher)); at build,
  `gstreamer-build` alone. At build,
  `C:\windows\temp` is a temporary folder of the session's own
  ([The module's own links](#the-modules-own-links)), not the `temp` store.
- **No store shared by the app is reached at build**, so Wine's install
  and `WINE::PREFIX --create` stay one layer for every app
  ([Wine in the app](#wine-in-the-app)): a step that reaches a store shared by app
  is keyed to that app ([wrapp/stores.md](../wrapp/stores.md)).
  `gstreamer-build` is shared by key, so it doesn't key a step to an app,
  and it's a cache store rather than a session one, as a step that writes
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

## Signals

```dockerfile
WINE::BUSY-SIGNAL [--idle-after=<duration>] AS <name>
```

- **`WINE::BUSY-SIGNAL`** returns a [signal](../glossary.md#signal) that
  triggers when Wine has used no CPU for a while (`--idle-after`, 10
  seconds by default), for `--fail-when` or `--done-when`:
  `WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy`.
- **`WINE::CPU-IDLE`** is the [watchable](../glossary.md#watchable) it's
  made of, for a signal of a `.wap` file's own.
- **Exactly** (clarified 2026-12-12, the M6 plan's Q19): `WINE::CPU-IDLE
  [<duration>]` (10 seconds by default) takes its duration as an
  argument, as a registered watcher takes no options, and must be armed
  with a process (a signal with a process `PARAM`, given by
  `--monitor-process`, `--fail-when` or `--done-when`), as Wine's
  processes are those run from the same Wine as that process's program; a
  watch with none fails what armed it. Idle is Wine's processes together
  using under 2% of one core over each second, every second for the whole
  duration; it then triggers, with no data, and starts counting again.
  `WINE::BUSY-SIGNAL [--idle-after=<duration>] AS <name>` returns a signal
  with one `PARAM`, its process, watching `WINE::CPU-IDLE` with that
  duration.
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
  functions, which a caller's own tools can call too. The library is
  given the `prefix-data` store's folder and holds no lock: the module's
  tools find the store and take its lock themselves, as a caller's would
  (clarified 2026-12-12).
- **Exactly** (clarified 2026-12-12, the M6 plan's Q20):
  - **`<app>`** is the app's path; its bundle id says where its
    `prefix-data` store is ([Its stores](#its-stores)), in the home
    folder `HOME` names, which must be an absolute path or the tool fails,
    as the session's folder at launch is found from the launch's `HOME`
    (clarified 2026-12-12), and its
    `SharedSupport/wine-prefix.json` which image it has. An app with no
    record, or whose store has never been made, has no shadows: `shadows`
    lists none, and `audit` fails, saying the app hasn't been opened.
  - **`shadows`** returns a list, sorted by hash, of
    `{"hash": "<image hash>", "size": <bytes>, "path": "<shadow>",
    "in-app": <bool>, "attached": <bool>}`: `in-app` when the hash is the
    image of the app given, or of another copy of it Launch Services knows
    by its bundle id; `attached` when the app's session record says the
    image is attached with that shadow now. With `--remove=<hash>`, it
    removes that one, then returns the list without it; a hash with no
    shadow fails, naming it, and so does one that's `attached`, and any
    removal while an image is attached at the app's mount point (one a
    killed launch left, whose shadow may still be open; clarified
    2026-12-12).
  - **The lock**: `--remove` and `audit` try the `prefix-data` store's
    lock once, and fail at once when it's held (the app is open, or a
    build is using the store), naming its holder, rather than waiting for
    an app to quit; plain `shadows` takes none, as it only reads, and
    makes nothing (clarified 2026-12-12). They take it as
    [wrapp/stores.md § "How a lock is held"](../wrapp/stores.md#how-a-lock-is-held)
    says something taking it for a moment does, through `WrappaRuntime`
    (its file's device and inode checked against the lock's file, and its
    holder emptied), and fail, saying why, when it can't be opened (its
    link missing, or leading where no file can be made) or isn't the
    lock's file, never going ahead without it; a store never made has
    nothing in it to lock (clarified 2026-12-12).
  - **`audit`** returns `{"files": [{"path": "<path in the prefix>",
    "change": "added" | "changed" | "removed"}], "registry": [{"key":
    "<key>", "value": "<name>", "change": …}]}`, each list sorted, a
    `registry` entry without `value` for a key added or removed whole. It
    attaches the app's image read-only without a shadow, and again with a
    copy of its shadow, so the person's is never written, and compares the
    two: a file by its type, size and contents (`path` from the prefix's
    root, `drive_c/…`), leaving out the three `.reg` files, which are
    compared by key and value, the volume's own files
    (`.fseventsd`, `.Spotlight-V100`, `.Trashes`,
    `.metadata_never_index`), and a migration's `.wine-prefix-format`
    ([Packing](#packing); clarified 2026-12-12). Exactly (clarified 2026-12-12): one
    attachment at a time, the image alone attached, read and detached,
    then the image with the copy, read and detached, each detached by its
    own mount point alone, never by the image's path, so a launch's
    attachment of the same image is never touched; each is detached
    before it returns, however it ends. While the image is attached at
    the app's mount point (by a launch, open or killed), it fails at once,
    saying so.

## A caller's own launcher

An app with `APP --executable` has no launch of wrappa's
([app-runtime.md § "Another executable"](../app-runtime.md#another-executable)),
so its own launcher does Wine's launch half, through `WineKit` (and
`WineHostKit`, for host mode):

```dockerfile
APP --executable=MacOS/second-chance-launcher \
    --store=saves --store=wine::prefix-data --store=wine::temp --store=wine::gstreamer
```

- **It finds the module's stores** by name, when the `.wap` file names them
  on `APP` ([wrapp/instructions.md § "APP"](../wrapp/instructions.md#app)),
  or by their fixed keys ([Its stores](#its-stores)). It holds their locks
  through `WrappaRuntime`
  ([swift-api.md § "WrappaRuntime"](../swift-api.md#wrapparuntime)), and
  gives the library their folders. The library knows nothing of wrappa's
  stores.
- **Launch-time Wine setup isn't written in its `.wap` file**: `wine::link`
  and `wine::registry` mounts, the runner's launch options, and
  `WINE::DRIVE` in a `LAUNCH`. The caller does each through the library,
  which opens the session as the module does
  ([At launch](#at-launch)), and checks for Rosetta through the
  [rosetta module](rosetta.md#a-callers-own-launcher)'s library.
- **What only a launcher needs** is the library's alone, with nothing in a
  `.wap` file: watching a Windows process by its exe's name (a launch
  through Steam or Big Fish, where the game isn't the program started),
  giving a program the caller's environment variables and plugins, and
  naming leftovers ([The libraries](#the-libraries)). A build has no
  watchable for a Windows process, and the runner no `--env`.

```swift
import RosettaKit
import WineKit
import WrappaRuntime

let app = Bundle.main.bundleURL
// prefix-data has a lock, held while Wine runs; temp and gstreamer have none, so they're
// only made (StoreLock refuses a store with no lock, .noLock).
let prefixData = try StoreLocation(app: app, named: "wine::prefix-data")
try prefixData.prepare()
let lock = try await StoreLock.take(for: prefixData, holder: .app(prefixData.appID))
try prefixData.complete()
let temp = try StoreLocation(app: app, named: "wine::temp")
try temp.make()
let gstreamer = try StoreLocation(app: app, named: "wine::gstreamer")
try gstreamer.make()
let saves = try StoreLocation(app: app, named: "saves")
try saves.make()  // or its lock taken, as prefix-data's, if it's --exclusive
let rosetta = RosettaInstaller()
try await rosetta.waitUntilInstalled(
  openingHelper: app.appending(path: "Contents/" + RosettaInstaller.helperPath))
let session = try WineLaunchSession(
  app: app, prefixData: prefixData.contents, temp: temp.contents)
try await session.open(log: log)
let watching = session.watchSaves(log: log)
try session.placeLink(from: saves.contents, to: #"C:\Game\Saves"#, fromStore: true)
let programs = WinePrograms(
  session: session, gstreamer: gstreamer.contents, variables: ["SteamAppId": "1234"])
try await programs.startDesktop()
let launcher = try await programs.start(#"C:\Game\launcher.exe"#, accessory: true)
let game = await programs.waitForProcess(named: "game.exe")
try await programs.shutDown(leftovers: ["gameoverlayui.exe"])
watching.cancel()
try await session.close(log: log)
lock.release()
```

Exactly (clarified 2026-12-12, the M6 plan's M6h, from Second Chance's
`docs/wine.md` and `docs/modules.md`):

- **The session** is `WineLaunchSession`, opened and closed by the same
  code the module's launch half runs ([At launch](#at-launch)): given the
  app, the `prefix-data` store's folder with its lock held, and the `temp`
  store's folder. Its place is under wrappa's caches folder, which the
  caller may give; with none given, it's `Library/Caches/wrappa` in the
  home folder the process's `HOME` names, as the module finds it, and a
  `HOME` that's missing or relative is refused rather than taken for the
  account's home (clarified 2026-12-12). `WineAppPrefix` finds it the
  same way. It takes no lock, and requires no Rosetta: the caller
  checks for Rosetta first, through `RosettaKit`, as the module does
  through the rosetta module. While it's open, the caller watches Wine's
  saves (`watchSaves`, every two seconds, as the module does) until it
  closes it.
- **Links and registry layers in code**: a link to a store's folder, or
  read-only to a folder in the app, at a Windows path (a folder, or the
  files in it a pattern matches), placed and removed through the
  session's record as a `wine::link` mount's are. The caller always says
  which of the two a link's source is, as nothing about a folder tells,
  and a store's folder inside the app's bundle is refused, as the app is
  signed and never written (clarified 2026-12-12); a registry layer (its
  file and what it owns) added and removed as a `wine::registry` mount's
  is, refused while any of Wine's processes runs ([Links](#links),
  [Registry layers](#registry-layers)).
- **`WINE::DRIVE`'s launch form as a call**: `WineLaunchDrive`, its folder
  a store's (given as a folder), a Windows path on `C:`, a path of the
  Mac's or a folder in the app, with the same letters, seed, label, serial
  and refusals as `WINE::DRIVE` in a `LAUNCH` ([Drives](#drives)), placed
  in the open session and removed at its close or by the caller. Exactly
  (clarified 2026-12-12): the library makes every check of a folder, and
  the module's `WINE::DRIVE` and `wine::drive` mount rely on it, reading
  only the form from the text: a Windows path not on `C:`, or whose `..`
  climbs above `C:\`; a path of the Mac's that isn't absolute; a folder
  in the app whose `..` leaves the app, or that's `Contents/` itself; each
  refused, for the folder and for `--seed`'s.
- **The runner's launch options as values**: `WineLaunchOptions`, read
  from the options' text (`["clear": "C:\\x.tmp"]`) and checked as the
  runner checks them, or set field by field. `clear` and `cleanExit` do
  what they do for a `RUN`; `displayMode` is refused when a program is
  run with it; the rest are listed as doing nothing (`inert`), as the
  library has no in-process helpers ([Running programs](#running-programs)).
- **Running programs**: `WinePrograms`, on the open session, gives each
  program Wine's whole environment for the attached image
  ([Running programs](#running-programs)), with `GST_REGISTRY` in the
  `gstreamer` store's folder the caller gives, its own variables over it
  (never `WINEPREFIX` or `USER`) and its plugins in `WINEMAC_PLUGINS` with
  `plugin-hook` (none without it). The caller is trusted, so its
  variables override any the library sets, `WINEMAC_*` and `DYLD_*`
  included (clarified 2026-12-12). It starts Wine's desktop
  (`wine wineboot`), and a program read as the runner reads a `RUN`'s
  command, its launch options' paths cleared first; a program's output
  and errors are streamed a line at a time as it writes them, and
  whether it found no display is told, for the caller to run it again.
  Exactly (clarified 2026-12-12): the output is kept in a file, and
  following it starts when the caller first asks for it, from the
  start of the file; the stream keeps the newest 4096 lines for a
  reader that's behind, the oldest lost past those, so a launcher never
  grows without end; each line is given without its line break, and one
  `\r` before it taken off; and the stream ends once `bin/wine` has
  ended and what's in the file then has been read, so output a program
  it started writes after that isn't streamed.
  It doesn't wait for leftovers by itself: the caller waits for a Windows
  process by its exe's name (matched without case, the last part of its
  Windows path), or until only system programs and the leftovers it names
  are left, and shuts Wine down naming its leftovers
  ([Sharing a Wine server](#sharing-a-wine-server)).
- **Accessories**: a program other than the main one is kept as an
  accessory, with no Dock icon and never brought to the front, on a
  version with `activation-policy`: one the caller starts, with
  `WINEMAC_ACTIVATION_POLICY=accessory` in its environment (and so what it
  starts), as a build gives every program; or one it doesn't start itself
  (a game manager's), by its exe's name, with
  `HKCU\Software\Wine\AppDefaults\<exe>\Mac Driver` `ActivationPolicy`
  set to `accessory` in the prefix's registry (so in the shadow), while
  Wine isn't running. Without `activation-policy`, the variable isn't set
  and the registry form is refused.
- **Migrating a prefix of an older format**: see
  [Packing](#packing). The library opens a prefix of an older format by
  migrating it, and refuses one of a format it can't.
- **Shadows and tools**: `WineAppPrefix` finds an app's shadow from the
  `prefix-data` store's folder the caller gives; `WineShadows` lists and
  removes shadows, and `WineAudit` audits one, as the module's tools do
  ([Tools](#tools)), the caller holding the store's lock for a removal or
  an audit, as the tools do.

## What isn't the module's

- **Answer files and AutoIt scripts**: an installer module's.
- **A game's own rules and patches** (Nancy Drew's INI rules): a module
  for those games.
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
| The module has no in-process helpers, so the runner's launch options that arm Second Chance's (`--window`, `--mouse`, `--quit-key`, `--quit-confirm-key`, `--fullscreen-setting`) are read and checked but do nothing, the plan warning so, and `--graphics` arms nothing ([Running programs](#running-programs); clarified 2026-12-12). | Callum, 2026-11-15. |
| Rosetta is asked for through the [rosetta module](rosetta.md), only when Wine is about to run. | Callum, 2026-11-15. |
| What a shadow holds is listed by the `audit` tool, read from the shadow after playing, and shadows are listed and removed by the `shadows` tool (`wrappa module wine …`). In Second Chance, a write audit records what a program writes while it runs. | Callum, 2026-12-04. |
| Only exact builds have stages, for now: there's no stage for a major version that picks its newest build. In Second Chance, `wine@11` picks the newest build of 11 that isn't a preview. | Callum, 2026-12-09. |
| A version is named by its `wine-mac-builds` build id (`macfixes-11.23-build4`, the stage `wine::macfixes-11.23-build4`). In Second Chance, it's `11.23-macfixes.4`. | Callum, 2026-12-09. |
| `WineHostKit`'s host has none of what Second Chance's launch options and in-process helpers arm in its window host ([What the host leaves to its caller](#what-the-host-leaves-to-its-caller)): its space starts at the screen's top, with no strip hidden above a notch, and a window's red button closes it at once unless the caller answers it. In Second Chance, the wrapp's host does them, and always asks before closing a game's window. | Proposed in M6i (2026-12-12), as the module has no in-process helpers (Callum, 2026-11-15); for Callum to confirm. |
| Every step of the person's live resize of a window is asked of its program (`QUERY_RESIZE_SIZE`), as the plain driver and the protocol's header ask ([The host's windows](#the-hosts-windows)). In Second Chance, the host asks only for a game drawing through cnc-ddraw (`keepsPictureShape`). | Ruled in M6i's review (2026-12-12); for Callum to confirm. |
| A drag's wait runs the main run loop in a mode of its own, so none of the driver's other messages runs inside AppKit's dragging callbacks, and a call the driver makes meanwhile waits for the step to end. In Second Chance, the main loop runs meanwhile. | Ruled in M6i's review (2026-12-12); for Callum to confirm. |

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
  own builtins from `SharedSupport/wine`; or else relative links to them
  through the `app` link beside the mount point ([Drives](#drives)).
- **Disc labels**: that each Wine version reads `.windows-label` and
  `.windows-serial` at a drive's root.
- **Discs in the image or beside it**: whether a 650 MB disc copy is
  better compressed into the image, or cloned in `SharedSupport/discs`.
- **The Windows user**: that `wine-mac-builds`' builds, with CrossOver's
  fixes, take the name from `USER`, as upstream does.
- **`cabextract`**: that `wine-mac-builds`' x86_64 standalone build, run
  under Rosetta, extracts every `.cab` the verbs we use ask for (decided
  2026-12-12, in place of a stand-in on macOS's `tar`).

Checked so far in a Screen Slots login, with one Wine build
(`macfixes-11.23`, a local quick build; clarified 2026-12-12, the M6
plan's M6g and M6j):

- **Attach time with a shadow**: 0.70 s with a new shadow, 0.45 s with
  one kept, for a 112 MB image.
- **Files on the volume** appear owned by the person: it's mounted
  `noowners`.
- **Wine's writes through links** on the mounted image reach the store,
  as on a folder.
- **A read-only copy of the app** (on a read-only volume) opens Wine and
  ends cleanly.
- **Disc labels**: `vol d:` shows the drive's `.windows-label` and
  `.windows-serial`.
- **The Windows user** is `wrappa`, from `USER`.

Still open: notarizing with the nested image, and a quarantined or
translocated copy (Gatekeeper refuses an ad hoc signed one before it
runs); random reads on a large game; Wine's own DLLs; discs in the image
or beside it; `cabextract`; and the labels and `USER` on the other
versions.
