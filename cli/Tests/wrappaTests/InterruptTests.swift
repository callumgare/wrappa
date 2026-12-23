import Foundation
import Testing

@testable import WrappaCLI

/// The sleeps, other than in this process, with the argument `tag`, read in-process from
/// the kernel: no `pgrep` is run, so it's quick enough for a `defer`, and the argument is
/// matched whole (the shell that started the sleep has it only inside its command).
func sleeps(tagged tag: String) -> [pid_t] {
  let count = proc_listallpids(nil, 0)
  guard count > 0 else { return [] }
  // Room for processes started since it was counted.
  var pids = [pid_t](repeating: 0, count: Int(count) + 64)
  let found = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
  guard found > 0 else { return [] }
  return pids.prefix(Int(found)).filter { pid in
    pid > 0 && pid != getpid() && (arguments(of: pid)?.contains(tag) ?? false)
  }
}

/// A process's arguments, its program's name first, or nil when they can't be read (it's
/// gone, or another user's).
private func arguments(of pid: pid_t) -> [String]? {
  var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
  var size = 0
  guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
    return nil
  }
  var buffer = [UInt8](repeating: 0, count: size)
  guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
  // argc, the executable's path, NULs padding it, then argc NUL-ended arguments.
  let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
  var index = MemoryLayout<Int32>.size
  while index < size && buffer[index] != 0 { index += 1 }
  while index < size && buffer[index] == 0 { index += 1 }
  var result: [String] = []
  while result.count < argc && index < size {
    let end = buffer[index..<size].firstIndex(of: 0) ?? size
    result.append(String(decoding: buffer[index..<end], as: UTF8.self))
    index = end + 1
  }
  return result
}

/// Waits for `condition`, for at most `timeout`, sleeping between looks; whether it held.
private func eventually(within timeout: Duration, _ condition: () -> Bool) async -> Bool {
  let clock = ContinuousClock()
  let started = clock.now
  while clock.now - started < timeout {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(50))
  }
  return condition()
}

/// A signal during `wrappa build` cancels the build, which stops what it started, rather
/// than killing the CLI and leaving its processes running.
/// @see docs/cli/build.md § "Stopping a build"
@Suite struct InterruptTests {
  @Test(arguments: [(SIGINT, Int32(130)), (SIGTERM, Int32(143))])
  func aSignalCancelsTheBuildAndStopsItsProcesses(signal: Int32, code: Int32) async throws {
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

    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let outputFile = folder.appending(path: "out")
    let errorFile = folder.appending(path: "err")
    FileManager.default.createFile(atPath: outputFile.path(percentEncoded: false), contents: nil)
    FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil)

    let build = Process()
    build.executableURL = try wrappaBinary()
    build.arguments = [
      "build", "app.wap", "--cache", "off", "--out",
      folder.appending(path: "Interrupted.app").path(), "--reporter", "json",
    ]
    build.currentDirectoryURL = folder
    build.environment = testEnvironment(root: folder.appending(path: "root"))
    build.standardOutput = try FileHandle(forWritingTo: outputFile)
    build.standardError = try FileHandle(forWritingTo: errorFile)
    build.standardInput = FileHandle.nullDevice
    try build.run()
    defer {
      // Whatever happened, nothing is left running.
      if build.isRunning { kill(build.processIdentifier, SIGKILL) }
      for pid in sleeps(tagged: tag) { kill(pid, SIGKILL) }
    }

    // The RUN has started its process.
    let started = await eventually(within: .seconds(120)) { !sleeps(tagged: tag).isEmpty }
    try #require(started, "the RUN's process never started")

    kill(build.processIdentifier, signal)
    let status = await waitForExit(build, timeout: .seconds(60))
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
    #expect(sleeps(tagged: tag).isEmpty)
    #expect(
      !FileManager.default.fileExists(atPath: folder.appending(path: "Interrupted.app").path()))
  }

  /// Ctrl-C with a table: the running step `cancelled`, the footer `Cancelled after`, and
  /// nothing after it. `pretty` is written to a file here, as it is when asked for off a
  /// terminal, its escapes taken out.
  /// @see docs/cli/build.md § "Stopping a build" - the table ends with the running step's row cancelled, then the footer, and nothing after it
  @Test(arguments: ["plain", "pretty"])
  func ctrlCEndsTheTableCancelledAndNothingFollowsItsFooter(reporter: String) async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-interrupt-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    let tag = "86400.\(UInt32.random(in: 100_000_000...999_999_999))"
    defer { for pid in sleeps(tagged: tag) { kill(pid, SIGKILL) } }
    try """
    APP --default-id=com.example.interrupted --name=Interrupted
    RUN /bin/sleep \(tag) & echo started; wait
    LAUNCH /bin/echo

    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let ran = try await runWrappa(
      [
        "build", "app.wap", "--cache", "off", "--out",
        folder.appending(path: "Interrupted.app").path(percentEncoded: false), "--reporter",
        reporter,
      ], in: folder, root: folder.appending(path: "root", directoryHint: .isDirectory),
      interruptWhen: { _ in !sleeps(tagged: tag).isEmpty })
    #expect(ran.status == 130, "\(ran.errorOutput)")
    let text = LiveRegion.withoutEscapes(ran.errorOutput)
    let lines = text.split(separator: "\n").map(String.init)
    // The step's row `cancelled` (plain's cap, as its first row is written already), capped
    // `Cancelled`.
    #expect(lines.contains { $0.hasPrefix("cancelled │") }, "\(lines)")
    #expect(lines.contains { $0.hasSuffix("│    ╰─ Cancelled") }, "\(lines)")
    let footer = try #require(lines.last)
    #expect(footer.hasPrefix("──────────┴─ Cancelled after "), "\(lines)")
    // Nothing after the footer.
    #expect(text.hasSuffix(footer + "\n"), "\(text)")
    #expect(!text.contains("error:"), "\(text)")
    #expect(sleeps(tagged: tag).isEmpty)
  }
}

/// The processes, other than this one, with an argument that contains `text`.
private func processes(withArgumentContaining text: String) -> [pid_t] {
  let count = proc_listallpids(nil, 0)
  guard count > 0 else { return [] }
  var pids = [pid_t](repeating: 0, count: Int(count) + 64)
  let found = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
  guard found > 0 else { return [] }
  return pids.prefix(Int(found)).filter { pid in
    pid > 0 && pid != getpid()
      && (arguments(of: pid)?.contains { $0.contains(text) } ?? false)
  }
}

/// A build whose process ends mid-build without cancelling it (`SIGKILL`, a crash) still
/// has what it started stopped: by its watcher, or, if that's gone too, by the next
/// `Wrappa.init` over the same caches.
/// @see docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"
@Suite struct KilledBuildTests {
  /// A build in `folder` whose `RUN` sleeps with `tag` as its length, started once the
  /// sleep has.
  static func startBuild(in folder: URL, tag: String) async throws -> Process {
    try """
    APP --default-id=com.example.killed --name=Killed
    RUN /bin/sleep \(tag) & echo started; wait
    LAUNCH /bin/echo

    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let build = Process()
    build.executableURL = try wrappaBinary()
    build.arguments = [
      "build", "app.wap", "--cache", "off", "--out",
      folder.appending(path: "Killed.app").path(percentEncoded: false),
    ]
    build.currentDirectoryURL = folder
    build.environment = testEnvironment(root: folder.appending(path: "root"))
    build.standardOutput = FileHandle.nullDevice
    build.standardError = FileHandle.nullDevice
    build.standardInput = FileHandle.nullDevice
    try build.run()
    let started = await eventually(within: .seconds(120)) { !sleeps(tagged: tag).isEmpty }
    try #require(started, "the RUN's process never started")
    return build
  }

  static func folder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-killed-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  static func tag() -> String { "86400.\(UInt32.random(in: 100_000_000...999_999_999))" }

  @Test func itsWatcherStopsWhatAKilledBuildStarted() async throws {
    let folder = try Self.folder()
    defer { removeFolder(folder) }
    let tag = Self.tag()
    let build = try await Self.startBuild(in: folder, tag: tag)
    defer { for pid in sleeps(tagged: tag) { kill(pid, SIGKILL) } }

    kill(build.processIdentifier, SIGKILL)
    _ = await waitForExit(build, timeout: .seconds(10))
    // SIGTERM ends a sleep at once; the grace is ten seconds more.
    #expect(await eventually(within: .seconds(60)) { sleeps(tagged: tag).isEmpty })
    // The watcher exits once it has.
    let root = folder.appending(path: "root").path(percentEncoded: false)
    #expect(
      await eventually(within: .seconds(30)) {
        processes(withArgumentContaining: root).filter {
          arguments(of: $0)?.contains("--watch-build") ?? false
        }.isEmpty
      })
  }

  @Test func theNextBuildStopsWhatAKilledWatcherLeft() async throws {
    let folder = try Self.folder()
    defer { removeFolder(folder) }
    let tag = Self.tag()
    let build = try await Self.startBuild(in: folder, tag: tag)
    defer { for pid in sleeps(tagged: tag) { kill(pid, SIGKILL) } }
    let root = folder.appending(path: "root").path(percentEncoded: false)
    let watchers = processes(withArgumentContaining: root).filter {
      arguments(of: $0)?.contains("--watch-build") ?? false
    }
    try #require(watchers.count == 1, "\(watchers)")

    // The watcher first, so it never sees the build end.
    for pid in watchers { kill(pid, SIGKILL) }
    kill(build.processIdentifier, SIGKILL)
    _ = await waitForExit(build, timeout: .seconds(10))
    try await Task.sleep(for: .seconds(1))
    #expect(!sleeps(tagged: tag).isEmpty, "nothing was left for the next build to stop")
    // A build's lock is taken as abandoned only once it's a few seconds old.
    try await Task.sleep(for: .seconds(6))

    let next = Process()
    next.executableURL = try wrappaBinary()
    next.arguments = [
      "build", "next.wap", "--cache", "off", "--out",
      folder.appending(path: "Next.app").path(percentEncoded: false),
    ]
    try "APP --default-id=com.example.next\nLAUNCH /bin/echo\n".write(
      to: folder.appending(path: "next.wap"), atomically: true, encoding: .utf8)
    next.currentDirectoryURL = folder
    next.environment = testEnvironment(root: folder.appending(path: "root"))
    next.standardOutput = FileHandle.nullDevice
    next.standardError = FileHandle.nullDevice
    next.standardInput = FileHandle.nullDevice
    try next.run()
    _ = await waitForExit(next, timeout: .seconds(120))
    #expect(await eventually(within: .seconds(30)) { sleeps(tagged: tag).isEmpty })
  }
}
