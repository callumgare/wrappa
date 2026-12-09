import Darwin
import Foundation

/// The signals that quit the app: docs/app-runtime.md § "Launching" - quitting the app.
let quittingSignals: [Int32] = [SIGTERM, SIGINT, SIGHUP]

/// What the launcher knows of the program it started, shared with its signal handlers.
final class RunningProgram: @unchecked Sendable {
  private let lock = NSLock()
  private var pid: pid_t?
  private var quitSignal: Int32?

  /// Notes that the app was asked to quit, and passes the signal on to the program.
  func quit(with signal: Int32) {
    lock.lock()
    defer { lock.unlock() }
    if quitSignal == nil {
      quitSignal = signal
    }
    if let pid {
      kill(pid, signal)
    }
  }

  /// Records the program's process, passing on a quit asked for before it started.
  func started(_ pid: pid_t) {
    lock.lock()
    defer { lock.unlock() }
    self.pid = pid
    if let quitSignal {
      kill(pid, quitSignal)
    }
  }

  var wasQuit: Bool {
    lock.lock()
    defer { lock.unlock() }
    return quitSignal != nil
  }
}

/// Starts the program and waits for it, returning the launcher's exit status.
///
/// See docs/app-runtime.md § "Launching".
func run(_ launch: ProgramLaunch, contents: URL) throws -> Int32 {
  let path = launch.executable.path(percentEncoded: false)
  // docs/app-runtime.md § "Launching" - an absolute path is checked to be on this Mac,
  // and a program that isn't there fails the launch.
  var isFolder: ObjCBool = false
  guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue
  else {
    throw LaunchFailure("the program \(path) isn't there")
  }
  guard FileManager.default.isExecutableFile(atPath: path) else {
    throw LaunchFailure("the program \(path) can't be run: it isn't executable")
  }

  let program = RunningProgram()
  // Quitting signals are handled, not left to kill the launcher before the program ends.
  var sources: [DispatchSourceSignal] = []
  for number in quittingSignals {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler { program.quit(with: number) }
    source.resume()
    sources.append(source)
  }
  defer { sources.forEach { $0.cancel() } }

  let pid = try spawn(path: path, arguments: launch.arguments, in: contents)
  program.started(pid)

  var status: Int32 = 0
  while waitpid(pid, &status, 0) == -1 {
    guard errno == EINTR else {
      throw LaunchFailure("lost the program \(path): \(String(cString: strerror(errno)))")
    }
  }
  // docs/app-runtime.md § "Launching" - quitting is a quit, not a failure, whatever
  // signal the program got.
  if program.wasQuit {
    return 0
  }
  // WIFEXITED and WIFSIGNALED are macros Swift can't import.
  let signalNumber = status & 0x7f
  if signalNumber == 0 {
    return (status >> 8) & 0xff
  }
  return 128 + signalNumber
}

/// Starts the program in the app's `Contents/`, with the launcher's environment and
/// its standard input and output.
private func spawn(path: String, arguments: [String], in contents: URL) throws -> pid_t {
  var attributes = posix_spawnattr_t(nil as OpaquePointer?)
  posix_spawnattr_init(&attributes)
  defer { posix_spawnattr_destroy(&attributes) }
  // The launcher ignores the quitting signals; the program gets their defaults back,
  // and no signal blocked.
  var defaults = sigset_t()
  sigemptyset(&defaults)
  for number in quittingSignals {
    sigaddset(&defaults, number)
  }
  var noneBlocked = sigset_t()
  sigemptyset(&noneBlocked)
  posix_spawnattr_setsigdefault(&attributes, &defaults)
  posix_spawnattr_setsigmask(&attributes, &noneBlocked)
  posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

  var actions = posix_spawn_file_actions_t(nil as OpaquePointer?)
  posix_spawn_file_actions_init(&actions)
  defer { posix_spawn_file_actions_destroy(&actions) }
  posix_spawn_file_actions_addchdir_np(&actions, contents.path(percentEncoded: false))

  let argv = ([path] + arguments).map { strdup($0) } + [nil]
  defer { argv.forEach { free($0) } }

  var pid: pid_t = 0
  let result = posix_spawn(&pid, path, &actions, &attributes, argv, environ)
  guard result == 0 else {
    throw LaunchFailure("the program \(path) can't be run: \(String(cString: strerror(result)))")
  }
  return pid
}
