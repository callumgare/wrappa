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
  package let process: HandlerProcess
  package var timeLimit: Duration?

  package init(process: HandlerProcess, timeLimit: Duration? = nil) {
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
package actor HandlerPool {
  package typealias Starter =
    @Sendable (HandlerImplementation, HandlerSandbox?) async throws -> HandlerProcess

  private struct Key: Hashable {
    var implementation: HandlerImplementation
    var sandbox: HandlerSandbox?
  }

  private let start: Starter
  private let timeLimit: Duration?
  private var idle: [Key: [HandlerProcess]] = [:]
  private var started: [HandlerProcess] = []

  package init(timeLimit: Duration? = nil, start: @escaping Starter) {
    self.start = start
    self.timeLimit = timeLimit
  }

  /// Sends a request and gives its answer. A process that failed or broke the protocol
  /// is ended, not asked again.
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
      } catch is HandlerNotRunning where tries == 1 {
        Task { await process.end() }
        continue
      } catch {
        Task { await process.end() }
        throw error
      }
    }
  }

  /// The process a request for `key` is sent to, started if none is waiting.
  private func take(_ key: Key) async throws -> HandlerProcess {
    while var waiting = idle[key], !waiting.isEmpty {
      let process = waiting.removeLast()
      idle[key] = waiting
      if process.isOpen { return process }
      Task { await process.end() }
    }
    let process = try await start(key.implementation, key.sandbox)
    started.append(process)
    return process
  }

  private func give(_ process: HandlerProcess, back key: Key) {
    if process.isOpen {
      idle[key, default: []].append(process)
    } else {
      Task { await process.end() }
    }
  }

  /// Ends every process it started, as a build or launch ends.
  package func endAll() async {
    let processes = started
    started = []
    idle = [:]
    await withTaskGroup(of: Void.self) { group in
      for process in processes { group.addTask { await process.end() } }
    }
  }
}
