# Wine: running programs

How the [wine module](../wine.md) runs a Windows program, in a build and in a
launch: the `wine` command and its options, the Wine server programs share,
their windows and graphics, and the module's signals.

## Running programs

A [command runner](../../glossary.md#command-runner) runs a `RUN`'s or
`START`'s command when it's Wine's: one starting `wine`, `wine64` (if the
version ships it), `wineserver`, a Windows path (`C:\…`), or the module's
`wine` program by its path in the tree, so
`RUN SharedSupport/wine/bin/wine …` can't start Wine without its
environment.

```wrapp
RUN wine 'C:\setup\setup.exe' /s
RUN C:\game\config.exe
RUN --display-mode=640x480 wine 'D:\setup.exe'
```

- **It reads the command its own way**: a Windows path, `\` and all, and
  Windows arguments, run with `start /wait /unix` so the program finds its
  own folder. Exactly:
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
  (from `wine-mac-builds`' layout):
  - `WINEPREFIX`, the prefix's folder: `SharedSupport/wine-prefix` in the
    tree at build, the attached image's mount point at launch;
  - `USER=wrappa` ([The Windows user](prefix.md#the-windows-user));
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
    store that keeps it ([Its stores](../wine.md#its-stores));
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
  `GST_PLUGIN_SCANNER` and `GST_REGISTRY*`. Without them, a Wine process
  sees the build's own of each.

  A caller's own launcher adds its own variables and in-process plugins
  through `WineKit` (`WINEMAC_PLUGINS`, the plugins' paths joined by `:`,
  with `plugin-hook`); the module adds none. A caller's variables are
  added last, over the rest, but never replace `WINEPREFIX` or `USER`.
- **In a build, it waits its programs out itself**, with a limit, before its
  step ends, as a build's `RUN`'s leftovers get only ten seconds
  ([processes-and-mounts.md § "A `RUN`'s processes"](../../wrapp/processes-and-mounts.md#a-runs-processes)).
  It then ends what's left of Wine's processes (an installer hands off to a
  child). At launch, a step already waits for
  everything its program started, with no limit, so it ends nothing early
  there
  ([processes-and-mounts.md § "In a `LAUNCH` block"](../../wrapp/processes-and-mounts.md#in-a-launch-block)). Beside a started server it waits until
  only Wine's own system programs are left (`services`, `winedevice`,
  `plugplay`, `svchost`, `rpcss`, `explorer`, `lsass`), as `wineserver -w`
  would wait for the server itself, which a `--persistent` one never ends.
  The limit is the runner's own: 5 minutes, a
  second counting as half while the Mac is heavily loaded (as
  [Sharing a Wine server](#sharing-a-wine-server) defines it), counted
  from the step's own program ending. The `RUN`'s `--timeout` stays
  wrappa's, for the whole step, as for any `RUN`: the runner is told the
  time the step has left
  ([extensions/protocol/actions.md § "Running a command"](../../extensions/protocol/actions.md#running-a-command)),
  and its wait never goes past it. Reaching its own limit logs the Wine
  programs still running and ends them, Wine's own way (shutting Wine
  down, below), without a server of its own, or, beside a started server,
  by killing what's left that isn't a system program and that the `RUN`
  started. It doesn't fail the step, whose own program has finished. If
  the step's `--timeout` runs out first, the step fails, as any `RUN`'s
  timeout does, and what it was running is ended.
- **No display** (`nodrv_CreateWindow`) fails the step, which is tried
  again once (on a Wine without `cocoa-start-wait`, a loaded Mac can cause
  it). Exactly: the program's output holding
  `nodrv_CreateWindow` is "no display"; a `RUN` whose program printed it
  is run once more, from its start, whatever the version, and fails the
  step if it prints it again, saying the program found no display. Failing
  so, what the `RUN` left running is ended at once, not waited for: Wine
  is shut down, or, beside a started server, only the programs the `RUN`
  started are ended, and the server and its
  [Wine session](../../glossary.md#wine-session) are left as they are.
- **It starts the desktop first**, and waits as long as that takes.
  Exactly: before its program, the runner runs
  `wine wineboot`, which starts Wine's services and its desktop
  (`explorer`), and waits for it to end with no limit; a `RUN` beside a
  started server, whose desktop is up already, skips it.
- **In a build, each Wine program runs in the step's sandbox**, its needs
  the runner's (the `gstreamer-build` store). Beside them are the rules
  Wine's server and the window server need, which only a core module's
  runner is given ([isolation.md § "Executable handlers' sandbox"](../../isolation.md#executable-handlers-sandbox)).
  For the server, these are reading and writing `/private/tmp/.wine-<uid>`,
  `AF_UNIX` sockets, binding and connecting a unix socket there, and
  registering and looking up Mach names starting `/tmp/.wine-<uid>/`, and
  with `msync` those starting `wine-` (its `wine-<hash>-msync`). For the
  window server, they're what a program that may show a window needs, as
  [Wine's window server rules](#wine-and-the-window-server) list.
- **`--monitor-process` works**, the program being the process. Exactly:
a `RUN` given a signal that takes its process
  (`--monitor-process`, `--fail-when`, `--done-when`) is run as any `RUN`
  is, the desktop first and its leftovers waited for, its one step marked
  as the process. The process is the program's first run (`wine start
  /wait /unix …`, or `wine` with what follows), so a "no display" retry
  is part of the step, not a second process. `--fail-when` or
  `--done-when` ends it, and what the step started, as for any `RUN` run
  as a process.
- **A Wine `RUN` or `START` needs the prefix `created`**: with it `none`
  (no `WINE::PREFIX --create` yet, or after `--delete`) or `packed`, it
  fails the plan (`prefix-not-created`), saying to create it or naming
  the line whose `--pack` (or the build's end) packed it, as there's no
  prefix folder to run in.
- **Its options**, given on the `RUN` or `START`
  ([extensions/extension-points.md § "Its options"](../../extensions/extension-points.md#its-options)):

  | Option | At | Is |
  | --- | --- | --- |
  | `--display-mode=<w>x<h>` | build | The screen an installer sees, for installers that check |
  | `--graphics=direct-draw\|direct-3d`, `--window=…`, `--display-mode`, `--mouse=grab-early\|free` | launch | How the game is shown |
  | `--quit-key=<key>`, `--quit-confirm-key=<key>` | launch | A quit key for a game that ignores ⌘Q |
  | `--clean-exit-log=<file>`, `--clean-exit-line=<text>` | launch | A log line that says the game quit, rather than crashed |
  | `--fullscreen-setting=<file>:<key>` | launch | Where the person's fullscreen choice is written back into the game's settings |
  | `--clear=<path>` | launch | A file removed before the program starts (a lock file a game left) |

- **`--display-mode=<w>x<h>[x<depth>]` at build**: the screen an installer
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
- **The launch options, exactly.**
  Each is one word, `--<name>=<value>`, and its value is text the runner
  reads itself, so a Windows path in one is never resolved by wrappa. A
  launch option on a build's `RUN` fails the plan, naming it as a
  launch's, and so does any option on a `START wineserver`, which runs no
  program of the game's. Five of them (`--window`, `--mouse`,
  `--quit-key`, `--quit-confirm-key` and `--fullscreen-setting`) arm
  in-process helpers, code loaded into the game's own process through
  Wine's Mac driver. The module has no in-process helpers, so those five
  are read and checked but change nothing, and the plan warns
  (`handler-warning`) that they do nothing, saying why:
  - **`--graphics=direct-draw|direct-3d`** says what the program draws
    with: it's meant to choose which helpers to arm, and whether a quit
    before the first frame is a failure. It's read and checked, any other
    value failing the plan. It does nothing else, and warns of nothing, as it's a fact about the program rather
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
    cnc-ddraw never take hold. Neither is built: it warns.
  - **`--quit-key=<keys>`** has the app's Quit press those keys in the
    game's window instead, for a game that ignores Wine's quit, and
    **`--quit-confirm-key=<keys>`**, beside it, presses its keys at a
    second Quit within 10 seconds, for a game whose quit key asks first.
    Both are the quit watch helper's, which presses the keys inside the
    game's process: they warn. `--quit-confirm-key` without `--quit-key`
    fails the plan. The keys are text, and aren't checked.
  - **`--clean-exit-log=<file>` and `--clean-exit-line=<text>`**, given
    together or the plan fails, are built. They're for a game whose exit
    status means nothing (one whose engine exits with an error status even
    when it quit cleanly). A program that exits with a status other than 0
    has quit cleanly if `<file>`, a Windows path resolved against the attached
    image, was written since the program started and has a line holding
    `<text>`. The step then succeeds, and the launch log says so, naming
    the log; otherwise the status fails it as any `RUN`'s does.
  - **`--fullscreen-setting=<file>:<key>`** names where the game keeps its
    own fullscreen setting, so the person's last choice with the window's
    green button is written back into it once the game has quit. Only the
    native fullscreen helper sees that choice: it warns.
  - **`--clear=<path>[;<path>…]`** is built, for a game that leaves a mark
    that stops its next start (Webmaster's `wmLaunch.tmp`). Each path, split
    at `;`, is a Windows path on `C:`, not `C:\` itself and with no `.` or
    `..` part, or the plan fails. Each is removed, a file or a folder, from
    the attached image (so from the shadow) once the session has opened and
    before the program starts, at every launch. One
    that isn't there is passed over. One that passes through a symbolic
    link, or is one (a `wine::link`'s, say), fails the step, as removing
    it would reach outside the image or undo a link.
- **A program that needs fewer colours** gets an `EDIT --registry` of its
  `ColorDepth`, which needs `color-depth`:
  `EDIT --registry="HKCU\Software\Wine\AppDefaults\wm.exe\Mac Driver\ColorDepth=8"`.
  Only that program sees the depth.
- **There's no `WINE::RUN`**: Wine is run by `RUN`.

### Sharing a Wine server

Sharing a server between steps is written, never implicit:

```wrapp
START wineserver --foreground --persistent AS wineserver
RUN wine 'C:\setup\setup.exe' /s
RUN wine 'C:\setup\patch.exe' /s
STOP wineserver
```

- **A started `wineserver` is Wine's session**: ready once the server
  answers, and stopped gracefully, so its `.reg` files are written
  before the next [layer](../../glossary.md#layer), as no layer is kept while
  it's alive
  ([processes-and-mounts.md § "Layers"](../../wrapp/processes-and-mounts.md#layers)).
- **A Wine `RUN` with no server alive** starts one around its program and
  shuts it down after, so each step stands alone, at the cost of the
  start-up. wrappa doesn't group neighbouring Wine steps by itself.
- **Wine's own services**, which a program starts but which serve the
  server, belong to the started server, not the `RUN`: the runner's work
  hands them over
  ([extensions/protocol/needs.md § "`belongs-to`"](../../extensions/protocol/needs.md#belongs-to-a-started-processs-programs)),
  so the `RUN`'s clean-up leaves them, and they're stopped with the server.
- **Shutting Wine down** waits a grace period for its programs, telling
  Wine's own system programs from one still running, then
  `wineserver -k`, then `-k9`, then ends any of Wine's processes still
  running. A session counts as done once only system
  programs and the leftovers a caller of `WineKit` names (Steam's overlay
  and web helper) remain; the module names none
  ([internals/wine.md § "Shutting Wine down"](../../internals/wine.md#shutting-wine-down)).
  Exactly:
  - **Wine's processes in the prefix** are the programs run from the
    app's own Wine (their executable, by its real path, in the app's
    `SharedSupport/wine`, so never another app's), wherever they work, as
    a program on a drive works through the `app` link or under `/Volumes`.
    One app has one prefix. They're found from the Mac's
    process list, never by asking the server, so they're found when the
    server has gone. A program's name is its Windows one
    (`C:\windows\system32\services.exe` is `services.exe`), matched
    without case.
  - **A server is running** when that list holds Wine's `wineserver` (by
    its first argument or its executable's name), never by asking
    `wineserver` itself, which may start a server when it finds none.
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

Exactly, at build:

- **`START wineserver …`** is the runner's process: it runs Wine's
  `bin/wineserver` with the arguments as written (programs left in the
  prefix by a killed session cleared first). It's ready once the
  server answers, its socket there in its folder under
  `/private/tmp/.wine-<uid>/` (`server-<device>-<inode>/socket`, by the
  prefix folder's device and inode, in hex, as Wine names it). Its `stop`
  shuts Wine down as above, beginning at `wineserver -k`, as its
  programs are the session's. A `START` of any other Wine program fails
  the plan, as only the server says when it's ready and how it's stopped.
Exactly:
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
    ([extensions/protocol/actions.md § "Stopping a started process"](../../extensions/protocol/actions.md#stopping-a-started-process)).
- **A `RUN` beside it** hands the server Wine's system programs that are
  alive once its own program has ended and weren't before it started
  (`belongs-to`), and waits for the rest as above.

### Wine and the window server

A Wine program at build may show a window, an installer's, through the
Mac driver, which needs the window server's services
([isolation.md § "Executable handlers' sandbox"](../../isolation.md#executable-handlers-sandbox)).
The rules every Wine program at build is given for it (denied them,
`wineboot` exits 53 and the next program hangs):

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

They're as narrow as they can be: with them, `wineboot`
with the Mac driver finishes, and Notepad shows its window, takes typing
and quits, in the step's sandbox. A program that needs more (Direct3D
through DXMT or DXVK, an installer's own) may show what's missing, to
be added here.

At launch, Wine's session is a started server too, or a `RUN`'s own:

```wrapp
LAUNCH
  MOUNT type=wine::link,source=store://saves,target="C:\users\wrappa\Documents"
  START wineserver --foreground --persistent AS wine
  RUN --graphics=direct-draw wine 'C:\Program Files (x86)\Game\Game.exe'
END
```

- **Opening the session** requires Rosetta, attaches the prefix's image
  if it isn't, and makes the session's links
  ([The module's own links](drives-and-links.md#the-modules-own-links)).
- **Closing it** shuts Wine down, splits the registry, removes the links,
  and detaches the image once nothing else of Wine's needs it: at a
  `STOP`, the launch's end, a failed step, or the person quitting. None
  of that is done while any of Wine's processes runs: closing then is
  refused, naming them.
- **A launch that never runs Wine** never asks for Rosetta or attaches the
  image.

## A program's windows in the app's own

Wine's Mac driver in our builds has a [host mode](../../glossary.md#host-mode)
(`app-embedded`): it hands a program's windows to the app that started
Wine, instead of opening them itself, so the app owns real windows and
shows what the program draws in them. It's for a caller's own launcher
([A caller's own launcher](../wine.md#a-callers-own-launcher)): wrappa's own launch
shows Wine's own windows. It needs a Wine with `app-embedded`, and
`view-layer` for a program that draws through Metal or Vulkan
([Direct3D 10 and 11](#direct3d-10-and-11)). `WineHostKit` holds it
([The libraries](../wine.md#the-libraries)); its service and its host, and exactly
what each does, are in its article
[*A program's windows in the app's own*](../../../Sources/WineHostKit/WineHostKit.docc/HostMode.md).

## Direct3D 10 and 11

Wine's own Direct3D offers at most feature level 9_3 on a Mac, so a
program that asks for 10_0 or more can't make its device. Three
instructions give it another:

```wrapp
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
  (as some Steam releases do).
- **Each download is pinned** by its checksum, through a `fetch` mount
  ([wrapp/instructions.md](../../wrapp/instructions.md)).
- **DXMT and DXVK draw into a Metal layer**, so with host mode the Wine
  version needs `view-layer`. Without it, the program's windows stay
  Wine's own, and planning warns.
- **Exactly**: planning warns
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
  ([Windows paths](drives-and-links.md#windows-paths)). `WINE::BUILTIN-DIRECT3D` is five
  `EDIT --registry`s of `HKCU\Software\Wine\DllOverrides`, each of
  `d3d8`, `d3d9`, `d3d10core`, `d3d11` and `dxgi` set to `builtin,native`.

## Signals

```wrapp
WINE::BUSY-SIGNAL [--idle-after=<duration>] AS <name>
```

- **`WINE::BUSY-SIGNAL`** returns a [signal](../../glossary.md#signal) that
  triggers when Wine has used no CPU for a while (`--idle-after`, 10
  seconds by default), for `--fail-when` or `--done-when`:
  `WINE::BUSY-SIGNAL --idle-after=10s AS installer-busy`.
- **`WINE::CPU-IDLE`** is the [watchable](../../glossary.md#watchable) it's
  made of, for a signal of a `.wap` file's own.
- **Exactly**: `WINE::CPU-IDLE
  [<duration>]` (10 seconds by default) takes its duration as an
  argument, as a registered watcher takes no options. It must be armed
  with a process (a signal with a process `PARAM`, given by
  `--monitor-process`, `--fail-when` or `--done-when`), as Wine's
  processes are those run from the same Wine as that process's program. A
  watch with none fails what armed it. Idle is Wine's processes together
  using under 2% of one core over each second, every second for the whole
  duration; it then triggers, with no data, and starts counting again.
  `WINE::BUSY-SIGNAL [--idle-after=<duration>] AS <name>` returns a signal
  with one `PARAM`, its process, watching `WINE::CPU-IDLE` with that
  duration.
- With `STALLED` on a log or folder, and `PROCESS … --window`, they tell a
  stuck installer from a slow one.
