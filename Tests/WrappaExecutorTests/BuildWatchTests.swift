import Foundation
import Testing
import WrappaTestSupport

@testable import WrappaExecutor

/// A build's watcher stops what the build left when wrappa ends mid-build, and nothing
/// when the build has ended by itself.
/// @see docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"
@Suite struct BuildWatchTests {
  let root: URL
  let folders: BuildWatch.Folders

  init() throws {
    root = testTemporaryDirectory.appending(
      path: "wrappa-watch-\(UUID().uuidString)", directoryHint: .isDirectory)
    folders = BuildWatch.Folders(
      work: root.appending(path: "work", directoryHint: .isDirectory),
      session: root.appending(path: "session", directoryHint: .isDirectory))
  }

  /// A step's container in the work folder, with a sleep in its sandbox, as a step's
  /// command would be.
  func sandboxedSleep(tag: String) throws -> Process {
    let container = try Container(
      folder: folders.work.appending(path: "containment/1", directoryHint: .isDirectory))
    // In the sandbox's folder, so its profile lets it run.
    let helper = root.appending(path: "helper")
    if !FileManager.default.fileExists(atPath: helper.path(percentEncoded: false)) {
      try FileManager.default.copyItem(at: try testHelper(), to: helper)
    }
    let profile = container.folder.appending(path: "sandbox.sb")
    try SandboxProfile(readWrite: [root]).text(container: container)
      .write(to: profile, atomically: true, encoding: .utf8)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    process.arguments = [
      "-f", profile.path(percentEncoded: false), helper.path(percentEncoded: false),
      "--tag=\(tag)", "sleep", "60s",
    ]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return process
  }

  /// Waits until the sleep is in its container's sandbox. Its `--tag` alone isn't enough:
  /// `sandbox-exec`'s own arguments hold it before the sandbox is applied, and a watcher
  /// that looks then finds nothing to stop.
  func waitUntilInItsSandbox() async throws {
    let folder = folders.work.appending(path: "containment/1", directoryHint: .isDirectory)
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(10)
    func inside() -> Bool { !(Container(existing: folder)?.members().isEmpty ?? true) }
    while !inside() && clock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    try #require(inside())
  }

  /// A pipe that holds `text` and then ends, as wrappa leaves it.
  func pipe(saying text: String) -> Int32 {
    var ends: [Int32] = [0, 0]
    _ = Darwin.pipe(&ends)
    _ = text.withCString { write(ends[1], $0, strlen($0)) }
    close(ends[1])
    return ends[0]
  }

  @Test func itFindsTheBuildsContainersAndOnlyWhole() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let step = try Container(
      folder: folders.work.appending(path: "containment/3", directoryHint: .isDirectory))
    let started = try Container(
      folder: folders.session.appending(
        path: "processes/4/containment", directoryHint: .isDirectory))
    let partial = folders.work.appending(path: "containment/5", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
    FileManager.default.createFile(
      atPath: partial.appending(path: "marker").path(percentEncoded: false), contents: nil)
    #expect(
      BuildWatch.containers(of: folders).map(\.folder.path)
        == [step.folder.path, started.folder.path])
  }

  @Test(.timeLimit(.minutes(1)))
  func wrappaEndingStopsWhatsInTheBuildsContainers() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let tag = "watch-ended-\(UUID().uuidString.prefix(8))"
    defer { killTagged(tag) }
    let sleep = try sandboxedSleep(tag: tag)
    try await waitUntilInItsSandbox()

    let input = pipe(saying: "")
    defer { close(input) }
    await Container.$grace.withValue(2) { await BuildWatch.watch(folders, input: input) }
    #expect(await awaitTermination(sleep, timeout: .seconds(10)) == .signal(SIGTERM))
  }

  @Test(.timeLimit(.minutes(1)))
  func aBuildThatEndedByItselfIsLeftAlone() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let tag = "watch-done-\(UUID().uuidString.prefix(8))"
    defer { killTagged(tag) }
    let sleep = try sandboxedSleep(tag: tag)
    try await waitUntilInItsSandbox()
    let input = pipe(saying: "done\n")
    defer { close(input) }
    await BuildWatch.watch(folders, input: input)
    #expect(sleep.isRunning)
  }
}
