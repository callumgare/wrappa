import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// A fake app around a copy of the debug-built launcher (or the bundled one), in a
/// temporary folder of its own, run headless with a home of its own.
struct FakeApp {
  /// The temporary folder holding the app and anything a test puts beside it.
  let folder: URL
  /// `X.app/Contents/`.
  let contents: URL
  /// Where the test's tools write what they saw.
  let record: URL

  var launcher: URL { contents.appending(path: "MacOS/wrappa-launcher") }

  /// Where its UI's requests are recorded, one JSON object a line.
  var uiRecord: URL { folder.appending(path: "ui.jsonl") }

  /// Makes `X.app` with `launch.json` as given and a launcher: the one `swift test` built,
  /// or the one the `Wrappa` product bundles.
  init(launchJSON: String, bundled: Bool = false) throws {
    folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-launcher-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    contents = folder.appending(path: "X.app/Contents", directoryHint: .isDirectory)
    record = folder.appending(path: "record.txt")
    let manager = FileManager.default
    try manager.createDirectory(
      at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
    try manager.createDirectory(
      at: contents.appending(path: "Resources/wrappa"), withIntermediateDirectories: true)
    try manager.createDirectory(
      at: folder.appending(path: "home"), withIntermediateDirectories: true)
    try placeExecutable(
      bundled
        ? try bundledLauncher() : try builtProductsFolder().appending(path: "wrappa-launcher"),
      at: launcher)
    try Data(launchJSON.utf8).write(
      to: contents.appending(path: "Resources/wrappa/launch.json"))
  }

  /// Writes an executable shell script at `url`.
  func writeScript(_ body: String, at url: URL) throws {
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: url.path(percentEncoded: false))
  }

  /// Writes `Contents/MacOS/tool`.
  func writeTool(_ body: String) throws {
    try writeScript(body, at: contents.appending(path: "MacOS/tool"))
  }

  /// The environment the launcher is run with: a home and temporary folder of its own,
  /// as launchd gives an app, plus where to record.
  var environment: [String: String] {
    [
      "HOME": folder.appending(path: "home").path(percentEncoded: false),
      "TMPDIR": folder.path(percentEncoded: false), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      "RECORD": record.path(percentEncoded: false),
    ]
  }

  /// How it's run: headless, recording its UI
  /// (docs/implementation-notes.md § "Running the launcher headless").
  var arguments: [String] {
    ["--headless", "--record-ui=\(uiRecord.path(percentEncoded: false))"]
  }

  /// Runs the launcher to its end.
  func run() async throws -> ProgramResult {
    try await runProgram(launcher.path(percentEncoded: false), arguments, environment: environment)
  }

  /// The error window's message, if it was shown.
  func errorShown() -> String? {
    let lines = String(decoding: (try? Data(contentsOf: uiRecord)) ?? Data(), as: UTF8.self)
    for line in lines.split(separator: "\n") {
      guard let json = try? WrappaTestSupport.JSONValue(text: String(line)),
        json["kind"] == .string("error-shown"), case .string(let message)? = json["message"]
      else { continue }
      return message
    }
    return nil
  }

  /// What the tool recorded, line by line.
  func recorded() throws -> [String] {
    String(decoding: try Data(contentsOf: record), as: UTF8.self)
      .split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
  }

  func remove() {
    try? FileManager.default.removeItem(at: folder)
  }
}

/// A one-program `launch.json`.
func launchJSON(path: String, arguments: String = "[]", format: String = "wrappa-plan/1")
  -> String
{
  """
  {"format": "\(format)",
   "launch": {"program": {"path": "\(path)", "arguments": \(arguments)}},
   "stores": [], "app": {}}
  """
}

/// Records its working folder and its arguments, one a line.
let recordingTool = #"pwd -P > "$RECORD"; for a in "$@"; do printf '%s\n' "$a" >> "$RECORD"; done"#

/// The launcher starts the launch's program and waits for it, run headless.
///
/// @see docs/app-runtime.md § "Launching"
@Suite struct LauncherTests {
  @Test func itStartsTheProgramInContentsWithItsArguments() async throws {
    let app = try FakeApp(
      launchJSON: launchJSON(
        path: "MacOS/tool",
        arguments: #"[{"value": "hello there"}, {"value": 3}, {"value": 1.5}, {"value": true}]"#))
    defer { app.remove() }
    try app.writeTool(recordingTool)
    let result = try await app.run()
    #expect(result.status == 0, "\(result.errorOutput)")
    let contents = try #require(realpath(app.contents.path(percentEncoded: false), nil))
    defer { free(contents) }
    #expect(
      try app.recorded() == [String(cString: contents), "hello there", "3", "1.5", "true"])
  }

  /// The launcher exits with the program's status: the M1 plan's decision.
  @Test func itExitsWithTheProgramsStatus() async throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool"))
    defer { app.remove() }
    try app.writeTool("exit 7")
    #expect(try await app.run().status == 7)
  }

  @Test func aProgramKilledByASignalItWasntSentIsAFailure() async throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool"))
    defer { app.remove() }
    try app.writeTool("kill -KILL $$")
    #expect(try await app.run().status == 128 + SIGKILL)
  }

  @Test func anAbsolutePathOnThisMacIsStarted() async throws {
    let app = try FakeApp(launchJSON: "{}")
    defer { app.remove() }
    let outside = app.folder.appending(path: "outside-tool")
    try app.writeScript(recordingTool, at: outside)
    try Data(
      launchJSON(path: outside.path(percentEncoded: false), arguments: #"[{"value": "x"}]"#).utf8
    ).write(to: app.contents.appending(path: "Resources/wrappa/launch.json"))
    let result = try await app.run()
    #expect(result.status == 0, "\(result.errorOutput)")
    #expect(try app.recorded().last == "x")
  }

  @Test func aProgramThatIsntThereFailsTheLaunchNamingIt() async throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/nowhere"))
    defer { app.remove() }
    let result = try await app.run()
    #expect(result.status == 1)
    #expect(app.errorShown()?.contains("MacOS/nowhere") == true)
  }

  @Test func anAbsolutePathNotOnThisMacFailsTheLaunchNamingIt() async throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "/nonexistent/wrappa/tool"))
    defer { app.remove() }
    let result = try await app.run()
    #expect(result.status == 1)
    #expect(app.errorShown()?.contains("/nonexistent/wrappa/tool") == true)
  }

  /// @see docs/building/planning.md § "Its schema" - the launcher refuses a launch of a
  /// major it doesn't know, naming it.
  @Test func aFormatOfAnUnknownMajorIsRefusedNamingIt() async throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool", format: "wrappa-plan/2"))
    defer { app.remove() }
    try app.writeTool(recordingTool)
    let result = try await app.run()
    #expect(result.status == 1)
    #expect(app.errorShown()?.contains("wrappa-plan/2") == true)
    #expect(!FileManager.default.fileExists(atPath: app.record.path(percentEncoded: false)))
  }

  /// @see docs/app-runtime.md § "When a launch ends" - a block whose steps all ran: 0
  /// @see docs/app-runtime.md § "The error window" - an alert shown when a launch fails
  @Test func aLaunchOfNoStepsEndsWithZero() async throws {
    let app = try FakeApp(
      launchJSON:
        #"{"format": "wrappa-plan/1", "launch": {"statements": []}, "stores": [], "app": {}}"#)
    defer { app.remove() }
    let result = try await app.run()
    #expect(result.status == 0)
    #expect(app.errorShown() == nil)
  }

  @Test func anAppWithNoLaunchFails() async throws {
    let app = try FakeApp(
      launchJSON: #"{"format": "wrappa-plan/1", "launch": null, "stores": [], "app": {}}"#)
    defer { app.remove() }
    let result = try await app.run()
    #expect(result.status == 1)
    #expect(app.errorShown()?.contains("records no launch") == true)
  }

  /// @see docs/building/planning.md § "Its schema" - one program's arguments that read
  /// `${platform.…}` are expressions, worked out on the Mac the app is opened on
  @Test func anExpressionArgumentIsWorkedOutOnThisMac() async throws {
    let app = try FakeApp(
      launchJSON: launchJSON(
        path: "MacOS/tool",
        arguments: #"[{"expression": {"text": ["v", {"read": "platform.macos"}]}}]"#))
    defer { app.remove() }
    try app.writeTool(recordingTool)
    let result = try await app.run()
    #expect(result.status == 0, "\(result.errorOutput)")
    let version = ProcessInfo.processInfo.operatingSystemVersion
    #expect(try app.recorded().last == "v\(version.majorVersion).\(version.minorVersion)")
  }

  /// A one-program launch reads nothing else when it's opened.
  @Test func anArgumentReadingWhatALaunchDoesntHaveFailsTheLaunch() async throws {
    let app = try FakeApp(
      launchJSON: launchJSON(
        path: "MacOS/tool", arguments: #"[{"expression": {"read": "state.mode"}}]"#))
    defer { app.remove() }
    try app.writeTool(recordingTool)
    let result = try await app.run()
    #expect(result.status == 1)
    #expect(app.errorShown()?.contains("state.mode") == true)
    #expect(!FileManager.default.fileExists(atPath: app.record.path(percentEncoded: false)))
  }

  /// Quitting the app (a SIGTERM to the launcher) terminates the program, and is a quit,
  /// not a failure, whatever signal the program got.
  @Test(arguments: [SIGTERM, SIGINT, SIGHUP])
  func aQuittingSignalEndsTheProgramAndIsNotAFailure(signal: Int32) async throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool"))
    defer { app.remove() }
    // It exits unsuccessfully when it's told to end, to show that's still a quit.
    try app.writeTool(
      #"""
      trap 'echo ended >> "$RECORD"; exit 3' TERM INT HUP
      echo started > "$RECORD"
      while :; do sleep 0.05; done
      """#)
    let process = Process()
    process.executableURL = app.launcher
    process.arguments = app.arguments
    process.environment = app.environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer { if process.isRunning { process.terminate() } }

    // The launcher's first run after a build waits while macOS checks it, which can take a
    // while on a busy Mac, so it has longer to start than to exit.
    try await waitUntil("the program started", within: .seconds(120)) {
      (try? app.recorded()) == ["started"]
    }
    kill(process.processIdentifier, signal)
    try await waitUntil("the launcher exited") { !process.isRunning }
    #expect(process.terminationReason == .exit)
    #expect(process.terminationStatus == 0)
    #expect(try app.recorded() == ["started", "ended"])
  }
}

/// Waits for `condition`, failing after `limit` (ten seconds by default).
func waitUntil(
  _ what: String, within limit: Duration = .seconds(10), _ condition: () -> Bool
) async throws {
  let deadline = Date().addingTimeInterval(TimeInterval(limit.components.seconds))
  while !condition() {
    guard Date() < deadline else {
      Issue.record("timed out waiting until \(what)")
      throw CancellationError()
    }
    try await Task.sleep(for: .milliseconds(20))
  }
}
