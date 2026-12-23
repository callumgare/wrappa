import Foundation
import Testing
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@testable import WrappaLaunch

/// The folders a launch is found from come from the environment, as launchd sets them for
/// an app, so a test's own home keeps it out of the real `~/Library`.
///
/// @see docs/app-runtime.md § "Logs" - the log is in `~/Library/Logs/wrappa/<bundle id>/`
@Suite struct LaunchRootsTests {
  @Test func homeAndTMPDIRAreTakenFromTheEnvironment() {
    let roots = LaunchRoots.roots(from: ["HOME": "/tmp/someone", "TMPDIR": "/tmp/t/"])
    #expect(roots.home.path(percentEncoded: false) == "/tmp/someone/")
    #expect(roots.temporary.path(percentEncoded: false) == "/tmp/t/")
  }

  @Test func withoutThemTheAccountsOwnAreUsed() {
    let home = LaunchRoots.home(from: [:])
    #expect(home.hasPrefix("/"))
    #expect(home == LaunchRoots.home(from: ["HOME": "relative"]))
    let temporary = LaunchRoots.temporary(from: [:])
    #expect(temporary.hasPrefix("/"))
    #expect(temporary.hasSuffix("/"))
  }
}

/// Records each activity begun and ended.
final class RecordedActivities: ActivityHolder, @unchecked Sendable {
  private let lock = NSLock()
  private var events: [String] = []

  var recorded: [String] { lock.withLock { events } }

  func begin(_ options: ProcessInfo.ActivityOptions, reason: String) -> any NSObjectProtocol {
    lock.withLock {
      events.append(
        options == .userInitiatedAllowingIdleSystemSleep ? "begin" : "begin \(options.rawValue)")
    }
    return NSObject()
  }

  func end(_ activity: any NSObjectProtocol) {
    lock.withLock { events.append("end") }
  }
}

/// A launch run in this process, with a recording UI: an app of its own in a test folder,
/// its home and temporary folder there too.
struct SessionApp {
  let folder: URL
  let contents: URL
  let activities = RecordedActivities()
  let ui = RecordingUI(file: nil)

  init(launchJSON: String?) throws {
    folder = try testFolder("session")
    contents = folder.appending(path: "X.app/Contents", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: contents.appending(path: "Resources/wrappa"), withIntermediateDirectories: true)
    if let launchJSON {
      try Data(launchJSON.utf8).write(to: contents.appending(path: "Resources/wrappa/launch.json"))
    }
  }

  var settings: LaunchSettings {
    var settings = LaunchSettings(
      app: LaunchApp(contents: contents, id: "com.example.session", name: "X"),
      roots: LaunchRoots.roots(from: [
        "HOME": folder.appending(path: "home").path(percentEncoded: false),
        "TMPDIR": folder.appending(path: "tmp").path(percentEncoded: false),
      ]), environment: ["PATH": "/usr/bin:/bin"])
    settings.activities = activities
    settings.responsible = nil
    return settings
  }

  func run() async -> LaunchOutcome {
    await LaunchSession(settings, ui: ui).run()
  }

  func remove() {
    try? FileManager.default.removeItem(at: folder)
  }
}

@Suite struct LaunchSessionTests {
  /// @see docs/internals/launcher.md § "Activation and the Dock" - it keeps App Nap off for as long as it runs
  @Test func appNapIsKeptOffForTheWholeLaunch() async throws {
    let app = try SessionApp(launchJSON: nil)
    defer { app.remove() }
    _ = await app.run()
    #expect(app.activities.recorded == ["begin", "end"])
  }

  /// @see docs/app-runtime.md § "Before the first step" - it fails the launch if
  /// launch.json can't be read
  @Test func aMissingLaunchIsAFailureShownInTheErrorWindow() async throws {
    let app = try SessionApp(launchJSON: nil)
    defer { app.remove() }
    let outcome = await app.run()
    #expect(outcome.exitStatus == 1)
    #expect(outcome.failure != nil)
    let kinds = app.ui.recorded.compactMap { $0["kind"]?.stringValue }
    #expect(kinds == ["error-shown", "finished"])
  }

  /// @see docs/app-runtime.md § "Quitting" - a quit isn't a failure: no error window
  @Test(.timeLimit(.minutes(1)))
  func aQuitEndsTheProgramAndShowsNoError() async throws {
    let app = try SessionApp(
      launchJSON: """
        {"format": "wrappa-plan/1", "launch": {"program": {"path": "/bin/sleep",
         "arguments": [{"value": "60"}]}}, "stores": [], "app": {}}
        """)
    defer { app.remove() }
    let session = LaunchSession(app.settings, ui: app.ui)
    let running = Task { await session.run() }
    // Once the program has started, however long a loaded Mac takes to start it.
    try await waitUntil("the program started") { await !session.started.isEmpty }
    await session.quit(signal: SIGTERM)
    let outcome = await running.value
    #expect(outcome == LaunchOutcome(exitStatus: 0, wasQuit: true))
    let kinds = app.ui.recorded.compactMap { $0["kind"]?.stringValue }
    #expect(kinds == ["finished"])
  }

  /// @see docs/app-runtime.md § "Logs" - the launcher's own lines include a quit
  @Test(.timeLimit(.minutes(1)))
  func aQuitAsTheLaunchStartsIsLogged() async throws {
    let app = try SessionApp(
      launchJSON: """
        {"format": "wrappa-plan/1", "launch": {"program": {"path": "/bin/sleep",
         "arguments": [{"value": "60"}]}}, "stores": [], "app": {}}
        """)
    defer { app.remove() }
    let session = LaunchSession(app.settings, ui: app.ui)
    let running = Task { await session.run() }
    // Once the log is open, as soon as the launch has started.
    try await waitUntil("the log was opened") { await session.logFile != nil }
    await session.quit(signal: SIGTERM)
    let outcome = await running.value
    #expect(outcome == LaunchOutcome(exitStatus: 0, wasQuit: true))
    let log = try #require(await session.logFile)
    #expect(try String(contentsOf: log, encoding: .utf8).contains("quit (SIGTERM)"))
  }

  /// @see docs/app-runtime.md § "When a launch ends" - quit by the person: 0, when the quit
  /// came before the error window was shown, whether the launch failed or its program did
  @Test(.timeLimit(.minutes(1)))
  func aQuitBeforeTheErrorWindowIsShownIsAQuit() async throws {
    let failing = try SessionApp(launchJSON: nil)
    defer { failing.remove() }
    let failed = await LaunchSession(failing.settings, ui: QuitBeforeTheErrorUI()).run()
    #expect(failed.exitStatus == 0)
    #expect(failed.wasQuit)

    let ending = try SessionApp(
      launchJSON: """
        {"format": "wrappa-plan/1", "launch": {"program": {"path": "/bin/sh",
         "arguments": [{"value": "-c"}, {"value": "exit 3"}]}}, "stores": [], "app": {}}
        """)
    defer { ending.remove() }
    let ended = await LaunchSession(ending.settings, ui: QuitBeforeTheErrorUI()).run()
    #expect(ended.exitStatus == 0)
    #expect(ended.wasQuit)
  }
}

/// A UI the person quit just before it could show the error window, their quit not yet
/// reaching the session: it shows nothing.
final class QuitBeforeTheErrorUI: LaunchUI, @unchecked Sendable {
  func showError(_ failure: LaunchFailure, log: URL?) async -> Bool { false }
  func finished(_ outcome: LaunchOutcome) async {}
}
