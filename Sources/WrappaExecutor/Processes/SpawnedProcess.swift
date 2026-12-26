import Foundation

/// Which of a program's outputs a line came from.
package enum OutputStream: String, Sendable {
  case stdout, stderr
}

/// A program started in a session and process group of its own (`POSIX_SPAWN_SETSID`),
/// which catches its ordinary children cheaply
/// (docs/internals/sandbox-and-processes.md § "Containing a step's processes"), its output read a line
/// at a time through pipes, not files: a sandboxed program checks the file its output goes
/// to (docs/internals/sandbox-and-processes.md § "A step's profile").
package final class SpawnedProcess: @unchecked Sendable {
  package let pid: pid_t
  private let lock = NSLock()
  private var status: Int32?
  private var signal: Int32?
  private var exited: Date?
  private var openOutputs = 2
  private var waiters: [CheckedContinuation<Int32, Never>] = []
  private let readers = DispatchGroup()

  private init(pid: pid_t) {
    self.pid = pid
  }

  /// Starts a program with exactly `environment`, in `workingDirectory`, its input
  /// `/dev/null`, inheriting no other file of wrappa's. `suspended`, it runs nothing until
  /// ``resume()``: what's armed with it is armed before it can write anything.
  package static func spawn(
    _ executable: String, arguments: [String], environment: [String: String],
    workingDirectory: URL, suspended: Bool = false, files: ProcessOutputFiles? = nil,
    onOutput: @escaping @Sendable (OutputStream, String) -> Void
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
    defer {
      close(output[1])
      close(errorOutput[1])
    }
    let pid: pid_t
    do {
      pid = try start(
        executable, arguments: arguments, environment: environment,
        workingDirectory: workingDirectory, output: output[1], errorOutput: errorOutput[1],
        suspended: suspended)
    } catch {
      close(output[0])
      close(errorOutput[0])
      throw error
    }
    let process = SpawnedProcess(pid: pid)
    for (descriptor, stream) in [(output[0], OutputStream.stdout), (errorOutput[0], .stderr)] {
      process.readers.enter()
      Thread.detachNewThread {
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        LineReader.read(handle, piece: files.map { files in { files.write(stream, piece: $0) } }) {
          onOutput(stream, $0)
        }
        process.lock.withLock { process.openOutputs -= 1 }
        process.readers.leave()
      }
    }
    process.watchExit()
    return process
  }

  /// Starts a program as `spawn` does, but with its output and error output both written
  /// straight to `output`, a file it shares: a launch's log, which holds what it writes
  /// as written (docs/app-runtime.md § "Logs"). With `input`, it reads that in place of
  /// `/dev/null`.
  package static func spawn(
    _ executable: String, arguments: [String], environment: [String: String],
    workingDirectory: URL, output: Int32, input: Int32? = nil
  ) throws -> SpawnedProcess {
    let pid = try start(
      executable, arguments: arguments, environment: environment,
      workingDirectory: workingDirectory, output: output, errorOutput: output, input: input)
    let process = SpawnedProcess(pid: pid)
    process.openOutputs = 0
    process.watchExit()
    return process
  }

  /// Starts it in a session of its own, its input `input` (else `/dev/null`) and its
  /// outputs the descriptors given, every signal at its default and none blocked;
  /// `suspended`, held before its first instruction until `SIGCONT`.
  private static func start(
    _ executable: String, arguments: [String], environment: [String: String],
    workingDirectory: URL, output: Int32, errorOutput: Int32, input: Int32? = nil,
    suspended: Bool = false
  ) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    if let input {
      posix_spawn_file_actions_adddup2(&actions, input, 0)
    } else {
      posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    }
    posix_spawn_file_actions_adddup2(&actions, output, 1)
    posix_spawn_file_actions_adddup2(&actions, errorOutput, 2)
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
          | POSIX_SPAWN_SETSIGMASK | (suspended ? POSIX_SPAWN_START_SUSPENDED : 0)))

    let argv = ([executable] + arguments).map { strdup($0) } + [nil]
    let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
      for pointer in argv { free(pointer) }
      for pointer in envp { free(pointer) }
    }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
    guard result == 0 else { throw SpawnError(code: result, program: executable) }
    return pid
  }

  /// Waits for it on a thread of its own, not the caller's, so a launcher's main thread
  /// stays free for its run loop.
  private func watchExit() {
    let child = pid
    Thread.detachNewThread {
      // Waited for without reaping it, so its pid isn't freed (and can't be another
      // process's) until it's reaped under the lock `signalGroup` holds.
      while true {
        var info = siginfo_t()
        if waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT) == -1 {
          if errno == EINTR { continue }
          break
        }
        // macOS answers WEXITED for a stopped child too (one spawned suspended, not yet
        // resumed), which hasn't exited: looked at again shortly.
        guard [CLD_EXITED, CLD_KILLED, CLD_DUMPED].contains(info.si_code) else {
          usleep(10_000)
          continue
        }
        break
      }
      self.finish()
    }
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
      self.signal = signal == 0 ? nil : signal
      exited = Date()
      defer { waiters = [] }
      return (status, waiters)
    }
    for waiter in waiting { waiter.resume(returning: status) }
  }

  /// Lets one spawned `suspended` run. Ending it needs no resuming: `SIGTERM` and
  /// `SIGKILL` end a suspended process.
  package func resume() {
    lock.withLock {
      guard status == nil else { return }
      kill(pid, SIGCONT)
    }
  }

  /// Its exit status once it has exited; nil while it runs.
  package var exitStatus: Int32? { lock.withLock { status } }

  /// The signal that ended it, once it has ended by one; nil while it runs, or when it
  /// exited by itself.
  package var endingSignal: Int32? { lock.withLock { signal } }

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

  /// Sends a signal to its process group as ``signalGroup(_:)`` does, but only while it
  /// runs: not once it has exited, though it's yet to be reaped. Returns whether it was
  /// sent, so whether it was still running then.
  package func signalGroupIfRunning(_ signal: Int32) -> Bool {
    lock.withLock {
      guard status == nil else { return false }
      // Looked at without reaping it: a child that has exited is ready to wait for.
      var info = siginfo_t()
      if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0, info.si_pid == pid {
        return false
      }
      if killpg(pid, signal) != 0 { kill(pid, signal) }
      return true
    }
  }

  /// Waits, at most `seconds`, until everything holding its output has closed it.
  package func waitForOutput(_ seconds: Double) async {
    // Neither waits on a thread: a blocking wait on DispatchQueue.global() holds one of
    // its few threads, and a loaded Mac's other work waits behind it.
    let resumed = Flag()
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let once: @Sendable () -> Void = { if resumed.setOnce() { continuation.resume() } }
      readers.notify(queue: timerQueue, execute: once)
      timerQueue.asyncAfter(deadline: .now() + seconds, execute: once)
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
  /// Hands on each line ended by a line feed; and first, to `piece`, each part of one a
  /// carriage return ends, with what ended it, as it comes: a progress bar redraws its line
  /// with one, and may write no line feed for as long as it runs.
  static func read(
    _ handle: FileHandle, piece: ((String) -> Void)? = nil, _ line: (String) -> Void
  ) {
    var pending = Data()
    // How much of what's pending was handed on as pieces already.
    var handed = 0
    func handPieces(upTo end: Int, piece: (String) -> Void) {
      var index = handed
      while index < end {
        // Whether a line feed follows is known only once the next byte is read.
        guard pending[pending.startIndex + index] == UInt8(ascii: "\r"), index + 1 < pending.count
        else {
          index += 1
          continue
        }
        index += 1
        guard pending[pending.startIndex + index] != UInt8(ascii: "\n") else { continue }
        hand(from: handed, to: index, piece: piece)
        handed = index
      }
    }
    func hand(from start: Int, to end: Int, ending: String = "", piece: (String) -> Void) {
      let bytes = pending[pending.startIndex + start..<pending.startIndex + end]
      piece(String(decoding: bytes, as: UTF8.self) + ending)
    }
    while true {
      let chunk = handle.availableData
      if chunk.isEmpty { break }
      pending.append(chunk)
      while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
        let length = newline - pending.startIndex
        if let piece {
          handPieces(upTo: length, piece: piece)
          hand(from: handed, to: length + 1, piece: piece)
        }
        handed = 0
        line(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
        pending = Data(pending[pending.index(after: newline)...])
      }
      if let piece { handPieces(upTo: pending.count, piece: piece) }
    }
    if !pending.isEmpty {
      if let piece, handed < pending.count {
        hand(from: handed, to: pending.count, ending: "\n", piece: piece)
      }
      line(String(decoding: pending, as: UTF8.self))
    }
  }
}
