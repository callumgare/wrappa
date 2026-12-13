import Foundation
import Testing

/// The pids of the processes whose command line holds `pattern`, by `pgrep -f`.
private func processes(matching pattern: String) throws -> [Int32] {
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-pgrep-\(UUID().uuidString)")
  FileManager.default.createFile(atPath: folder.path(percentEncoded: false), contents: nil)
  defer { try? FileManager.default.removeItem(at: folder) }
  let pgrep = Process()
  pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
  pgrep.arguments = ["-f", pattern]
  pgrep.standardOutput = try FileHandle(forWritingTo: folder)
  pgrep.standardError = FileHandle.nullDevice
  try pgrep.run()
  guard waitForExit(pgrep, timeout: .seconds(30)) != nil else {
    kill(pgrep.processIdentifier, SIGKILL)
    throw StillRunning(program: "pgrep -f \(pattern)")
  }
  return String(decoding: try Data(contentsOf: folder), as: UTF8.self)
    .split(separator: "\n").compactMap { Int32($0) }
}

/// Waits for `condition`, for at most `timeout`; whether it held.
private func eventually(within timeout: Duration, _ condition: () throws -> Bool) rethrows -> Bool {
  let clock = ContinuousClock()
  let started = clock.now
  while clock.now - started < timeout {
    if try condition() { return true }
    usleep(50_000)
  }
  return try condition()
}

/// A signal during `wrappa build` cancels the build, which stops what it started, rather
/// than killing the CLI and leaving its processes running.
/// @see docs/cli.md § "Stopping a build"
@Suite struct InterruptTests {
  @Test(arguments: [(SIGINT, Int32(130)), (SIGTERM, Int32(143))])
  func aSignalCancelsTheBuildAndStopsItsProcesses(signal: Int32, code: Int32) throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-interrupt-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    // The sleep's length is its tag: no other process has it on its command line.
    let tag = "86400.\(UInt32.random(in: 100_000_000...999_999_999))"
    try """
    APP --default-id=com.example.interrupted --name=Interrupted
    RUN /bin/sleep \(tag) & echo started; wait
    LAUNCH /bin/echo

    """.write(to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
    let outputFile = folder.appending(path: "out")
    let errorFile = folder.appending(path: "err")
    FileManager.default.createFile(atPath: outputFile.path(percentEncoded: false), contents: nil)
    FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil)

    let build = Process()
    build.executableURL = try wrappaBinary()
    build.arguments = [
      "build", "Wrappfile", "--cache", "off", "--out",
      folder.appending(path: "Interrupted.app").path(), "--progress", "json",
    ]
    build.currentDirectoryURL = folder
    build.environment = testEnvironment(root: folder.appending(path: "root"))
    build.standardOutput = try FileHandle(forWritingTo: outputFile)
    build.standardError = try FileHandle(forWritingTo: errorFile)
    build.standardInput = FileHandle.nullDevice
    try build.run()
    defer {
      // Whatever happened, nothing is left running.
      if build.isRunning {
        kill(build.processIdentifier, SIGKILL)
        _ = waitForExit(build, timeout: .seconds(10))
      }
      for pid in (try? processes(matching: "sleep \(tag)")) ?? [] { kill(pid, SIGKILL) }
    }

    // The RUN has started its process.
    let started = try eventually(within: .seconds(120)) {
      !(try processes(matching: "sleep \(tag)")).isEmpty
    }
    try #require(started, "the RUN's process never started")

    kill(build.processIdentifier, signal)
    let status = waitForExit(build, timeout: .seconds(60))
    let errorOutput = String(decoding: try Data(contentsOf: errorFile), as: UTF8.self)
    #expect(status == code, "\(errorOutput)")
    // The events, on stderr, then the error after them.
    #expect(errorOutput.hasSuffix("\nerror: cancelled\n"), "\(errorOutput)")
    #expect(try Data(contentsOf: outputFile).isEmpty)
    let events =
      errorOutput
      .split(separator: "\n").compactMap { line in
        try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
      }
    let last = events.last
    #expect(last?["kind"] as? String == "build-finished")
    #expect(last?["outcome"] as? String == "cancelled")
    // The build stopped its process before the CLI exited.
    #expect(try processes(matching: "sleep \(tag)").isEmpty)
    #expect(
      !FileManager.default.fileExists(atPath: folder.appending(path: "Interrupted.app").path()))
  }
}
