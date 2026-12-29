import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A launch's processes: `RUN --detach`, `STOP` and `WAIT`, and what's alive when it ends.
// - docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block"
// - docs/wrapp/variables-and-signals.md § "When a signal listens"
// - docs/wrapp/variables-and-signals.md § "Watching a process"
extension LaunchSession {
  // MARK: RUN --detach

  /// `RUN --detach`: its command run as any `RUN`'s is, beside the steps after it, until its
  /// `STOP`, its `WAIT` or the launch's end; its output written to files in the session
  /// folder, and to the log. `mounts` are its `WITH`'s, placed for it.
  func start(_ node: LaunchNode, mounts: LaunchProcessMounts = .init()) async throws(LaunchFailure)
    -> Flow
  {
    let command = try commandText(node)
    let timeout = try timeoutSeconds(node)
    try checkPrograms(node, command: command)
    if quitSignal != nil { return .quit }
    let step = nextStep()
    let (process, monitored) = try spawnKeepingOutput(node, command: command, step: step)
    started.append(process)
    alive.append(
      AliveProcess(
        name: node.asName, process: process, step: step, monitored: monitored, node: node,
        mounts: mounts))
    if let name = node.asName { startedByName[name] = monitored }
    log?.line("\(node.named) started (pid \(process.pid))")
    let ready: UUID?
    do throws(LaunchFailure) {
      ready = try attachStart(node, step: step, process: monitored)
    } catch {
      // It was held, and never ran.
      endWhole(process, step: step)
      disarmStep(step, pid: process.pid)
      throw error
    }
    // docs/wrapp/variables-and-signals.md § "When a signal listens" - its WITH's ONs
    // listen before it runs anything.
    process.resume()
    limitDetached(step, to: timeout)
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

  /// A `RUN --detach`'s process has started, held: its `WITH`'s `ON`s listen; what waits for their
  /// first `READY`, when one of them holds one.
  func attachStart(_ node: LaunchNode, step: Int, process: MonitoredProcess)
    throws(LaunchFailure) -> UUID?
  {
    let ready =
      node.waitsForItsReady ? signals.watchers.expect([LaunchStatement.readyKey(step)]) : nil
    try attach(AttachedProcess(node: node, step: step, process: process))
    return ready
  }

  /// docs/wrapp/instructions/run.md § "`RUN --detach`" - a `READY` in its `WITH`: the
  /// step ends at the first; one whose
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
    if let timedOut = timedOutFailure(node, step: step) { throw timedOut }
    guard heard != nil else {
      throw failure(node, "its process ended before it was ready")
    }
  }

  func cancelWait(_ id: UUID) { signals.watchers.cancelWait(id) }

  /// A started process has ended, and what it wrote has been read: its watchers are read
  /// a last time.
  func processEnded(_ pid: pid_t) {
    poll(final: .process(pid))
    signals.watchers.disarm { $0.owner == .process(pid) || $0.endsWith?.pid == pid }
    for (step, statement) in signals.statements where statement.isDetached && statement.pid == pid {
      stopListening(step)
    }
  }

  /// A step whose `WITH`'s watchers couldn't all be armed never runs: those that were are
  /// disarmed.
  func disarmStep(_ step: Int, pid: pid_t) {
    signals.watchers.disarm {
      $0.owner == .step(step) || $0.owner == .process(pid) || $0.endsWith?.pid == pid
    }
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
  /// `RUN`'s is when its `WITH` hears it: written to `stdout`, `stderr` and `output`
  /// in the session folder, and to the log
  /// (docs/wrapp/variables-and-signals.md § "Watching a process").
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

  /// A `RUN` whose `WITH` hears it has ended: its watchers are read a last time, once what
  /// it wrote is all read, then disarmed, and the step waits for its `WITH`'s bodies.
  func stepEnded(_ step: Int, _ process: SpawnedProcess) async {
    await process.waitForOutput(SpawnedProcess.outputGrace)
    poll(final: .step(step))
    signals.watchers.disarm { $0.owner == .step(step) }
    await finishWith(step)
    await waitForBodies(step: step)
  }

  // MARK: STOP and WAIT

  /// `STOP <process>`: SIGTERM to it and what it started, SIGKILL after the grace; the
  /// step ends once it has ended, and its signals' `ON`s' bodies are done. One that isn't
  /// alive does nothing.
  func stop(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    guard let entry = takeAlive(node) else { return quitSignal != nil ? .quit : .next }
    let failed = await stopProcess(entry)
    await waitForBodies(of: entry.signals, step: entry.step)
    if let failed { throw failed }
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
    let unremoved = await removeMounts(entry.mounts, at: entry.node)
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
    if let unremoved { throw unremoved }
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

  /// Stops a started process, waits for it and what it started to end, then removes its
  /// `WITH`'s mounts; what failed of their removal, if anything.
  @discardableResult
  func stopProcess(_ entry: AliveProcess) async -> LaunchFailure? {
    await endProcess(entry)
    return await removeMounts(entry.mounts, at: entry.node)
  }

  /// SIGTERM to a started process, then SIGKILL after the grace, until it and what it
  /// started have ended.
  private func endProcess(_ entry: AliveProcess) async {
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
