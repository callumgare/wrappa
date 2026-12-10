import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// How a handler's process ended.
package enum HandlerExit: Sendable, Hashable, CustomStringConvertible {
  case exited(Int32)
  case signalled(Int32)

  package var description: String {
    switch self {
    case .exited(let status): "status \(status)"
    case .signalled(let signal): "signal \(signal)"
    }
  }
}

/// The sandbox a handler's process runs in. Asking it, the planning sandbox: what its
/// implementation gives it to read, its own temporary folder to write, no network
/// (docs/extensions/extension-protocol.md § "The planning sandbox").
package enum HandlerSandbox: Sendable, Hashable {
  case planning
  /// An execute step's, made from its needs: its process's own temporary folder is
  /// written as well.
  /// docs/isolation.md § "Executable handlers' sandbox"
  case step(SandboxProfile)
}

/// The request a handler couldn't be sent, as it had exited or closed its end: it's
/// sent to another process, as one that exits between requests fails nothing
/// (docs/extensions/extension-protocol.md § "Processes").
package struct HandlerNotRunning: Error, Sendable {}

/// A handler's response, and the last lines it had written when it came, for a failure
/// to show.
package struct HandlerAnswer: Sendable {
  package var response: JSONValue
  package var lastLines: [String]
  /// The actions of the handler's own requests whose responses weren't yet written when
  /// this answer was read, in the order they came: decided then, under the lock, so it
  /// doesn't depend on how soon they're answered after
  /// (docs/extensions/extension-protocol.md § "The handler's requests").
  package var unansweredWhenRead: [String] = []

  /// The response's `error`, if it refuses or fails the request.
  package var error: String? {
    guard let error = response["error"] else { return nil }
    return error.stringValue ?? error.jsonText
  }
}

/// One process of an executable handler, spoken to over a socket at its descriptor 3
/// (docs/extensions/extension-protocol.md § "Messages";
/// docs/implementation-notes.md § "A handler's socket").
///
/// One reader thread watches the socket, the handler's output and its exit, with a
/// `kqueue`: the output is read before the socket each time, so what it wrote before
/// answering is logged, and among its last lines, by the time the answer is handled. Its
/// exit ends it, not end-of-file: what's buffered is read, its end closed, and anything
/// later ignored. Lines to it are written by a queue of its own, so a handler that stops
/// reading blocks neither the caller nor a time limit.
package final class HandlerProcess: @unchecked Sendable {
  package let pid: pid_t
  package let implementation: HandlerImplementation
  let temporary: URL
  let log: @Sendable (String) -> Void
  /// Where its output goes while it works, by stream, in place of `log`: a step's output
  /// (docs/extensions/executable-handlers.md § "When it's built").
  var output: (@Sendable (OutputStream, String) -> Void)?
  let lock = NSLock()
  /// Guards the socket's descriptor, so it's never closed under a read or a write.
  let socketLock = NSLock()
  /// Writes its lines, one at a time, whole.
  let writer = DispatchQueue(label: "wrappa.handler-writer")
  var socket: Int32
  var nextID = 1
  var pending: [String: Pending] = [:]
  var hello: HelloState = .before(nil)
  var responder: (any HandlerResponder)?
  /// The handler's own requests being answered, by the order they came in: each one's
  /// action, and the task answering it, until its response is about to be written.
  var answering: [Int: (action: String, task: Task<Void, Never>)] = [:]
  var nextAnswering = 0
  var exitedWith: HandlerExit?
  /// Its exit, once it's reaped and what's left of its session ended.
  var finishedWith: HandlerExit?
  /// Signalled once `exitedWith` is set, and once `finishedWith` is.
  let exitEvent = OneTimeEvent()
  let finishEvent = OneTimeEvent()
  /// Its end of descriptor 3 is closed: nothing more comes, and nothing can be sent.
  var peerClosed = false
  /// How it broke the protocol, if it has: what any later request fails with.
  var broken: HandlerProtocolError?
  var lines: [String] = []
  /// The revision its `hello` reply gave.
  package private(set) var revision: String?
  /// Guards signalling its session against reaping it: while it's unreaped, its pid (its
  /// session's and group's id) can't be another process's.
  let reaping = NSLock()
  var reaped = false
  /// When its session was first sent `SIGTERM`, and whether `SIGKILL` has been.
  var terminatedAt: ContinuousClock.Instant?
  var killed = false
  /// How long what's left of its session has after `SIGTERM`.
  var grace: Duration = .seconds(10)

  /// One of wrappa's requests, from when its id is given until it's answered: its
  /// outcome is kept when it comes before anything waits for it (a time limit, a
  /// cancellation, an exit).
  struct Pending {
    var action: String
    var continuation: CheckedContinuation<HandlerAnswer, any Error>?
    var outcome: Result<HandlerAnswer, any Error>?
    /// Whether all of it was written: one that wasn't can be sent to another process.
    var written = false
  }

  enum HelloState {
    /// Not waited for yet; a failure that came first.
    case before(Result<HandlerMessage.Hello, any Error>?)
    case waiting(CheckedContinuation<HandlerMessage.Hello, any Error>)
    case done
  }

  /// How many of its last lines a failure shows (docs/extensions/extension-protocol.md
  /// § "Messages").
  static let lastLineCount = 20

  init(
    pid: pid_t, socket: Int32, implementation: HandlerImplementation, temporary: URL,
    log: @escaping @Sendable (String) -> Void
  ) {
    self.pid = pid
    self.socket = socket
    self.implementation = implementation
    self.temporary = temporary
    self.log = log
  }

  /// Starts a handler and greets it: `hello` must be answered within `helloTimeLimit`,
  /// choosing a version wrappa offered
  /// (docs/extensions/extension-protocol.md § "The handshake"). Under `sandbox-exec` with
  /// `sandbox`'s profile, or unsandboxed with none, as at launch. Its standard output and
  /// error go to `log`, a line at a time; its temporary folder, its `HOME` and `TMPDIR`,
  /// is made in `temporaryRoot`. Cancelled, it's ended and throws `CancellationError`.
  package static func start(
    implementation: HandlerImplementation, sandbox: HandlerSandbox?,
    environment: [String: String], log: @escaping @Sendable (String) -> Void,
    output: (@Sendable (OutputStream, String) -> Void)? = nil,
    temporaryRoot: URL = FileManager.default.temporaryDirectory,
    helloTimeLimit: Duration = .seconds(10)
  ) async throws -> HandlerProcess {
    try Task.checkCancellation()
    try checkUnchanged(implementation)
    let process = try spawn(
      implementation, sandbox: sandbox, environment: environment, log: log, output: output,
      temporaryRoot: temporaryRoot)
    do {
      try await process.greet(within: helloTimeLimit)
    } catch {
      await process.end()
      throw error
    }
    return process
  }

  /// The file a handler runs as must be the file it was read as: an unpinned one is run
  /// where it's registered, which can change between planning and building, whatever
  /// asks it (docs/extensions/executable-handlers.md § "Registering one").
  static func checkUnchanged(_ implementation: HandlerImplementation) throws {
    guard let expected = implementation.runs else { return }
    let program = implementation.program.path(percentEncoded: false)
    let found: Checksum
    do {
      found = try Checksum.ofSynchronously(implementation.program)
    } catch {
      throw HandlerFailure("handler-failed", "the handler \(program) can't be read: \(error)")
    }
    guard found.description == expected else {
      throw HandlerFailure(
        "handler-failed",
        "the handler \(program) changed since it was read: it was \(expected), and is \(found)")
    }
  }

  private func greet(within limit: Duration) async throws {
    let deadline = Task { [weak self] in
      do { try await Task.sleep(for: limit) } catch { return }
      guard let self else { return }
      self.failHello(self.failure("didn't answer hello within \(Self.shown(limit))"))
    }
    defer { deadline.cancel() }
    let reply = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let early: Result<HandlerMessage.Hello, any Error>? = lock.withLock {
          if case .before(let early?) = hello {
            hello = .done
            return early
          }
          hello = .waiting(continuation)
          return nil
        }
        if let early {
          continuation.resume(with: early)
          return
        }
        // A write that fails is answered by its exit, which fails the wait.
        enqueue(HandlerMessage.hello(.offer(spokenProtocols)).line) { _ in }
      }
    } onCancel: {
      failHello(CancellationError())
    }
    switch reply {
    case .reply(let chosen, let revision) where spokenProtocols.contains(chosen):
      lock.withLock { self.revision = revision }
    case .reply(let chosen, _):
      throw failure(
        "chose \(chosen) in its hello, which wrappa didn't offer (it offered "
          + "\(spokenProtocols.joined(separator: ", ")))")
    case .refusal(let error):
      throw failure("can't speak what wrappa offers: \(error)")
    case .offer:
      throw failure("answered hello with an offer of its own")
    }
  }

  /// Fails the wait for its `hello` reply, once, or keeps the failure for when it's
  /// waited for.
  func failHello(_ error: any Error) {
    let waiter: CheckedContinuation<HandlerMessage.Hello, any Error>? = lock.withLock {
      switch hello {
      case .waiting(let continuation):
        hello = .done
        return continuation
      case .before(nil):
        hello = .before(.failure(error))
        return nil
      case .before, .done:
        return nil
      }
    }
    waiter?.resume(throwing: error)
  }

  /// Sends one of wrappa's requests and waits for its response. With a `responder`, the
  /// handler's own requests while it's answered are answered by it; without one, a
  /// request of the handler's breaks the protocol. Throws ``HandlerNotRunning`` when it
  /// couldn't be sent (it can go to another process), a ``HandlerProtocolError`` when the
  /// handler breaks the protocol, and a ``HandlerFailure`` when it's sent and not
  /// answered: the process exits, or takes longer than `timeLimit`, which ends it.
  /// Cancelled, it throws `CancellationError` and ends the process, as a request can't be
  /// left half done (docs/extensions/extension-protocol.md § "Processes").
  package func send(
    provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue], responder: (any HandlerResponder)? = nil,
    timeLimit: Duration? = nil
  ) async throws -> HandlerAnswer {
    let id = lock.withLock { () -> String in
      defer { nextID += 1 }
      let id = "r\(nextID)"
      var entry = Pending(action: action)
      if let broken {
        entry.outcome = .failure(broken)
      } else if exitedWith != nil || peerClosed {
        entry.outcome = .failure(HandlerNotRunning())
      }
      pending[id] = entry
      return id
    }
    let line = HandlerMessage.request(
      HandlerRequest(
        id: id, provider: provider, action: action, phase: phase, name: name,
        properties: properties)
    ).line
    // The limit counts from before the request is written: a handler that stops reading
    // can't hold the write past it.
    let deadline = timeLimit.map { limit in
      Task { [weak self] in
        do { try await Task.sleep(for: limit) } catch { return }
        guard let self else { return }
        if self.resolve(
          id,
          with: .failure(self.failure("didn't answer \(action) within \(Self.shown(limit))")))
        {
          await self.end()
        }
      }
    }
    defer { deadline?.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let early: Result<HandlerAnswer, any Error>? = lock.withLock {
          guard var entry = pending[id] else { return .failure(HandlerNotRunning()) }
          if let outcome = entry.outcome {
            pending[id] = nil
            return outcome
          }
          entry.continuation = continuation
          pending[id] = entry
          self.responder = responder
          return nil
        }
        if let early {
          continuation.resume(with: early)
          return
        }
        enqueue(line, marking: id) { [weak self] written in
          if !written { self?.resolve(id, with: .failure(HandlerNotRunning())) }
        }
      }
    } onCancel: {
      if resolve(id, with: .failure(CancellationError())) {
        Task { await self.end() }
      }
    }
  }

  /// Hands a pending request its outcome, once: whether this was it.
  @discardableResult
  func resolve(_ id: String, with result: Result<HandlerAnswer, any Error>) -> Bool {
    let (resolved, waiting) = lock.withLock {
      () -> (Bool, CheckedContinuation<HandlerAnswer, any Error>?) in
      guard var entry = pending[id], entry.outcome == nil else { return (false, nil) }
      guard let continuation = entry.continuation else {
        entry.outcome = result
        pending[id] = entry
        return (true, nil)
      }
      pending[id] = nil
      if pending.isEmpty { responder = nil }
      return (true, continuation)
    }
    waiting?.resume(with: result)
    return resolved
  }

  /// Fails every request still waiting: one written all through with `written`'s error
  /// for its action (none: left waiting), one that wasn't with `unwritten`, by default
  /// ``HandlerNotRunning``, as it can go to another process
  /// (docs/extensions/extension-protocol.md § "Processes" - one that exits between
  /// requests fails nothing).
  func failPending(
    unwritten: (any Error)? = HandlerNotRunning(), written: ((String) -> any Error)?
  ) {
    let waiting = lock.withLock {
      pending.compactMap { id, entry in
        entry.outcome == nil ? (id, entry.action, entry.written) : nil
      }
    }
    for (id, action, wasWritten) in waiting {
      if wasWritten, let written {
        resolve(id, with: .failure(written(action)))
      } else if !wasWritten, let unwritten {
        resolve(id, with: .failure(unwritten))
      }
    }
  }

  /// Writes a line on its writer queue, then tells `done` whether all of it was written.
  /// The request `marking` is marked written as its last byte is.
  func enqueue(
    _ line: String, marking id: String? = nil, done: @escaping @Sendable (Bool) -> Void
  ) {
    writer.async { [self] in
      done((try? write(line, marking: id)) != nil)
    }
  }

  /// A failure naming the handler, with the last lines it wrote.
  func failure(_ what: String) -> HandlerFailure {
    var message = "the handler \(implementation.shown) \(what)"
    let last = lock.withLock { lines }
    if !last.isEmpty {
      message += "\nits last lines:\n" + last.map { "  " + $0 }.joined(separator: "\n")
    }
    return HandlerFailure("handler-failed", message)
  }

  /// Its last lines of output, as they stand.
  package var lastLines: [String] { lock.withLock { lines } }

  /// Whether it may be sent a request: it hasn't exited (it isn't even a process that's
  /// ended and not yet seen to), closed its end or broken the protocol.
  package var isOpen: Bool {
    lock.withLock { exitedWith == nil && broken == nil && !peerClosed }
      && socketLock.withLock { socket >= 0 }
      && ProcessTableScan.facts(of: pid) != nil
  }

  /// How it ended, once it has. Waited for even in a cancelled task.
  package var ended: HandlerExit {
    get async {
      await exitEvent.wait()
      return lock.withLock { exitedWith ?? .exited(0) }
    }
  }

  /// How it ended, once it's reaped and what's left of its session has ended too. Waited
  /// for even in a cancelled task.
  package var finished: HandlerExit {
    get async {
      await finishEvent.wait()
      return lock.withLock { finishedWith ?? .exited(0) }
    }
  }

  static func shown(_ duration: Duration) -> String {
    let seconds =
      Double(duration.components.seconds)
      + Double(duration.components.attoseconds) / 1e18
    return seconds == seconds.rounded() ? "\(Int(seconds)) s" : "\(seconds) s"
  }
}
