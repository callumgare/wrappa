import Foundation
import Testing

@testable import WrappaTestSupport

/// docs/implementation-notes.md § "What a test run leaves running"
@Suite struct TestRunTests {
  /// A helper process sleeping in `folder`, named by it in its arguments too.
  static func sleeper(in folder: URL, tag: String) throws -> Process {
    let process = Process()
    process.executableURL = try testHelper()
    process.arguments = ["--tag=\(tag)", "sleep", "60s"]
    process.currentDirectoryURL = folder
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return process
  }

  @Test func killsWhatAnEndedRunLeftAndSparesARunningOnes() async throws {
    let parent = testTemporaryDirectory.appending(
      path: "runs-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: parent) }
    let started = try #require(PlacedExecutables.startTime(of: getpid()))
    // This process's pid with a start time it never had: a test process that has ended.
    let ended = parent.appending(
      path: TestRun.folderName(pid: getpid(), started: started - 1), directoryHint: .isDirectory)
    let running = parent.appending(
      path: TestRun.folderName(pid: getpid(), started: started), directoryHint: .isDirectory)
    for folder in [ended, running] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let run = UUID().uuidString.prefix(8)
    let left = try Self.sleeper(in: ended, tag: "left-\(run)")
    let kept = try Self.sleeper(in: running, tag: "kept-\(run)")
    defer { kill(kept.processIdentifier, SIGKILL) }

    #expect(TestRun.endedRuns(in: parent).map(\.lastPathComponent) == [ended.lastPathComponent])
    #expect(TestRun.stopLeftovers(in: parent) == [left.processIdentifier])
    #expect(await awaitTermination(left, timeout: .seconds(10)) == .signal(SIGKILL))
    #expect(kept.isRunning)
  }

  @Test func aFolderIsMatchedWholeWrittenEitherWay() {
    let folder = URL(fileURLWithPath: "/private/var/folders/x/T/wrappa-test-run-12-34")
    let inside = ProcessPlaces(
      program: nil, workingFolder: "/var/folders/x/T/wrappa-test-run-12-34/a", arguments: [])
    let named = ProcessPlaces(
      program: nil, workingFolder: nil,
      arguments: ["sh", "--in=/private/var/folders/x/T/wrappa-test-run-12-34"])
    let another = ProcessPlaces(
      program: "/private/var/folders/x/T/wrappa-test-run-12-345/bin/handler",
      workingFolder: "/", arguments: ["handler"])
    #expect(inside.isIn(folder))
    #expect(named.isIn(folder))
    #expect(!another.isIn(folder))
  }

  /// Tests/WrappaTestHelper/main.c - each process ends by itself, a forked one too.
  @Test func theHelperEndsByItself() async throws {
    let tag = "lifetime-\(UUID().uuidString.prefix(8))"
    defer { killTagged(tag) }
    let clock = ContinuousClock()
    let began = clock.now
    let result = try await runProgram(
      try testHelper().path(percentEncoded: false),
      ["--tag=\(tag)", "--lifetime=1", "child", "sleep", "60s"])
    #expect(result.status == 128 + SIGALRM)
    #expect(clock.now - began < .seconds(30))
    // The child, armed again as it was forked, ends too.
    let deadline = clock.now + .seconds(10)
    while !tagged(tag).isEmpty && clock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(tagged(tag).isEmpty)
  }
}
