import Darwin
import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExecutor

/// A process's state as the kernel has it (`SSTOP` while it's held).
private func state(of pid: pid_t) -> UInt32? {
  var info = proc_bsdinfo()
  let size = Int32(MemoryLayout<proc_bsdinfo>.size)
  guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
  return info.pbi_status
}

@Suite struct SpawnedProcessTests {
  /// What's armed with a step's process is armed before it runs, so a watcher misses
  /// nothing it writes: it's started held, and runs once resumed.
  /// @see docs/wrapp/variables-and-signals.md § "When a signal listens" - a LOG armed with a
  /// process reads its output from its first line, as it's armed as the process starts
  @Test(.timeLimit(.minutes(1)))
  func oneSpawnedSuspendedRunsNothingUntilResumed() async throws {
    let folder =
      testTemporaryDirectory
      .appending(path: "wrappa-suspended-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let written = folder.appending(path: "written")
    let process = try SpawnedProcess.spawn(
      "/bin/sh", arguments: ["-c", "echo ran > written"], environment: [:],
      workingDirectory: folder, suspended: true
    ) { _, _ in }
    defer { process.signalGroup(SIGKILL) }
    #expect(state(of: process.pid) == UInt32(SSTOP))
    #expect(process.exitStatus == nil)
    #expect(!FileManager.default.fileExists(atPath: written.path(percentEncoded: false)))
    process.resume()
    #expect(await process.exit() == 0)
    #expect(FileManager.default.fileExists(atPath: written.path(percentEncoded: false)))
  }

  /// A held process is ended without being resumed, as a cancelled step's is.
  @Test(.timeLimit(.minutes(1)))
  func oneSpawnedSuspendedEndsAtSIGTERM() async throws {
    let process = try SpawnedProcess.spawn(
      "/bin/sleep", arguments: ["30"], environment: [:],
      workingDirectory: testTemporaryDirectory, suspended: true
    ) { _, _ in }
    process.signalGroup(SIGTERM)
    #expect(await process.exit() == 128 + SIGTERM)
  }
}
