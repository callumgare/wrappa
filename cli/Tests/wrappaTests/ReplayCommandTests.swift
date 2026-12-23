import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `wrappa replay` run as the built command.
/// @see docs/testing.md § "`wrappa replay`"
@Suite struct ReplayCommandTests {
  static let triggers = GoldenEventsTests.golden.appending(path: "triggers.events.jsonl")
    .path(percentEncoded: false)
  /// The golden text's home, and a UTF-8 locale, so the table isn't drawn in ASCII.
  static let environment = ["HOME": BuildTableGoldenTests.home, "LANG": "en_US.UTF-8"]

  @Test func itIsntInHelp() async throws {
    let ran = try await runWrappa(["--help"], in: nil)
    #expect(ran.status == 0)
    #expect(!ran.output.contains("replay"))
  }

  /// @see docs/cli/build.md § "The table as a log"
  @Test func itDrawsALogAsPlainAtItsDetailLevel() async throws {
    for (flags, level) in [([String](), "compact"), (["-v"], "full"), (["-vv"], "debug")] {
      let ran = try await runWrappa(
        ["replay", Self.triggers, "--reporter", "plain", "--speed", "1000"] + flags, in: nil,
        environment: Self.environment)
      #expect(ran.status == 0, "\(ran.errorOutput)")
      #expect(ran.output.isEmpty)
      let golden = try String(
        contentsOf: BuildTableGoldenTests.goldenText.appending(
          path: "triggers.\(level).plain.txt"),
        encoding: .utf8)
      #expect(ran.errorOutput == golden, "\(level)")
    }
  }

  /// @see docs/cli/build.md § "Reporters" - json writes one JSON object a line
  @Test func itWritesTheEventsAsJSON() async throws {
    let ran = try await runWrappa(
      ["replay", Self.triggers, "--reporter", "json", "--speed", "1000"], in: nil)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let events = try GoldenEventsTests.events("triggers.events.jsonl")
    let lines = ran.errorOutput.split(separator: "\n")
    #expect(lines.count == events.count)
    #expect(try lines.map { try JSONValue(json: String($0)) } == events)
  }

  @Test func itWritesACast() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-replay-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    let ran = try await runWrappa(
      ["replay", Self.triggers, "--cast", "build.cast", "--width", "100", "--height", "30"],
      in: folder, environment: Self.environment)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.errorOutput.isEmpty)
    let cast = try String(contentsOf: folder.appending(path: "build.cast"), encoding: .utf8)
    // As the golden cast, but for links, which are from the folder it ran in: its real
    // path, as the process's current directory is (`/private/var/…`).
    let directory = try #require(realpath(folder.path(percentEncoded: false), nil))
    defer { free(directory) }
    let expected = try ReplayTests.cast("triggers", directory: String(cString: directory))
    #expect(cast == expected)
  }

  @Test func aCastIsPrettys() async throws {
    let ran = try await runWrappa(
      ["replay", Self.triggers, "--cast", "x.cast", "--reporter", "plain"], in: nil)
    #expect(ran.status == 2)
    #expect(ran.errorOutput.contains("--cast records pretty"))
  }

  @Test func aLineThatIsntAnEventIsRefused() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-replay-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    try "{\"kind\": \"build-started\"}\nnot json\n".write(
      to: folder.appending(path: "log.jsonl"), atomically: true, encoding: .utf8)
    let ran = try await runWrappa(["replay", "log.jsonl"], in: folder)
    #expect(ran.status == 2)
    #expect(ran.errorOutput.contains("log.jsonl:2 isn't one of the builder's events"))
  }

  /// A replay stopped by a signal shows the cursor `pretty` hid, and exits as a stopped
  /// command does.
  /// @see docs/cli/build.md § "Stopping a build"
  @Test func aStoppedReplayShowsTheCursorAgain() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-replay-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    let errors = folder.appending(path: "err")
    FileManager.default.createFile(atPath: errors.path(percentEncoded: false), contents: nil)
    let process = Process()
    process.executableURL = try wrappaBinary()
    process.arguments = ["replay", Self.triggers, "--reporter", "pretty", "--speed", "0.5"]
    process.environment = testEnvironment(root: folder.appending(path: "root"))
      .merging(Self.environment) { _, given in given }
    process.standardOutput = FileHandle.nullDevice
    process.standardError = try FileHandle(forWritingTo: errors)
    process.standardInput = FileHandle.nullDevice
    try process.run()
    // Until it's drawn a frame, so the cursor is hidden.
    let clock = ContinuousClock()
    let started = clock.now
    while clock.now - started < .seconds(30) {
      let written = (try? String(contentsOf: errors, encoding: .utf8)) ?? ""
      if written.contains(LiveRegionTests.hide) { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    kill(process.processIdentifier, SIGINT)
    let status = await waitForExit(process, timeout: .seconds(30))
    if status == nil { kill(process.processIdentifier, SIGKILL) }
    #expect(status == 128 + SIGINT)
    let written = try String(contentsOf: errors, encoding: .utf8)
    #expect(written.contains(LiveRegionTests.hide))
    #expect(written.hasSuffix(LiveRegionTests.show + LiveRegionTests.end))
  }

  /// A replay that calls `exit` with the cursor hidden (a debug build's hook for this
  /// test) shows it again on its way out.
  /// @see docs/cli/build.md § "Reporters" - the cursor is hidden while it draws, and shown again
  /// however wrappa ends
  @Test func exitingShowsTheCursorAgain() async throws {
    let ran = try await runWrappa(
      ["replay", Self.triggers, "--reporter", "pretty", "--speed", "1000"], in: nil,
      environment: Self.environment.merging(["WRAPPA_TEST_REPLAY_EXIT_AFTER": "10"]) { $1 })
    #expect(ran.status == 3)
    #expect(ran.errorOutput.contains(LiveRegionTests.hide))
    #expect(ran.errorOutput.hasSuffix("\u{1B}[?2026l" + LiveRegionTests.show))
    #expect(!ran.errorOutput.contains("Built in"))
  }
}
