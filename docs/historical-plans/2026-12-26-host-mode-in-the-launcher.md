# Host mode in wrappa's own launcher

Status: implemented (2026-12-26). An OpenGL program's hosted window was black at first:
`WineHostKit` flipped a bottom-up picture about its origin, out of its clipping container
(found by the Wine session; fixed, with `HostedLayerTests`). Not done: the
`Tests/LauncherGUI` case with a real Wine program, checked by hand instead (notepad hosted in a
Screen Slots login: one Dock icon, the app's menu bar and Window menu, its window drawn), and
BootyVille, an OpenGL game, hosted and drawn, ⌘Q asking it to quit and the app ending).

## Why

A Wine app built by wrappa shows two Dock icons: the launcher's (the app's) and Wine's own
generic `exec` one, as Wine's Mac driver is a bare executable with the regular activation
policy (docs/internals/launcher.md § "Activation and the Dock"). Its windows belong to Wine,
so ⌘-Tab, the menu bar and Mission Control all show "wine64-preloader" rather than the app.

`WineHostKit` already fixes this for a caller's own launcher: Wine's Mac driver, in host mode
(`app-embedded`), hands a program's windows to the app, which shows them as its own
(`Sources/WineHostKit/WineHostKit.docc/HostMode.md`). The docs list wrappa's own launcher doing
the same as "Not yet supported" (docs/modules/wine.md § "The libraries"). This plan does it,
so a `.wap` file gets one app, one Dock icon and the app's own menu bar without a launcher of
its own.

## What it is, in one example

```wrapp
USE wine
APP --name=BootyVille --default-id=com.example.bootyville
FROM wine::macfixes-11.23-build4
WINE::PREFIX --create
ADD … "C:\BootyVille\"
LAUNCH
  RUN wine 'C:\BootyVille\BootyVille.Game.exe'   # its windows are the app's (D1)
END
```

## Decisions (Callum, 2026-12-26)

- **D1. On by default.** A `RUN wine` in a `LAUNCH` is hosted whenever the Wine has
  `app-embedded`; `--windows=wine` on the `RUN` keeps Wine's own windows.
- **D2. Every program a hosted `RUN` starts**, children included: the prefix's shadow gets
  `HostWindows=y` for every program, and a process is hosted when it has the host's
  environment (`WINEMAC_HOST_SERVICE`), which what it starts inherits. A `RUN … --windows=wine`
  in the same launch leaves its program's environment without it, so that program and its
  children have Wine's windows ("A process whose host isn't listening is the plain driver",
  HostMode.md § "The service"). Nothing is refused.
- **D3. The red button closes as Windows does** (`WM_CLOSE`). `--ask-before-closing` on the
  `RUN` shows `askToQuit`'s sheet first; it repeats, and `=<exe>` limits it to that program's
  windows (`--ask-before-closing=BootyVille.Game.exe`), bare meaning every hosted program.
  Dialogs close at once, as `WineWindowHost` already does.
- **D4. No explicit opt-in exists**, so a Wine without `app-embedded` keeps Wine's windows,
  silently. `--ask-before-closing` there is warned of as doing nothing.

## Design

### The launcher hosts; the wine module asks

Only the launcher and `WineHostKit` may use AppKit (AGENTS.md), and the wine module's launch
half (`WrappaWineHandlers`) runs in the launcher's process. So:

- **`WineKit` gets a protocol for a window host** (`WineWindowHosting`, no AppKit): the
  environment a hosted program needs (`WINEMAC_HOST_SERVICE`, `WINE_HOST_PID`) and whether it
  can host a version's features. `WinePrograms` takes an optional one, as `hosted(by:)` gives
  a `WineHostService` today; `hosted(by:)` becomes the `WineHostKit` side of the same
  protocol, so a caller's own launcher is unchanged.
- **The launch's step context offers the host** to a core module's launch code, as it offers
  stores: `nil` headless and in the tests' plain launches, the launcher's in an app.
- **At the session's open** (while Wine isn't running), the wine module calls
  `sendWindowsToHost` on the shadow when the launch has any hosted `RUN` (D2 decides the
  programs), then starts each hosted program with the host's environment.
- **The launcher links `WineHostKit`**, makes one `WineHostService` and one
  `WineWindowHost` on the main actor when a launch first asks, and installs the Window menu.
  It still links only `/System` and `/usr/lib` (checked with `otool -L`, as now).

### What changes in the app

- **The Dock and ⌘-Tab**: the program's windows are the launcher's own, so the Dock icon,
  the menu bar and the app's name are the app's. A Dock click brings its own windows forward
  as any app's do; the window-list path (`LaunchWindows`) stays for programs not hosted.
- **Quitting**: the launcher's Quit (⌘Q is now the launcher's, as its windows are key) asks
  each hosted process to quit (`requestQuit`), as Windows would at log out, then quits the
  launch as today once they've gone or the launch's quit wait runs out
  (docs/app-runtime.md § "Quitting"). D3 decides the red button.
- **Wine's own Dock icon** no longer shows for a hosted program. A program that isn't hosted
  (D1/D2) still shows one, as today.
- **Input methods** work, as an app Launch Services opened hosts them (HostMode.md
  § "Input methods").

### Out of scope

- The in-process helpers and the launch options that would arm them (`--window`,
  `--quit-key`, cursor lock): they stay inert, warned of as now (HostMode.md § "What the host
  leaves to its caller").
- Host mode at build: an installer's windows stay Wine's, as `activation-policy` keeps them
  out of the Dock already.

## Contracts to document (with the code)

- docs/modules/wine/running-programs.md: the `RUN` option of D1, what a hosted program
  gets, D2–D4, in § "A program's windows in the app's own" (its "Not yet supported" removed).
- docs/modules/wine.md § "The libraries": the "Not yet supported" callout removed;
  `WineKit`'s window-host protocol named.
- docs/app-runtime.md § "The Dock" and § "Quitting": one icon for a hosted program; ⌘Q and
  the red button.
- `HostMode.md`: its "Not yet supported: host mode in wrappa's own launch" removed; the
  protocol `hosted(by:)` now meets.
- docs/internals/launcher.md: the launcher links `WineHostKit`; how it makes the host.
- docs/check-ids.md if D4 adds a check; docs/glossary.md's *host mode* updated.

## Tests (written with the code)

- **Plan**: `--windows` and `--ask-before-closing`'s values, refused at build;
  `--ask-before-closing` warned of on a Wine without `app-embedded` or with `--windows=wine`.
- **`WrappaWineHandlers`**: with a fake host in the step context, a hosted `RUN` sets
  `HostWindows` in the shadow before Wine starts and gives the program the host's
  environment; one with `--windows=wine` gets neither; no host offered (headless) runs the
  program as today.
- **`WineKit`/`WineHostKit`**: `hosted(by:)` still gives the same environment through the
  protocol (existing tests kept).
- **Launcher**: the binary's `otool -L` check; a `Tests/LauncherGUI` case, in a Screen Slots
  login only, that opens a built app with a real Wine program and checks one Dock icon (the
  app's) and that the program's window is the launcher's (`CGWindowListCopyWindowInfo`'s
  owner pid).
- **By hand**: BootyVille in a slot: one Dock icon, the game's window the app's, ⌘Q quits it.

## Order

1. ~~D1–D4 decided; this plan updated.~~
2. `WineKit`'s protocol; `hosted(by:)` moved onto it; tests.
3. The step context's host; the wine module's launch half using it; tests.
4. The launcher linking `WineHostKit`, making the host, the Window menu, quitting; the
   launcher rebuilt (`Scripts/regenerate`); the GUI case.
5. Docs, as listed; `Scripts/check`; BootyVille by hand.
6. This plan copied to `docs/historical-plans/`.
