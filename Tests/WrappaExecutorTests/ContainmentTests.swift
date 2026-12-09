import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaExecutor

/// A `RUN`'s processes are its own: what its command leaves is found, through its
/// sandbox, and stopped.
/// @see docs/wrappfile/processes-and-mounts.md § "A `RUN`'s processes"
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

  @Test(.timeLimit(.minutes(1)))
  func aChildThatEndsInTheGraceIsLeftToEnd() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let started = Date()
    let status = try await run("(sleep 1; echo late > late.txt) &")
    #expect(status == 0)
    #expect(Date().timeIntervalSince(started) < Container.grace)
    #expect(FileManager.default.fileExists(atPath: tree.appending(path: "late.txt").path))
  }

  /// docs/wrappfile/processes-and-mounts.md § "Ending a process early" - `--timeout`.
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
