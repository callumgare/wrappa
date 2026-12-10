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
    temporaryRoot: URL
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
    if sandbox == .planning {
      let profile = SandboxProfile(
        readWrite: [temporary], readOnly: implementation.reads, network: false,
        exact: implementation.exact)
      arguments = ["/usr/bin/sandbox-exec", "-p", profile.text, program]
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

  /// Writes a line, whole, waiting while the socket's buffer is full. Throws
  /// ``HandlerNotRunning`` once its end is closed or the handler has gone (`EPIPE`).
  func write(_ line: String) throws {
    let bytes = Array((line + "\n").utf8)
    try writing.withLock {
      var written = 0
      while written < bytes.count {
        let (count, error, descriptor) = socketLock.withLock { () -> (Int, Int32, Int32) in
          guard socket >= 0 else { return (-1, EBADF, -1) }
          let count = bytes[written...].withUnsafeBytes {
            Darwin.write(socket, $0.baseAddress, $0.count)
          }
          return (count, errno, socket)
        }
        if count >= 0 {
          written += count
        } else if error == EAGAIN {
          var poller = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
          _ = poll(&poller, 1, 100)
        } else if error != EINTR {
          throw HandlerNotRunning()
        }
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

  /// Ends it as wrappa ends a handler: its end of descriptor 3 closed, a moment to exit
  /// by itself (`closeWait`), then `SIGTERM`, then `SIGKILL` once `grace` has passed
  /// (docs/extensions/extension-protocol.md § "Processes"). Each to its session, which
  /// what it started is in.
  @discardableResult
  package func end(grace: Duration = .seconds(10), closeWait: Duration = .seconds(2)) async
    -> HandlerExit
  {
    closeSocket()
    if let exit = await exited(within: closeWait) { return exit }
    signal(SIGTERM)
    if let exit = await exited(within: grace) { return exit }
    signal(SIGKILL)
    return await ended
  }

  /// Its exit, if it comes within a time.
  private func exited(within limit: Duration) async -> HandlerExit? {
    let deadline = ContinuousClock.now + limit
    while ContinuousClock.now < deadline {
      if let exit = lock.withLock({ exitedWith }) { return exit }
      // Waiting for the reader thread to see it exit, not for something to happen.
      try? await Task.sleep(for: .milliseconds(10))
    }
    return lock.withLock { exitedWith }
  }

  /// Sends a signal to its session, unless it has been reaped (its pid could be
  /// another's by then).
  private func signal(_ signal: Int32) {
    lock.withLock {
      guard exitedWith == nil else { return }
      if kill(-pid, signal) != 0 { kill(pid, signal) }
    }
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
