import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// A fake app around a copy of the bundled launcher, in a temporary folder of its own.
struct FakeApp {
  /// The temporary folder holding the app and anything a test puts beside it.
  let folder: URL
  /// `X.app/Contents/`.
  let contents: URL
  /// Where the test's tools write what they saw.
  let record: URL

  var launcher: URL { contents.appending(path: "MacOS/wrappa-launcher") }

  /// Makes `X.app` with `launch.json` as given and a launcher copied from the bundle.
  init(launchJSON: String) throws {
    folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-launcher-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    contents = folder.appending(path: "X.app/Contents", directoryHint: .isDirectory)
    record = folder.appending(path: "record.txt")
    let manager = FileManager.default
    try manager.createDirectory(
      at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
    try manager.createDirectory(
      at: contents.appending(path: "Resources/wrappa"), withIntermediateDirectories: true)
    try manager.copyItem(at: try bundledLauncher(), to: launcher)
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

  /// The environment the launcher is run with: its own, plus where to record.
  var environment: [String: String] {
    var environment = ProcessInfo.processInfo.environment
    environment["RECORD"] = record.path(percentEncoded: false)
    return environment
  }

  /// Runs the launcher to its end.
  func run() throws -> ProgramResult {
    try runProgram(launcher.path(percentEncoded: false), [], environment: environment)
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

/// The launcher starts the launch's program and waits for it.
///
/// @see docs/app-runtime.md § "Launching"
@Suite struct LauncherTests {
  @Test func itStartsTheProgramInContentsWithItsArguments() throws {
    let app = try FakeApp(
      launchJSON: launchJSON(
        path: "MacOS/tool",
        arguments: #"[{"value": "hello there"}, {"value": 3}, {"value": 1.5}, {"value": true}]"#))
    defer { app.remove() }
    try app.writeTool(recordingTool)
    let result = try app.run()
    #expect(result.status == 0, "\(result.errorOutput)")
    let contents = try #require(realpath(app.contents.path(percentEncoded: false), nil))
    defer { free(contents) }
    #expect(
      try app.recorded() == [String(cString: contents), "hello there", "3", "1.5", "true"])
  }

  /// The launcher exits with the program's status: the M1 plan's decision.
  @Test func itExitsWithTheProgramsStatus() throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool"))
    defer { app.remove() }
    try app.writeTool("exit 7")
    #expect(try app.run().status == 7)
  }

  @Test func aProgramKilledByASignalItWasntSentIsAFailure() throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool"))
    defer { app.remove() }
    try app.writeTool("kill -KILL $$")
    #expect(try app.run().status == 128 + SIGKILL)
  }

  @Test func anAbsolutePathOnThisMacIsStarted() throws {
    let app = try FakeApp(launchJSON: "{}")
    defer { app.remove() }
    let outside = app.folder.appending(path: "outside-tool")
    try app.writeScript(recordingTool, at: outside)
    try Data(
      launchJSON(path: outside.path(percentEncoded: false), arguments: #"[{"value": "x"}]"#).utf8
    ).write(to: app.contents.appending(path: "Resources/wrappa/launch.json"))
    let result = try app.run()
    #expect(result.status == 0, "\(result.errorOutput)")
    #expect(try app.recorded().last == "x")
  }

  @Test func aProgramThatIsntThereFailsTheLaunchNamingIt() throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/nowhere"))
    defer { app.remove() }
    let result = try app.run()
    #expect(result.status == 1)
    #expect(result.errorOutput.hasPrefix("wrappa-launcher: error: "))
    #expect(result.errorOutput.contains("MacOS/nowhere"))
  }

  @Test func anAbsolutePathNotOnThisMacFailsTheLaunchNamingIt() throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "/nonexistent/wrappa/tool"))
    defer { app.remove() }
    let result = try app.run()
    #expect(result.status == 1)
    #expect(result.errorOutput.contains("/nonexistent/wrappa/tool"))
  }

  /// @see docs/building/planning.md § "Its schema" - the launcher refuses a launch of a
  /// major it doesn't know, naming it.
  @Test func aFormatOfAnUnknownMajorIsRefusedNamingIt() throws {
    let app = try FakeApp(launchJSON: launchJSON(path: "MacOS/tool", format: "wrappa-plan/2"))
    defer { app.remove() }
    try app.writeTool(recordingTool)
    let result = try app.run()
    #expect(result.status == 1)
    #expect(result.errorOutput.contains("wrappa-plan/2"))
    #expect(!FileManager.default.fileExists(atPath: app.record.path(percentEncoded: false)))
  }

  @Test func aLaunchOfStepsIsNotYetSupported() throws {
    let app = try FakeApp(
      launchJSON: #"{"format": "wrappa-plan/1", "launch": {"steps": []}, "stores": [], "app": {}}"#)
    defer { app.remove() }
    let result = try app.run()
    #expect(result.status == 1)
    #expect(result.errorOutput.contains("LAUNCH blocks come with M4"))
  }

  @Test func anAppWithNoLaunchFails() throws {
    let app = try FakeApp(
      launchJSON: #"{"format": "wrappa-plan/1", "launch": null, "stores": [], "app": {}}"#)
    defer { app.remove() }
    let result = try app.run()
    #expect(result.status == 1)
    #expect(result.errorOutput.contains("this app has no launch"))
  }

  @Test func anExpressionArgumentIsNotYetSupported() throws {
    let app = try FakeApp(
      launchJSON: launchJSON(
        path: "MacOS/tool", arguments: #"[{"expression": {"read": "state.mode"}}]"#))
    defer { app.remove() }
    try app.writeTool(recordingTool)
    let result = try app.run()
    #expect(result.status == 1)
    #expect(result.errorOutput.contains("not supported yet"))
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
    process.environment = app.environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer { if process.isRunning { process.terminate() } }

    try await waitUntil("the program started") { (try? app.recorded()) == ["started"] }
    kill(process.processIdentifier, signal)
    try await waitUntil("the launcher exited") { !process.isRunning }
    #expect(process.terminationReason == .exit)
    #expect(process.terminationStatus == 0)
    #expect(try app.recorded() == ["started", "ended"])
  }
}

/// Waits for `condition`, failing after ten seconds.
func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
  let deadline = Date().addingTimeInterval(10)
  while !condition() {
    guard Date() < deadline else {
      Issue.record("timed out waiting until \(what)")
      throw CancellationError()
    }
    try await Task.sleep(for: .milliseconds(20))
  }
}
