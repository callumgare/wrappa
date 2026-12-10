import Foundation
import Synchronization
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner

/// A `Wrappa`'s executable handlers: their processes, kept between requests, and the
/// signatures they've given, cached for as long as it lives, against the implementation's
/// checksum, provider and name (docs/extensions/extension-protocol.md § "Processes";
/// docs/extensions/executable-handlers.md § "When it's asked").
final class HandlerHost: HandlerAsking, Sendable {
  let pool: HandlerPool
  let limits: TimeLimits
  private let signatures = Mutex<[SignatureKey: JSONValue]>([:])
  private let log: @Sendable (LogEntry.Level, String) -> Void

  /// How long a handler has to answer `hello`, and an asking action.
  struct TimeLimits: Sendable {
    var hello: Duration
    var asking: Duration

    /// 10 seconds for `hello`, 60 for an asking action
    /// (docs/extensions/extension-protocol.md § "Processes"). A debug build reads both
    /// from `WRAPPA_TEST_HANDLER_TIMEOUT`, in seconds, so tests needn't wait them out.
    static var standard: TimeLimits {
      #if DEBUG
        if let text = ProcessInfo.processInfo.environment["WRAPPA_TEST_HANDLER_TIMEOUT"],
          let seconds = Double(text)
        {
          return TimeLimits(hello: .seconds(seconds), asking: .seconds(seconds))
        }
      #endif
      return TimeLimits(hello: .seconds(10), asking: .seconds(60))
    }
  }

  private struct SignatureKey: Hashable {
    var implementation: String
    var provider: Provider
    var name: String?
  }

  init(limits: TimeLimits, log: @escaping @Sendable (LogEntry.Level, String) -> Void) {
    self.limits = limits
    self.log = log
    pool = HandlerPool(timeLimit: limits.asking) { implementation, sandbox in
      let shown = implementation.shown
      let process = try await HandlerProcess.start(
        implementation: implementation, sandbox: sandbox, environment: [:],
        log: { line in log(.info, "\(shown): \(line)") }, helloTimeLimit: limits.hello)
      log(.debug, "\(shown): started, as process \(process.pid)")
      return process
    }
  }

  func ask(
    _ implementation: HandlerImplementation, provider: Provider, action: String,
    phase: ProtocolPhase, name: String?, properties: [String: JSONValue]
  ) async throws -> JSONValue {
    let key = SignatureKey(
      implementation: implementation.checksum ?? implementation.program.path(percentEncoded: false),
      provider: provider, name: name)
    if action == "signature", let cached = signatures.withLock({ $0[key] }) {
      return cached
    }
    log(.debug, "\(implementation.shown): sending \(action), \(name ?? provider.rawValue)")
    let answer: HandlerAnswer
    do {
      answer = try await pool.ask(
        implementation, sandbox: .planning, provider: provider, action: action, phase: phase,
        name: provider.registersNames ? name : nil, properties: properties)
    } catch let failure as HandlerFailure {
      throw failure
    } catch let broken as HandlerProtocolError {
      throw HandlerFailure("handler-failed", broken.message)
    } catch {
      throw HandlerFailure(
        "handler-failed", "the handler \(implementation.shown) couldn't be asked: \(error)")
    }
    if let error = answer.error {
      var message = "the handler \(implementation.shown) refused \(action): \(error)"
      if !answer.lastLines.isEmpty {
        message +=
          "\nits last lines:\n" + answer.lastLines.map { "  " + $0 }.joined(separator: "\n")
      }
      throw HandlerFailure("refused", message)
    }
    if action == "signature" { signatures.withLock { $0[key] = answer.response } }
    return answer.response
  }
}

extension Wrappa {
  /// A handler's implementation, read as a `REGISTER` line reads it, with what the build
  /// may read (docs/extensions/executable-handlers.md § "Registering one"). Its artifact
  /// bundle's variant is the one for the Mac planned for.
  func handlerImplementation(
    path: String, checksum: String?, folder: URL, access: BuildRequest.Access
  ) async throws -> HandlerImplementation {
    let planning = Access(
      paths: access.paths.map { $0.standardizedFileURL.path(percentEncoded: false) }
        + (access.anyPath ? ["*"] : []),
      requests: access.requests)
    do {
      return try HandlerImplementation.read(
        path: path, checksum: checksum, folder: folder, access: planning,
        arch: (configuration.mac ?? Mac.this).arch, searchPath: configuration.searchPath.folders)
    } catch {
      throw WrappaError.problems([error.problem])
    }
  }

  /// What the planner asks handlers through, failing as the API fails: with `problems`.
  var handlerAsking: CallerHandlerAsking { CallerHandlerAsking(host: handlers) }

  /// Ends every handler process this `Wrappa` started: closing its end of descriptor 3,
  /// then `SIGTERM`, then `SIGKILL` (docs/extensions/extension-protocol.md § "Processes").
  func endHandlers() async {
    await handlers.pool.endAll()
  }

  /// The same `Wrappa`, its handlers given `limit` to answer `hello` and each asking
  /// action: a test's, so cases running at once don't shorten each other's.
  func withHandlerTimeLimit(_ limit: Duration) throws -> Wrappa {
    try Wrappa(
      configuration: configuration,
      handlerTimeLimits: HandlerHost.TimeLimits(hello: limit, asking: limit))
  }
}

/// ``HandlerHost`` asked as a caller asks: a failure is `problems`.
struct CallerHandlerAsking: Sendable {
  let host: HandlerHost

  func ask(
    _ implementation: HandlerImplementation, provider: String, action: String, phase: String,
    name: String?, properties: JSONValue
  ) async throws -> JSONValue {
    do {
      return try await host.ask(
        implementation, provider: Provider(rawValue: provider), action: action,
        phase: ProtocolPhase(rawValue: phase), name: name,
        properties: properties.objectValue ?? [:])
    } catch let failure as HandlerFailure {
      throw WrappaError.problems([failure.problem])
    }
  }
}

extension HandlerFailure {
  var problem: Problem { Problem(check: check, message: message, location: nil) }
}
