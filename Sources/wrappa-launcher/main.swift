import Darwin
import Foundation
import WrappaLaunch
import WrappaLauncherRevision

// The launcher every built app carries. It runs the launch the build recorded, through
// WrappaLaunch, which never calls AppKit: docs/app-runtime.md § "Launching".
//
//   wrappa-launcher                      what LaunchServices runs
//   wrappa-launcher --revision           prints its revision
//   wrappa-launcher --headless [--record-ui=<file>]
//                                        how wrappa's tests run it: no window, what the UI
//                                        would show recorded a JSON object a line
//
// The flags are wrappa's own, for testing, and no app passes them
// (docs/implementation-notes.md § "Running the launcher headless"). Both ways run the
// launch on `dispatchMain()` for now: the loading and error windows come with an
// `NSApplication` in a later part, behind `LaunchUI`, outside headless mode.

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
var recordUI: URL?
for argument in arguments where argument.hasPrefix("--record-ui=") {
  recordUI = URL(fileURLWithPath: String(argument.dropFirst("--record-ui=".count)))
}

guard let contents = contentsFolder() else {
  FileHandle.standardError.write(Data("wrappa-launcher: can't find its own app\n".utf8))
  exit(1)
}
let environment = ProcessInfo.processInfo.environment
var settings = LaunchSettings(
  app: LaunchApp.read(contents: contents), roots: LaunchRoots.roots(from: environment),
  environment: environment)
#if DEBUG
  // A test's quit, shortened:
  // docs/implementation-notes.md § "Running the launcher headless".
  if let grace = environment["WRAPPA_TEST_QUIT_GRACE"].flatMap(Double.init) {
    settings.quitGrace = grace
  }
#endif

let session = LaunchSession(settings, ui: RecordingUI(file: recordUI))
let quitSignals = QuitSignals { signal in
  Task { await session.quit(signal: signal) }
}
Task {
  let outcome = await session.run()
  withExtendedLifetime(quitSignals) {}
  exit(outcome.exitStatus)
}
dispatchMain()
