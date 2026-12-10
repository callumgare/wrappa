import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

extension HandlerProcess {
  /// Starts the program: a `socketpair` end at its descriptor 3 (`WRAPPA_PROTOCOL_FD=3`),
  /// standard input empty, its output and error to pipes, every other descriptor closed,
  /// signals at their defaults and none blocked, in a session of its own
  /// (docs/implementation-notes.md § "A handler's socket").
  static func spawn(
    _ implementation: HandlerImplementation, sandbox: HandlerSandbox?,
    environment: [String: String], log: @escaping @Sendable (String) -> Void,
    output onOutput: (@Sendable (OutputStream, String) -> Void)? = nil, temporaryRoot: URL
  ) throws -> HandlerProcess {
    let temporary = temporaryRoot.appending(
      path: "wrappa-handler-\(UUID().uuidString)", directoryHint: .isDirectory)
    do {
      try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    } catch {
      throw HandlerFailure(
        "handler-failed", "couldn't make a temporary folder for the handler: \(error)")
    }
    let program = implementation.program.path(percentEncoded: false)
    var arguments = [program]
    switch sandbox {
    case .planning?:
      let profile = SandboxProfile(
        readWrite: [temporary], readOnly: implementation.reads, network: false,
        exact: implementation.exact)
      arguments = ["/usr/bin/sandbox-exec", "-p", profile.text, program]
    case .step(var profile)?:
      profile.readWrite.append(temporary)
      arguments = ["/usr/bin/sandbox-exec", "-p", profile.text, program]
    case nil:
      break
    }
    var variables = [
      "PATH": (implementation.pathFolders + ProgramResolver.macOSFolders)
        .joined(separator: ":"),
      "HOME": temporary.path(percentEncoded: false),
      "TMPDIR": temporary.path(percentEncoded: false),
      "WRAPPA_PROTOCOL_FD": "3",
    ]
    variables.merge(environment) { $1 }

    var pair: [Int32] = [0, 0]
    var output: [Int32] = [0, 0]
    var errors: [Int32] = [0, 0]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
      throw HandlerFailure("handler-failed", "socketpair: \(errnoText())")
    }
    guard pipe(&output) == 0, pipe(&errors) == 0 else {
      for descriptor in pair + output where descriptor > 0 { close(descriptor) }
      throw HandlerFailure("handler-failed", "pipe: \(errnoText())")
    }
    // wrappa's ends: close-on-exec (macOS has no SOCK_CLOEXEC), never blocking, and a write
    // to a handler that's gone an error, not SIGPIPE.
    for descriptor in [pair[0], output[0], errors[0]] {
      _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
      _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    }
    var on: Int32 = 1
    setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    defer { for descriptor in [pair[1], output[1], errors[1]] { close(descriptor) } }

    let pid: pid_t
    do {
      pid = try start(
        arguments, environment: variables, folder: temporary,
        descriptors: (protocol: pair[1], output: output[1], errors: errors[1]))
    } catch {
      for descriptor in [pair[0], output[0], errors[0]] { close(descriptor) }
      try? FileManager.default.removeItem(at: temporary)
      throw error
    }
    let process = HandlerProcess(
      pid: pid, socket: pair[0], implementation: implementation, temporary: temporary,
      log: log)
    process.output = onOutput
    process.startReading(output: output[0], errors: errors[0])
    return process
  }

  private static func start(
    _ arguments: [String], environment: [String: String], folder: URL,
    descriptors: (protocol: Int32, output: Int32, errors: Int32)
  ) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, descriptors.output, 1)
    posix_spawn_file_actions_adddup2(&actions, descriptors.errors, 2)
    posix_spawn_file_actions_adddup2(&actions, descriptors.protocol, 3)
    posix_spawn_file_actions_addchdir_np(&actions, folder.path(percentEncoded: false))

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

    let argv = arguments.map { strdup($0) } + [nil]
    let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
      for pointer in argv { free(pointer) }
      for pointer in envp { free(pointer) }
    }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, arguments[0], &actions, &attributes, argv, envp)
    guard result == 0 else {
      throw HandlerFailure(
        "handler-failed", "couldn't start \(arguments.last ?? ""): \(errnoText(result))")
    }
    return pid
  }

  /// Writes a line, whole, waiting while the socket's buffer is full: on its writer
  /// queue, never a caller's thread. Throws ``HandlerNotRunning`` once either end is
  /// closed or the handler has gone (`EPIPE`). The request `marking` is marked written
  /// under the same lock as the write that finishes it, so its exit, seen at any moment,
  /// finds it either wholly written or not
  /// (docs/extensions/extension-protocol.md § "Processes" - one that exits between
  /// requests fails nothing).
  func write(_ line: String, marking id: String? = nil) throws {
    let bytes = Array((line + "\n").utf8)
    var written = 0
    while written < bytes.count {
      // The socket's lock, then the process's: nothing takes them the other way round.
      let (count, error, descriptor) = socketLock.withLock { () -> (Int, Int32, Int32) in
        guard socket >= 0 else { return (-1, EBADF, -1) }
        return lock.withLock {
          let count = bytes[written...].withUnsafeBytes {
            Darwin.write(socket, $0.baseAddress, $0.count)
          }
          let error = errno
          if let id, count >= 0, written + count == bytes.count {
            pending[id]?.written = true
          }
          return (count, error, socket)
        }
      }
      if count >= 0 {
        written += count
      } else if error == EAGAIN {
        // Looked at again at least every 100 ms, so closing the socket ends the wait.
        var poller = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        _ = poll(&poller, 1, 100)
      } else if error != EINTR {
        throw HandlerNotRunning()
      }
    }
  }

  /// Closes wrappa's end of descriptor 3: the handler reads its end, and a write after it
  /// is `EPIPE`, or `SIGPIPE` where it's at its default.
  package func closeChannel() async {
    closeSocket()
  }

  func closeSocket() {
    socketLock.withLock {
      guard socket >= 0 else { return }
      close(socket)
      socket = -1
    }
  }

  /// Ends it as wrappa ends a handler: its own requests still being answered cancelled
  /// and waited for, its end of descriptor 3 closed, a moment to exit
  /// by itself (`closeWait`), then `SIGTERM`, then `SIGKILL` once `grace` has passed
  /// (docs/extensions/extension-protocol.md § "Processes"). Each to its session, which
  /// what it started is in: what's left of it once the handler has exited, even by itself,
  /// is sent `SIGTERM`, then `SIGKILL` after the grace. Returns once it's reaped and its
  /// session is empty.
  @discardableResult
  package func end(grace: Duration = .seconds(10), closeWait: Duration = .seconds(2)) async
    -> HandlerExit
  {
    reaping.withLock { self.grace = grace }
    // What it asked for ends with it, before it's told nothing more comes.
    await cancelAnswering()
    closeSocket()
    if await exited(within: closeWait) == nil {
      signal(SIGTERM)
      if await exited(within: grace) == nil { signal(SIGKILL) }
    }
    return await finished
  }

  /// Its exit, if it comes within a time: waited for, not polled, so a cancelled task
  /// ending it waits too, rather than spinning.
  private func exited(within limit: Duration) async -> HandlerExit? {
    _ = await exitEvent.wait(upTo: limit)
    return lock.withLock { exitedWith }
  }

  /// Sends a signal to it and its session, unless it has been reaped: until then its pid,
  /// the session's and its group's id, can't be another process's.
  func signal(_ signal: Int32) {
    reaping.withLock {
      guard !reaped else { return }
      if signal == SIGKILL { killed = true }
      if signal == SIGTERM && terminatedAt == nil { terminatedAt = .now }
      kill(pid, signal)
      // What it handed to a started process is left: its group, which may hold some of
      // it, is signalled one by one instead. What's spared is looked for once a signal,
      // as finding it reads every process.
      let spared = sparingNow()
      if spared.isEmpty { kill(-pid, signal) }
      for member in sessionMembers(sparing: spared) { kill(member, signal) }
    }
  }

  /// What's spared now: nothing, unless its work handed some of its session over.
  private func sparingNow() -> Set<pid_t> {
    sparing?() ?? []
  }

  /// Ends what's left of its session once it has exited, before it's reaped: `SIGTERM`
  /// (unless it's been sent already), then `SIGKILL` once the grace has passed since the
  /// first `SIGTERM`. On the reader thread, which may wait.
  func endSession() {
    guard !sessionMembers().isEmpty else { return }
    let wasKilled = reaping.withLock { killed }
    if !wasKilled {
      signal(SIGTERM)
      let deadline = reaping.withLock { (terminatedAt ?? .now) + grace }
      while ContinuousClock.now < deadline, !reaping.withLock({ killed }),
        !sessionMembers().isEmpty
      {
        usleep(20_000)
      }
    }
    // A process forking as it's killed may leave another: a few rounds.
    for _ in 0..<100 {
      if sessionMembers().isEmpty { return }
      signal(SIGKILL)
      usleep(10_000)
    }
  }

  /// Reaps it, after which its pid is free to be reused.
  func reap() {
    reaping.withLock {
      var status: Int32 = 0
      while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
      reaped = true
    }
  }

  /// The processes of its session but itself: alive, this account's, and not zombies.
  /// Only meaningful while it's unreaped.
  /// What's spared is looked for only when the session has some (`given` nil), or is the
  /// one given.
  func sessionMembers(sparing given: Set<pid_t>? = nil) -> [pid_t] {
    var count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    count += 64
    var pids = [pid_t](repeating: 0, count: Int(count))
    let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    guard found > 0 else { return [] }
    let members = pids.prefix(Int(found)).filter { member in
      member > 1 && member != pid && getsid(member) == pid
        && ProcessTableScan.facts(of: member) != nil
    }
    guard !members.isEmpty else { return [] }
    let spared = given ?? sparingNow()
    return members.filter { !spared.contains($0) }
  }
}

func errnoText(_ code: Int32 = errno) -> String {
  String(decoding: strerrorBytes(code), as: UTF8.self)
}

private func strerrorBytes(_ code: Int32) -> [UInt8] {
  guard let text = strerror(code) else { return [] }
  var bytes: [UInt8] = []
  var pointer = text
  while pointer.pointee != 0 {
    bytes.append(UInt8(bitPattern: pointer.pointee))
    pointer += 1
  }
  return bytes
}
