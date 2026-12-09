import Foundation

/// What a finished program printed and returned.
public struct ProgramResult: Sendable {
  public var status: Int32
  public var output: String
  public var errorOutput: String
}

/// Runs a program to its end, reading its output.
///
/// For tests only: it may run developer tools (`otool`, `swift`), which wrappa itself
/// never may (docs/goals-and-principles.md).
public func runProgram(
  _ executable: String, _ arguments: [String], currentDirectory: URL? = nil,
  environment: [String: String]? = nil
) throws -> ProgramResult {
  // Output goes to files rather than pipes, so a full pipe can never block the program.
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-run-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let outputFile = folder.appending(path: "out")
  let errorFile = folder.appending(path: "err")
  FileManager.default.createFile(atPath: outputFile.path(percentEncoded: false), contents: nil)
  FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil)
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  if let currentDirectory {
    process.currentDirectoryURL = currentDirectory
  }
  if let environment {
    process.environment = environment
  }
  process.standardOutput = try FileHandle(forWritingTo: outputFile)
  process.standardError = try FileHandle(forWritingTo: errorFile)
  process.standardInput = FileHandle.nullDevice
  try process.run()
  guard let status = waitForExit(process, timeout: .seconds(600)) else {
    kill(process.processIdentifier, SIGKILL)
    _ = waitForExit(process, timeout: .seconds(10))
    throw ProgramFailed(
      program: executable, status: -1, errorOutput: "still running after 10 minutes, killed")
  }
  return ProgramResult(
    status: status,
    output: String(decoding: try Data(contentsOf: outputFile), as: UTF8.self),
    errorOutput: String(decoding: try Data(contentsOf: errorFile), as: UTF8.self))
}

/// Waits for a started process to end, for at most `timeout`. Tests use this rather than
/// `Process.waitUntilExit()`, which has blocked for ever in an async test after its
/// process was killed and reaped, where no time limit could end it; this one fails the
/// test instead.
///
/// - Returns: its termination status (its exit code, or the signal that ended it), `-1`
///   when it ended without Foundation seeing its status, or nil when it's still running
///   at the deadline.
public func waitForExit(_ process: Process, timeout: Duration = .seconds(60)) -> Int32? {
  let clock = ContinuousClock()
  let deadline = clock.now + timeout
  let pid = process.processIdentifier
  let started = clock.now
  while clock.now < deadline {
    if !process.isRunning { return process.terminationStatus }
    // Foundation learns of an exit from a dispatch source. If it hasn't after a second,
    // the kernel is asked: an exit Foundation missed is reaped here, and one it reaped
    // without saying so is gone (ECHILD).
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
    usleep(5_000)
  }
  return nil
}

/// The libraries a binary links, as `otool -L` lists them, for checking that a binary
/// wrappa puts in an app links only macOS's own (`/System`, `/usr/lib`).
public func linkedLibraries(of binary: URL) throws -> [String] {
  let result = try runProgram("/usr/bin/otool", ["-L", binary.path(percentEncoded: false)])
  guard result.status == 0 else {
    throw ProgramFailed(program: "otool", status: result.status, errorOutput: result.errorOutput)
  }
  // A universal binary lists each architecture's libraries under a line naming it.
  var libraries: [String] = []
  for line in result.output.split(separator: "\n") where line.hasPrefix("\t") {
    let path =
      line.trimmingCharacters(in: .whitespaces)
      .components(separatedBy: " (compatibility").first ?? ""
    if !path.isEmpty && !libraries.contains(path) {
      libraries.append(path)
    }
  }
  return libraries
}

/// A program that exited unsuccessfully.
public struct ProgramFailed: Error, CustomStringConvertible {
  public var program: String
  public var status: Int32
  public var errorOutput: String

  public var description: String { "\(program) exited \(status): \(errorOutput)" }
}

/// The test helper `swift test` built beside the test bundles: the long-running processes
/// process tests start (Tests/Fixtures/README.md - `wrappa-test-helper`).
public func testHelper() throws -> URL {
  var info = Dl_info()
  guard dladdr(#dsohandle, &info) != 0, let path = info.dli_fname else {
    throw ProgramFailed(program: "wrappa-test-helper", status: -1, errorOutput: "no test binary")
  }
  var folder = URL(fileURLWithPath: String(cString: path)).deletingLastPathComponent()
  for _ in 0..<5 {
    let helper = folder.appending(path: "wrappa-test-helper")
    if FileManager.default.isExecutableFile(atPath: helper.path(percentEncoded: false)) {
      return helper
    }
    folder.deleteLastPathComponent()
  }
  throw ProgramFailed(
    program: "wrappa-test-helper", status: -1, errorOutput: "not built beside the tests")
}

/// The processes whose arguments hold `--tag=<tag>`, as the test helper is given: what a
/// test checks it left nothing of. Any found are killed, so no test leaves one running.
public func killTagged(_ tag: String) throws -> [String] {
  let found = try runProgram("/usr/bin/pgrep", ["-f", "--", "--tag=\(tag)"])
  let pids = found.output.split(separator: "\n").map(String.init)
  for pid in pids { _ = try? runProgram("/bin/kill", ["-9", pid]) }
  return pids
}

/// A tool whose libraries are reached as Homebrew's are: `bin/tool` loads `liba` through
/// a link (`opt/a` → `Cellar/a/1`), and `liba` loads `@rpath/libb.dylib`, found only in
/// the tool's own rpath. Run, the tool exits 42. Compiled with `xcrun clang`, a developer
/// tool tests may use.
public enum LinkedLibraries {
  public static func make(in root: URL) throws {
    let made = try runProgram(
      "/bin/sh",
      [
        "-c",
        """
        set -e
        mkdir -p Cellar/a/1/lib Cellar/b/1/lib opt bin
        ln -s ../Cellar/a/1 opt/a
        printf 'int b(void){return 40;}' > b.c
        printf 'int b(void); int a(void){return b()+2;}' > a.c
        printf 'int a(void); int main(void){return a();}' > m.c
        xcrun clang -dynamiclib -install_name @rpath/libb.dylib -o Cellar/b/1/lib/libb.dylib b.c
        xcrun clang -dynamiclib -install_name "$PWD/opt/a/lib/liba.dylib" \
          -o Cellar/a/1/lib/liba.dylib a.c -LCellar/b/1/lib -lb
        xcrun clang -o bin/tool m.c -Lopt/a/lib -la -Wl,-rpath,"$PWD/Cellar/b/1/lib"
        rm a.c b.c m.c
        """,
      ], currentDirectory: root)
    guard made.status == 0 else {
      throw ProgramFailed(program: "clang", status: made.status, errorOutput: made.errorOutput)
    }
  }
}
