import Foundation
import Synchronization
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner

/// A `Wrappa`'s executable handlers: the signatures they've given, cached for as long as
/// it lives, against the implementation's checksum, provider and name, and the private
/// copies pinned ones run from (docs/extensions/protocol/messages.md § "Processes";
/// docs/extensions/executable-handlers.md § "When it's asked").
///
/// Their processes are kept by a pool for each operation, which ends them all as it
/// ends (``operation(_:)``), so none outlives the lint, plan, build or launch that
/// started it, however long the `Wrappa` lives
/// (docs/internals/handlers.md § "A handler's socket").
final class HandlerHost: Sendable {
  let limits: TimeLimits
  let copies = HandlerCopies()
  private let signatures = Mutex<[SignatureKey: JSONValue]>([:])
  private let log: @Sendable (LogEntry.Level, String) -> Void
  /// The pool `Wrappa`'s internal hooks (`handlerAsking`) ask through, until
  /// `endHandlers` ends it: one operation spanning the hooks' calls.
  private let hooks: Mutex<HandlerPool?> = Mutex(nil)
  /// The caller's in-process types (docs/swift-api.md § "In-process handlers").
  private let inProcess: [any WrappaHandler.Type]
  /// What a core module's handlers are given as their environment while asked, as its
  /// work is at build: a debug build's test stand-ins (`Configuration.coreModuleEnvironment`).
  private let coreEnvironment: [String: String]

  /// How long a handler has to answer `hello`, an asking action, and a runner's `stop`.
  struct TimeLimits: Sendable {
    var hello: Duration
    var asking: Duration
    /// A minute (docs/extensions/protocol/actions.md § "Stopping a started process").
    var stop: Duration = .seconds(60)
    /// A minute (docs/extensions/protocol/actions.md § "Watching").
    var unwatch: Duration = .seconds(60)

    /// A minute for `hello`, and for an asking action
    /// (docs/extensions/protocol/messages.md § "Processes"). A debug build reads both
    /// from `WRAPPA_TEST_HANDLER_TIMEOUT`, in seconds, so tests needn't wait them out.
    static var standard: TimeLimits {
      #if DEBUG
        if let text = ProcessInfo.processInfo.environment["WRAPPA_TEST_HANDLER_TIMEOUT"],
          let seconds = Double(text)
        {
          return TimeLimits(
            hello: .seconds(seconds), asking: .seconds(seconds), stop: .seconds(seconds),
            unwatch: .seconds(seconds))
        }
      #endif
      return TimeLimits(hello: HandlerProcess.helloTimeLimit, asking: .seconds(60))
    }
  }

  private struct SignatureKey: Hashable {
    var implementation: String
    var provider: Provider
    var name: String?
  }

  init(
    limits: TimeLimits, inProcess: [any WrappaHandler.Type] = [],
    coreEnvironment: [String: String] = [:],
    log: @escaping @Sendable (LogEntry.Level, String) -> Void
  ) {
    self.limits = limits
    self.inProcess = inProcess
    self.coreEnvironment = coreEnvironment
    self.log = log
  }

  /// A line in the `handlers` log: a watch's output, or a warning about one.
  func logLine(_ level: LogEntry.Level, _ message: String) {
    log(level, message)
  }

  deinit {
    // A backstop: a `Wrappa` let go of with its hooks' processes still running. The copies
    // they run from are removed once they've ended, not under them.
    if let pool = hooks.withLock({ $0 }) {
      let copies = copies
      Task {
        await pool.close()
        withExtendedLifetime(copies) {}
      }
    }
  }

  /// A new pool, for one operation; `refused` is set when a program can't be asked, as the
  /// caller is in a sandbox.
  func makePool(refused: StartedFlag? = nil) -> HandlerPool {
    let limits = limits
    let log = log
    let coreEnvironment = coreEnvironment
    return HandlerPool(timeLimit: limits.asking) { implementation, sandbox in
      let shown = implementation.shown
      if CallerSandbox.isSandboxed, sandbox != nil, implementation.core == nil {
        refused?.set()
        throw HandlerFailure(
          "handler-failed", "\(CallerSandbox.error("the handler \(shown) runs").summary)")
      }
      var environment: [String: String] = [:]
      #if DEBUG
        if implementation.core != nil { environment = coreEnvironment }
      #endif
      let process = try await HandlerChannels.start(
        implementation: implementation, sandbox: sandbox, environment: environment,
        log: { line in log(.info, "\(shown): \(line)") }, helloTimeLimit: limits.hello)
      log(
        .debug,
        "\(shown): started" + (process.processID.map { ", as process \($0)" } ?? ", in-process"))
      return process
    }
  }

  /// Runs an operation (a lint, a plan, a build) with a pool of its own, closed as it
  /// ends, however it ends: every handler process it started is ended.
  func operation<T>(_ body: (OperationHandlers) async throws -> T) async throws -> T {
    let refused = StartedFlag()
    let pool = makePool(refused: refused)
    let result: Result<T, any Error>
    do {
      result = .success(try await body(OperationHandlers(host: self, pool: pool)))
    } catch {
      result = .failure(error)
    }
    await pool.close()
    // Whatever the operation made of a handler it couldn't ask, that's why.
    if refused.isSet { throw CallerSandbox.error("the `.wap` file's handlers run") }
    return try result.get()
  }

  /// The hooks' pool, made when it's first needed.
  var hooksPool: HandlerPool {
    hooks.withLock { pool in
      if let pool { return pool }
      let made = makePool()
      pool = made
      return made
    }
  }

  /// Ends the hooks' pool's processes; a later call starts a new pool.
  func endHooks() async {
    if let pool = hooks.withLock({ pool in
      defer { pool = nil }
      return pool
    }) {
      await pool.close()
    }
  }

  func ask(
    _ implementation: HandlerImplementation, provider: Provider, action: String,
    phase: ProtocolPhase, name: String?, properties: [String: JSONValue], in pool: HandlerPool
  ) async throws -> JSONValue {
    // docs/extensions/protocol/actions.md § "Signatures" - cached against the
    // implementation's checksum, so it's asked again when the program changes. One given
    // with no checksum (in-process, or in tests) can't say it hasn't, so it isn't cached.
    let key = implementation.checksum.map {
      SignatureKey(implementation: $0, provider: provider, name: name)
    }
    if action == "signature", let key, let cached = signatures.withLock({ $0[key] }) {
      return cached
    }
    let answer: HandlerAnswer
    do {
      if let served = try await answerInProcess(
        implementation, provider: provider, action: action, phase: phase, name: name,
        properties: properties, in: pool)
      {
        answer = served
      } else {
        log(.debug, "\(implementation.shown): sending \(action), \(name ?? provider.rawValue)")
        answer = try await pool.ask(
          implementation, sandbox: .planning, provider: provider, action: action, phase: phase,
          name: provider.registersNames ? name : nil, properties: properties)
      }
    } catch let failure as HandlerFailure {
      throw failure
    } catch let broken as HandlerProtocolError {
      throw HandlerFailure("handler-failed", broken.message)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw HandlerFailure(
        "handler-failed", "the handler \(implementation.shown) couldn't be asked: \(error)")
    }
    if let error = answer.error {
      // A core module's refusal may carry a check id of its own (docs/cli.md § "Check ids"),
      // its message its own; a third party's is always `refused`.
      if implementation.core != nil, let check = answer.response["check"]?.stringValue {
        throw HandlerFailure(check, error)
      }
      var message = "the handler \(implementation.shown) refused \(action): \(error)"
      if !answer.lastLines.isEmpty {
        message +=
          "\nits last lines:\n" + answer.lastLines.map { "  " + $0 }.joined(separator: "\n")
      }
      throw HandlerFailure("refused", message)
    }
    if action == "signature", let key { signatures.withLock { $0[key] = answer.response } }
    return answer.response
  }
}

extension HandlerHost {
  /// The actions answered in-process; `execute`, `download` and `watch` always go to the
  /// program (docs/swift-api.md § "In-process handlers" - only the asking actions).
  static let askingActions: Set<String> = ["signature", "describe", "match", "resolve"]

  /// An asking action answered by a caller's own type, when one serves its provider and
  /// name, its revision is the program's and the program's `hello` lists it as serving
  /// that provider and name, the program started for its `hello`; or nil, for the
  /// program to be asked (docs/swift-api.md § "In-process handlers").
  func answerInProcess(
    _ implementation: HandlerImplementation, provider: Provider, action: String,
    phase: ProtocolPhase, name: String?, properties: [String: JSONValue], in pool: HandlerPool
  ) async throws -> HandlerAnswer? {
    guard Self.askingActions.contains(action) else { return nil }
    let name = provider.registersNames ? name : nil
    let candidates = inProcess.filter {
      $0.revision != nil
        && HandlerServer(handlers: [$0], revision: nil).serves(provider, name: name)
    }
    guard !candidates.isEmpty else { return nil }
    let hello = try await pool.hello(of: implementation, sandbox: .planning)
    // A type answers only for the program when the program serves that very type: the
    // same identity, for the same provider and name, and the same revision. A program
    // that lists none (one not built on the kit) is never answered for.
    guard let revision = hello.revision,
      let type = candidates.first(where: { type in
        type.revision == revision
          && hello.serves.contains {
            $0.serves(
              HandlerMessage.Served.identity(of: type), provider: provider, name: name)
          }
      })
    else { return nil }
    log(.debug, "\(implementation.shown): answering \(action) in-process, at \(revision)")
    let response = await HandlerServer(handlers: [type], revision: revision).answer(
      HandlerRequest(
        id: "in-process", provider: provider, action: action, phase: phase, name: name,
        properties: properties),
      peer: AskingPeer())
    return HandlerAnswer(response: .object(response.properties), lastLines: [])
  }
}

/// What an in-process type's asking action could send a request through: nothing, as
/// only `execute`, `download` and `watch` send requests, and they're the program's.
private struct AskingPeer: HandlerPeer {
  func request(_ action: String, _ properties: [String: JSONValue]) async throws
    -> [String: JSONValue]
  {
    throw HandlerFailure("handler-failed", "an asking action sends no \(action) request")
  }
}

/// What one operation asks handlers through: the host's cache, the operation's pool.
struct OperationHandlers: HandlerAsking {
  let host: HandlerHost
  let pool: HandlerPool

  func ask(
    _ implementation: HandlerImplementation, provider: Provider, action: String,
    phase: ProtocolPhase, name: String?, properties: [String: JSONValue]
  ) async throws -> JSONValue {
    try await host.ask(
      implementation, provider: provider, action: action, phase: phase, name: name,
      properties: properties, in: pool)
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
      paths: access.paths.map { Access.realPathText($0) }
        + (access.anyPath ? ["*"] : []),
      requests: access.requests)
    do {
      return try HandlerImplementation.read(
        path: path, checksum: checksum, folder: folder, access: planning,
        arch: (configuration.mac ?? Mac.this).arch, searchPath: configuration.searchPath.folders,
        copies: handlers.copies,
        core: configuration.includedCoreModules.values.map(\.handlerSet))
    } catch {
      throw WrappaError.problems([error.problem])
    }
  }

  /// What the planner asks handlers through, failing as the API fails: with `problems`.
  /// Its calls are one operation, until `endHandlers`.
  var handlerAsking: CallerHandlerAsking {
    CallerHandlerAsking(asking: OperationHandlers(host: handlers, pool: handlers.hooksPool))
  }

  /// Ends every handler process `handlerAsking` started: closing its end of descriptor
  /// 3, then `SIGTERM`, then `SIGKILL` (docs/extensions/protocol/messages.md
  /// § "Processes"), as an operation ends.
  func endHandlers() async {
    await handlers.endHooks()
  }

  /// The same `Wrappa`, its handlers given `limit` to answer `hello`, the other limits
  /// the standard ones: a test's, as a full run starts so many new programs at once that
  /// one can be slow to start and answer.
  @_spi(Testing) public func withHelloTimeLimit(_ limit: Duration) throws -> Wrappa {
    var limits = HandlerHost.TimeLimits.standard
    limits.hello = limit
    return try Wrappa(configuration: configuration, handlerTimeLimits: limits)
  }

  /// The same `Wrappa`, its handlers given `limit` for each asking action, `stop` and
  /// `unwatch`, and `hello` its own (a minute unless given): a test's, so cases running
  /// at once don't shorten each other's. `hello` keeps its minute unless a case is about
  /// it, as a new handler can be slow to start while a full run starts many at once.
  func withHandlerTimeLimit(_ limit: Duration?, hello: Duration? = nil) throws -> Wrappa {
    let standard = HandlerHost.TimeLimits.standard
    let action = limit ?? standard.asking
    return try Wrappa(
      configuration: configuration,
      handlerTimeLimits: HandlerHost.TimeLimits(
        hello: hello ?? HandlerProcess.helloTimeLimit, asking: action,
        stop: limit ?? standard.stop, unwatch: limit ?? standard.unwatch))
  }
}

/// ``HandlerHost`` asked as a caller asks: a failure is `problems`.
struct CallerHandlerAsking: Sendable {
  let asking: OperationHandlers

  func ask(
    _ implementation: HandlerImplementation, provider: String, action: String, phase: String,
    name: String?, properties: JSONValue
  ) async throws -> JSONValue {
    do {
      return try await asking.ask(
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
