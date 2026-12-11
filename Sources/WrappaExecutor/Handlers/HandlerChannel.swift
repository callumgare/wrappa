import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What wrappa sends a handler's requests through: a program's process, spoken to over
/// descriptor 3, or a core module's handlers, served in-process
/// (docs/extensions/executable-handlers.md § "Registering one" - a core module's;
/// docs/implementation-notes.md § "Core modules: generated Swift").
package protocol HandlerChannel: AnyObject, Sendable {
  var implementation: HandlerImplementation { get }
  /// The revision its `hello` gave, or a core module's.
  var revision: String? { get }
  /// The kit types it serves, as its `hello` listed them.
  var serves: [HandlerMessage.Served] { get }
  /// Whether it may be sent a request.
  var isOpen: Bool { get }
  /// Its last lines of output, for a failure to show.
  var lastLines: [String] { get }
  /// Its process's pid: none in-process.
  var processID: pid_t? { get }
  /// Sends a request and waits for its response, as ``HandlerProcess/send`` does.
  func request(
    provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue], responder: (any HandlerResponder)?,
    timeLimit: Duration?, assigned: (@Sendable (String) -> Void)?
  ) async throws -> HandlerAnswer
  /// Ends it, and what its work started but what's spared, and returns once they have.
  func endChannel() async
  /// Leaves what `spared` gives alone when it's ended.
  func spare(_ spared: @escaping @Sendable () -> Set<pid_t>)
  /// A failure naming the handler, with its last lines.
  func failure(_ what: String) -> HandlerFailure
}

extension HandlerChannel {
  package func send(
    provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue], responder: (any HandlerResponder)? = nil,
    timeLimit: Duration? = nil, assigned: (@Sendable (String) -> Void)? = nil
  ) async throws -> HandlerAnswer {
    try await request(
      provider: provider, action: action, phase: phase, name: name, properties: properties,
      responder: responder, timeLimit: timeLimit, assigned: assigned)
  }
}

extension HandlerProcess: HandlerChannel {
  package var processID: pid_t? { pid }

  package func request(
    provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue], responder: (any HandlerResponder)?,
    timeLimit: Duration?, assigned: (@Sendable (String) -> Void)?
  ) async throws -> HandlerAnswer {
    try await send(
      provider: provider, action: action, phase: phase, name: name, properties: properties,
      responder: responder, timeLimit: timeLimit, assigned: assigned)
  }

  package func endChannel() async {
    await end()
  }
}

package enum HandlerChannels {
  /// Starts a handler as ``HandlerProcess/start`` does: a core module's is served
  /// in-process, its programs run as a program's would be, in `sandbox`.
  package static func start(
    implementation: HandlerImplementation, sandbox: HandlerSandbox?,
    environment: [String: String], log: @escaping @Sendable (String) -> Void,
    output: (@Sendable (OutputStream, String) -> Void)? = nil,
    temporaryRoot: URL = FileManager.default.temporaryDirectory,
    helloTimeLimit: Duration = .seconds(10),
    waitingFor: (@Sendable (String?) async -> Void)? = nil
  ) async throws -> any HandlerChannel {
    if let core = implementation.core {
      try Task.checkCancellation()
      return try CoreHandlerSession(
        set: core, implementation: implementation, sandbox: sandbox, environment: environment,
        log: log, output: output,
        temporaryRoot: temporaryRoot, waitingFor: waitingFor)
    }
    return try await HandlerProcess.start(
      implementation: implementation, sandbox: sandbox, environment: environment, log: log,
      output: output, temporaryRoot: temporaryRoot, helloTimeLimit: helloTimeLimit)
  }
}
