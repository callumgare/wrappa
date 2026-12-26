# Wine: running programs

How the [wine module](../wine.md) runs a Windows program, in a build and in a
launch: the `wine` command and its options, the Wine server programs share,
their windows and graphics, and the module's signals.

## Running programs

The module's [command runner](../../glossary.md#command-runner) runs a `RUN`'s
or `START`'s command when it's Wine's. That's one starting with:

- `wine`, `wine64` (if the version ships it) or `wineserver`;
- a Windows path (`C:\…`), which is as if `wine` came before it;
- the module's `wine` by its path in the tree, so
  `RUN SharedSupport/wine/bin/wine …` can't start Wine without its
  environment.

```wrapp
# An installer, run silently
RUN wine 'C:\setup\setup.exe' /s

# A Windows path alone runs with Wine too
RUN C:\game\config.exe

# One of Wine's own programs
RUN wine regedit /S 'C:\setup\settings.reg'
```

There's no `WINE::RUN`: Wine is run by `RUN`. In a build, the prefix must be
`created` first ([The prefix](prefix.md#the-prefix)), as there's otherwise no
prefix folder to run in. In a `LAUNCH`, the app must have one, `created` or
`packed`.

**The command is read as Windows would write it**: `\` is an ordinary
character, and `'…'` and `"…"` quote. A Windows program is started so that it
finds its own folder, and `D:\…` follows that drive's link.

<details>
<summary>Full rules: words, the first word and a Windows program's path</summary>

- **Words** are split at spaces and tabs. `\` is an ordinary character
  everywhere. `'…'` and `"…"` quote, with nothing escaped inside either, so a
  `"` is quoted with `'…'` and a `'` with `"…"`. A quoted part joins the rest
  of its word: `/f1'C:\setup.iss'` is `/f1C:\setup.iss`.
- **It's one command.** No shell reads it, so a `RUN` written as a block
  whose first line is Wine's can hold no other: it's an error, saying to
  give each a `RUN` of its own.
- **The first word says what runs.** `wine`, `wine64` (when the version
  ships `bin/wine64`) or the tree's `wine` by its path is Wine's
  `bin/wine`. `wineserver` is Wine's `bin/wineserver`, given the rest as
  written. A Windows path, on any letter, is as if `wine` came before it.
- **A Windows program**, a Windows path as the word after `wine`, is run
  as `wine start /wait /unix <its Mac path> <the rest>`. Its Mac path goes
  through the prefix's `dosdevices`: `C:\setup\setup.exe` is
  `<prefix>/dosdevices/c:/setup/setup.exe`.
- **Anything else after `wine`** (`wine regedit /S x.reg`,
  `wine cmd /c echo`) is given to `wine` as written.
- **A command with no program** (only spaces, or a lone `wine`) fails
  the step, saying so.

</details>

**Its options** go on the `RUN`
([extensions/extension-points.md § "Its options"](../../extensions/extension-points.md#its-options)):

| Option | At | Does |
| --- | --- | --- |
| `--windows=app\|wine` | launch | Shows the program's windows as the app's own (`app`, the default), or as Wine's own ([A program's windows in the app's own](#a-programs-windows-in-the-apps-own)) |
| `--ask-before-closing[=<exe>]` | launch | Has a window's close button ask the person first: every program's, or one exe's. It repeats |
| `--clear=<path>[;<path>…]` | launch | Removes a file or folder before the program starts, such as a lock file a game leaves that stops its next start |
| `--clean-exit-log=<file>`, `--clean-exit-line=<text>` | launch | Names a line of the program's log that says it quit cleanly, for a program whose exit status means nothing |
| `--graphics=direct-draw\|direct-3d` | launch | Says what the program draws with, and does nothing else |
| `--display-mode=<w>x<h>[x<depth>]` | build, launch | Would set the screen the program sees, for one that checks |
| `--window=fullscreen\|windowed` | launch | Would make the program's windows fullscreen, or keep them from it |
| `--mouse=grab-early\|free` | launch | Would have cnc-ddraw hold the mouse from the start, or never |
| `--quit-key=<keys>`, `--quit-confirm-key=<keys>` | launch | Would have the app's Quit press keys in the program's window, for one that ignores Wine's quit |
| `--fullscreen-setting=<file>:<key>` | launch | Would write the person's last fullscreen choice into the program's own settings |

> **Not yet supported:** the options that say "Would". A step given
> `--display-mode` fails when it's run. The others need code loaded into the
> program's own process, which the module doesn't have, so they do nothing and
> the plan warns that they don't. All of them are still checked when planned.

<details>
<summary>Full rules: the options' values</summary>

Each option is one word, `--<name>=<value>`. Its value is text the runner reads
itself, so wrappa never resolves a Windows path in one. A launch option on a
build's `RUN` fails the plan, named as a launch's. So does any of them on a
`START wineserver`, which runs no program of the game's.

- **`--clear`** takes Windows paths split at `;`, each on `C:`. One that's
  `C:\` itself, or has a `.` or `..` part, fails the plan. Each is removed at
  every launch, from the attached image and so from the
  [shadow](prefix.md#shadows), before the program starts. One that isn't there
  is passed over. One that passes through a symbolic link, or is one (a
  `wine::link`'s, say), fails the step, as removing it would reach outside the
  image or undo a link.
- **`--clean-exit-log` and `--clean-exit-line`** are given together, or the
  plan fails. A program that exits with a status other than 0 has quit
  cleanly if the log, a Windows path, was written since the program started
  and has a line holding the text. The step then succeeds, and the launch
  log says so, naming the log. Otherwise the status fails it as any `RUN`'s
  does.
- **`--graphics`** is a fact about the program rather than something asked
  for, so it warns of nothing. Any other value fails the plan.
- **`--display-mode`** takes sizes of 320 to 8192, and a depth of 8, 16
  or 32. Anything else fails the plan, naming the option. At build it's part
  of the step's key.
- **`--quit-confirm-key`** would press its keys at a second Quit within 10
  seconds, for a program whose quit key asks first. Without `--quit-key`, it
  fails the plan. Neither's keys are checked.

</details>

**Every Wine process gets Wine's whole environment**, worked out for where it
runs: the tree at build, the attached image at launch.

| Variable | Is | When |
| --- | --- | --- |
| `WINEPREFIX` | The prefix's folder: `SharedSupport/wine-prefix` in the tree, or the attached image's mount point | Always |
| `USER` | `wrappa` ([The Windows user](prefix.md#the-windows-user)) | Always |
| `WINEDEBUG` | `-all,err+all,trace+msgbox`, so a message box's text reaches the log | Always |
| `WINEMSYNC`, `WINEESYNC` | `1` | With `msync` |
| `WINEDLLPATH_DXMT` | `SharedSupport/dxmt` ([Direct3D 10 and 11](#direct3d-10-and-11)) | When that folder is there |
| `WINEMAC_ACTIVATION_POLICY` | `accessory`, so no installer takes a Dock icon or the front | At build, with `activation-policy` |
| `GST_REGISTRY`, `GST_PLUGIN_SYSTEM_PATH`, `GST_PLUGIN_SCANNER` | GStreamer's registry, in the module's store ([Its stores](../wine.md#its-stores)), and the plugins and scanner Wine comes with | Always |

**Nothing else of Wine's comes from outside.** A developer's own `WINE*` and
`DYLD_*` variables never reach it. Nor do the `VK_*` variables that name
Vulkan's drivers, or the `GST_*` ones that name GStreamer's plugins and
registry. The rest of the step's or launch's environment is passed on. A
caller's own launcher adds variables of its own last, over all of these except
`WINEPREFIX` and `USER`, and in-process plugins with `plugin-hook`
([A caller's own launcher](../wine.md#a-callers-own-launcher)).

**In a build, a Wine step waits up to 5 minutes for what its program leaves
running**, such as the child an installer hands off to. Then it logs the
programs still running and ends them, without failing the step, whose own
program has finished. The step's `--timeout` still bounds the whole step, and
fails it as any `RUN`'s does. At launch, a step waits for everything its
program started, with no limit
([processes-and-mounts.md § "In a `LAUNCH` block"](../../wrapp/processes-and-mounts.md#in-a-launch-block)).

**Good to know**

- **Wine's own system programs aren't waited for**: `services`,
  `winedevice`, `plugplay`, `svchost`, `rpcss`, `explorer` and `lsass`. They
  belong to Wine's server, not to the `RUN`.
- **The 5 minutes are up to 10 on a heavily loaded Mac**, as a second then
  counts as half. They start as the step's own program ends.
- **Wine's desktop starts first** (`wine wineboot`), however long it takes. A
  `RUN` beside a started server skips it, as it's up already.
- **A program that finds no display is run once more, from its start**, so an
  installer's side effects can happen twice. A loaded Mac can cause it on a
  Wine without `cocoa-start-wait`. Finding none again fails the step, saying
  so, and ends what the program left running.
- **In a build, each Wine program runs in the step's sandbox**, which also lets
  it reach Wine's server and the window server, so it may show a window
  ([isolation.md § "`RUN`'s sandbox"](../../isolation.md#runs-sandbox)).
- **`--monitor-process`, `--fail-when` and `--done-when` work** as on any
  `RUN`, the Windows program being the process. A second run, after it found
  no display, isn't a second process.
- **A program that needs fewer colours** gets an `EDIT --registry` of its
  `ColorDepth`, which needs `color-depth`. Only that program sees the depth:
  `EDIT --registry="HKCU\Software\Wine\AppDefaults\Game.exe\Mac Driver\ColorDepth=8"`.

> **Not yet supported:** in a build, a program that needs more of macOS than
> showing a window takes, such as Direct3D through DXMT or DXVK. It may fail,
> or show nothing.

<details>
<summary>Errors</summary>

| Check id | When |
| --- | --- |
| [`prefix-not-created`](../../check-ids.md#prefix-not-created) | A Wine `RUN` or `START` with the prefix `none` (never created, or deleted); or, in a build, `packed`, naming what packed it |
| [`wine-not-installed`](../../check-ids.md#wine-not-installed) | A Wine `RUN` or `START` with no `WINE::INSTALL` before it |
| [`feature-missing`](../../check-ids.md#feature-missing) | An `EDIT --registry` of `ColorDepth` for a version without `color-depth` |
| [`handler-warning`](../../check-ids.md#handler-warning) | A warning: a launch option that does nothing (`--window`, `--mouse`, `--quit-key`, `--quit-confirm-key`, `--fullscreen-setting`) |

</details>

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
- **Only `wineserver` can be `START`ed.** A `START` of any other Wine program
  fails the plan, as only the server says when it's ready and how it's
  stopped. The runner adds `--foreground` when the command doesn't have it, as
  a server that forks away would be lost track of.
- **A Wine `RUN` with no server alive** starts one around its program and
  shuts it down after, so each step stands alone, at the cost of the
  start-up. wrappa doesn't group neighbouring Wine steps by itself.
- **Wine's own services**, which a program starts but which serve the
  server, belong to the started server, not the `RUN`
  ([extensions/protocol/needs.md § "`belongs-to`"](../../extensions/protocol/needs.md#belongs-to-a-started-processs-programs)).
  The `RUN`'s clean-up leaves them, and they're stopped with the server.
- **Shutting Wine down** gives its programs a few seconds to end, then ends the
  server and every Wine process left in the prefix. A server's `STOP` doesn't
  wait those seconds, as its programs are the session's. In a build, a step whose Wine was
  stopped while it saved its registry fails, saying so, rather than keep a
  prefix whose registry is incomplete.
- **It ends only this app's own Wine**: the programs run from its
  `SharedSupport/wine`, wherever they work, and never another app's.
- **Programs a killed session left** are ended before a new session opens, in a
  build and at launch.

At launch, a started server is shared the same way
([At launch](prefix.md#at-launch)).

## A program's windows in the app's own

The Mac driver of the module's Wine has a [host mode](../../glossary.md#host-mode)
(`app-embedded`). It hands a program's windows to the app that started
Wine, instead of opening them itself, so the app owns real windows and
shows what the program draws in them:

```mermaid
flowchart LR
  driver["Wine's Mac driver, in the program's process"] -->|"windows and pictures"| service["The service, in the app"]
  service --> host["The host"]
  host --> windows["The app's own windows"]
  host -->|"input and focus"| driver
```

**At launch, a `RUN wine` shows its program's windows as the app's own**
whenever the app's Wine has `app-embedded`. The app has one Dock icon, its
own, and the program's windows are in its menu bar's Window menu, in ⌘-Tab and
in Mission Control as the app's.

```wrapp
LAUNCH
  RUN wine 'C:\Game\Game.exe'                                 # the app's own windows
  RUN --windows=wine wine 'C:\Tools\setup.exe'                # Wine's own windows
  RUN --ask-before-closing=Game.exe wine 'C:\Game\launcher.exe'  # Game.exe's windows ask
END
```

- **What the program starts is hosted too**: a game's launcher and the game it
  starts both show their windows as the app's. A program is hosted by what
  it's given when it starts, which the programs it starts keep.
- **`--windows=wine` keeps Wine's own windows** for that `RUN`'s program and
  what it starts. Its windows are Wine's, with Wine's own Dock icon beside the
  app's, as a program that can't be hosted needs.
- **A Wine without `app-embedded`** shows Wine's own windows, saying so in the
  launch's log. It's not an error, as nothing asked for host mode.
- **A window's close button (or ⌘W) closes it as Windows would**: the program
  is asked to close it, and answers as it always has. Many games ask the
  person themselves.
- **`--ask-before-closing` asks the person first**, with a sheet: "Quit (the
  app)? Anything you haven't saved from (the app)'s own menu will be lost."
  Cancel is the default. Given alone, it's for every program the `RUN` starts.
  Given an exe's name (`--ask-before-closing=Game.exe`, compared without regard
  to case), it's for that program's windows alone, and it may be given more than once. A
  dialog, a window its owner is bigger than, still closes at once.
- **The app's Quit** (⌘Q, Quit in its menu or its Dock menu, the quit Apple
  event) **asks the hosted programs to quit**, as Windows asks at log out. Each
  answers as it would there, and the launch ends once they've gone. A second
  Quit ends the launch at once, as when no program is hosted
  ([app-runtime.md § "Quitting"](../../app-runtime.md#quitting)). A quitting
  signal ends it at once too.
- **The window host's messages are in the launch's log**, each line starting
  `window host:`.
- **At build**, a program's windows are always Wine's own.

`--windows` takes `app` or `wine`, and `--ask-before-closing`'s value is an
exe's name, with no `\` or `/`. Either fails the plan otherwise, as does either
on a build's `RUN`. `--ask-before-closing` with `--windows=wine` does nothing,
and the plan warns that it doesn't.

It needs `view-layer` for a program that draws through Metal or Vulkan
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
WINE::DXVK --into="C:\Program Files\Game"  # DXVK beside your program's .exe
WINE::BUILTIN-DIRECT3D                     # Wine's own d3d8/9/10core/11, dxgi first
```

- **`WINE::DXMT`** lays DXMT 0.80, its last MIT release, into
  `SharedSupport/dxmt`, where Wine looks its DLLs up first
  ([Running programs](#running-programs)). They don't work from beside the
  program.
- **`WINE::DXVK --into=<folder>`** puts DXVK-macOS 1.10.3's 64-bit
  `d3d11.dll` and `d3d10core.dll` in the program's folder, a Windows path
  ([Windows paths](drives-and-links.md#windows-paths)).
- **`WINE::BUILTIN-DIRECT3D`** sets the prefix-wide DLL overrides that put
  Wine's own Direct3D first, for a release that ships a DXVK of its own which
  can't make a device on a Mac (as some Steam releases do). It's five
  `EDIT --registry`s of `HKCU\Software\Wine\DllOverrides`: `d3d8`, `d3d9`,
  `d3d10core`, `d3d11` and `dxgi`, each `builtin,native`.
- **DXMT and DXVK draw into a Metal layer**, so with host mode the Wine
  version needs `view-layer`. Without it, the program's windows stay
  Wine's own. Planning warns (`handler-warning`) whenever either is used with
  such a version, as the module can't know whether a caller's launcher uses host mode.
- **All three need `WINE::INSTALL` before them**; `WINE::DXVK` and
  `WINE::BUILTIN-DIRECT3D` need the prefix `created` too.
- **Each download is pinned** by its SHA-256, through a `fetch` mount
  ([RUN](../../wrapp/instructions/run.md)): DXMT's
  `https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz`
  and Gcenx's
  `https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/dxvk-macOS-async-v1.10.3-20230507-repack.tar.gz`.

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
