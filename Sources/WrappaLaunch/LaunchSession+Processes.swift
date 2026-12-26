import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A launch's processes: `START`, `STOP` and `WAIT`, what's alive when it ends, and the
// signals a `RUN` or `START` arms or waits for.
// - docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block"
// - docs/wrapp/states-and-signals.md § "Arming a signal"
// - docs/wrapp/states-and-signals.md § "Watching a process"
extension LaunchSession {
  // MARK: START

  /// `START`: its command run as a `RUN`'s is, beside the steps after it, until its
  /// `STOP`, its `WAIT` or the launch's end; its output written to files in the session
  /// folder, and to the log.
  func start(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    let command = try commandText(node)
    try checkPrograms(node, command: command)
    let options = try stepSignals(node)
    if quitSignal != nil { return .quit }
    let step = nextStep()
    let (process, monitored) = try spawnKeepingOutput(node, command: command, step: step)
    started.append(process)
    alive.append(
      AliveProcess(
        name: node.asName, process: process, step: step, monitored: monitored, node: node,
        signals: Set(options.map(\.1.key))))
    if let name = node.asName { startedByName[name] = monitored }
    log?.line("\(node.named) started (pid \(process.pid))")
    let ready: UUID?
    do throws(LaunchFailure) {
      ready = try armStart(
        options, pid: process.pid, monitored: monitored, step: step, at: node)
    } catch {
      // It was held, and never ran.
      endWhole(process, step: step)
      disarmStep(step, pid: process.pid)
      throw error
    }
    // docs/wrapp/states-and-signals.md § "Arming a signal" - what's armed with it is
    // armed before it runs anything.
    process.resume()
    Task {
      _ = await process.exit()
      await process.waitForOutput(SpawnedProcess.outputGrace)
      self.processEnded(process.pid)
    }
    if let ready {
      try await waitUntilReady(node, ready, step: step) {
        _ = await process.exit()
        await process.waitForOutput(SpawnedProcess.outputGrace)
      }
    }
    return quitSignal != nil ? .quit : .next
  }

  /// Arms what a `START`'s options name with its process: `--monitor-process` while it's
  /// alive, `--fail-when` and `--ready-when` until their first trigger; the
  /// `--ready-when` to wait for, if any.
  func armStart(
    _ options: [(String, LaunchSignalDecl)], pid: pid_t, monitored: MonitoredProcess,
    step: Int, at node: LaunchNode
  ) throws(LaunchFailure) -> UUID? {
    // What it's ready at, whichever comes first; its own STOP ends the wait too.
    var readyKeys = Set(options.filter { $0.0 == "ready-when" }.map(\.1.key))
    if node.waitsForItsReady || (node.hearsItsProcess && !readyKeys.isEmpty) {
      readyKeys.insert(LaunchStatement.readyKey(step))
    }
    let ready = readyKeys.isEmpty ? nil : signals.watchers.expect(readyKeys)
    for (role, decl) in options {
      let params = decl.processParam.map { [$0: monitored] } ?? [:]
      switch role {
      case "monitor-process":
        if let watcher = decl.watcher {
          try arm(
            decl.key, watcher, owner: .process(pid), params: params, endsWith: monitored,
            step: step, at: node)
        }
      case "fail-when":
        let id = UUID()
        if decl.processParam != nil, let watcher = decl.watcher {
          try arm(
            decl.key, watcher, owner: .once(id), params: params, endsWith: monitored,
            step: step, at: node)
        }
        signals.failWhens[id] = FailWhen(key: decl.key, signal: decl.name, node: node, pid: pid)
      case "ready-when":
        if decl.processParam != nil, let watcher = decl.watcher {
          try arm(
            decl.key, watcher, owner: .once(UUID()), params: params, endsWith: monitored,
            step: step, at: node)
        }
      default: continue
      }
    }
    try attach(AttachedProcess(node: node, step: step, process: monitored))
    return ready
  }

  /// docs/wrapp/instructions/start.md § "START" - `--ready-when`, or a `READY` in its
  /// `WITH`: the step ends at the signal's first trigger, or the first `READY`; one whose
  /// process ends first fails, unless its own `STOP` ended it.
  func waitUntilReady(
    _ node: LaunchNode, _ id: UUID, step: Int, ended: @escaping @Sendable () async -> Void
  ) async throws(LaunchFailure) {
    signals.readyWaits[step] = id
    signals.startsWaiting.insert(step)
    defer {
      signals.readyWaits[step] = nil
      signals.startsWaiting.remove(step)
    }
    let ender = Task {
      await ended()
      self.poll()
      // What it wrote last may have a body still to say how it ends.
      await self.waitWhilePending { $0.listener.step == step }
      self.cancelWait(id)
    }
    let heard = await withCheckedContinuation { continuation in
      signals.watchers.park(
        id, closed: signals.ended || quitSignal != nil || sideFailure != nil, continuation)
    }
    ender.cancel()
    if quitSignal != nil { return }
    if let sideFailure { throw sideFailure }
    // docs/extensions/protocol/actions.md § "Watching" - a watch it armed failed while
    // it waited.
    if let message = signals.watchFailures.removeValue(forKey: step) {
      throw failure(node, message)
    }
    if case .failedByOwn(let reason)? = signals.statements[step]?.ending {
      throw failure(node, reason)
    }
    guard heard != nil else {
      throw failure(node, "its process ended before it was ready")
    }
  }

  func cancelWait(_ id: UUID) { signals.watchers.cancelWait(id) }

  /// A started process has ended, and what it wrote has been read: its watchers are read
  /// a last time, and its `--fail-when` no longer fails the launch.
  func processEnded(_ pid: pid_t) {
    poll(final: .process(pid))
    signals.watchers.disarm { $0.owner == .process(pid) || $0.endsWith?.pid == pid }
    signals.failWhens = signals.failWhens.filter { $0.value.pid != pid }
    for (step, statement) in signals.statements where statement.isStart && statement.pid == pid {
      stopListening(step)
    }
  }

  /// A step whose signals couldn't all be armed never runs: those that were are disarmed.
  func disarmStep(_ step: Int, pid: pid_t) {
    signals.watchers.disarm {
      $0.owner == .step(step) || $0.owner == .process(pid) || $0.endsWith?.pid == pid
    }
    signals.failWhens = signals.failWhens.filter { $0.value.pid != pid }
    signals.endings[step] = nil
    stopListening(step)
    signals.statements[step] = nil
  }

  /// The output files of a process a handler's work runs, in `process` in its step's
  /// temporary folder, which its signals' watchers read
  /// (docs/extensions/executable-handlers.md § "As a process").
  func processOutput(in temp: URL, at node: LaunchNode) throws(LaunchFailure)
    -> ProcessOutputFiles
  {
    do {
      return try ProcessOutputFiles(
        folder: temp.appending(path: "process", directoryHint: .isDirectory))
    } catch {
      throw failure(node, "its process's output files can't be made: \(error)")
    }
  }

  /// Starts a step's command with its output kept, as a started process's always is and a
  /// `RUN`'s is when a signal is armed with it: written to `stdout`, `stderr` and `output`
  /// in the session folder, and to the log
  /// (docs/wrapp/states-and-signals.md § "Watching a process").
  func spawnKeepingOutput(_ node: LaunchNode, command: String, step: Int)
    throws(LaunchFailure) -> (SpawnedProcess, MonitoredProcess)
  {
    let root =
      sessionFolder?.folder
      ?? FileManager.default.temporaryDirectory.appending(path: "wrappa-\(settings.id)")
    let folder = root.appending(path: "processes/\(step)", directoryHint: .isDirectory)
    let process: SpawnedProcess
    do {
      let files = try ProcessOutputFiles(folder: folder)
      let log = self.log
      let callLines = Self.callLines
      // Held until what's armed with it is armed: its callers resume it.
      process = try SpawnedProcess.spawn(
        "/bin/sh", arguments: node.shellArguments(command), environment: environment(step: step),
        workingDirectory: settings.app.contents, suspended: true,
        files: files
      ) { _, line in
        log?.output(line)
        callLines?.append(line)
      }
    } catch {
      throw failure(node, "its command can't be started: \(error)")
    }
    let path = node.programs.first?.path ?? "/bin/sh"
    let monitored = MonitoredProcess(
      name: node.asName, pid: process.pid, path: path, folder: folder,
      exitStatus: { process.exitStatus }, finished: { process.hasFinished })
    return (process, monitored)
  }

  /// The signals a `RUN`'s or `START`'s options name, each by its role, in order.
  func stepSignals(_ node: LaunchNode) throws(LaunchFailure) -> [(String, LaunchSignalDecl)] {
    var found: [(String, LaunchSignalDecl)] = []
    for (name, tagged) in node.allOptions
    where ["monitor-process", "ready-when", "fail-when", "done-when"].contains(name) {
      guard let signal = tagged?["value"]?.stringValue,
        let decl = signals.decls[LaunchSignalDecl.key(signal)]
      else { throw failure(node, "--\(name) names a signal the launch doesn't know") }
      found.append((name, decl))
    }
    return found
  }

  // MARK: A RUN's signals

  /// Arms what a `RUN`'s options name for its step: `--monitor-process`'s watcher with its
  /// process, while the step runs; `--done-when` and `--fail-when`, which end it whole.
  func armStep(
    _ options: [(String, LaunchSignalDecl)], step: Int, process: MonitoredProcess,
    at node: LaunchNode
  ) throws(LaunchFailure) {
    for (role, decl) in options {
      let params = decl.processParam.map { [$0: process] } ?? [:]
      if decl.processParam != nil, let watcher = decl.watcher {
        try arm(decl.key, watcher, owner: .step(step), params: params, at: node)
      }
      if role == "done-when" || role == "fail-when" {
        signals.endings[step, default: [:]][decl.key] = role == "done-when"
      }
    }
  }

  /// A `RUN` with signals has ended: its watchers are read a last time, once what it wrote
  /// is all read, then disarmed, and the step waits for its signals' `ON`s' bodies.
  func stepEnded(_ step: Int, _ process: SpawnedProcess, signals keys: Set<String>) async {
    await process.waitForOutput(SpawnedProcess.outputGrace)
    poll(final: .step(step))
    signals.watchers.disarm { $0.owner == .step(step) }
    signals.endings[step] = nil
    // Taken before its WITH's bodies are waited for, as a signal's body may be done, and
    // what it triggered still waiting, once they are.
    let roots = roots(of: keys)
    await finishWith(step)
    await waitForBodies(from: roots, step: step)
  }

  // MARK: STOP and WAIT

  /// `STOP <process>`: SIGTERM to it and what it started, SIGKILL after the grace; the
  /// step ends once it has ended, and its signals' `ON`s' bodies are done. One that isn't
  /// alive does nothing.
  func stop(_ node: LaunchNode) async -> Flow {
    guard let entry = takeAlive(node) else { return quitSignal != nil ? .quit : .next }
    await stopProcess(entry)
    await waitForBodies(of: entry.signals, step: entry.step)
    return quitSignal != nil ? .quit : .next
  }

  /// `WAIT <process>`: until it and what it started have ended, its signals' `ON`s
  /// included; its failure is the step's. One that isn't alive does nothing. It stays in
  /// the table while it's waited for, so a failure beside the steps or a quit, which ends
  /// the wait, leaves it to be stopped at the launch's end, in its turn.
  func waitFor(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    let name = node.declaredName
    guard let entry = alive.last(where: { $0.name == name }) else {
      log?.line("\(node.named): \(name ?? "the process") isn't alive, so it does nothing")
      return quitSignal != nil ? .quit : .next
    }
    let process = entry.process
    while process?.exitStatus == nil && entry.runner?.hasEnded != true, quitSignal == nil,
      sideFailure == nil
    {
      try? await Task.sleep(for: .milliseconds(20))
    }
    if quitSignal == nil, sideFailure == nil {
      await waitForWhatItStarted(
        started: process.map { [$0] } ?? [], step: entry.step, untilTheEnd: true)
    }
    if quitSignal != nil { return .quit }
    if let sideFailure { throw sideFailure }
    alive.removeAll { $0.pid == entry.pid && $0.step == entry.step }
    let status = await entry.runner?.wait() ?? process?.exitStatus ?? 1
    await process?.waitForOutput(SpawnedProcess.outputGrace)
    processEnded(entry.pid)
    await waitForBodies(of: entry.signals, step: entry.step)
    if quitSignal != nil { return .quit }
    if let sideFailure { throw sideFailure }
    let ended =
      process.map { Self.ending(of: $0, status: status) }
      ?? (status == 0 ? "ended" : "ended: \(entry.runner?.failure ?? "its runner's work failed")")
    log?.line("\(node.named): \(entry.name ?? "its process") \(ended)")
    // docs/wrapp/instructions/stop.md § "STOP" - one its own STOP ended did what it's for.
    guard status == 0 || signals.statements[entry.step]?.ending == .stoppedByOwn else {
      throw failure(node, "its process \(entry.name ?? "") \(ended)", exitCode: status)
    }
    return .next
  }

  /// The newest process alive by the name a `STOP` gives, taken from the table; nil,
  /// logged, when none is.
  /// docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block" - a `STOP` or a `WAIT` of a process that isn't alive does nothing
  private func takeAlive(_ node: LaunchNode) -> AliveProcess? {
    let name = node.declaredName
    guard let index = alive.lastIndex(where: { $0.name == name }) else {
      log?.line("\(node.named): \(name ?? "the process") isn't alive, so it does nothing")
      return nil
    }
    return alive.remove(at: index)
  }

  /// Stops a started process: SIGTERM, then SIGKILL after the grace, and waits for it and
  /// what it started to end.
  func stopProcess(_ entry: AliveProcess) async {
    if (entry.process?.exitStatus ?? entry.runner?.exitStatus) == nil {
      signals.statements[entry.step]?.isBeingEnded = true
    }
    await signals.statements[entry.step]?.stopping?.value
    guard let process = entry.process else {
      if let runner = entry.runner { await stopRunner(entry, runner) }
      return
    }
    var killer: Task<Void, Never>?
    if process.exitStatus == nil {
      log?.line("stopping \(entry.name ?? "the process") (pid \(process.pid))")
      signalWhole(process, step: entry.step, SIGTERM)
      let grace = settings.quitGrace
      let step = entry.step
      killer = Task {
        do { try await Task.sleep(for: .seconds(grace)) } catch { return }
        self.signalWhole(process, step: step, SIGKILL)
      }
    }
    _ = await process.exit()
    await waitForWhatItStarted(started: [process], step: entry.step)
    killer?.cancel()
    await process.waitForOutput(SpawnedProcess.outputGrace)
    processEnded(process.pid)
  }
}

/// The last lines a call's commands wrote, for its failure's `log`, as a build keeps a
/// step's (docs/extensions/protocol/needs.md § "`call`: running an instruction").
final class CallLines: @unchecked Sendable {
  private let lock = NSLock()
  private var kept: [String] = []
  static let count = 20

  func append(_ line: String) {
    lock.withLock {
      kept.append(line)
      if kept.count > Self.count { kept.removeFirst(kept.count - Self.count) }
    }
  }

  var lines: [String] { lock.withLock { kept } }
}

extension LaunchNode {
  /// An execute step, which records no keyword of its own, named by its use's.
  func named(as keyword: String) -> LaunchNode {
    var fields = json.objectValue ?? [:]
    fields["keyword"] = .string(keyword)
    return LaunchNode(.object(fields))
  }

  /// A code instruction's use's execute step, named as the use is and given its `WITH`,
  /// which each of them has (docs/formats/plan.md § "A launch's nodes" - `with`).
  func execute(of use: LaunchNode) -> LaunchNode {
    var fields = named(as: use.keyword).json.objectValue ?? [:]
    fields["with"] = use.json["with"]
    return LaunchNode(.object(fields))
  }
}
