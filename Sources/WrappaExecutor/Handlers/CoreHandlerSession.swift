import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// A core module's handlers, served in-process: what a program's process is to a third
/// party's handler. Requests go to its kit types' server directly, not as lines; their own
/// requests go to the responder as a program's would. The programs its work runs are
/// started as a program's would be, in its sandbox (the step's, at build) or unsandboxed
/// (at launch), their output its own, and its code is held to its step's needs by its
/// context (docs/isolation.md § "Executable handlers' sandbox").
///
/// Ended, what its work is doing is cancelled and waited for, and what it started is
/// ended, but what's spared: a started process's program.
package final class CoreHandlerSession: HandlerChannel, CoreWorkHost, @unchecked Sendable {
  package let implementation: HandlerImplementation
  let coreSet: CoreHandlerSet
  let server: HandlerServer
  let sandbox: HandlerSandbox?
  /// What a program's handler would have been given as its environment. Of it, the
  /// programs its work runs get only a launch's `WRAPPA_LAUNCH`, beside exactly what the
  /// work gives them, as the kit's `runProgram` gives a program's.
  package let environment: [String: String]
  /// Tells the launch's loading window what it waits for: a launch's alone.
  let waitingFor: (@Sendable (String?) async -> Void)?

  /// What a program its work runs is started with: exactly what the work gives, as in a
  /// program, but at launch the launch's marker, which is how a launch finds a step's
  /// processes when no handler's pid is their parent
  /// (docs/app-runtime.md § "The launch's processes").
  func programEnvironment(_ given: [String: String]) -> [String: String] {
    var environment = given
    if let marker = self.environment[LaunchProcesses.variable] {
      environment[LaunchProcesses.variable] = marker
    }
    return environment
  }
  let temporary: URL
  let log: @Sendable (String) -> Void
  let output: (@Sendable (OutputStream, String) -> Void)?
  private let lock = NSLock()
  private var nextID = 1
  private var ended = false
  private var lines: [String] = []
  /// The requests it's answering, which ending it cancels.
  private var answering: [Int: Task<Void, Never>] = [:]
  /// Its handlers' own requests still being answered, by the order they came in.
  private var asked: [Int: String] = [:]
  /// The programs its work started, running or not yet seen to end.
  private var programs: [pid_t: SpawnedProcess] = [:]
  private var sparing: (@Sendable () -> Set<pid_t>)?

  package init(
    set: CoreHandlerSet, implementation: HandlerImplementation, sandbox: HandlerSandbox?,
    environment: [String: String], log: @escaping @Sendable (String) -> Void,
    output: (@Sendable (OutputStream, String) -> Void)?, temporaryRoot: URL,
    waitingFor: (@Sendable (String?) async -> Void)? = nil
  ) throws {
    coreSet = set
    self.waitingFor = waitingFor
    self.implementation = implementation
    self.sandbox = sandbox
    self.environment = environment
    self.log = log
    self.output = output
    server = set.server
    temporary = temporaryRoot.appending(
      path: "wrappa-handler-\(UUID().uuidString)", directoryHint: .isDirectory)
    do {
      try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    } catch {
      throw HandlerFailure(
        "handler-failed", "couldn't make a temporary folder for the handler: \(error)")
    }
  }

  package var revision: String? { coreSet.revision }
  package var serves: [HandlerMessage.Served] { server.serves }
  package var isOpen: Bool { lock.withLock { !ended } }
  package var lastLines: [String] { lock.withLock { lines } }
  package var processID: pid_t? { nil }

  package func spare(_ spared: @escaping @Sendable () -> Set<pid_t>) {
    lock.withLock { sparing = spared }
  }

  package func failure(_ what: String) -> HandlerFailure {
    var message = "the handler \(implementation.shown) \(what)"
    let last = lastLines
    if !last.isEmpty {
      message += "\nits last lines:\n" + last.map { "  " + $0 }.joined(separator: "\n")
    }
    return HandlerFailure("handler-failed", message)
  }

  package func request(
    provider: Provider?, action: String, phase: ProtocolPhase?, name: String?,
    properties: [String: JSONValue], responder: (any HandlerResponder)?,
    timeLimit: Duration?, assigned: (@Sendable (String) -> Void)?
  ) async throws -> HandlerAnswer {
    let request = lock.withLock { () -> (Int, HandlerRequest)? in
      guard !ended else { return nil }
      defer { nextID += 1 }
      return (
        nextID,
        HandlerRequest(
          id: "r\(nextID)", provider: provider, action: action, phase: phase, name: name,
          properties: properties)
      )
    }
    guard let (key, request) = request else { throw HandlerNotRunning() }
    let server = server
    let peer = CorePeer(session: self, responder: responder)
    // Resolved once: by the answer, the time limit or cancellation, whichever is first,
    // so neither of the others waits for work that's slow to stop.
    let outcome = CoreOutcome()
    let task = Task {
      outcome.resolve(.success(await server.answer(request, peer: peer)))
      _ = self.lock.withLock { self.answering.removeValue(forKey: key) }
    }
    lock.withLock { if !outcome.isResolved { answering[key] = task } }
    // It's as good as written: an unwatch may name it now.
    assigned?(request.id)
    // docs/extensions/extension-protocol.md § "Processes" - one that doesn't answer in
    // time fails, as a program's late answer does; its work is cancelled, but what
    // ignores that can't be stopped in-process, and isn't waited for.
    let deadline = timeLimit.map { limit in
      Task { [weak self] in
        do { try await Task.sleep(for: limit) } catch { return }
        guard let self else { return }
        let failure = self.failure("didn't answer \(action) within \(HandlerProcess.shown(limit))")
        if outcome.resolve(.failure(failure)) { await self.endChannel() }
      }
    }
    defer { deadline?.cancel() }
    let response: HandlerResponse
    do {
      response = try await withTaskCancellationHandler {
        try await outcome.value()
      } onCancel: {
        outcome.resolve(.failure(CancellationError()))
      }
    } catch is CancellationError {
      await endChannel()
      throw CancellationError()
    }
    let unanswered = lock.withLock { asked.sorted { $0.key < $1.key }.map(\.value) }
    server.didSend(responseTo: response.id)
    return HandlerAnswer(
      response: HandlerMessage.response(response).json, lastLines: lastLines,
      unansweredWhenRead: unanswered)
  }

  package func endChannel() async {
    let tasks = lock.withLock {
      ended = true
      return Array(answering.values)
    }
    for task in tasks { task.cancel() }
    // Work that ignores its cancellation can't be stopped in-process: it's given the
    // time a program is given to end, then left.
    // docs/isolation.md § "Executable handlers' sandbox" - they can't be ended as a process can
    let stopped = await RunnerProcess.within(Self.workGrace) {
      for task in tasks { _ = await task.value }
    }
    if stopped == nil {
      log("the handler \(implementation.shown)'s work didn't stop when it was cancelled")
    }
    let (left, spared) = lock.withLock { (Array(programs.values), sparing) }
    let keep = spared?() ?? []
    let ending = left.filter { !keep.contains($0.pid) }
    for program in ending { program.signalGroup(SIGTERM) }
    for program in ending {
      guard await RunnerProcess.within(.seconds(Container.grace), { await program.exit() }) == nil
      else { continue }
      program.signalGroup(SIGKILL)
      _ = await program.exit()
    }
    try? FileManager.default.removeItem(at: temporary)
  }

  /// How long ending it waits for its work to stop once cancelled, as a program is given
  /// between `SIGTERM` and `SIGKILL`.
  static let workGrace: Duration = .seconds(Container.grace)

  // MARK: Its handlers' own requests

  fileprivate func asking(_ action: String) -> Int {
    lock.withLock {
      defer { nextID += 1 }
      asked[nextID] = action
      return nextID
    }
  }

  fileprivate func answered(_ key: Int) {
    _ = lock.withLock { asked.removeValue(forKey: key) }
  }

  // MARK: Its work's programs

  /// A line it wrote: its step's output, or its log, and kept among its last.
  func outputLine(_ line: String, stream: OutputStream = .stderr) {
    let output = lock.withLock {
      lines.append(line)
      if lines.count > HandlerProcess.lastLineCount {
        lines.removeFirst(lines.count - HandlerProcess.lastLineCount)
      }
      return self.output
    }
    if let output {
      output(stream, line)
    } else {
      log(line)
    }
  }

  package func log(_ line: String) {
    outputLine(line)
  }

  package func waiting(for text: String?) async {
    await waitingFor?(text)
  }

  /// A program started as a program handler's work would start it: in its sandbox, with
  /// its own temporary folder writable.
  private func spawn(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL,
    options: CoreProgramOptions = CoreProgramOptions()
  ) throws -> SpawnedProcess {
    // Started as the kit's `runProgram` starts one in a program: the path as given, a bare
    // name in the folder it starts in, never looked for on a `PATH` (which sandbox-exec
    // would do).
    let path =
      executable.contains("/")
      ? executable
      : folder.appending(path: executable).path(
        percentEncoded: false)
    if !FileManager.default.isExecutableFile(atPath: path) {
      throw Refusal("couldn't start \(executable): \(String(cString: strerror(ENOENT)))")
    }
    var command = (path, arguments)
    switch sandbox {
    case .planning?:
      let profile = SandboxProfile(
        readWrite: [temporary], readOnly: implementation.reads, network: false,
        exact: implementation.exact)
      command = ("/usr/bin/sandbox-exec", ["-p", profile.text, path] + arguments)
    case .step(var profile)?:
      profile.readWrite.append(temporary)
      profile.extraRules = options.sandboxRules
      command = ("/usr/bin/sandbox-exec", ["-p", profile.text, path] + arguments)
    case nil:
      break
    }
    guard lock.withLock({ !ended }) else {
      throw Refusal("its step is done with: \(executable) wasn't started")
    }
    let process: SpawnedProcess
    do {
      process = try SpawnedProcess.spawn(
        command.0, arguments: command.1,
        environment: programEnvironment(environment), workingDirectory: folder
      ) { [weak self] stream, line in
        self?.outputLine(line, stream: stream)
        if let copy = options.output { Self.append(line, to: copy) }
      }
    } catch {
      throw Refusal("couldn't start \(executable): \(error)")
    }
    lock.withLock { programs[process.pid] = process }
    return process
  }

  package func runProgram(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL
  ) async throws -> Int32 {
    let process = try spawn(
      executable, arguments: arguments, environment: environment, in: folder)
    let status = await withTaskCancellationHandler {
      await process.exit()
    } onCancel: {
      process.signalGroup(SIGTERM)
      DispatchQueue.global().asyncAfter(deadline: .now() + Container.grace) {
        process.signalGroup(SIGKILL)
      }
    }
    await process.waitForOutput(SpawnedProcess.outputGrace)
    _ = lock.withLock { programs.removeValue(forKey: process.pid) }
    try Task.checkCancellation()
    return status
  }

  package func startProgram(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL
  ) async throws -> CoreStartedProgram {
    try await startProgram(
      executable, arguments: arguments, environment: environment, in: folder,
      options: CoreProgramOptions())
  }

  package func startProgram(
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL,
    options: CoreProgramOptions
  ) async throws -> CoreStartedProgram {
    let process = try spawn(
      executable, arguments: arguments, environment: environment, in: folder,
      options: options)
    // Sandboxed, it's itself once sandbox-exec has applied the profile and run it, as a
    // program handler's child is from its start: until then it's in no step's sandbox.
    if sandbox != nil { await Self.waitUntilRunning(process) }
    guard options.output != nil else {
      return CoreStartedProgram(pid: process.pid) { await process.exit() }
    }
    // Its output copied in full before its end is answered, so the work reads all of it.
    return CoreStartedProgram(pid: process.pid) {
      let status = await process.exit()
      await process.waitForOutput(SpawnedProcess.outputGrace)
      return status
    }
  }

  /// Adds a line of a program's output to the file its work asked for a copy in.
  private static func append(_ line: String, to file: URL) {
    let path = file.path(percentEncoded: false)
    if !FileManager.default.fileExists(atPath: path) {
      FileManager.default.createFile(atPath: path, contents: nil)
    }
    guard let handle = try? FileHandle(forWritingTo: file) else { return }
    defer { try? handle.close() }
    _ = try? handle.seekToEnd()
    try? handle.write(contentsOf: Data((line + "\n").utf8))
  }

  /// Waits, at most a few seconds, until a process started through `sandbox-exec` is the
  /// program it was asked to run, or has ended.
  private static func waitUntilRunning(_ process: SpawnedProcess) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline, process.exitStatus == nil {
      var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
      let length = proc_pidpath(process.pid, &buffer, UInt32(buffer.count))
      if length > 0 {
        let path = String(
          decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        if path != "/usr/bin/sandbox-exec" { return }
      }
      try? await Task.sleep(for: .milliseconds(5))
    }
  }
}

/// A core module's handlers' own requests, answered as a program's are: by the
/// responder, a refusal thrown, but a `call`'s, which its work looks at.
private struct CorePeer: HostingPeer {
  let session: CoreHandlerSession
  let responder: (any HandlerResponder)?

  var host: any CoreWorkHost { session }

  func request(_ action: String, _ properties: [String: JSONValue]) async throws
    -> [String: JSONValue]
  {
    guard let responder else {
      throw Refusal("wrappa refused \(action): it answers none while the handler is only asked")
    }
    let key = session.asking(action)
    defer { session.answered(key) }
    do {
      return try await responder.answer(
        HandlerRequest(
          id: "h\(key)", provider: nil, action: action, phase: nil, name: nil,
          properties: properties))
    } catch {
      if action == "call" { return ["error": .string("\(error)")] }
      throw Refusal("wrappa refused \(action): \(error)")
    }
  }
}

/// A request's outcome in-process, given once, by whichever comes first: its answer, its
/// time limit, or its cancellation; whoever waits for it is resumed then, as a program's
/// request is by ``HandlerProcess/resolve(_:with:)``.
private final class CoreOutcome: @unchecked Sendable {
  private let lock = NSLock()
  private var result: Result<HandlerResponse, any Error>?
  private var waiter: CheckedContinuation<HandlerResponse, any Error>?

  var isResolved: Bool { lock.withLock { result != nil } }

  /// Gives it its outcome, unless it has one: whether this was it.
  @discardableResult
  func resolve(_ outcome: Result<HandlerResponse, any Error>) -> Bool {
    let (resolved, waiting) = lock.withLock {
      () -> (Bool, CheckedContinuation<HandlerResponse, any Error>?) in
      guard result == nil else { return (false, nil) }
      result = outcome
      defer { waiter = nil }
      return (true, waiter)
    }
    waiting?.resume(with: outcome)
    return resolved
  }

  func value() async throws -> HandlerResponse {
    try await withCheckedThrowingContinuation { continuation in
      let known = lock.withLock { () -> Result<HandlerResponse, any Error>? in
        if let result { return result }
        waiter = continuation
        return nil
      }
      if let known { continuation.resume(with: known) }
    }
  }
}
