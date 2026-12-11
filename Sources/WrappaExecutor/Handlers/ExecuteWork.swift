import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// Answers an execute step's own requests while its work runs: each `call` the next one
/// declared, each `download` one declared (or any, with `unlisted-downloads`), each
/// `trigger` a signal its use declared with data that fits it, `started` and `ready` as
/// its step declared them. Anything else is answered with an `error`, and fails the step
/// once its work ends, whatever the handler answers
/// (docs/extensions/extension-protocol.md § "The handler's requests").
package actor ExecuteResponder: HandlerResponder {
  /// How a declared call is run: by its position among the declared, giving the
  /// response's properties (`ok`, and on a failure `error` and `log`).
  package typealias CallRunner = @Sendable (Int) async -> [String: JSONValue]
  /// How a download is fetched: its path, its checksum, and whether it was declared (one
  /// that wasn't is checked against the build's rules first), giving the file.
  package typealias Fetcher = @Sendable (String, String?, Bool) async throws -> URL
  /// How a trigger reaches the signals: the signal's name, as the handler gives it, and
  /// its data, checked already.
  package typealias Trigger = @Sendable (String, JSONValue) async throws -> Void
  /// How a mount type's place step has a path it sent set aside, once it's checked.
  package typealias SetAside = @Sendable (String) async throws -> Void

  let rules: ExecuteRules
  let runCall: CallRunner
  let fetch: Fetcher
  let trigger: Trigger
  /// Who it answers for, as failures name it.
  let named: String
  private var nextCall = 0
  /// The action of the request being answered, but a trigger.
  private var inFlight: String?
  private var violations: [String] = []
  /// Each of `violations` as the handler was answered: what it may not learn left out.
  private var violationsTold: [String] = []
  private var fetched: [String: URL] = [:]
  private var startedSent = false
  private var readySent = false
  /// What a command runner's process step tells wrappa as it goes: the program it
  /// started, that it's ready, and the programs a `RUN`'s command started that belong to
  /// a started process.
  /// - docs/extensions/extension-protocol.md § "`started`: the process's program"
  /// - docs/extensions/extension-protocol.md § "`ready`: the process is ready"
  /// - docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs"
  private var hooks = ProcessHooks()
  /// Only a place step of a type that replaces its target may ask for set-aside.
  private var setAside: SetAside?

  package init(
    rules: ExecuteRules, named: String, runCall: @escaping CallRunner,
    fetch: @escaping Fetcher, trigger: @escaping Trigger
  ) {
    self.rules = rules
    self.named = named
    self.runCall = runCall
    self.fetch = fetch
    self.trigger = trigger
  }

  /// Hands on what the work says of its process, and the programs that belong to
  /// another.
  package func hook(_ hooks: ProcessHooks) {
    self.hooks = hooks
  }

  /// Lets a place step of a mount type that replaces its target ask for set-aside.
  package func allowSetAside(_ setAside: @escaping SetAside) {
    self.setAside = setAside
  }

  package func answer(_ request: HandlerRequest) async throws -> [String: JSONValue] {
    // docs/extensions/extension-protocol.md § "The handler's requests" - one at a time,
    // but a trigger, which may come while another waits for its answer. Checked and
    // taken before anything is awaited, as the actor takes requests in turn.
    let exclusive = request.action != "trigger"
    if exclusive {
      if let waiting = inFlight {
        throw refuse(
          "\(named) sent \(request.action) while its \(waiting) waited for its answer: a "
            + "handler sends one request at a time, but a trigger")
      }
      inFlight = request.action
    }
    defer { if exclusive { inFlight = nil } }
    do {
      switch request.action {
      case "call": return try await call(request.properties)
      case "download": return try await download(request.properties)
      case "trigger": return try await triggered(request.properties)
      case "started": return try await started(request.properties)
      case "ready": return try await ready()
      case "belongs-to": return try await belongsTo(request.properties)
      case "set-aside": return try await setAsideRequested(request.properties)
      default:
        throw refuse("asked for \(request.action), which wrappa answers no execute step")
      }
    } catch let refused as HandlerRequestRefused {
      throw refused
    } catch {
      // A download or a trigger that failed: answered with an error, and the step fails,
      // its failure as wrappa's own; the handler is told less where that would tell it
      // what it may not read (a file's hash).
      throw refuse("\(error)", answered: (error as? AnsweredToHandler)?.forHandler)
    }
  }

  /// Answered once the path is free; from any other step, an error that fails the step.
  /// See docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside".
  private func setAsideRequested(_ properties: [String: JSONValue]) async throws
    -> [String: JSONValue]
  {
    guard let setAside else {
      throw refuse(
        "\(named) asked for set-aside, which only a place step of a mount type that replaces "
          + "its target may")
    }
    guard let path = properties["path"]?.stringValue, path.hasPrefix("/") else {
      throw refuse("\(named) asked for set-aside with no absolute path")
    }
    try await setAside(path)
    return ["ok": true]
  }

  /// What failed the step, once its work has answered: each request refused, the calls it
  /// declared and never made, and a process step that never said what it started.
  package func failures() -> [String] {
    var found = violations
    if nextCall < rules.calls.count {
      let missing = rules.calls[nextCall...].map(ExecuteRules.shown)
      found.append(
        "\(named) answered without making the call\(missing.count == 1 ? "" : "s") it "
          + "declared: " + missing.joined(separator: "; "))
    }
    if rules.process && !startedSent {
      found.append("\(named) answered without sending started, though it's the process")
    }
    return found
  }

  private func refuse(_ message: String, answered: String? = nil) -> HandlerRequestRefused {
    violations.append(message)
    violationsTold.append(answered ?? message)
    return HandlerRequestRefused(description: answered ?? message)
  }

  /// A refusal that ends its work at once, rather than once it answers: it named a
  /// process wrappa would otherwise signal, and isn't let go on as if it hadn't.
  private func refuseFatally(_ message: String) -> HandlerRequestRefused {
    let refused = refuse(message)
    wasAborted = true
    aborted.signal()
    return refused
  }

  /// Whether a refusal ended its work at once.
  private(set) var wasAborted = false
  /// Happens when a refusal ends its work at once, or once its work has answered.
  nonisolated let aborted = OneTimeEvent()

  /// What failed the step, as a handler may be told it: each refusal as it was answered.
  package func failuresTold() -> [String] {
    violationsTold + failures().dropFirst(violations.count)
  }

  /// docs/extensions/extension-protocol.md § "`call`: running an instruction" - the next
  /// one declared, equal as JSON, and run as planned.
  private func call(_ properties: [String: JSONValue]) async throws -> [String: JSONValue] {
    let asked: JSONValue = [
      "instruction": properties["instruction"] ?? .null,
      "options": properties["options"] ?? [], "arguments": properties["arguments"] ?? [],
    ]
    guard nextCall < rules.calls.count else {
      throw refuse(
        "\(named) called \(ExecuteRules.shown(asked)), but declared no more calls"
          + (rules.calls.isEmpty
            ? ""
            : ": it declared " + rules.calls.map(ExecuteRules.shown).joined(separator: "; ")))
    }
    let expected = rules.calls[nextCall]
    guard expected == asked else {
      throw refuse(
        "\(named) called \(ExecuteRules.shown(asked)), which isn't the call it declared next: "
          + ExecuteRules.shown(expected))
    }
    let index = nextCall
    nextCall += 1
    return await runCall(index)
  }

  /// docs/extensions/extension-protocol.md § "`download`: getting a file" - one declared,
  /// or any with `unlisted-downloads`; asked for twice, downloaded once.
  private func download(_ properties: [String: JSONValue]) async throws -> [String: JSONValue] {
    guard let path = properties["path"]?.stringValue, !path.isEmpty else {
      throw refuse("\(named) asked for a download with no path")
    }
    if let got = fetched[path] { return ["path": .string(got.path(percentEncoded: false))] }
    // A path of the Mac's is compared written in full from the use's folder, as the plan
    // records its declared ones (docs/extensions/extension-protocol.md § "What it needs").
    let full = Self.full(path, folder: rules.folder)
    let declared = rules.downloads.first {
      guard let listed = $0["path"]?.stringValue else { return false }
      return listed == path || listed == full
    }
    // docs/extensions/extension-protocol.md § "What it needs" - unlisted-downloads are
    // URLs (http, https, a registered scheme's), never a file of the Mac's or another
    // stage's, which only a declared download reaches.
    if declared == nil && rules.unlistedDownloads && !Self.isURL(path) {
      throw refuse(
        "\(named) asked for \(path), which it didn't declare: a file of the Mac's, or "
          + "another stage's, is only downloaded as declared, never as an unlisted download")
    }
    guard declared != nil || rules.unlistedDownloads else {
      let listed = rules.downloads.compactMap { $0["path"]?.stringValue }
      throw refuse(
        "\(named) asked for \(path), which it didn't declare"
          + (listed.isEmpty ? "" : ": it declared " + listed.joined(separator: ", ")))
    }
    let checksum =
      declared?["checksum"]?.stringValue ?? properties["checksum"]?.stringValue
    let got = try await fetch(declared?["path"]?.stringValue ?? full, checksum, declared != nil)
    fetched[path] = got
    return ["path": .string(got.path(percentEncoded: false))]
  }

  /// Whether a path is a URL an unlisted download may be: any with a scheme but a stage's
  /// or a store's.
  static func isURL(_ path: String) -> Bool {
    let lower = path.lowercased()
    return path.contains("://") && !lower.hasPrefix("stage://") && !lower.hasPrefix("store://")
  }

  /// A path as a download is fetched by: one of the Mac's written in full from the use's
  /// folder, any other as it is.
  static func full(_ path: String, folder: URL?) -> String {
    guard let folder, !path.contains("://") else { return path }
    return HostPath.full(path, folder: folder)
  }

  /// docs/extensions/extension-protocol.md § "`trigger`: a code instruction's signal".
  private func triggered(_ properties: [String: JSONValue]) async throws -> [String: JSONValue] {
    guard let signal = properties["signal"]?.stringValue, let schema = rules.signals[signal]
    else {
      let name = properties["signal"]?.stringValue ?? "no signal"
      throw refuse(
        "\(named) triggered \(name), a signal its use didn't declare"
          + (rules.signals.isEmpty
            ? "" : ": it declared " + rules.signals.keys.sorted().joined(separator: ", ")))
    }
    let data = properties["data"] ?? [:]
    if let problem = SignalWatchers<Int, Int>.problem(data, schema: schema) {
      throw refuse("\(named) triggered \(signal) with data that doesn't fit it: \(problem)")
    }
    try await trigger(signal, data)
    return ["ok": true]
  }

  /// docs/extensions/extension-protocol.md § "`started`: the process's program".
  private func started(_ properties: [String: JSONValue]) async throws -> [String: JSONValue] {
    guard rules.process else {
      throw refuse("\(named) sent started from a step that isn't the process")
    }
    guard !startedSent else { throw refuse("\(named) sent started twice") }
    guard let path = properties["path"]?.stringValue, let pid = properties["pid"]?.intValue,
      pid > 0, pid <= Int(Int32.max)
    else {
      throw refuse("\(named) sent started without its program's path and pid")
    }
    if let why = await hooks.started?(path, pid_t(pid)) {
      throw refuseFatally("\(named) sent started naming pid \(pid), but \(why)")
    }
    startedSent = true
    return ["ok": true]
  }

  /// docs/extensions/extension-protocol.md § "`ready`: the process is ready".
  private func ready() async throws -> [String: JSONValue] {
    guard rules.ready else { throw refuse("\(named) sent ready, which its step didn't declare") }
    guard startedSent else { throw refuse("\(named) sent ready before started") }
    guard !readySent else { throw refuse("\(named) sent ready twice") }
    readySent = true
    await hooks.ready?()
    return ["ok": true]
  }

  /// docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs" -
  /// only a command runner's step for a `RUN` sends it, naming a process it runs.
  private func belongsTo(_ properties: [String: JSONValue]) async throws -> [String: JSONValue] {
    guard let handOver = hooks.belongsTo else {
      throw refuse(
        "\(named) sent belongs-to, which only a command runner's execute step for a RUN sends")
    }
    guard let pids = properties["pids"]?.arrayValue, !pids.isEmpty,
      let index = properties["process"]?.intValue
    else {
      throw refuse("\(named) sent belongs-to without its pids and the process they belong to")
    }
    var found: [pid_t] = []
    for pid in pids {
      guard let number = pid.intValue, number > 1, number <= Int(Int32.max) else {
        throw refuse("\(named) sent belongs-to with a pid that isn't one: \(pid.jsonText)")
      }
      found.append(pid_t(number))
    }
    if let why = await handOver(found, index) {
      throw refuseFatally(
        "\(named) sent belongs-to naming pid "
          + found.map(String.init).joined(separator: ", ") + ", but \(why)")
    }
    return ["ok": true]
  }
}

/// A refusal ended an execute step's work before it answered.
private struct Aborted: Error {}

package enum ExecuteWork {
  /// A folder's path as a handler is given it: without a trailing `/`.
  package static func plain(_ url: URL) -> String {
    let path = url.path(percentEncoded: false)
    return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
  }

  @discardableResult
  package static func run(
    _ implementation: HandlerImplementation, request: ExecuteRequest, sandbox: SandboxProfile?,
    environment: [String: String], responder: ExecuteResponder,
    output: @escaping @Sendable (OutputStream, String) -> Void,
    log: @escaping @Sendable (String) -> Void = { _ in },
    helloTimeLimit: Duration = .seconds(10),
    onStarted: @Sendable (pid_t) -> Void = { _ in },
    sparing: (@Sendable () -> Set<pid_t>)? = nil,
    waitingFor: (@Sendable (String?) async -> Void)? = nil
  ) async throws -> JSONValue {
    let process = try await HandlerChannels.start(
      implementation: implementation, sandbox: sandbox.map(HandlerSandbox.step),
      environment: environment, log: log, output: output, temporaryRoot: request.temp,
      helloTimeLimit: helloTimeLimit, waitingFor: waitingFor)
    // What its work handed over outlives it, though it's in its session:
    // docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs"
    if let sparing { process.spare(sparing) }
    if let pid = process.processID { onStarted(pid) }
    let answer: HandlerAnswer
    do {
      // A refusal that ends the work (a pid that isn't its own) cancels it at once.
      answer = try await withThrowingTaskGroup(of: HandlerAnswer?.self) { group in
        group.addTask {
          defer { responder.aborted.signal() }
          return try await process.send(
            provider: request.provider, action: request.action, phase: request.phase,
            name: request.provider.registersNames ? request.name : nil,
            properties: request.properties, responder: responder)
        }
        group.addTask {
          await responder.aborted.wait()
          return nil
        }
        while let next = try await group.next() {
          if let next { return next }
          if await responder.wasAborted {
            group.cancelAll()
            throw Aborted()
          }
        }
        throw CancellationError()
      }
    } catch is Aborted {
      await process.endChannel()
      let failures = await responder.failures()
      let told = await responder.failuresTold()
      throw ExecuteFailed(
        failures.joined(separator: "; "), forHandler: told.joined(separator: "; "))
    } catch {
      // Ending it cancels what it asked for and waits for it: a build interrupted, or
      // work that failed, leaves no call running.
      await process.endChannel()
      throw error
    }
    // docs/extensions/extension-protocol.md § "The handler's requests" - it answers once
    // its own requests are answered; one still being answered fails the step, and is
    // cancelled, and ended, before the step is.
    let unanswered = answer.unansweredWhenRead
    await process.endChannel()
    var failures = await responder.failures()
    var told = await responder.failuresTold()
    var more: [String] = []
    if !unanswered.isEmpty {
      more.append(
        "the handler answered execute with its "
          + unanswered.map { "\($0)" }.joined(separator: ", ")
          + " unanswered, which was cancelled: it answers only once its own requests are")
    }
    if let error = answer.error { more.append(error) }
    failures += more
    told += more
    if !failures.isEmpty {
      throw ExecuteFailed(
        failures.joined(separator: "; "), forHandler: told.joined(separator: "; "))
    }
    return answer.response
  }
}
