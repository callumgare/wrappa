import Foundation

/// What a finished program printed and returned.
public struct ProgramResult: Sendable {
  public var status: Int32
  public var output: String
  public var errorOutput: String
}

/// Runs a program to its end, reading its output. It waits without holding one of the
/// cooperative pool's threads, which every test, and the builder's own timers, share.
///
/// For tests only: it may run developer tools (`otool`, `swift`), which wrappa itself
/// never may (docs/goals-and-principles.md).
public func runProgram(
  _ executable: String, _ arguments: [String], currentDirectory: URL? = nil,
  environment: [String: String]? = nil
) async throws -> ProgramResult {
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
  guard let status = await waitForExit(process, timeout: .seconds(600)) else {
    kill(process.processIdentifier, SIGKILL)
    _ = await waitForExit(process, timeout: .seconds(10))
    throw ProgramFailed(
      program: executable, status: -1, errorOutput: "still running after 10 minutes, killed")
  }
  return ProgramResult(
    status: status,
    output: String(decoding: try Data(contentsOf: outputFile), as: UTF8.self),
    errorOutput: String(decoding: try Data(contentsOf: errorFile), as: UTF8.self))
}

/// Waits for a started process to end, for at most `timeout`, without holding one of the
/// cooperative pool's threads: a test that blocked one (as `Process.waitUntilExit()`
/// does) starved the other tests running meanwhile, and the builder's own timers, of the
/// few there are. Tests use this rather than `waitUntilExit()`, which has also blocked
/// for ever after its process was killed and reaped, where no time limit could end it;
/// this one fails the test instead.
///
/// - Returns: its termination status (its exit code, or the signal that ended it), `-1`
///   when it ended without Foundation seeing its status, or nil when it's still running
///   at the deadline.
public func waitForExit(_ process: Process, timeout: Duration = .seconds(60)) async -> Int32? {
  await awaitTermination(process, timeout: timeout)?.status
}

/// How a process ended: its exit code, or the signal that ended it.
public enum Termination: Equatable, Sendable {
  case exit(Int32)
  case signal(Int32)

  /// The code, or the signal's number, as ``waitForExit(_:timeout:)`` gives it.
  public var status: Int32 {
    switch self {
    case .exit(let code), .signal(let code): code
    }
  }
}

/// ``waitForExit(_:timeout:)``, saying whether the process exited or a signal ended it. Read
/// this rather than `Process`'s own fields, which say nothing of an exit Foundation
/// missed (read here, below).
public func awaitTermination(_ process: Process, timeout: Duration = .seconds(60)) async
  -> Termination?
{
  let clock = ContinuousClock()
  let deadline = clock.now + timeout
  let started = clock.now
  while clock.now < deadline {
    if let ended = termination(of: process, lookedForSince: started) { return ended }
    try? await Task.sleep(for: .milliseconds(5))
  }
  return nil
}

/// How a process ended, or nil while it's running.
private func termination(of process: Process, lookedForSince started: ContinuousClock.Instant)
  -> Termination?
{
  if !process.isRunning { return foundations(process) }
  // Foundation learns of an exit from a dispatch source. If it hasn't after a second,
  // the kernel is asked: an exit Foundation missed is read here, never reaped
  // (`WNOWAIT`), so its pid isn't freed for another process while Foundation, which owns
  // it, may still signal it; one Foundation reaped without saying so is gone (ECHILD).
  guard ContinuousClock.now - started > .seconds(1) else { return nil }
  let pid = process.processIdentifier
  var info = siginfo_t()
  if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 {
    guard info.si_pid == pid else { return nil }
    return info.si_code == CLD_EXITED ? .exit(info.si_status) : .signal(info.si_status)
  }
  if errno == ECHILD && kill(pid, 0) != 0 {
    return process.isRunning ? .exit(-1) : foundations(process)
  }
  return nil
}

/// How Foundation says a process it reaped ended.
private func foundations(_ process: Process) -> Termination {
  process.terminationReason == .exit
    ? .exit(process.terminationStatus) : .signal(process.terminationStatus)
}

/// The libraries a binary links, as `otool -L` lists them, for checking that a binary
/// wrappa puts in an app links only macOS's own (`/System`, `/usr/lib`).
public func linkedLibraries(of binary: URL) async throws -> [String] {
  let result = try await runProgram("/usr/bin/otool", ["-L", binary.path(percentEncoded: false)])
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

/// Puts a built executable at `target` as a hard link to it, or a copy where a link can't
/// be made (another volume). A program's first run from a new file waits while macOS
/// checks it, a second or more for the launcher, under load far longer; a link is the
/// file already checked, so a test that runs the launcher from an app of its own doesn't
/// pay for that check each time. Only for a file nothing changes in place: a write to the
/// link is a write to the build's own.
public func placeExecutable(_ source: URL, at target: URL) throws {
  do {
    try FileManager.default.linkItem(at: source, to: target)
  } catch {
    try FileManager.default.copyItem(at: source, to: target)
  }
}

/// The processes, other than this one, whose arguments `matches` accepts (the program's
/// name first), read in-process from the kernel: no `pgrep` is run, so it's quick enough
/// for a `defer`, and an argument is matched whole, never as a pattern.
public func processes(where matches: ([String]) -> Bool) -> [pid_t] {
  let count = proc_listallpids(nil, 0)
  guard count > 0 else { return [] }
  // Room for processes started since it was counted.
  var pids = [pid_t](repeating: 0, count: Int(count) + 64)
  let found = pids.withUnsafeMutableBytes {
    proc_listallpids($0.baseAddress, Int32($0.count))
  }
  guard found > 0 else { return [] }
  let me = getpid()
  return pids.prefix(Int(found)).filter { pid in
    pid > 0 && pid != me && (arguments(of: pid).map(matches) ?? false)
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

/// The processes with the argument `--tag=<tag>`, as the test helper is given one.
public func tagged(_ tag: String) -> [pid_t] {
  processes { $0.contains("--tag=\(tag)") }
}

/// Kills the processes with the argument `--tag=<tag>`: what a test checks it left
/// nothing of, so no test leaves one running.
///
/// - Returns: those it found.
@discardableResult public func killTagged(_ tag: String) -> [pid_t] {
  kill(tagged(tag))
}

/// Kills the processes whose arguments `matches` accepts.
///
/// - Returns: those it found.
@discardableResult public func killProcesses(where matches: ([String]) -> Bool) -> [pid_t] {
  kill(processes(where: matches))
}

private func kill(_ pids: [pid_t]) -> [pid_t] {
  for pid in pids { kill(pid, SIGKILL) }
  return pids
}

/// A tool whose libraries are reached as Homebrew's are: `bin/tool` loads `liba` through
/// a link (`opt/a` → `Cellar/a/1`), and `liba` loads `@rpath/libb.dylib`, found only in
/// the tool's own rpath. Run, the tool exits 42. Compiled with `xcrun clang`, a developer
/// tool tests may use.
public enum LinkedLibraries {
  public static func make(in root: URL) async throws {
    let made = try await runProgram(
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

/// Lets at most a number of tasks into a stretch of work at once, the rest waiting their
/// turn without holding a thread: for running many processes (launchers run to their end)
/// no faster than the Mac can, so one's time limits aren't spent waiting on the others'.
public actor RunLimiter {
  private var free: Int
  private var waiting: [CheckedContinuation<Void, Never>] = []

  public init(_ count: Int) {
    free = max(count, 1)
  }

  /// Waits for room, and takes it.
  public func enter() async {
    if free > 0 {
      free -= 1
    } else {
      await withCheckedContinuation { waiting.append($0) }
    }
  }

  /// Gives room taken back, to the next waiting if any.
  public func leave() {
    if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
  }
}
