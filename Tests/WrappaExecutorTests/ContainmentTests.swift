import Foundation
import Testing
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaExecutor

/// A `RUN`'s processes are its own: what its command leaves is found, through its
/// sandbox, and stopped.
/// @see docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"
@Suite(.serialized) struct ContainmentTests {
  let root: URL
  let tree: URL
  let temporary: URL

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-contain-\(UUID().uuidString)", directoryHint: .isDirectory)
    tree = root.appending(path: "App.app/Contents", directoryHint: .isDirectory)
    temporary = root.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    let helper = try testHelper()
    try FileManager.default.copyItem(at: helper, to: tree.appending(path: "helper"))
  }

  func run(_ command: String, timeout: Double? = nil) async throws -> Int32 {
    try await ProgramRunner.run(
      "/bin/sh", arguments: ["-c", command],
      environment: ["PATH": "/usr/bin:/bin", "HOME": temporary.path, "TMPDIR": temporary.path],
      workingDirectory: tree,
      sandbox: SandboxProfile(readWrite: [tree.deletingLastPathComponent(), temporary]),
      containment: root.appending(path: "containment-\(UUID().uuidString)"), timeout: timeout
    ) { _, _ in }
  }

  @Test(.timeLimit(.minutes(1)))
  func aDaemonThatLeftItsSessionIsFoundAndStopped() async throws {
    let tag = "containment-daemon-\(UUID().uuidString)"
    defer {
      _ = try? killTagged(tag)
      try? FileManager.default.removeItem(at: root)
    }
    let started = Date()
    let status = try await run("./helper --tag=\(tag) daemonize sleep 60s")
    #expect(status == 0)
    // It was waited for (the grace), then stopped.
    #expect(Date().timeIntervalSince(started) >= Container.grace - 1)
    #expect(try killTagged(tag).isEmpty)
  }

  /// Cancelling while what a command left is given its grace stops it at once.
  @Test(.timeLimit(.minutes(1)))
  func cancellingDuringTheGraceStopsWhatsLeftAtOnce() async throws {
    let tag = "containment-cancel-\(UUID().uuidString)"
    defer {
      _ = try? killTagged(tag)
      try? FileManager.default.removeItem(at: root)
    }
    let ready = tree.appending(path: "daemon.ready")
    let running = Task {
      try await run("./helper --tag=\(tag) --ready=daemon.ready daemonize sleep 60s")
    }
    // The daemon is on its own (the command exits as it leaves), so it's being given its
    // grace, or is about to be.
    try await waitForFile(ready)
    let cancelled = Date()
    running.cancel()
    _ = await running.result
    #expect(Date().timeIntervalSince(cancelled) < 5)
    #expect(try killTagged(tag).isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func aChildThatEndsInTheGraceIsLeftToEnd() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let started = Date()
    let status = try await run("(sleep 1; echo late > late.txt) &")
    #expect(status == 0)
    #expect(Date().timeIntervalSince(started) < Container.grace)
    #expect(FileManager.default.fileExists(atPath: tree.appending(path: "late.txt").path))
  }

  /// docs/wrapp/processes-and-mounts.md § "Ending a process early" - `--timeout`.
  @Test(.timeLimit(.minutes(1)))
  func aTimeoutEndsTheCommandAndFails() async throws {
    let tag = "containment-timeout-\(UUID().uuidString)"
    defer {
      _ = try? killTagged(tag)
      try? FileManager.default.removeItem(at: root)
    }
    await #expect(throws: TimedOut.self) {
      _ = try await run("./helper --tag=\(tag) sleep 60s", timeout: 0.5)
    }
    #expect(try killTagged(tag).isEmpty)
  }

  /// docs/wrapp/instructions.md § "STOP" - `SIGTERM`, then `SIGKILL` of what's left
  /// ten seconds later: one deadline, not one for the process and another for its sandbox.
  @Test(.timeLimit(.minutes(1)))
  func stopKillsWhatIgnoresSIGTERMAfterOneGrace() async throws {
    let marker = "61.\(Int.random(in: 100_000...999_999))"
    defer {
      _ = try? runProgram("/usr/bin/pkill", ["-9", "-f", "sleep \(marker)"])
      try? FileManager.default.removeItem(at: root)
    }
    let session = BuildSession(
      folder: root.appending(path: "session", directoryHint: .isDirectory),
      searchPath: ProgramResolver.macOSFolders, onProcessOutput: { _, _, _ in })
    let context = BuildStepContext(
      contents: tree, access: Access(), temporary: temporary, session: session,
      place: StepPlace(number: 1, stage: 0, asName: "stubborn")
    ) { _, _ in }
    let ready = tree.appending(path: "stubborn.ready")
    try await context.startProcess(
      "/bin/sh",
      arguments: [
        "-c",
        "trap '' TERM; /bin/sleep \(marker) & touch '\(ready.path(percentEncoded: false))'; "
          + "/bin/sleep \(marker)",
      ],
      environment: ["PATH": "/usr/bin:/bin"])
    // The shell ignores SIGTERM, and its child is running.
    try await waitForFile(ready)
    let started = Date()
    try await context.stopProcess("stubborn")
    let took = Date().timeIntervalSince(started)
    #expect(took >= Container.grace - 1)
    // One grace, not two (one for the process, then another for its sandbox), with room
    // for a loaded Mac to finish the kill.
    #expect(took < Container.grace * 2 - 2)
    let left = try runProgram("/usr/bin/pgrep", ["-f", "sleep \(marker)"])
    #expect(left.output.isEmpty)
  }

  /// Nothing outside the step is taken for its: not wrappa's own process, nor another
  /// process of the person's.
  @Test func nothingOutsideTheSandboxIsAMember() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let container = try Container(folder: root.appending(path: "c"))
    defer { container.remove() }
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["30"]
    try sleeper.run()
    defer { sleeper.terminate() }
    #expect(container.members().isEmpty)
  }

  /// Nor once its marker is gone, as when the step ends while a late `SIGKILL` looks for
  /// what's left: a missing marker reads as denied to every process, and the control
  /// beside it as allowed, so an unchecked match would be every process on the Mac.
  @Test func nothingIsAMemberOnceTheMarkerIsGone() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let container = try Container(folder: root.appending(path: "c"))
    defer { container.remove() }
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["30"]
    try sleeper.run()
    defer { sleeper.terminate() }
    try FileManager.default.removeItem(at: container.marker)
    #expect(container.member(sleeper.processIdentifier) == nil)
    #expect(container.member(getppid()) == nil)
  }

  @Test func theMarkerIsDeniedLastAndTheControlAllowed() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let container = try Container(folder: root.appending(path: "c"))
    defer { container.remove() }
    let text = SandboxProfile(readWrite: [URL(fileURLWithPath: "/")]).text(container: container)
    let lines = text.split(separator: "\n")
    #expect(lines.last?.hasPrefix("(deny file-read* (literal") == true)
    #expect(lines.last?.contains("/marker") == true)
    #expect(text.contains("control\"))"))
  }
}

/// Waits for a file a process makes once it's ready; the deadline is only a backstop.
private func waitForFile(_ file: URL, within seconds: Double = 60) async throws {
  let deadline = Date().addingTimeInterval(seconds)
  while !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
    try #require(Date() < deadline, "\(file.lastPathComponent) never appeared")
    try await Task.sleep(for: .milliseconds(20))
  }
}
