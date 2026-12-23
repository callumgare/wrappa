import Foundation
import Testing

/// Marks this test bundle, so the built `wrappa` beside it can be found.
private final class BundleMarker {}

/// The built `wrappa`, in the same products folder as this test bundle, wherever the
/// build put them.
func wrappaBinary() throws -> URL {
  let binary = Bundle(for: BundleMarker.self).bundleURL
    .deletingLastPathComponent().appending(path: "wrappa")
  try #require(FileManager.default.isExecutableFile(atPath: binary.path(percentEncoded: false)))
  return binary
}

struct Ran {
  var status: Int32
  var output: String
  var errorOutput: String
}

private func wrappa(_ arguments: String...) async throws -> Ran {
  try await wrappa(arguments)
}

private func wrappa(_ arguments: [String]) async throws -> Ran {
  try await runWrappa(arguments, in: nil)
}

/// The environment the built `wrappa` runs in: this process's, with `WRAPPA_TEST_ROOT`
/// set, so everything it keeps of the account's and the Mac's (caches, stores, downloads,
/// temporary files) is under `root`, never the real ones. Only a debug `wrappa` reads it,
/// so the tests refuse to build in release, where they'd reach the real ones. Its locale is
/// UTF-8 whatever this process's is, as the build's table is drawn in ASCII without one.
func testEnvironment(root: URL) -> [String: String] {
  #if !DEBUG
    #error("The CLI's tests run a debug wrappa: a release one ignores WRAPPA_TEST_ROOT")
  #endif
  var environment = ProcessInfo.processInfo.environment
  environment["WRAPPA_TEST_ROOT"] = root.path(percentEncoded: false)
  environment["LC_ALL"] = nil
  environment["LC_CTYPE"] = nil
  environment["LANG"] = "en_US.UTF-8"
  return environment
}

/// Removes a folder a test made, its read-only folders included (a build's tree may leave
/// some).
func removeFolder(_ folder: URL) {
  if let enumerator = FileManager.default.enumerator(atPath: folder.path(percentEncoded: false)) {
    for case let path as String in enumerator {
      chmod(folder.appending(path: path).path(percentEncoded: false), 0o755)
    }
  }
  try? FileManager.default.removeItem(at: folder)
}

/// Runs the built `wrappa` in a folder, its output read from files, with everything it
/// keeps under `root`: a folder of the caller's, or one of its own, removed after; under
/// `sandbox`, a `sandbox-exec` profile, when it's given; sent `SIGINT` once its stderr so far
/// meets `interruptWhen`, when that's given.
func runWrappa(
  _ arguments: [String], in workingFolder: URL?, root: URL? = nil, sandbox: String? = nil,
  environment: [String: String] = [:], interruptWhen: (@Sendable (String) -> Bool)? = nil
) async throws -> Ran {
  // Output goes to files rather than pipes, so a full pipe can never block the program.
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-cli-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { removeFolder(folder) }
  let outputFile = folder.appending(path: "out")
  let errorFile = folder.appending(path: "err")
  FileManager.default.createFile(atPath: outputFile.path(percentEncoded: false), contents: nil)
  FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil)
  let process = Process()
  process.executableURL = try wrappaBinary()
  if let sandbox {
    process.arguments = ["-p", sandbox, try wrappaBinary().path(percentEncoded: false)]
    process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
  }
  process.arguments = (process.arguments ?? []) + arguments
  process.environment = testEnvironment(root: root ?? folder.appending(path: "root"))
    .merging(environment) { _, given in given }
  if let workingFolder { process.currentDirectoryURL = workingFolder }
  process.standardOutput = try FileHandle(forWritingTo: outputFile)
  process.standardError = try FileHandle(forWritingTo: errorFile)
  process.standardInput = FileHandle.nullDevice
  try process.run()
  if let interruptWhen {
    let clock = ContinuousClock()
    let started = clock.now
    while process.isRunning, clock.now - started < .seconds(600) {
      let sofar = String(decoding: (try? Data(contentsOf: errorFile)) ?? Data(), as: UTF8.self)
      if interruptWhen(sofar) {
        kill(process.processIdentifier, SIGINT)
        break
      }
      try await Task.sleep(for: .milliseconds(50))
    }
  }
  guard let status = await waitForExit(process, timeout: .seconds(600)) else {
    kill(process.processIdentifier, SIGKILL)
    _ = await waitForExit(process, timeout: .seconds(10))
    throw StillRunning(program: "wrappa \(arguments.joined(separator: " "))")
  }
  return Ran(
    status: status,
    output: String(decoding: try Data(contentsOf: outputFile), as: UTF8.self),
    errorOutput: String(decoding: try Data(contentsOf: errorFile), as: UTF8.self))
}

/// A program a test ran that didn't end in time, killed.
struct StillRunning: Error, CustomStringConvertible {
  var program: String
  var description: String { "\(program) was still running at its deadline, so it was killed" }
}

/// Waits for a started process to end, for at most `timeout`, rather than with
/// `Process.waitUntilExit()`, which has blocked for ever in a test after its process was
/// reaped, and holds one of the cooperative pool's few threads while it waits: this one
/// sleeps between looks, leaving the thread to other tests. Returns its termination status (`-1` when it ended without Foundation seeing
/// it), or nil when it's still running at the deadline.
func waitForExit(_ process: Process, timeout: Duration) async -> Int32? {
  let clock = ContinuousClock()
  let started = clock.now
  let pid = process.processIdentifier
  while clock.now - started < timeout {
    if !process.isRunning { return process.terminationStatus }
    if clock.now - started > .seconds(1) {
      var status: Int32 = 0
      let reaped = waitpid(pid, &status, WNOHANG)
      if reaped == pid {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : signal
      }
      if reaped == -1 && errno == ECHILD && kill(pid, 0) != 0 {
        return process.isRunning ? -1 : process.terminationStatus
      }
    }
    try? await Task.sleep(for: .milliseconds(5))
  }
  return nil
}

/// The command lines every command refuses, and what they all share.
@Suite struct CommandTests {
  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 2 when the command line is wrong.
  @Test(arguments: [
    ["frobnicate"], ["clean", "everything"], ["store", "list", "--bogus"], ["lint", "--bogus"],
    ["lint"], ["plan", "app.wap", "--format", "yaml"], ["build", "app.wap"], ["store"],
    ["clean"], ["module"], ["plan", "app.wap", "--input", "t=a", "--input", "t=b"],
    ["lint", "app.wap", "--input", "novalue"],
    ["build", "app.wap", "--out", "Drift.app", "--lock-wait", "soon"],
    ["build", "app.wap", "--out", "Drift.app", "--cache", "some"],
  ])
  func aWrongCommandLineExits2(arguments: [String]) async throws {
    let ran = try await wrappa(arguments)
    #expect(ran.status == 2)
    #expect(ran.errorOutput.hasPrefix("error: "))
  }

  /// `wrappa store`'s command lines that are wrong, which exit 2 before any store is read,
  /// so none of these reach the real home folder.
  /// @see docs/cli/store.md § "wrappa store" - whose is required: --app <id>, --all-apps or --shared
  /// @see docs/cli.md § "The `wrappa` CLI" - exit code 2 when the command line is wrong
  @Test(arguments: [
    ["store", "list", "--format", "yaml"],
    ["store", "remove", "com.example.saves"],
    ["store", "remove", "com.example.saves", "--shared", "--all-apps"],
    ["store", "remove", "com.example.saves", "--app", "com.example.drift", "--shared"],
    ["store", "remove", "com.example.saves", "--app", "com.example.drift", "--all-apps"],
    ["store", "remove", "com.example.saves", "--shared", "--retention", "session"],
    ["store", "remove", "--shared"],
    // A key that breaks the rules is a value that doesn't parse.
    ["store", "remove", "com/example", "--shared"],
    ["store", "remove", ".hidden", "--shared"],
  ])
  func aWrongStoreCommandLineExits2(arguments: [String]) async throws {
    let ran = try await wrappa(arguments)
    #expect(ran.status == 2, "\(ran.errorOutput)")
    #expect(ran.errorOutput.hasPrefix("error: "))
  }

  @Test(arguments: [["--help"], ["lint", "--help"], ["module", "--help"]])
  func helpSucceeds(arguments: [String]) async throws {
    #expect(try await wrappa(arguments).status == 0)
  }
}
