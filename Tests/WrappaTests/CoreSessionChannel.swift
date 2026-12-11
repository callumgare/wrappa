import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaTestSupport

/// What an exchange is played through in-process: the kit's `HandlerConnection`, as a
/// program's `main` drives it, or a core module's `CoreHandlerSession`, as wrappa does.
protocol ExchangeChannel: Sendable {
  func send(_ message: WrappaTestSupport.JSONValue) async throws
  func receive(backstop: Duration) async throws -> WrappaTestSupport.JSONValue?
  func close() async
}

extension InProcessChannel: ExchangeChannel {}

/// A core module's handlers asked as the builder, the launcher and `wrappa module` ask
/// them: each request of the exchange's sent through `CoreHandlerSession.request`, which
/// answers it with the kit's server and a `CorePeer`, the handler's own requests answered
/// by a responder from the exchange's lines. What the handler says reads as lines, as it
/// does over descriptor 3: its requests as they're asked, and each response under the
/// exchange's id for the request (the session numbers its own). There's no `hello`
/// in-process, so an exchange's `hello` lines are left out by the player.
final class CoreSessionChannel: ExchangeChannel, @unchecked Sendable {
  private let session: CoreHandlerSession
  private let lock = NSLock()
  private var received: [String] = []
  /// The exchange's ids of requests sent that the session hasn't answered yet.
  private var unanswered: Set<String> = []
  /// The session's id for each request sent, by the exchange's id: an `unwatch` names its
  /// watch by the session's.
  private var sessionIDs: [String: String] = [:]
  /// The handler's own requests waiting for the exchange's responses, by their ids.
  private var asking:
    [String: CheckedContinuation<[String: WrappaExtensionKit.JSONValue], any Error>] = [:]
  private var waiter: CheckedContinuation<Void, Never>?
  private var tasks: [Task<Void, Never>] = []

  init(session: CoreHandlerSession) {
    self.session = session
  }

  private func handlerSent(_ line: String, answering id: String? = nil) {
    let waiting = lock.withLock {
      received.append(line)
      if let id { unanswered.remove(id) }
      defer { waiter = nil }
      return waiter
    }
    waiting?.resume()
  }

  func send(_ message: WrappaTestSupport.JSONValue) async throws {
    switch try HandlerMessage(line: message.description) {
    case .hello:
      break
    case .request(var request):
      let id = request.id
      lock.withLock {
        _ = unanswered.insert(id)
        if case .string(let watch)? = request.properties["watch"], let mapped = sessionIDs[watch] {
          request.properties["watch"] = .string(mapped)
        }
      }
      let responder = ExchangeResponder(channel: self)
      let session = session
      let task = Task {
        let line: String
        do {
          let answer = try await session.send(
            provider: request.provider, action: request.action, phase: request.phase,
            name: request.name, properties: request.properties, responder: responder,
            assigned: { [weak self] sessionID in
              self?.lock.withLock { self?.sessionIDs[id] = sessionID }
            })
          var response = answer.response
          if case .object(var object) = response {
            object["id"] = .string(id)
            response = .object(object)
          }
          line = response.jsonText
        } catch {
          line = HandlerMessage.response(.error(id, "\(error)")).line
        }
        self.handlerSent(line, answering: id)
      }
      lock.withLock { tasks.append(task) }
    case .response(let response):
      let continuation = lock.withLock { asking.removeValue(forKey: response.id) }
      if let error = response.error {
        continuation?.resume(throwing: ExchangeRefused(message: error))
      } else {
        continuation?.resume(returning: response.properties)
      }
    }
  }

  /// One of the handler's own requests, as a line, answered by the exchange's response.
  fileprivate func ask(_ request: HandlerRequest) async throws -> [String: WrappaExtensionKit
    .JSONValue]
  {
    try await withCheckedThrowingContinuation { continuation in
      lock.withLock { asking[request.id] = continuation }
      handlerSent(HandlerMessage.request(request).line)
    }
  }

  func receive(backstop: Duration = .seconds(300)) async throws
    -> WrappaTestSupport.JSONValue?
  {
    let deadline = ContinuousClock.now + backstop
    while true {
      let (line, more) = lock.withLock {
        received.isEmpty ? (nil, !unanswered.isEmpty) : (received.removeFirst(), true)
      }
      if let line { return try WrappaTestSupport.JSONValue(text: line) }
      guard more, ContinuousClock.now < deadline else { return nil }
      let timer = Task { [weak self] in
        try? await Task.sleep(until: deadline, clock: .continuous)
        self?.wake()
      }
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let now = lock.withLock {
          if !received.isEmpty || unanswered.isEmpty { return true }
          waiter = continuation
          return false
        }
        if now { continuation.resume() }
      }
      timer.cancel()
    }
  }

  private func wake() {
    let waiting = lock.withLock {
      defer { waiter = nil }
      return waiter
    }
    waiting?.resume()
  }

  /// wrappa ending the session, as a step's end does.
  func close() async {
    let pending = lock.withLock {
      defer { asking = [:] }
      return Array(asking.values)
    }
    for continuation in pending {
      continuation.resume(throwing: ExchangeRefused(message: "the exchange ended"))
    }
    await session.endChannel()
    for task in lock.withLock({ tasks }) { await task.value }
  }
}

/// Answers a core handler's own requests from the exchange, as wrappa's responder would.
private struct ExchangeResponder: HandlerResponder {
  let channel: CoreSessionChannel

  func answer(_ request: HandlerRequest) async throws -> [String: WrappaExtensionKit.JSONValue] {
    try await channel.ask(request)
  }
}

/// An exchange's response refusing one of the handler's own requests.
private struct ExchangeRefused: Error, CustomStringConvertible {
  let message: String
  var description: String { message }
}
