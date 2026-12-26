# The launcher

For people working on wrappa: how the launcher inside each app is built, shipped and run.
What a built app does that a person can see is in [app-runtime.md](../app-runtime.md); this
page explains how.

## How it ships

An app is built on a Mac with no compiler, so the launcher ships compiled, in
the `Wrappa` product, and a build copies it into each app and re-signs it. It's a
universal binary, checked into the repo as a resource of the product, so a caller
adds nothing to its own build. It holds every core module's launch code, as it's
built once for every caller. A core module whose launch code grows large would ship
it as an executable handler instead, which only the apps using it carry.

  - **Where**: `Sources/Wrappa/Resources/wrappa-launcher`, mode 755,
    declared `.copy`. It links only what's in `/System` and `/usr/lib`, the
    Swift runtime included, as that's the OS's. It keeps its universal
    slices, mode and ad-hoc signature through SwiftPM. Swift Build makes
    the resource bundle a macOS one, with the binary in
    `wrappa_Wrappa.bundle/Contents/Resources/`. The native build system
    makes a flat one, so wrappa looks in both.
  - **The revision is a hash of the launcher's sources**: its target's,
    its dependencies' and `Package.swift`. `Scripts/rebuild-launcher` writes
    it into a generated `LauncherRevision`, in a small target of its own.
    It builds with `swift build -c release --arch arm64 --arch x86_64`,
    which works with the Command Line Tools alone, and finds the binary
    with `--show-bin-path`. It installs the binary with `install -m 755`,
    as `cp` onto an existing file keeps its old mode. The launcher prints
    its revision for `--revision`.
  - **Two tests keep them in step**. One checks that the sources' hash
    equals the recorded revision, which catches sources changed without a
    rebuild. The other checks that the bundled binary reports the
    library's revision, which catches a mismatched binary. Both are needed.
  - **wrappa finds the resource bundle itself**, rather than through
    `Bundle.module`, which looks only beside the main executable and calls
    `fatalError` when it's missing. A caller adds nothing to its build,
    but its packaging must ship `wrappa_Wrappa.bundle` beside its
    binary (or in an app's `Contents/Resources`). A build that can't find
    the bundle fails, naming the folders it looked in, and
    `Configuration.resourceFolder` gives another to look in.
  - **A build never needs `lipo`**, which is a Command Line Tools stub.
    Re-signing uses `/usr/bin/codesign`, which is macOS's own.
  - **Two other ways to ship it were turned down.** A build-tool plugin
    compiling the launcher in the caller's build would make its
    architectures follow the caller's build flags, so a plain
    `swift build` would make an arm64-only launcher. A `binaryTarget`
    downloaded from a release needs a plugin to copy it in, and a
    checksum updated each release; it would be worth it only if the
    repo's size came to matter.

## A launch's session folder

What the folder holds, and that it's always removed, is in
[wrapp/stores.md § "Where each lives"](../wrapp/stores.md#where-each-lives). The code is
`LaunchSessionFolder`, in `WrappaRuntime`.

- **It's named by a new UUID** each time the app is opened. It holds `session.lock`, which
  the launcher holds with `flock` while the launch runs.
- **A launch first removes the app's abandoned ones**: each session folder whose
  `session.lock` no one holds. One with no `session.lock` is removed too, as nothing holds a
  lock that isn't there.
- **A folder appears under its name only once its lock is held.** It's made under a hidden
  name (`.making-<id>`), its lock taken, then renamed, so no other launch finds it without a
  lock. A hidden one is left alone until it's an hour old. Then the launch making it must
  have ended midway, and it's removed if its lock is free.

## Windows and the Dock

Outside the tests, the launcher is an `NSApplication`, with a Dock icon, an
app menu and one window of its own, the error window. The launch's logic
is `WrappaLaunch`'s `LaunchSession`, which never calls AppKit; the
launcher's `AppKitUI` shows what the session asks and tells it when the
person quits or comes back to the app. The program's windows are found
through the window server's list, read only when the Dock asks.

### How the launcher runs

- **The launcher's UI is plain AppKit**, built in code with no nib. AppKit
  is in `/System`, so the launcher still links only `/System` and
  `/usr/lib` (checked with `otool -L`). `WrappaRuntime` and
  `WrappaLaunch` stay free of AppKit, with the UI in the launcher's own
  target.
- **The main thread runs AppKit's run loop.** The launch runs as Swift
  tasks, a program's exit is waited for off the main thread, and the
  quitting signals' sources are on the main queue. The app menu (About,
  Hide, Hide Others and Quit) is made in code, as ⌘Q needs one.
- **Run headless** (`--headless`, as wrappa's tests run it), the launcher
  has no window and runs the launch on `dispatchMain()`
  ([testing.md § "Running the launcher headless"](../testing.md#running-the-launcher-headless)).
- **`AppKitUI`** is `@MainActor` and implements `LaunchUI`.
  `applicationShouldTerminate` asks the session to quit and returns
  `.terminateLater`, never replying. The launcher exits by itself, with
  the launch's status, once the launch has ended.

### The window list

The launcher needs the launch's windows only to answer the Dock and ⌘-Tab,
so it reads the window server's list then and at no other time.

- **The list is `CGWindowListCopyWindowInfo`'s**
  (`.optionOnScreenOnly`, `.excludeDesktopElements`). **It needs no
  permission.** Without Screen Recording, each window still has its
  owner's pid and name, its bounds, layer, alpha and number. Only
  `kCGWindowName`, the title, is left out.
- **The window list is read through a `WindowSource`**: the window
  server's in an app, a list a test gives in `WrappaLaunchTests`, and
  none headless. `LaunchWindows` (`WrappaExecutor/Signals/`) reads it when
  the Dock asks for the launch's newest window. It keeps the windows that
  count and whose owner is the launch's
  ([app-runtime.md § "The Dock"](../app-runtime.md#the-dock)).
- **A window counts once it's an ordinary window on screen**: not a menu, a
  panel or the Dock's (its layer is 0), at least 2 points wide and 2 high, and
  not wholly transparent. So a program's hidden or 1×1 window (Wine's own)
  never counts.
- **Whether an owner is the launch's is worked out once for each
  process**, by its pid and when it started. It's worked out from that
  process and its parents alone (`LaunchProcesses.isMember`), never a
  read of the whole process table. A process is the launch's, or not,
  from when it starts.
- **Whose window it is** is tested in this order, best first:
  - **the responsible pid** ([The responsible pid](#the-responsible-pid));
  - **the environment variable naming the launch**, `WRAPPA_LAUNCH`, read
    with `KERN_PROCARGS2`, which a grandchild keeps unless it clears its
    environment;
  - **the parent chain**, which a reparented grandchild loses.

  The same tests serve quitting. A quit that found processes by
  `WRAPPA_LAUNCH` alone would miss a grandchild that emptied its
  environment, which the responsible pid catches.
- **Accessibility can't be used**: `AXObserver`'s window-created
  notifications need a permission. `NSWorkspace`'s
  `didLaunchApplication` can't say when a window appears either. It fires
  when any AppKit process checks in, a grandchild included, long before
  that process has a window.

### The responsible pid

macOS holds one process responsible for each other process. For every
process descended from an app opened through LaunchServices, that's the
app. The launcher uses it to find the launch's processes wherever they've
gone.

- **It's found with `responsibility_get_pid_responsible_for_pid`**, in
  `/usr/lib/system/libquarantine.dylib`. It's private SPI with no header,
  found with `dlsym`, so the launcher must cope with it missing: a missing
  symbol is skipped with no error.
- **It holds through a double spawn, `setsid` and an emptied
  environment.** A program that spawns with responsibility disclaimed
  would escape it; none tried did.
- **It's trusted only when the launcher is responsible for itself**
  (`responsible(getpid()) == getpid()`), as it is when LaunchServices
  opened it. Run from a terminal or a test, every process is the
  terminal's responsibility, so a match would mean nothing. Under a parent
  that isn't an app, each process is its own responsible process.
- **It identifies the launch, not a step.** So it serves the window's
  owner, quitting and the launch's end. What one step started, for a
  launch to wait for it
  ([wrapp/processes-and-mounts.md § "In a `LAUNCH` block"](../wrapp/processes-and-mounts.md#in-a-launch-block)),
  is found by the step's own `WRAPPA_LAUNCH` value, its session and its
  parent chain.
- **It's never needed for correctness, only for reach.** Without it, the
  launch's processes are still found by `WRAPPA_LAUNCH`, their session
  and their parents.
- **An XPC service or a system helper is never the launch's by the
  responsible pid alone.** As soon as the launcher shows a window, AppKit
  has launchd start XPC services for it (ViewBridge, WebKit's, the open and
  save panels). macOS holds the launcher responsible for them, as it does
  for those a program of the launch causes. macOS's other helpers are held
  the same way. `diskimages-helper`, for one, is in a private framework's
  `Resources/`, its parent launchd, and runs under the responsible pid of
  whoever attached a disk image.
- **Counted, those helpers would keep the launch from ending**, and a quit
  would signal them. A launch that attaches a disk image (a Wine prefix in
  one) would never end. So a process found only by the responsible pid is
  left out when its executable is an XPC service's
  (`<name>.xpc/Contents/MacOS/`) or the system's: under `/System/` (except
  `/System/Volumes/`, the data volume), `/usr/libexec/` or `/usr/sbin/`.
  launchd ends them when it sees fit. One found otherwise is still the
  launch's: it has the launch's `WRAPPA_LAUNCH`, or is in a session or
  under a parent of the launch's.

### Activation and the Dock

The launcher hands the front to the program's window when the person comes
back to the app, through macOS's cooperative activation.

- **A Dock click (`applicationShouldHandleReopen`) and becoming active
  (`applicationDidBecomeActive`)** ask the session for the newest process
  of the launch with a window on screen, by start time. The launcher hands
  it the front with `activate(from:)` while the launcher is active. With
  none, a Dock click brings the error window forward, if it's showing.
- **Handing it the front works while the launcher is active.**
  `NSRunningApplication(processIdentifier:)` finds the window's owner even
  as a bare executable, its `bundleURL` being the executable.
  `activate(from: .current, options: [])` makes it active and its window
  key within 15 ms, for a child or a reparented grandchild.
  `yieldActivation(to:)` followed by the child's own `activate()` does the
  same, as does the deprecated `.activateIgnoringOtherApps`. A child that
  calls `NSApp.activate()` itself while the launcher is active is let in
  with no yield. `NSApp.hide(nil)` gives the front to Finder, not the
  program.
- **When the launcher isn't active, it can't hand the front on.**
  `activate(from:)` returns `false`, as macOS's cooperative activation is
  meant to. So the launcher hands the front on only while it's active.
- **The Dock and ⌘-Tab both make the launcher active.** Clicking its Dock
  icon after the program had the front calls
  `applicationShouldHandleReopen`. Activating it without a click, as ⌘-Tab
  does, calls `applicationDidBecomeActive`. In both, the launcher is
  active, so `activate(from:)` hands the front straight back to the
  program.
- **Two Dock icons**: a bare executable using AppKit with the regular
  activation policy gets a Dock icon of its own, beside the launcher's.
  It's a generic `exec` icon named after the file, as Wine's is. The
  launcher can't change another process's activation policy. A program of
  the launcher's own, or one a module builds, can use `.accessory`. It
  then has no Dock icon and still becomes active with key windows, though
  the menu bar stays the launcher's. Hiding the program's icon is up to
  the program.
- **The launcher keeps App Nap off** for as long as it runs. A napped
  launcher behind the program couldn't see the program end or quit when
  asked.

### Wine's windows

The launcher hosts a launch's Wine programs' windows itself, as it's the one
process of the app that may use AppKit
([modules/wine/running-programs.md § "A program's windows in the app's own"](../modules/wine/running-programs.md#a-programs-windows-in-the-apps-own)).

- **The launch's UI offers the host** (`LaunchUI.windowHost`, a
  `LaunchWindowHost` from `WrappaExtensionKit`). It reaches a core module's
  launch code through `CoreLaunchHooks`, as `CoreModuleStepContext.windowHost`.
  A headless launch's UI offers none, so wrappa's launch tests run Wine's
  programs as before.
- **`WineWindows` makes one `WineHostService` and one `WineWindowHost`** when a
  program first asks, for the app's one Wine, and installs the Window menu
  then. A second Wine folder is refused, and that program keeps Wine's windows.
- **The wine module sets `HostWindows=y` as its session opens**, before Wine
  runs, whenever there's a host and the Wine has `app-embedded`. A program is
  hosted only when it's given the host's environment, so a `RUN` with
  `--windows=wine` in the same launch isn't.
- **A quit** (`applicationShouldTerminate`) while a program is connected asks
  the programs (`requestQuit`) and cancels the termination. A second goes on to
  the session's quit. A Dock click with a program's window there lets AppKit
  bring it forward (`return true`), a minimised one included.

### Quitting and the error window

A quit reaches the launcher in several ways, and the error window is built
so that every one of them still works while it's up.

- **⌘Q goes to the active app.** Once the program has the front, ⌘Q is
  the program's own (Wine's quit, for instance). The launcher's quit is
  its Dock menu's Quit, the quit Apple event (which reaches
  `applicationShouldTerminate`), ⌘Q while it's in front, or a quitting
  signal.
- **The error window is an `NSAlert`'s window**, shown when a launch fails
  ([app-runtime.md § "The error window"](../app-runtime.md#the-error-window)).
  It's laid out (`layout()`) and shown as an ordinary window, its
  buttons' targets the launcher's own. It's never run with `runModal`.
- **A modal loop would block the quits.** A modal loop entered from a
  main-queue block never drains the main queue. The quitting signals'
  sources, the main actor's work and `showError`'s continuation would all
  wait for it. AppKit doesn't act on the quit Apple event while an
  app-modal loop runs either: in a Screen Slots login, a quit Apple event
  didn't dismiss a modal alert.
- **Shown modelessly, the app's own run loop goes on.** ⌘Q, the Dock
  menu's Quit and the quit Apple event reach
  `applicationShouldTerminate`. A quit, or the alert's Quit, takes the
  window down and lets `showError` return. Show Log leaves the alert up.
  A Dock click while it's up brings it forward.
- **A quit that reaches the UI before the alert is shown shows nothing.**
  `showError` returns false, and the session counts the launch as a quit
  (exit 0), as its quit may not have reached the session yet. A quit while
  the alert is up keeps the status the launch ended with
  ([app-runtime.md § "When a launch ends"](../app-runtime.md#when-a-launch-ends)).
