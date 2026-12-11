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
  /// What a program's handler would have been given as its environment, which the
  /// programs its work runs get beneath their own: a launch's `WRAPPA_LAUNCH` among it.
  package let environment: [String: String]
  /// Tells the launch's loading window what it waits for: a launch's alone.
  let waitingFor: (@Sendable (String?) async -> Void)?
  let temporary: URL
  let log: @Sendable (String) -> Void
  let output: (@Sendable (OutputStream, String) -> Void)?
  private let lock = NSLock()
  private var nextID = 1
  private var ended = false
  private var lines: [String] = []
  /// The requests it's answering, which ending it cancels.
  private var answering: [Int: Task<HandlerResponse, Never>] = [:]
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
    let task = Task { await server.answer(request, peer: peer) }
    lock.withLock { answering[key] = task }
    defer { _ = lock.withLock { answering.removeValue(forKey: key) } }
    // It's as good as written: an unwatch may name it now.
    assigned?(request.id)
    let response: HandlerResponse? = try await withTaskCancellationHandler {
      guard let timeLimit else { return await task.value }
      return try await withThrowingTaskGroup(of: HandlerResponse?.self) { group in
        group.addTask { await task.value }
        group.addTask {
          try await Task.sleep(for: timeLimit)
          return nil
        }
        let first = try await group.next().flatMap { $0 }
        group.cancelAll()
        return first
      }
    } onCancel: {
      task.cancel()
    }
    if Task.isCancelled {
      await endChannel()
      throw CancellationError()
    }
    guard let response else {
      task.cancel()
      let failure = failure("didn't answer \(action) within \(HandlerProcess.shown(timeLimit!))")
      await endChannel()
      throw failure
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
    for task in tasks { _ = await task.value }
    let (left, spared) = lock.withLock { (Array(programs.values), sparing) }
    let keep = spared?() ?? []
    let ending = left.filter { !keep.contains($0.pid) }
    for program in ending { program.signalGroup(SIGTERM) }
    for program in ending {
      guard await Self.exited(program, within: .seconds(10)) == nil else { continue }
      program.signalGroup(SIGKILL)
      _ = await program.exit()
    }
    try? FileManager.default.removeItem(at: temporary)
  }

  private static func exited(_ program: SpawnedProcess, within limit: Duration) async -> Int32? {
    await withTaskGroup(of: Int32?.self) { group in
      group.addTask { await program.exit() }
      group.addTask {
        try? await Task.sleep(for: limit)
        return nil
      }
      let first = await group.next().flatMap { $0 }
      group.cancelAll()
      return first
    }
  }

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
    _ executable: String, arguments: [String], environment: [String: String], in folder: URL
  ) throws -> SpawnedProcess {
    var command = (executable, arguments)
    switch sandbox {
    case .planning?:
      let profile = SandboxProfile(
        readWrite: [temporary], readOnly: implementation.reads, network: false,
        exact: implementation.exact)
      command = ("/usr/bin/sandbox-exec", ["-p", profile.text, executable] + arguments)
    case .step(var profile)?:
      profile.readWrite.append(temporary)
      command = ("/usr/bin/sandbox-exec", ["-p", profile.text, executable] + arguments)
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
        environment: self.environment.merging(environment) { $1 }, workingDirectory: folder
      ) { [weak self] stream, line in
        self?.outputLine(line, stream: stream)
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
    let process = try spawn(
      executable, arguments: arguments, environment: environment, in: folder)
    // Sandboxed, it's itself once sandbox-exec has applied the profile and run it, as a
    // program handler's child is from its start: until then it's in no step's sandbox.
    if sandbox != nil { await Self.waitUntilRunning(process) }
    return CoreStartedProgram(pid: process.pid) { await process.exit() }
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
