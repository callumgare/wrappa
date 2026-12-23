# A program's windows in the app's own

Wine's Mac driver in our builds has a host mode
(`app-embedded`): it hands a program's windows to the app that started
Wine, instead of opening them itself, so the app owns real windows and
shows what the program draws in them.

- **The wiring**: the host checks in a Mach service, given to Wine as
  `WINEMAC_HOST_SERVICE`, with the app's process id as `WINE_HOST_PID`.
  The prefix's `HostWindows` value (in `HKCU\Software\Wine\Mac Driver`, or
  an `AppDefaults` key for one program) says which programs go to the
  host. A process whose host isn't listening is the plain driver. The
  messages are a protocol `wine-mac-binaries` defines.
- **`WineHostKit` holds it** (docs/modules/wine.md § "The libraries"): the
  service, and the AppKit host that shows a program's windows as the
  app's own.
- **It needs a Wine with `app-embedded`**, and `view-layer` for a program
  that draws through Metal or Vulkan (docs/modules/wine/running-programs.md § "Direct3D 10 and 11").
- **It's for a caller's own launcher.** wrappa's own launch shows Wine's
  own windows, until its launcher uses host mode.
- **What launch options and in-process helpers would arm** in a host isn't
  `WineHostKit`'s
  (*What the host leaves to its caller*).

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
- **Which programs go to the host** is the prefix's `HostWindows`:
  `WineLaunchSession.sendWindowsToHost` sets it to `y` (or `n`) for every
  program, or for the exes it names in their `AppDefaults` keys, in the
  prefix's registry (so in the shadow), while Wine isn't running; it's
  refused without `app-embedded`. A caller can turn it on for the game's
  program alone, so a launcher that starts it (Steam, say) keeps Wine's
  own windows.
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
  is answered with version 0, and the process uses the plain driver.
There's no limit on how many processes connect.
- **Each process taken gets a port of its own**, and the features both
  offer: the host takes every feature of version 1, view layers only where
  it can show them (*Metal views*).
- **Its messages reach the host in order**, on the main actor. A call the
  host has no answer for, or of a kind it doesn't know, is answered
  unsupported, so the driver uses its fallback; replies keep the calls'
  order. A message shorter than its kind's struct is dropped and logged.
  The driver's answers to the host's own questions (a drag's steps, a
  resize's sizes) are kept where the main thread's wait reads them, never
  through the main queue, which is waiting; only an answer still waited on
  is kept, and a late or unknown one is dropped.
- **What a message brings is the host's to destroy**: only the one right the protocol hands on (the driver's port
  in `hello`, an IOSurface's) is kept, and everything else is destroyed,
  a reply right included, so a driver can leave no names behind in the
  host. A message whose port descriptor isn't a send right (a receive or
  send-once right) is destroyed whole and refused.
- **A full queue**: a reply to a call waits up to a second for room in the
  driver's queue, as does anything sent off the main thread; an event, a
  drag's step or a surface given back, sent from the main thread, waits
  10 ms, and is dropped rather than stall the app's every window behind a
  driver that isn't reading.
- **A connection ends when its process goes** (its port dies): the kernel's
  dead-name notice for the driver's port, on the connection's own port.
  A notice is the kernel's only: one any other process sends (anyone may
  send a message with that id) is destroyed, and lets go of nothing.
A process that went before its `hello` was read
  is connected and disconnected at once. Stopping the service, or
  releasing it without stopping it, ends every connection, the host is
  told of each, and each process's driver then asks its program to
  quit.

## The host's windows

`WineWindowHost`, on the main actor, shows one window of the app's for each
of a program's windows: its GDI surfaces as its picture, its OpenGL views as
layers over it, its Metal views as the layer trees they draw in, with input
and focus, the cursor and where the program confines it, minimising,
zooming and fullscreen in a Space (each asked of the program, which answers
with its window state, as the protocol's header lays out), files dragged
onto a window, typing through an input method, the keyboard's layout
changing, and quitting. The rules it keeps:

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
  ask the program (*The close button*).
- **The person can resize a window only when the program lets them**: it
  has a sizing border (`WMH_WF_RESIZABLE`) or a maximise box, as the plain
  driver decides. A fixed-size window can still go
  into a fullscreen Space (*Fullscreen Spaces*).
- **A live resize by the person** is the program's `WM_ENTERSIZEMOVE` to
  its end (`QUERY_RESIZE_START`, `WINDOW_RESIZE_ENDED`), and each step is
  asked of the program before it's applied (`QUERY_RESIZE_SIZE`, its
  `WM_SIZING`, the edge being dragged as `WMSZ_*`), which may keep a
  minimum size or a shape: the host waits up to 0.1 s for its answer and
  uses the size it proposed without one. A process that lets one go
  unanswered isn't asked again. A maximised window
  isn't asked: the person starting to resize it asks the program to
  restore it, keeping the frame it has (`WINDOW_RESTORE_REQUESTED`, flags
  1), as the protocol's header says.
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
  `ime_key`) may go to its 2-second fallback.
- **The displays**: the host answers `displays_get` with the Mac's
  displays in the protocol's space, the primary first at the origin, each
  one's work area its part outside the menu bar and the Dock, and tells a
  process that asked when they change (`DISPLAYS_CHANGED`).
- **Quitting**: the caller's Quit (`requestQuit`) sends each process
  Wine's quit request, which the program answers as a program on Windows
  would; the caller then waits for it to go.
- **Not done yet**, each answered as unsupported or left to the driver's
  default: `APP_DEACTIVATED`, `CURSOR_GET` and
  `window_get_frame`, Retina mode's halved units, a rejected focus
  (`FOCUS_REJECTED`), and an owner in another process.

## Fullscreen Spaces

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
- **The hold is the window's mouse confinement**, which macOS keeps
  without warping, and the arrow is set outright, as a cursor the program
  hid otherwise stays hidden over the revealed menu bar.
- **A system cursor the driver names** (`cursor_set`) is `NSCursor`'s
  class method of that name (`IBeamCursor`, `_moveCursor`), called only
  when it's an identifier ending in `Cursor` that `NSCursor` answers with
  an object, and kept only when that's a cursor; any other name shows the
  arrow, as the name comes from another process.

## The close button

- **A program's own window's red button (or ⌘W) is the caller's to
  answer** (`onCloseRequested`). A caller can ask first, as a game may save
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

## The Window menu

`WineWindowHost.installWindowMenu()` gives the app's menu bar a Window menu
with Minimize (⌘M), Zoom and Enter Full Screen (⌃⌘F), acting on the key
window as its buttons do, so each is asked of the program.

## A display unplugged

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
  (*The host's windows*).

## Input methods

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

## Metal views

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

- a window made fullscreen as it's first shown (`--wine.window=fullscreen`),
  a fixed-size window the person resizes scaled (`--wine.resize=scale`),
  the program not told when another app takes key (`--wine.focus=keep`),
  and a picture a launch names (`--wine.picture`);
- cnc-ddraw's: a size the program puts back after the person resizes its
  window kept as the window's minimum from then on (asking the program at each step of a live resize is
  the host's, *The host's windows*), and a covering
  window held back until the game draws in it;
- cursor lock's middle clicks (`--wine.mouse=grab-early`), and the
  launch's quit and close keys pressed into the window for the person's
  Quit;
- the strip above a notch hidden from Wine: the host's space starts at the top of the screen.
