import Foundation
import WrappaExtensionKit
import WrappaTestSupport

/// A `HandlerServer` driven in-process through the kit's `HandlerConnection`, its sent
/// messages read back as lines, so an exchange reads as it does over descriptor 3.
final class InProcessChannel: @unchecked Sendable {
  private let lock = NSLock()
  private var received: [String] = []
  private var connection: HandlerConnection!

  init(server: HandlerServer) {
    connection = HandlerConnection(server: server) { [weak self] line in
      guard let self else { return }
      self.lock.withLock { self.received.append(line) }
    }
  }

  /// A message from wrappa's side.
  func send(_ message: WrappaTestSupport.JSONValue) async throws {
    connection.receive(message.description)
  }

  /// The next message the handler sent, or nil when none comes within `limit`.
  func receive(within limit: Duration = .seconds(10)) async throws
    -> WrappaTestSupport.JSONValue?
  {
    let deadline = ContinuousClock.now + limit
    while ContinuousClock.now < deadline {
      let line: String? = lock.withLock { received.isEmpty ? nil : received.removeFirst() }
      if let line { return try WrappaTestSupport.JSONValue(text: line) }
      // Waiting for the server's task to send, not for something to happen.
      try await Task.sleep(for: .milliseconds(5))
    }
    return nil
  }

  /// wrappa closing its end.
  func close() async {
    connection.end()
  }
}
