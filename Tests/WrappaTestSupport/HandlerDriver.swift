import Foundation

/// A handler program started as wrappa starts one, for tests to speak the protocol with
/// directly: a `socketpair` end at descriptor 3 (`WRAPPA_PROTOCOL_FD=3`), standard input
/// empty, standard output and error to files, every other descriptor closed and signals
/// at their defaults (docs/implementation-notes.md § "A handler's socket"). Unsandboxed.
///
/// The handler fixtures' kit cases play an exchange through it
/// (Tests/Fixtures/handlers/README.md); wrappa's own transport is tested through wrappa.
public final class HandlerDriver: @unchecked Sendable {
  public let pid: pid_t
  private let socket: Int32
  private let outputFolder: URL
  private var buffer: [UInt8] = []
  private var closed = false
  /// Whether the handler's exit status has been taken: from then on its process id may
  /// name another process, so it's never signalled or waited for again.
  private var reaped = false

  /// Starts a program with arguments, its environment `PATH`, `HOME`, `TMPDIR` and
  /// `WRAPPA_PROTOCOL_FD`, plus `environment`.
  public init(
    program: String, arguments: [String] = [], environment: [String: String] = [:]
  ) throws {
    outputFolder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-handler-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
    var pair: [Int32] = [0, 0]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else {
      throw HandlerDriverError.failed("socketpair: \(errnoText())")
    }
    socket = pair[0]
    _ = fcntl(pair[0], F_SETFD, FD_CLOEXEC)
    var on: Int32 = 1
    setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    let out = outputFolder.appending(path: "stdout").path(percentEncoded: false)
    let err = outputFolder.appending(path: "stderr").path(percentEncoded: false)
    posix_spawn_file_actions_addopen(&actions, 1, out, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    posix_spawn_file_actions_addopen(&actions, 2, err, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
    posix_spawn_file_actions_adddup2(&actions, pair[1], 3)
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(
      &attributes,
      Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
    var all = sigset_t()
    sigfillset(&all)
    posix_spawnattr_setsigdefault(&attributes, &all)
    var none = sigset_t()
    sigemptyset(&none)
    posix_spawnattr_setsigmask(&attributes, &none)

    var variables = [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "WRAPPA_PROTOCOL_FD": "3",
      "HOME": outputFolder.path(percentEncoded: false),
      "TMPDIR": outputFolder.path(percentEncoded: false),
    ]
    variables.merge(environment) { $1 }
    let argv = ([program] + arguments).map { strdup($0) } + [nil]
    let envp = variables.map { strdup("\($0)=\($1)") } + [nil]
    defer {
      argv.forEach { free($0) }
      envp.forEach { free($0) }
    }
    var pid: pid_t = 0
    let status = posix_spawn(&pid, program, &actions, &attributes, argv, envp)
    close(pair[1])
    guard status == 0 else {
      close(pair[0])
      throw HandlerDriverError.failed(
        "posix_spawn \(program): \(String(decoding: strerrorBytes(status), as: UTF8.self))")
    }
    self.pid = pid
  }

  deinit {
    if !closed { close(socket) }
    if !reaped {
      // Unreaped, the id is still this handler's (a zombie's at worst), so the wait
      // after SIGKILL is brief and takes only its status.
      kill(pid, SIGKILL)
      var status: Int32 = 0
      while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
    }
    try? FileManager.default.removeItem(at: outputFolder)
  }

  /// Sends one message, a line.
  public func send(_ message: JSONValue) throws {
    try sendRaw(message.description)
  }

  /// Sends a line as written.
  public func sendRaw(_ text: String) throws {
    let bytes = Array((text + "\n").utf8)
    var written = 0
    while written < bytes.count {
      let count = bytes[written...].withUnsafeBytes { write(socket, $0.baseAddress, $0.count) }
      if count < 0 {
        if errno == EINTR { continue }
        throw HandlerDriverError.failed("writing to the handler: \(errnoText())")
      }
      written += count
    }
  }

  /// The next line the handler sent, nil at its end, or an error when none comes in time.
  /// It waits between looks at the socket without holding one of the cooperative pool's
  /// threads, which every test, and the builder's own timers, share.
  public func receiveLine(timeout: Duration = .seconds(300)) async throws -> String? {
    let deadline = ContinuousClock.now + timeout
    while true {
      if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
        let line = String(decoding: buffer[..<newline], as: UTF8.self)
        buffer.removeSubrange(...newline)
        return line
      }
      guard ContinuousClock.now < deadline else {
        throw HandlerDriverError.failed("no line from the handler in \(timeout)")
      }
      var poller = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
      let ready = poll(&poller, 1, 0)
      if ready < 0 && errno != EINTR {
        throw HandlerDriverError.failed("poll: \(errnoText())")
      }
      guard ready > 0 else {
        try await Task.sleep(for: .milliseconds(5))
        continue
      }
      var chunk = [UInt8](repeating: 0, count: 65536)
      let count = read(socket, &chunk, chunk.count)
      if count < 0 {
        if errno == EINTR { continue }
        throw HandlerDriverError.failed("reading from the handler: \(errnoText())")
      }
      if count == 0 { return buffer.isEmpty ? nil : String(decoding: buffer, as: UTF8.self) }
      buffer += chunk[..<count]
    }
  }

  /// Closes this end of descriptor 3, as wrappa does to end a handler.
  public func closeChannel() {
    guard !closed else { return }
    closed = true
    close(socket)
  }

  /// Waits for the handler to exit: its exit status, `"signal <n>"` for a signal, or nil
  /// if it hasn't by the deadline.
  public func waitForExit(timeout: Duration = .seconds(120)) async -> String? {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      var status: Int32 = 0
      let reaped = waitpid(pid, &status, WNOHANG)
      if reaped == pid {
        self.reaped = true
        let signal = status & 0x7f
        return signal == 0 ? "\((status >> 8) & 0xff)" : "signal \(signal)"
      }
      if reaped < 0 {
        self.reaped = true
        return "gone"
      }
      // A process exiting can't be waited for any other way without a thread; this polls
      // its status, not a fixed sleep for something to happen.
      try? await Task.sleep(for: .milliseconds(5))
    }
    return nil
  }

  /// What the handler wrote to standard output.
  public var standardOutput: String { text("stdout") }
  /// What the handler wrote to standard error.
  public var standardError: String { text("stderr") }

  private func text(_ name: String) -> String {
    (try? String(contentsOf: outputFolder.appending(path: name), encoding: .utf8)) ?? ""
  }

  /// Plays an exchange, as the handler fixtures' kit cases write one (`→` lines sent,
  /// `←` lines received and matched as a subset, `{"$capture": "<k>"}` and
  /// `{"$ref": "<k>"}` carrying a value from one to another). Returns the first
  /// difference, or nil.
  public func play(_ exchange: [JSONValue], timeout: Duration = .seconds(300)) async throws
    -> String?
  {
    var captures: [String: JSONValue] = [:]
    for (index, line) in exchange.enumerated() {
      if case .object(let object) = line, let message = object["→"] {
        try send(Exchange.replacingRefs(message, captures))
      } else if case .object(let object) = line, case .string(let raw)? = object["→raw"] {
        try sendRaw(raw)
      } else if case .object(let object) = line, let pattern = object["←"] {
        guard let text = try await receiveLine(timeout: timeout) else {
          return "line \(index + 1): the handler ended; expected \(pattern)"
        }
        guard let message = try? JSONValue(text: text) else {
          return "line \(index + 1): not JSON: \(text)"
        }
        let expected = Exchange.capturing(pattern, from: message, into: &captures)
        if let difference = JSONSubset.difference(
          expected: Exchange.replacingRefs(expected, captures), actual: message)
        {
          return "line \(index + 1): \(difference); got \(text)"
        }
      } else if case .object(let object) = line, object["→end"] != nil {
        closeChannel()
      } else {
        return "line \(index + 1) isn't an exchange line: \(line)"
      }
    }
    return nil
  }
}

/// What carries values between an exchange's lines.
public enum Exchange {
  /// Reads an exchange or transcript: one JSON object a line, blank lines skipped.
  public static func read(_ url: URL) throws -> [JSONValue] {
    try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
      .filter { !$0.allSatisfy(\.isWhitespace) }
      .map { try JSONValue(text: String($0)) }
  }

  /// A pattern with each `{"$capture": "<k>"}` recorded from the message at the same
  /// place and replaced by `{"$any": true}`.
  public static func capturing(
    _ pattern: JSONValue, from message: JSONValue?, into captures: inout [String: JSONValue]
  ) -> JSONValue {
    switch pattern {
    case .object(let object):
      if object.count == 1, case .string(let key)? = object["$capture"] {
        if let message { captures[key] = message }
        return .object(["$any": .bool(true)])
      }
      var result: [String: JSONValue] = [:]
      for (key, value) in object {
        var inner: JSONValue?
        if case .object(let found)? = message { inner = found[key] }
        result[key] = capturing(value, from: inner, into: &captures)
      }
      return .object(result)
    case .array(let array):
      var found: [JSONValue] = []
      if case .array(let items)? = message { found = items }
      return .array(
        array.enumerated().map { index, item in
          capturing(item, from: index < found.count ? found[index] : nil, into: &captures)
        })
    default:
      return pattern
    }
  }

  /// A value with each `{"$ref": "<k>"}` replaced by what was captured.
  public static func replacingRefs(_ value: JSONValue, _ captures: [String: JSONValue])
    -> JSONValue
  {
    switch value {
    case .object(let object):
      if object.count == 1, case .string(let key)? = object["$ref"] {
        return captures[key] ?? .null
      }
      return .object(object.mapValues { replacingRefs($0, captures) })
    case .array(let array):
      return .array(array.map { replacingRefs($0, captures) })
    default:
      return value
    }
  }
}

public enum HandlerDriverError: Error, CustomStringConvertible {
  case failed(String)

  public var description: String {
    switch self {
    case .failed(let why): why
    }
  }
}

private func errnoText() -> String {
  String(decoding: strerrorBytes(errno), as: UTF8.self)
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
