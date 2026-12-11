import Foundation
import Testing
import WrappaExecutor
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaLaunch

/// Windows a test puts on screen, for owners it learns only once the launch has started
/// its program.
final class TestWindows: WindowSource, @unchecked Sendable {
  private let lock = NSLock()
  private var windows: [ScreenWindow] = []

  func show(_ windows: [ScreenWindow]) {
    lock.withLock { self.windows = windows }
  }

  func onScreen() -> [ScreenWindow] { lock.withLock { windows } }
}

/// A launch run with a window source a test fills, and a recording UI: what an app's
/// launcher does with its windows, without one on screen.
struct WindowedLaunch {
  let app: SessionApp
  let windows = TestWindows()
  let session: LaunchSession

  /// A launch of `program` with `arguments`.
  init(_ program: String, _ arguments: [String]) throws {
    let words = arguments.map { #"{"value": \#(JSONValue.string($0).jsonText)}"# }
    app = try SessionApp(
      launchJSON: """
        {"format": "wrappa-plan/1", "launch": {"program": {"path": "\(program)",
         "arguments": [\(words.joined(separator: ", "))]}}, "stores": [], "app": {}}
        """)
    var settings = app.settings
    settings.windows = windows
    settings.windowPoll = .milliseconds(20)
    session = LaunchSession(settings, ui: app.ui)
  }

  var kinds: [String] { app.ui.recorded.compactMap { $0["kind"]?.stringValue } }

  /// The program, once it has started.
  func program() async throws -> pid_t {
    let deadline = Date().addingTimeInterval(60)
    while Date() < deadline {
      if let pid = await session.programs.first { return pid }
      try await Task.sleep(for: .milliseconds(10))
    }
    throw LaunchFailure("the program didn't start")
  }

  /// Waits until the UI was asked to do `kind`, or a while has passed.
  func waitFor(_ kind: String) async throws {
    let deadline = Date().addingTimeInterval(60)
    while !kinds.contains(kind), Date() < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
  }
}

/// The loading window waits for the launch's first window; once one has appeared the
/// launch's end shows no error window.
///
/// @see docs/app-runtime.md § "Launching"
@Suite struct LaunchWindowTests {
  /// @see docs/app-runtime.md § "Launching" - when the program's window appears, the
  /// loading window closes and the program is brought to the front
  /// @see docs/app-runtime.md § "Launching" - one that fails after its window appeared is
  /// logged and shows nothing
  @Test(.timeLimit(.minutes(1)))
  func theFirstWindowClosesTheLoadingWindowAndTheEndShowsNoError() async throws {
    let launch = try WindowedLaunch("/bin/sh", ["-c", "sleep 1; exit 3"])
    defer { launch.app.remove() }
    let running = Task { await launch.session.run() }
    let program = try await launch.program()
    launch.windows.show([ScreenWindow(owner: program)])
    let outcome = await running.value
    #expect(outcome.exitStatus == 3)
    #expect(launch.kinds == ["loading-shown", "window-appeared", "finished"])
    let appeared = launch.app.ui.recorded.first { $0["kind"]?.stringValue == "window-appeared" }
    #expect(appeared?["owner"] == .number(Double(program)))
    let log = try #require(await launch.session.logFile)
    #expect(try String(contentsOf: log, encoding: .utf8).contains("exited with status 3"))
  }

  /// A window of a process outside the launch isn't its window.
  @Test(.timeLimit(.minutes(1)))
  func aWindowOfAProcessOutsideTheLaunchIsIgnored() async throws {
    let launch = try WindowedLaunch("/bin/sleep", ["1"])
    defer { launch.app.remove() }
    let other = Process()
    other.executableURL = URL(fileURLWithPath: "/bin/sleep")
    other.arguments = ["30"]
    try other.run()
    defer {
      other.terminate()
      _ = waitForExit(other, timeout: .seconds(10))
    }
    let running = Task { await launch.session.run() }
    _ = try await launch.program()
    launch.windows.show([
      ScreenWindow(owner: other.processIdentifier), ScreenWindow(owner: getpid()),
    ])
    let outcome = await running.value
    #expect(outcome.exitStatus == 0)
    #expect(launch.kinds == ["loading-shown", "error-shown", "finished"])
  }

  /// A program a core module's work started is the launch's, though its `WRAPPA_LAUNCH`
  /// can't be read (real Wine overwrites its programs' environment), so its window closes
  /// the loading window.
  /// @see docs/implementation-notes.md § "Finding a launch's processes"
  @Test(.timeLimit(.minutes(1)))
  func aWindowOfACoreModulesProgramClosesTheLoadingWindow() async throws {
    let launch = try WindowedLaunch("/bin/sleep", ["1"])
    defer { launch.app.remove() }
    let other = Process()
    other.executableURL = URL(fileURLWithPath: "/bin/sleep")
    other.arguments = ["30"]
    try other.run()
    defer {
      other.terminate()
      _ = waitForExit(other, timeout: .seconds(10))
    }
    await launch.session.forStep(99).2.add(other.processIdentifier)
    let running = Task { await launch.session.run() }
    _ = try await launch.program()
    launch.windows.show([ScreenWindow(owner: other.processIdentifier)])
    _ = await running.value
    #expect(launch.kinds == ["loading-shown", "window-appeared", "finished"])
  }

  /// Only an ordinary window (layer 0) counts: not a menu, a panel or the like above it.
  @Test(.timeLimit(.minutes(1)))
  func aWindowOnAnotherLayerIsIgnored() async throws {
    let launch = try WindowedLaunch("/bin/sleep", ["1"])
    defer { launch.app.remove() }
    let running = Task { await launch.session.run() }
    let program = try await launch.program()
    launch.windows.show([ScreenWindow(owner: program, layer: 25)])
    _ = await running.value
    #expect(launch.kinds == ["loading-shown", "error-shown", "finished"])
  }

  /// @see docs/app-runtime.md § "Launching" - a launch that ends before any window
  /// appeared gets the error window
  @Test(.timeLimit(.minutes(1)))
  func aProgramThatEndsBeforeAWindowGetsTheErrorWindow() async throws {
    let launch = try WindowedLaunch("/bin/sh", ["-c", "exit 4"])
    defer { launch.app.remove() }
    let outcome = await launch.session.run()
    #expect(outcome.exitStatus == 4)
    #expect(launch.kinds == ["loading-shown", "error-shown", "finished"])
  }

  /// @see docs/app-runtime.md § "The Dock" - it brings forward the newest process of the
  /// launch with a window on screen; with none, the launcher's own window
  @Test(.timeLimit(.minutes(1)))
  func reopeningGoesToTheNewestOwnerWithAWindow() async throws {
    let launch = try WindowedLaunch(
      "/bin/sh", ["-c", "/bin/sleep 30 & /bin/sleep 0.2; exec /bin/sleep 30"])
    defer { launch.app.remove() }
    let running = Task { await launch.session.run() }
    let program = try await launch.program()
    #expect(await launch.session.newestWindowOwner() == nil)
    // The background sleep, started after the shell (which becomes the last sleep). It's
    // the shell's first child, so while the shell has exactly one, that's it: the short
    // sleep is a second child for a moment, and pgrep's order isn't to be relied on.
    let deadline = Date().addingTimeInterval(60)
    var newer: pid_t?
    while newer == nil, Date() < deadline {
      let children = try runProgram("/usr/bin/pgrep", ["-P", String(program)]).output
        .split(separator: "\n").compactMap { pid_t($0) }
      if children.count == 1 { newer = children[0] }
      if newer == nil { try await Task.sleep(for: .milliseconds(20)) }
    }
    let child = try #require(newer)
    launch.windows.show([
      ScreenWindow(owner: program), ScreenWindow(owner: getpid()), ScreenWindow(owner: child),
    ])
    try await launch.waitFor("window-appeared")
    #expect(await launch.session.newestWindowOwner() == child)
    await launch.session.quit(signal: SIGTERM)
    #expect(await running.value == LaunchOutcome(exitStatus: 0, wasQuit: true))
  }
}
