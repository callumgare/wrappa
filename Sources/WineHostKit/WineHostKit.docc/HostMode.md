# A program's windows in the app's own

The Mac driver of `wine-mac-builds`' Wine has a host mode
(`app-embedded`): it hands a program's windows to the app that started
Wine, instead of opening them itself, so the app owns real windows and
shows what the program draws in them.

- **The wiring**: the host checks in a Mach service, given to Wine as
  `WINEMAC_HOST_SERVICE`, with the app's process id as `WINE_HOST_PID`.
  The prefix's `HostWindows` value (in `HKCU\Software\Wine\Mac Driver`, or
  an `AppDefaults` key for one program) says which programs go to the
  host. A process whose host isn't listening is the plain driver. The
  messages are a protocol `wine-mac-binaries` defines. A diagram of the parts
  is in docs/modules/wine/running-programs.md § "A program's windows in the app's own".
- **`WineHostKit` holds it** (docs/modules/wine.md § "The libraries"): the
  service, and the AppKit host that shows a program's windows as the
  app's own.
- **It needs a Wine with `app-embedded`**, and `view-layer` for a program
  that draws through Metal or Vulkan (docs/modules/wine/running-programs.md § "Direct3D 10 and 11").
- **It's for a launcher**: wrappa's own, which hosts every Wine program a
  launch runs (docs/modules/wine/running-programs.md § "A program's windows in the app's own"),
  or a caller's own.
- **What launch options and in-process helpers would arm** in a host isn't
  `WineHostKit`'s
  (*What the host leaves to its caller*).

```swift
import WineHostKit
import WineKit

try session.sendWindowsToHost(programs: ["Game.exe"])   // while Wine isn't running
let service = try WineHostService(wineFolder: session.installation.wine)
let host = WineWindowHost(service: service, clock: WineHostClock(features: features))
host.onCloseRequested = { window in host.askToQuit(window, name: "My Game") }
host.installWindowMenu()
let programs = WinePrograms(session: session, gstreamer: gstreamer).hosted(by: service)
let game = try await programs.start(#"C:\Game\Game.exe"#)
```

How the host does what's described here, and why, is explained for people
working on wrappa in docs/internals/wine.md § "Host mode".

## The service

`WineHostService` is what Wine's Mac driver connects to. Exactly:

- **It checks a Mach service in** (`bootstrap_check_in`) under a name the
  caller gives, by default the app's bundle id, `.wine-host.` and its
  process id; one name for each host. A name already checked in is
  refused.
- **The environment**: a program is given `WINEMAC_HOST_SERVICE`, the
  name, and `WINE_HOST_PID`, the app's process id (for in-process helpers
  that ask whether the app is in front). `WinePrograms.hosted(by:)` adds
  both to the caller's variables, so what a program starts reaches the
  same host.
- **Which programs go to the host** is the prefix's `HostWindows`.
  `WineLaunchSession.sendWindowsToHost` sets it to `y` (or `n`) for every
  program, or for the exes it names in their `AppDefaults` keys. It writes
  the prefix's registry (so the shadow), while Wine isn't running, and it's
  refused without `app-embedded`. A caller can turn it on for the game's
  program alone, so a launcher that starts it (Steam, say) keeps Wine's
  own windows.
- **Who may connect**: only a process of the app's own user, whose executable
  lies inside the Wine folder the host was given (`SharedSupport/wine`), and
  whose driver speaks the version of the protocol this library does. Any
  other gets the plain driver, Wine's own windows, with the reason in the
  service's log, and so does a process already connected that connects again. There's no limit on how many processes connect.
- **Each process taken gets the features both offer**: the host takes every
  feature of version 1, view layers only where it can show them
  (*Metal views*).
- **Its messages reach the delegate in order**, on the main actor. A caller
  that isn't using `WineWindowHost` gives a `WineHostDelegate` of its own. A
  call it answers with nil, or of a kind the service doesn't know, is answered
  unsupported, so the driver uses its fallback. Replies keep the calls' order.
- **A send never blocks for long, and can fail**: `WineHostConnection.send`
  says whether the event was sent. One sent from the main thread to a driver
  that isn't reading is dropped rather than stall the app's windows.
- **A connection ends when its process goes.** The delegate is told once for
  each, after its last message.
- **Stopping the service**, or releasing it without stopping it, ends every
  connection. The delegate is told of each, and each process's driver then asks
  its program to quit.

## The host's windows

`WineWindowHost`, on the main actor, shows one window of the app's for each
of a program's windows. Its GDI surfaces are its picture, its OpenGL views
layers over it, and its Metal views the layer trees they draw in. The host also
does:

- input and focus, the cursor, and where the program confines it;
- minimising, zooming and fullscreen in a Space, each asked of the program,
  which answers with its window state;
- files dragged onto a window, typing through an input method, the keyboard's
  layout changing, and quitting.

The rules it keeps:

- **AppKit never places a program's window**: a frame the driver sets is
  taken as it is, and never sent back as a change.
- **A window's own picture goes at its frame-ready rect's origin at its
  own size, over black.** A view covering the window hides the picture
  beneath it, and the window is black where nothing is drawn.
- **A window without a title bar that would show mostly off the screen**
  waits a moment for the program to move it before it's shown.
- **A window with a title bar has the traffic lights**, whatever buttons
  the program gave it, the ones it lacks greyed. Minimise, zoom and close
  ask the program (*The close button*).
- **The person can resize a window only when the program lets them**: it
  has a sizing border or a maximise box, as the plain driver decides. A
  fixed-size window can still go into a fullscreen Space
  (*Fullscreen Spaces*).
- **A live resize by the person** is the program's `WM_ENTERSIZEMOVE` to
  its end. Each step is asked of the program before it's applied (its
  `WM_SIZING`), which may keep a minimum size or a shape. A program that
  doesn't answer a step within 0.1 s gets the size proposed, and isn't asked
  again in any of its windows, so its own limits stop being kept. A maximised window isn't asked: the
  person starting to resize it asks the program to restore it, keeping the
  frame it has.
- **A window the program owns** (a dialog) is an AppKit child of its owner
  while both are shown and both are topmost or neither is, so it stays
  above it and in its fullscreen Space. A disabled window, or one the
  program keeps out of the foreground (a menu, a tooltip, a game's hidden
  owner window), takes neither key nor main unless the program focuses it.
- **Focus**: a focus the driver asks for brings the app forward only when
  it says so, as the plain driver decides. A key change the program asked for
  isn't told back to it as gaining or losing focus. A program's window that
  stops being key tells the program it lost focus, except when the program
  is focusing another of its own or a sheet of the app's takes key.
- **A drag onto a window** waits on the program's answer as the plain
  driver does: up to 3 s for each move, and 180 s for the drop. Meanwhile
  nothing else runs on the main thread: none of the app's own events, timers
  or main-queue work.
- **The displays**: the program is given the Mac's displays, the primary first
  at the origin, each one's work area its part outside the menu bar and the
  Dock. A process that asked is told when they change.
- **Quitting**: the caller's Quit (`requestQuit`) sends each process
  Wine's quit request, which the program answers as a program on Windows
  would; the caller then waits for it to go.

> Not yet supported: `APP_DEACTIVATED`, `CURSOR_GET`, `window_get_frame`, Retina
> mode's halved units, a rejected focus (`FOCUS_REJECTED`), and an owner in
> another process. Each is answered as unsupported or left to the driver's
> default.

## Fullscreen Spaces

- **The person can put any window with a title bar in a fullscreen
  Space**, by its green button, ⌃⌘F, or Window ▸ Enter Full Screen. The
  exceptions are a window the program owns, as Wine's driver offers one none,
  and one that's maximised or disabled.
- **A window the program lets resize is given the screen's frame** on the way
  in, and the frame it had before on the way out.
- **One it doesn't** (a game's fixed 640x480 window) keeps its size as the
  program sees it: the host scales its picture to fit the screen, centred
  over black, and maps the pointer back to the program's points. The
  program is told nothing, and the window keeps the Space's frame whatever
  frame the program gives it; the way out goes back to the program's
  latest.
- **The move into or out of a Space isn't the person resizing the
  window**, so the program isn't told of a live resize. Meanwhile the
  picture it last drew is shown fitted to the changing window and centred,
  until it draws one of the new size.
- **A program that makes itself fullscreen** goes into a fullscreen Space, as
  native fullscreen puts Wine's own windows there. That's an unowned window
  without a title bar covering the main screen, drawn in. The caller can turn
  it off (`takesCoveringWindowsToSpaces`). Then such a window gets the menu bar
  and the Dock hidden while the app is active, as the plain driver hides them.
- **For its Space, that window is given a title bar** and close button over its
  content, taken off as it leaves. The content never changes size, so the
  program is told nothing. It comes out once it no longer covers the screen and
  the program has drawn in it again, or a moment has passed. A window the
  program hides first closes in its Space.

## The pointer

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

## The close button

- **A program's own window's red button (or ⌘W) is the caller's to
  answer** (`onCloseRequested`). With none given, the window is closed at once,
  as Windows would close it (the program's `WM_CLOSE`), which the program
  answers as it always has.
- **A caller can ask first**, as a game may save only from its own menu.
  `WineWindowHost.askToQuit` shows a sheet, "Quit (the game)?", saying that what
  isn't saved from the game's own menu will be lost. Cancel is the default, and
  a destructive Quit closes the window the same way.
- **A dialog** (a window owned by a bigger one that's shown) closes at
  once; a window owned by a smaller one (a game's window owned by its engine's
  hidden 1×1 one) asks.
- **The sheet taking key isn't told to the program** as its window losing
  focus.

## The Window menu

`WineWindowHost.installWindowMenu()` gives the app's menu bar a Window menu
with Minimize (⌘M), Zoom and Enter Full Screen (⌃⌘F), acting on the key
window as its buttons do, so each is asked of the program.

## A display unplugged

- **A program's Space whose display goes** stays fullscreen on the display
  macOS moves it to, the program's later frames scaled into it. That lasts until
  the program gives the window a title bar or hides it, or the person takes it
  out of its Space.
- **A window in a Space that AppKit refits** to the screen its Space moved
  to tells Wine its new frame as fullscreen, as on the way in. One that's off
  its screen is put back over it.
- **The program is told the displays changed**, if it asked for them
  (*The host's windows*).

## Input methods

- **Keys reach the program as key presses and releases**; the host gives
  none to an input context itself.
- **When the program has an IME open** and the input source is an input
  method, each key goes through the host's input method. The program gets what
  it composed (marked text and its selection) or committed, and whether it took
  the key. A key that asked for a command isn't taken, as with the plain driver.
  The candidate window goes where the program shows its composition.
- **The keyboard's layout changing** reaches the program whenever the input
  source changes.
- **Input methods only work in an app Launch Services opened**: a host
  run from a shell, even inside an app bundle, gets every key swallowed.

## Metal views

A program drawing through Metal (DXMT's Direct3D 11, or Vulkan through
MoltenVK: DXVK, vkd3d) presents to a `CAMetalLayer`, not through surfaces.
A Wine with `view-layer` offers view layers as it connects, and a host
that takes them shows the layer the program draws in.

- **It's shown as any view is**: placed, hidden, clipped and scaled with the
  window, and stacked over the window's own picture and older views. The
  program draws without a message per frame.
- **The host takes view layers only where macOS can show another process's
  layer tree** (`CALayerHost` exists), logging when it can't. The caller can
  turn them down (`features`). Such a view then shows nothing, as it does on a
  Wine without `view-layer`
  (docs/modules/wine/running-programs.md § "Direct3D 10 and 11").

## Event times

An event's time is sent on `-[NSEvent timestamp]`'s clock, which stops
while the Mac sleeps, when the Wine has `host-event-time` (it turns the
time into its ticks itself). Without it (`macfixes-11.22-build1`), the
driver takes the time as its ticks' own, which go on through sleep, so the
host sends each event's time on that clock, working the difference out for
each event, so a sleep while a program runs is covered too
(`WineHostClock`). Sent as they are, every click, key and move would reach
the program with a time as old as the Mac's sleeps, and a game may ignore
them all.

## What the host leaves to its caller

A host can do more, armed by launch options or done with in-process
helpers. None of it is `WineHostKit`'s, as the module has
no in-process helpers and its runner's matching options do nothing
(docs/modules/wine/running-programs.md § "Running programs"). A caller's own launcher builds
them on `WineHostKit`:

- a window made fullscreen as it's first shown (what the runner's `--window`
  is for), a fixed-size window the person resizes scaled, the program not told
  when another app takes key, and a picture a launch names;
- cnc-ddraw's: a size the program puts back after the person resizes its
  window kept as the window's minimum from then on (asking the program at each
  step of a live resize is the host's, *The host's windows*), and a covering
  window held back until the game draws in it;
- cursor lock's middle clicks (what `--mouse=grab-early` is for), and the
  launch's quit and close keys (`--quit-key`) pressed into the window for the
  person's Quit, with `WineWindowHost.press`;
- the strip above a notch hidden from Wine: the host's space starts at the top
  of the screen.
