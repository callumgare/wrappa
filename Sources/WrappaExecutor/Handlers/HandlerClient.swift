import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What answers a handler's own requests while wrappa waits for one of its responses
/// (docs/extensions/extension-protocol.md § "The handler's requests"). `answer` hands
/// each to the method for its action; one that isn't given is refused.
package protocol HandlerResponder: Sendable {
  /// The properties of the response to a request of the handler's: throwing answers it
  /// with `error`.
  func answer(_ request: HandlerRequest) async throws -> [String: JSONValue]

  /// A `call`: runs an instruction, as a step of the handler's step, and gives its
  /// response's properties (`ok`, and what the instruction gives).
  func call(instruction: String, options: JSONValue, arguments: JSONValue) async throws
    -> JSONValue
}

/// Why wrappa refused one of a handler's own requests.
package struct HandlerRequestRefused: Error, Sendable, CustomStringConvertible {
  package var description: String
}

extension HandlerResponder {
  package func answer(_ request: HandlerRequest) async throws -> [String: JSONValue] {
    switch request.action {
    case "call":
      guard let instruction = request.properties["instruction"]?.stringValue else {
        throw HandlerRequestRefused(description: "a call names its instruction")
      }
      let answer = try await call(
        instruction: instruction, options: request.properties["options"] ?? [],
        arguments: request.properties["arguments"] ?? [])
      return answer.objectValue ?? ["ok": true]
    default:
      throw HandlerRequestRefused(
        description: "wrappa answers no \(request.action) request here")
    }
  }

  package func call(instruction: String, options: JSONValue, arguments: JSONValue)
    async throws -> JSONValue
  {
    throw HandlerRequestRefused(description: "a call can only be made while a step runs")
  }
}

/// Asks one handler process, giving the whole response.
package struct HandlerClient: Sendable {
  package let process: any HandlerChannel
  package var timeLimit: Duration?

  package init(process: any HandlerChannel, timeLimit: Duration? = nil) {
    self.process = process
    self.timeLimit = timeLimit
  }

  /// Asks it something it answers by itself: a request of its own breaks the protocol.
  package func ask(
    provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue]
  ) async throws -> JSONValue {
    try await process.send(
      provider: provider, action: action, phase: phase, name: name, properties: properties,
      timeLimit: timeLimit
    ).response
  }

  /// Has it do work, answering its own requests with `responder` meanwhile.
  package func work(
    provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue], responder: any HandlerResponder
  ) async throws -> JSONValue {
    try await process.send(
      provider: provider, action: action, phase: phase, name: name, properties: properties,
      responder: responder, timeLimit: timeLimit
    ).response
  }
}

/// The processes of executable handlers, kept between requests: each is asked again
/// while it lives (docs/extensions/extension-protocol.md § "Processes"). A request is
/// sent to a process of its implementation and sandbox that isn't answering another,
/// or to a new one, so a request made while another waits (as a `call` can) never waits
/// for it. One that's gone by the time it's sent to (it exited between requests) is
/// replaced, and the request sent again, once.
///
/// One serves one operation (a lint, a plan, a build, a launch), which closes it as it
/// ends: every process it started is ended, and it starts no more
/// (docs/implementation-notes.md § "A handler's socket" - a pool for each operation).
package actor HandlerPool {
  package typealias Starter =
    @Sendable (HandlerImplementation, HandlerSandbox?) async throws -> any HandlerChannel

  private struct Key: Hashable {
    var implementation: HandlerImplementation
    var sandbox: HandlerSandbox?
  }

  private let start: Starter
  private let timeLimit: Duration?
  private var idle: [Key: [any HandlerChannel]] = [:]
  /// The processes it started that it hasn't begun to end.
  private var live: [ObjectIdentifier: any HandlerChannel] = [:]
  /// Those it's ending, until they've ended: closing waits for them too.
  private var ending: [ObjectIdentifier: Task<Void, Never>] = [:]
  /// How many it's starting: one started as it closes is ended before closing returns.
  private var starting = 0
  /// Closing, waiting until nothing is starting or ending.
  private var closing: [CheckedContinuation<Void, Never>] = []
  private var closed = false

  package init(timeLimit: Duration? = nil, start: @escaping Starter) {
    self.start = start
    self.timeLimit = timeLimit
  }

  /// How many processes it has started and not ended: for tests.
  package var liveCount: Int { live.count + ending.count }

  /// Sends a request and gives its answer. A process that failed or broke the protocol
  /// is ended, not asked again. Throws `CancellationError` once it's closed, or when the
  /// task is cancelled.
  package func ask(
    _ implementation: HandlerImplementation, sandbox: HandlerSandbox?, provider: Provider?,
    action: String, phase: ProtocolPhase?, name: String?, properties: [String: JSONValue],
    responder: (any HandlerResponder)? = nil, timeLimit: Duration? = nil
  ) async throws -> HandlerAnswer {
    let key = Key(implementation: implementation, sandbox: sandbox)
    var tries = 0
    while true {
      tries += 1
      let process = try await take(key)
      do {
        let answer = try await process.send(
          provider: provider, action: action, phase: phase, name: name,
          properties: properties, responder: responder, timeLimit: timeLimit ?? self.timeLimit)
        give(process, back: key)
        return answer
      } catch is HandlerNotRunning {
        retire(process)
        if tries == 1 { continue }
        throw process.failure(
          "exited or closed its end before \(action) could be sent to it, in two processes")
      } catch {
        retire(process)
        throw error
      }
    }
  }

  /// The revision a process of the implementation gave in its `hello`'s reply, and the
  /// kit types it listed as served, one being started if none is waiting, and kept for
  /// what's sent next
  /// (docs/swift-api.md § "In-process handlers" - the program is always started).
  package func hello(of implementation: HandlerImplementation, sandbox: HandlerSandbox?)
    async throws -> (revision: String?, serves: [HandlerMessage.Served])
  {
    let key = Key(implementation: implementation, sandbox: sandbox)
    let process = try await take(key)
    give(process, back: key)
    return (process.revision, process.serves)
  }

  /// The process a request for `key` is sent to, started if none is waiting.
  private func take(_ key: Key) async throws -> any HandlerChannel {
    guard !closed else { throw CancellationError() }
    try Task.checkCancellation()
    // Any that ended while idle are done with.
    for (other, waiting) in idle {
      let open = waiting.filter(\.isOpen)
      for process in waiting where !open.contains(where: { $0 === process }) {
        retire(process)
      }
      idle[other] = open.isEmpty ? nil : open
    }
    if var waiting = idle[key], let process = waiting.popLast() {
      idle[key] = waiting.isEmpty ? nil : waiting
      return process
    }
    starting += 1
    defer {
      starting -= 1
      settle()
    }
    let process = try await start(key.implementation, key.sandbox)
    // Closed while it started (an actor's call can be interleaved at an await): it's
    // ended at once, not left running, and closing waits for it.
    live[ObjectIdentifier(process)] = process
    guard !closed else {
      retire(process)
      throw CancellationError()
    }
    return process
  }

  private func give(_ process: any HandlerChannel, back key: Key) {
    if process.isOpen && !closed {
      idle[key, default: []].append(process)
    } else {
      retire(process)
    }
  }

  /// Ends a process, in the background, and forgets it once it's ended.
  private func retire(_ process: any HandlerChannel) {
    let id = ObjectIdentifier(process)
    live[id] = nil
    guard ending[id] == nil else { return }
    ending[id] = Task {
      await process.endChannel()
      await self.forget(id)
    }
  }

  private func forget(_ id: ObjectIdentifier) {
    ending[id] = nil
    settle()
  }

  /// Lets closing return once nothing is starting or ending.
  private func settle() {
    guard starting == 0, ending.isEmpty, !closing.isEmpty else { return }
    let waiting = closing
    closing = []
    for waiter in waiting { waiter.resume() }
  }

  /// Ends every process it started, as its operation ends, and starts no more: a request
  /// after it throws `CancellationError`. Returns once every one has ended, one that was
  /// starting as it closed included.
  package func close() async {
    closed = true
    idle = [:]
    for process in live.values { retire(process) }
    guard starting > 0 || !ending.isEmpty else { return }
    await withCheckedContinuation { closing.append($0) }
  }
}
