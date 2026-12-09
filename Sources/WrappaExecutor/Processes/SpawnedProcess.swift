import Foundation

/// Which of a program's outputs a line came from.
package enum OutputStream: String, Sendable {
  case stdout, stderr
}

/// A program started in a session and process group of its own (`POSIX_SPAWN_SETSID`),
/// which catches its ordinary children cheaply
/// (docs/implementation-notes.md § "Risks the spec review found"), its output read a line
/// at a time through pipes, not files: a sandboxed program checks the file its output goes
/// to (docs/implementation-notes.md § "A step's sandbox profile").
package final class SpawnedProcess: @unchecked Sendable {
  package let pid: pid_t
  private let lock = NSLock()
  private var status: Int32?
  private var exited: Date?
  private var openOutputs = 2
  private var waiters: [CheckedContinuation<Int32, Never>] = []
  private let readers = DispatchGroup()

  private init(pid: pid_t) {
    self.pid = pid
  }

  /// Starts a program with exactly `environment`, in `workingDirectory`, its input
  /// `/dev/null`, inheriting no other file of wrappa's.
  package static func spawn(
    _ executable: String, arguments: [String], environment: [String: String],
    workingDirectory: URL, onOutput: @escaping @Sendable (OutputStream, String) -> Void
  ) throws -> SpawnedProcess {
    var output: [Int32] = [0, 0]
    var errorOutput: [Int32] = [0, 0]
    guard pipe(&output) == 0 else { throw SpawnError(code: errno, program: executable) }
    guard pipe(&errorOutput) == 0 else {
      close(output[0])
      close(output[1])
      throw SpawnError(code: errno, program: executable)
    }
    for descriptor in output + errorOutput { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }

    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, output[1], 1)
    posix_spawn_file_actions_adddup2(&actions, errorOutput[1], 2)
    posix_spawn_file_actions_addchdir_np(&actions, workingDirectory.path(percentEncoded: false))

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    var everySignal = sigset_t()
    sigfillset(&everySignal)
    var noSignal = sigset_t()
    sigemptyset(&noSignal)
    posix_spawnattr_setsigdefault(&attributes, &everySignal)
    posix_spawnattr_setsigmask(&attributes, &noSignal)
    posix_spawnattr_setflags(
      &attributes,
      Int16(
        POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF
          | POSIX_SPAWN_SETSIGMASK))

    let argv = ([executable] + arguments).map { strdup($0) } + [nil]
    let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
      for pointer in argv { free(pointer) }
      for pointer in envp { free(pointer) }
    }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
    close(output[1])
    close(errorOutput[1])
    guard result == 0 else {
      close(output[0])
      close(errorOutput[0])
      throw SpawnError(code: result, program: executable)
    }
    let process = SpawnedProcess(pid: pid)
    for (descriptor, stream) in [(output[0], OutputStream.stdout), (errorOutput[0], .stderr)] {
      process.readers.enter()
      Thread.detachNewThread {
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        LineReader.read(handle) { onOutput(stream, $0) }
        process.lock.withLock { process.openOutputs -= 1 }
        process.readers.leave()
      }
    }
    let child = pid
    Thread.detachNewThread {
      // Waited for without reaping it, so its pid isn't freed (and can't be another
      // process's) until it's reaped under the lock `signalGroup` holds.
      var info = siginfo_t()
      while waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT) == -1 && errno == EINTR {}
      process.finish()
    }
    return process
  }

  /// Reaps it, under the lock, and hands its status to those waiting.
  private func finish() {
    let (status, waiting) = lock.withLock {
      var raw: Int32 = 0
      while waitpid(pid, &raw, 0) == -1 && errno == EINTR {}
      // Its exit status, or 128 plus the signal that ended it, as a shell gives it.
      let signal = raw & 0x7f
      let status = signal == 0 ? (raw >> 8) & 0xff : 128 + signal
      self.status = status
      exited = Date()
      defer { waiters = [] }
      return (status, waiters)
    }
    for waiter in waiting { waiter.resume(returning: status) }
  }

  /// Its exit status once it has exited; nil while it runs.
  package var exitStatus: Int32? { lock.withLock { status } }

  /// Whether it has exited and its output has all been read: everything holding its
  /// output has closed it, or `outputGrace` seconds have passed since it exited, for
  /// what it left behind holding it (as ``waitForOutput(_:)`` waits).
  package var hasFinished: Bool {
    lock.withLock {
      guard let exited else { return false }
      return openOutputs == 0 || Date().timeIntervalSince(exited) >= Self.outputGrace
    }
  }

  /// How long, once it has exited, its output is waited for.
  package static let outputGrace = 2.0

  /// Waits for it to exit, and returns its status.
  package func exit() async -> Int32 {
    await withCheckedContinuation { continuation in
      let known: Int32? = lock.withLock {
        if let status { return status }
        waiters.append(continuation)
        return nil
      }
      if let known { continuation.resume(returning: known) }
    }
  }

  /// Sends a signal to its process group, which its ordinary children are in, while it
  /// hasn't been reaped: once it has, its pid may be another process's. What's left of
  /// its group is in its sandbox, which finds it.
  package func signalGroup(_ signal: Int32) {
    lock.withLock {
      guard status == nil else { return }
      if killpg(pid, signal) != 0 { kill(pid, signal) }
    }
  }

  /// Waits, at most `seconds`, until everything holding its output has closed it.
  package func waitForOutput(_ seconds: Double) async {
    let readers = self.readers
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.global().async {
        _ = readers.wait(timeout: .now() + seconds)
        continuation.resume()
      }
    }
  }
}

/// A program that couldn't be started.
package struct SpawnError: Error, CustomStringConvertible {
  var code: Int32
  var program: String

  package var description: String {
    "couldn't start \(program): \(String(cString: strerror(code)))"
  }
}

/// Reads a file handle to its end, a line at a time.
enum LineReader {
  static func read(_ handle: FileHandle, _ line: (String) -> Void) {
    var pending = Data()
    while true {
      let chunk = handle.availableData
      if chunk.isEmpty { break }
      pending.append(chunk)
      while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
        line(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
        pending.removeSubrange(pending.startIndex...newline)
      }
    }
    if !pending.isEmpty {
      line(String(decoding: pending, as: UTF8.self))
    }
  }
}
