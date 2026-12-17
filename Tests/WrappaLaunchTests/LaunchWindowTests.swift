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

  /// Waits until the Dock would find a window of the launch, owned by `owner`; the test
  /// fails if it never would.
  func waitForWindow(of owner: pid_t) async throws {
    try await waitUntil("the window of \(owner) was found") {
      await session.newestWindowOwner() == owner
    }
  }
}

/// The error window is for a failure, with a window on screen or not, and the windows on
/// screen are read for the Dock.
@Suite struct LaunchWindowTests {
  /// @see docs/app-runtime.md § "Launching" - a launch that fails gets the error window
  @Test(.timeLimit(.minutes(1)))
  func aFailureAfterAWindowAppearedShowsTheErrorWindow() async throws {
    // The program fails once the test has seen its window (a minute at most), however
    // long a loaded Mac takes.
    let seen = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-window-seen-\(UUID().uuidString)").path(percentEncoded: false)
    defer { try? FileManager.default.removeItem(atPath: seen) }
    let launch = try WindowedLaunch(
      "/bin/sh",
      [
        "-c",
        "i=0; until [ -e '\(seen)' ] || [ $i -gt 1200 ]; do i=$((i+1)); sleep 0.05; done; exit 3",
      ])
    defer { launch.app.remove() }
    let running = Task { await launch.session.run() }
    let program = try await launch.program()
    launch.windows.show([ScreenWindow(owner: program)])
    try await launch.waitForWindow(of: program)
    FileManager.default.createFile(atPath: seen, contents: nil)
    let outcome = await running.value
    #expect(outcome.exitStatus == 3)
    #expect(launch.kinds == ["error-shown", "finished"])
    let log = try #require(await launch.session.logFile)
    #expect(try String(contentsOf: log, encoding: .utf8).contains("exited with status 3"))
  }

  /// @see docs/app-runtime.md § "The error window" - an alert shown when a launch fails
  /// @see docs/app-runtime.md § "When a launch ends" - one program, ended by itself: its
  /// exit status
  @Test(.timeLimit(.minutes(1)))
  func aProgramThatEndsWithoutAWindowShowsNothing() async throws {
    let launch = try WindowedLaunch("/bin/sh", ["-c", "exit 0"])
    defer { launch.app.remove() }
    let outcome = await launch.session.run()
    #expect(outcome == LaunchOutcome(exitStatus: 0))
    #expect(launch.kinds == ["finished"])
  }

  /// @see docs/app-runtime.md § "The error window" - every failure shows it
  @Test(.timeLimit(.minutes(1)))
  func aProgramThatFailsWithoutAWindowGetsTheErrorWindow() async throws {
    let launch = try WindowedLaunch("/bin/sh", ["-c", "exit 4"])
    defer { launch.app.remove() }
    let outcome = await launch.session.run()
    #expect(outcome.exitStatus == 4)
    #expect(launch.kinds == ["error-shown", "finished"])
  }

  /// A window of a process outside the launch isn't its window.
  /// @see docs/app-runtime.md § "The Dock" - a window counts once it's owned by one of
  /// the launch's processes
  @Test(.timeLimit(.minutes(1)))
  func aWindowOfAProcessOutsideTheLaunchIsIgnored() async throws {
    let launch = try WindowedLaunch("/bin/sleep", ["30"])
    defer { launch.app.remove() }
    let other = Process()
    other.executableURL = URL(fileURLWithPath: "/bin/sleep")
    other.arguments = ["30"]
    try other.run()
    defer { other.terminate() }
    let running = Task { await launch.session.run() }
    _ = try await launch.program()
    launch.windows.show([
      ScreenWindow(owner: other.processIdentifier), ScreenWindow(owner: getpid()),
    ])
    #expect(await launch.session.newestWindowOwner() == nil)
    await launch.session.quit(signal: SIGTERM)
    _ = await running.value
  }

  /// A program a core module's work started is the launch's, though its `WRAPPA_LAUNCH`
  /// can't be read (real Wine overwrites its programs' environment), so its window is the
  /// launch's.
  /// @see docs/implementation-notes.md § "Finding a launch's processes"
  @Test(.timeLimit(.minutes(1)))
  func aWindowOfACoreModulesProgramIsTheLaunchs() async throws {
    let launch = try WindowedLaunch("/bin/sleep", ["30"])
    defer { launch.app.remove() }
    let other = Process()
    other.executableURL = URL(fileURLWithPath: "/bin/sleep")
    other.arguments = ["30"]
    try other.run()
    defer { other.terminate() }
    await launch.session.forStep(99).2.add(other.processIdentifier)
    let running = Task { await launch.session.run() }
    _ = try await launch.program()
    launch.windows.show([ScreenWindow(owner: other.processIdentifier)])
    #expect(await launch.session.newestWindowOwner() == other.processIdentifier)
    await launch.session.quit(signal: SIGTERM)
    _ = await running.value
  }

  /// Only an ordinary window (layer 0) counts: not a menu, a panel or the like above it.
  /// @see docs/app-runtime.md § "The Dock" - exactly
  @Test(.timeLimit(.minutes(1)))
  func aWindowOnAnotherLayerIsIgnored() async throws {
    let launch = try WindowedLaunch("/bin/sleep", ["30"])
    defer { launch.app.remove() }
    let running = Task { await launch.session.run() }
    let program = try await launch.program()
    launch.windows.show([ScreenWindow(owner: program, layer: 25)])
    #expect(await launch.session.newestWindowOwner() == nil)
    await launch.session.quit(signal: SIGTERM)
    _ = await running.value
  }

  /// @see docs/app-runtime.md § "The Dock" - it brings forward the newest process of the
  /// launch with a window on screen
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
      let children = try await runProgram("/usr/bin/pgrep", ["-P", String(program)]).output
        .split(separator: "\n").compactMap { pid_t($0) }
      if children.count == 1 { newer = children[0] }
      if newer == nil { try await Task.sleep(for: .milliseconds(20)) }
    }
    let child = try #require(newer)
    launch.windows.show([
      ScreenWindow(owner: program), ScreenWindow(owner: getpid()), ScreenWindow(owner: child),
    ])
    try await launch.waitForWindow(of: child)
    #expect(await launch.session.newestWindowOwner() == child)
    await launch.session.quit(signal: SIGTERM)
    #expect(await running.value == LaunchOutcome(exitStatus: 0, wasQuit: true))
  }
}
