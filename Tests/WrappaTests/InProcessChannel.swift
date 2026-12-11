import Foundation
import WrappaExtensionKit
import WrappaTestSupport

/// A `HandlerServer` driven in-process through the kit's `HandlerConnection`, its sent
/// messages read back as lines, so an exchange reads as it does over descriptor 3.
///
/// Waiting for the handler's next message waits on a condition, not a time: a line has
/// come, or nothing more can, as every request sent to it has been answered (`hello` is
/// answered as it's received). A deadline is only a backstop, long enough for a loaded Mac.
final class InProcessChannel: @unchecked Sendable {
  private let lock = NSLock()
  private var received: [String] = []
  /// The ids of wrappa's requests the handler hasn't answered yet.
  private var unanswered: Set<String> = []
  private var waiter: CheckedContinuation<Void, Never>?
  private var connection: HandlerConnection!

  init(server: HandlerServer, host: (any CoreWorkHost)? = nil) {
    connection = HandlerConnection(server: server, host: host) { [weak self] line in
      self?.handlerSent(line)
    }
  }

  private func handlerSent(_ line: String) {
    let waiting = lock.withLock {
      received.append(line)
      if let message = try? WrappaTestSupport.JSONValue(text: line),
        message["type"]?.stringValue == "response", let id = message["id"]?.stringValue
      {
        unanswered.remove(id)
      }
      defer { waiter = nil }
      return waiter
    }
    waiting?.resume()
  }

  /// A message from wrappa's side.
  func send(_ message: WrappaTestSupport.JSONValue) async throws {
    if message["type"]?.stringValue == "request", let id = message["id"]?.stringValue {
      lock.withLock { _ = unanswered.insert(id) }
    }
    connection.receive(message.description)
  }

  /// The next message the handler sent, or nil once nothing more can come: every request
  /// sent has been answered. `backstop` only bounds a handler that never answers.
  func receive(backstop: Duration = .seconds(300)) async throws
    -> WrappaTestSupport.JSONValue?
  {
    let deadline = ContinuousClock.now + backstop
    while true {
      let line: String?
      let more: Bool
      (line, more) = lock.withLock {
        received.isEmpty ? (nil, !unanswered.isEmpty) : (received.removeFirst(), true)
      }
      if let line { return try WrappaTestSupport.JSONValue(text: line) }
      guard more, ContinuousClock.now < deadline else { return nil }
      await waitForLine(until: deadline)
    }
  }

  /// Returns once the handler sends a line, or at the deadline.
  private func waitForLine(until deadline: ContinuousClock.Instant) async {
    let timer = Task { [weak self] in
      try? await Task.sleep(until: deadline, clock: .continuous)
      self?.wake()
    }
    defer { timer.cancel() }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let now = lock.withLock {
        if !received.isEmpty || unanswered.isEmpty { return true }
        waiter = continuation
        return false
      }
      if now { continuation.resume() }
    }
  }

  private func wake() {
    let waiting = lock.withLock {
      defer { waiter = nil }
      return waiter
    }
    waiting?.resume()
  }

  /// wrappa closing its end.
  func close() async {
    connection.end()
  }
}
