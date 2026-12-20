import AppKit
import Darwin
import Foundation
import WrappaCoreModules
import WrappaExecutor
import WrappaLaunch
import WrappaLauncherRevision

// The launcher every built app carries. It runs the launch the build recorded, through
// WrappaLaunch, which never calls AppKit: docs/app-runtime.md § "Launching".
//
//   wrappa-launcher                      what LaunchServices runs
//   wrappa-launcher --revision           prints its revision
//   wrappa-launcher --watch-build <work> <session>
//                                        a build's watcher, started by wrappa: stops
//                                        what the build left if wrappa ends mid-build
//   wrappa-launcher --headless [--record-ui=<file>]
//                                        how wrappa's tests run it: no window, what the UI
//                                        would show recorded a JSON object a line
//
// The flags are wrappa's own (--headless and --record-ui for testing), and no app passes
// them
// (docs/implementation-notes.md § "Running the launcher headless"). Headless, the launch
// runs on `dispatchMain()` with no window; otherwise the launcher is an `NSApplication`,
// its windows `AppKitUI`'s, `--record-ui` recording what they were asked too.

/// The app's `Contents/` folder: the launcher is `Contents/MacOS/<executable>`.
func contentsFolder() -> URL? {
  var size: UInt32 = 0
  _ = _NSGetExecutablePath(nil, &size)
  var buffer = [CChar](repeating: 0, count: Int(size) + 1)
  guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
  // The real path, so a launcher reached through a link finds its own app.
  guard let real = realpath(buffer, nil) else { return nil }
  defer { free(real) }
  return URL(fileURLWithPath: String(cString: real))
    .deletingLastPathComponent()  // MacOS
    .deletingLastPathComponent()
}

let arguments = CommandLine.arguments.dropFirst()
// docs/implementation-notes.md § "The package's layers" - the launcher prints its
// revision for `--revision`.
if arguments.first == "--revision" {
  print(LauncherRevision.value)
  exit(0)
}
// docs/implementation-notes.md § "When wrappa ends mid-build" - the build's watcher: no
// app, no window.
if arguments.first == "--watch-build", arguments.count == 3 {
  let folders = BuildWatch.Folders(
    work: URL(fileURLWithPath: arguments[arguments.startIndex + 1], isDirectory: true),
    session: URL(fileURLWithPath: arguments[arguments.startIndex + 2], isDirectory: true))
  Task {
    await BuildWatch.watch(folders)
    exit(0)
  }
  dispatchMain()
}
var recordUI: URL?
for argument in arguments where argument.hasPrefix("--record-ui=") {
  recordUI = URL(fileURLWithPath: String(argument.dropFirst("--record-ui=".count)))
}
let headless = arguments.contains("--headless")
// Before anything else: docs/implementation-notes.md § "Running the launcher headless".
if let recordUI { RecordingUI(file: recordUI).started() }

guard let contents = contentsFolder() else {
  FileHandle.standardError.write(Data("wrappa-launcher: can't find its own app\n".utf8))
  exit(1)
}
let environment = ProcessInfo.processInfo.environment
var settings = LaunchSettings(
  app: LaunchApp.read(contents: contents), roots: LaunchRoots.roots(from: environment),
  environment: environment)
// The core modules' handlers it has, compiled in: what a plan's core handlers are served
// from (docs/extensions/executable-handlers.md § "In a launch").
settings.coreHandlers = CoreModuleTable.handlers
#if DEBUG
  // A test's quit, shortened:
  // docs/implementation-notes.md § "Running the launcher headless".
  if let grace = environment["WRAPPA_TEST_QUIT_GRACE"].flatMap(Double.init) {
    settings.quitGrace = grace
  }
  // A test's time for a handler to answer `hello`:
  // docs/implementation-notes.md § "Running the launcher headless".
  if let hello = environment["WRAPPA_TEST_HELLO_LIMIT"].flatMap(Double.init) {
    settings.helloLimit = .seconds(hello)
  }
  // A test's download cache, in place of the Mac's shared one:
  // docs/implementation-notes.md § "Running the launcher headless".
  if let shared = environment["WRAPPA_TEST_SHARED_DOWNLOADS"], shared.hasPrefix("/") {
    settings.roots.sharedDownloads = URL(fileURLWithPath: shared, isDirectory: true)
  }
#endif

/// Runs the launch to its end, then exits with its status.
func run(_ session: LaunchSession, keeping quitSignals: QuitSignals) {
  Task {
    let outcome = await session.run()
    withExtendedLifetime(quitSignals) {}
    exit(outcome.exitStatus)
  }
}

if headless {
  let session = LaunchSession(settings, ui: RecordingUI(file: recordUI))
  let quitSignals = QuitSignals { signal in
    Task { await session.quit(signal: signal) }
  }
  run(session, keeping: quitSignals)
  dispatchMain()
} else {
  // docs/app-runtime.md § "The Dock" - a Dock icon, the app menu, and the windows.
  let application = NSApplication.shared
  application.setActivationPolicy(.regular)
  let ui = AppKitUI(name: settings.app.name, recording: recordUI.map { RecordingUI(file: $0) })
  settings.windows = WindowServerWindows()
  let session = LaunchSession(settings, ui: ui)
  ui.session = session
  application.delegate = ui
  ui.installMainMenu()
  // The signal sources are on the main queue, so the handler is on the main actor.
  let quitSignals = QuitSignals { signal in
    MainActor.assumeIsolated { ui.quit(signal: signal) }
  }
  run(session, keeping: quitSignals)
  application.run()
}
