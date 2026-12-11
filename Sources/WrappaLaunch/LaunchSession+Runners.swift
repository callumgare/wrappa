import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A `RUN` or `START` in a `LAUNCH` block whose command a command runner runs itself: its
// steps as planned when the app was built, an execute step's work done by the app's copy
// of the runner's handler in the `launch` phase, unsandboxed; a process its work runs
// started, ready and stopped as the runner says.
// - docs/extensions/executable-handlers.md § "In a launch"
// - docs/extensions/executable-handlers.md § "As a process"
// - docs/extensions/extension-protocol.md § "Stopping a started process"
// - docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block"
// - docs/wrappfile/processes-and-mounts.md § "Command runners"
extension LaunchSession {
  /// The step's command runner, if one runs its command itself.
  static func commandRunner(of node: LaunchNode) -> JSONValue? {
    guard ["RUN", "START"].contains(node.keyword), node.json["execute"] == nil else {
      return nil
    }
    return node.json["handled-by"]?.arrayValue?.first { $0["point"] == "command-runner" }
  }

  func runHandledSteps(_ node: LaunchNode, by handling: JSONValue)
    async throws(LaunchFailure) -> Flow
  {
    let handler = handling["handler"].flatMap { $0 == .null ? nil : $0 }
    let isProcess =
      node.keyword == "START"
      || node.allOptions.contains {
        ["monitor-process", "fail-when", "done-when"].contains($0.name)
      }
    for json in handling["steps"]?.arrayValue ?? [] {
      if quitSignal != nil { return .quit }
      if let sideFailure { throw sideFailure }
      guard let handler, json["execute"] != nil else {
        let flow = try await run(LaunchNode(json))
        if flow != .next { return flow }
        continue
      }
      let step = LaunchNode(json).named(as: node.keyword)
      let by = handling["by"]?.stringValue ?? ""
      if isProcess && json["process"]?.boolValue == true {
        if node.keyword == "START" {
          try await startRunner(node, step, handler: handler)
        } else {
          try await runRunnerProcess(node, step, handler: handler, by: by)
        }
      } else {
        try await runRunnerWork(step, handler: handler, by: by)
      }
    }
    return quitSignal != nil ? .quit : .next
  }

  /// A runner's work for a `RUN`: once it answers, the step waits for what it started,
  /// as a `RUN`'s does, but what it handed to a started process (`belongs-to`), which
  /// is left to that process.
  /// - docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block" - what belongs to a
  ///   started process is left to it
  private func runRunnerWork(_ step: LaunchNode, handler: JSONValue, by: String)
    async throws(LaunchFailure)
  {
    stepsStarted += 1
    let number = stepsStarted
    let temp = try handlerTemp(number, at: step)
    defer { try? FileManager.default.removeItem(at: temp) }
    let handlerPid = Locked<pid_t?>(nil)
    let handed = LaunchHanded(step: number, processes: processes, handler: handlerPid)
    handedSteps[number] = handed
    defer { handedSteps[number] = nil }
    let (snapshot, context) = aliveContext(by: by)
    let hooks = ProcessHooks(belongsTo: handOver(by: by, snapshot: snapshot, into: handed))
    let work = try executeWork(
      step, handler: handler, number: number, temp: temp, hooks: hooks, context: context,
      handlerPid: handlerPid, handed: handed)
    try await awaitWork(work, number: number, at: step)
    await waitForWhatItStarted(started: [], step: number, leaving: handed)
    // Once what's its own has ended, what's left of its step is the started process's it
    // was handed to; a step that failed first isn't sealed, its own left its own.
    handed.seal()
  }

  /// What's alive as a runner's work is sent its `execute`, its processes oldest first,
  /// each its `as`, its command and whether this runner runs it; `belongs-to`'s `process`
  /// indexes this, as it was when sent, whatever has ended since
  /// (docs/extensions/extension-protocol.md § "The actions" - `alive`).
  /// With `mounts`, for an editor's or a mount type's, the mounts of registered types in
  /// place too, each its `as` and `target`, among the processes in the order placed.
  func aliveContext(by: String, mounts: Bool = false) -> ([AliveProcess], JSONValue) {
    let snapshot = alive
    let processes: [(step: Int, entry: JSONValue)] = snapshot.map { entry in
      let argument = entry.node.arguments.first ?? .null
      let command =
        RawCommand(json: argument).flatMap { try? $0.shellText() }.map(JSONValue.string)
        ?? argument
      let ours = Self.commandRunner(of: entry.node)?["by"]?.stringValue == by
      return (
        entry.step,
        [
          "as": entry.name.map(JSONValue.string) ?? .null, "command": command,
          "by-this-handler": .bool(ours),
        ]
      )
    }
    let all = mounts ? processes + mountsAlive() : processes
    let entries = all.enumerated().sorted {
      ($0.element.step, $0.offset) < ($1.element.step, $1.offset)
    }.map(\.element.entry)
    return (snapshot, ["used-in": "launch", "alive": .array(entries)])
  }

  /// How a runner's work says which program it started: one of its step's, never a
  /// process outside the launch.
  /// - docs/extensions/extension-protocol.md § "`started`: the process's program"
  private static func started(
    _ pid: pid_t, path: String, runner: RunnerProcess, step: LaunchHanded
  ) -> String? {
    // Read once, and checked to be the step's, so the process kept is the one checked:
    // docs/implementation-notes.md § "Programs a handler names"
    guard let found = step.member(pid) else { return "it isn't a process its work started" }
    runner.started(path: path, identity: found.identity)
    return nil
  }

  /// A runner's work for a `RUN` given a signal that takes its process: the program it
  /// says it started is the process its signals watch, and a `--done-when` or
  /// `--fail-when` ends it. With no runner (`by` nil), a code instruction's execute step run
  /// as a process, given `--monitor-process`: the same, its work its own.
  /// - docs/wrappfile/processes-and-mounts.md § "Ending a process early"
  /// - docs/extensions/executable-handlers.md § "As a process"
  func runRunnerProcess(
    _ node: LaunchNode, _ step: LaunchNode, handler: JSONValue, by: String?
  ) async throws(LaunchFailure) {
    let options = try stepSignals(node)
    stepsStarted += 1
    let number = stepsStarted
    let temp = try handlerTemp(number, at: step)
    defer { try? FileManager.default.removeItem(at: temp) }
    let runner = RunnerProcess(
      stopInput: nil, stopLimit: .seconds(60), container: nil, askStop: { _, _ in },
      onWarning: { [log] in log?.line($0) })
    runnerSteps[number] = runner
    defer { runnerSteps[number] = nil }
    let handlerPid = Locked<pid_t?>(nil)
    let handed = LaunchHanded(step: number, processes: processes, handler: handlerPid)
    handedSteps[number] = handed
    defer { handedSteps[number] = nil }
    let folder = temp.appending(path: "process", directoryHint: .isDirectory)
    let outputFiles = try processOutput(folder, at: step)
    var hooks = ProcessHooks(
      started: { path, pid in
        if let why = Self.started(pid, path: path, runner: runner, step: handed) { return why }
        let monitored = MonitoredProcess(
          name: nil, pid: pid, path: path, folder: folder,
          exitStatus: { runner.exitStatus })
        await self.armRunnerStep(options, number: number, monitored: monitored, at: node)
        return nil
      })
    var context: JSONValue?
    if let by {
      let (snapshot, alive) = aliveContext(by: by)
      context = alive
      hooks.belongsTo = handOver(by: by, snapshot: snapshot, into: handed)
    }
    let work = try executeWork(
      step, handler: handler, number: number, temp: temp, hooks: hooks, context: context,
      handlerPid: handlerPid, handed: handed, runner: by != nil, outputFiles: outputFiles)
    var failed: LaunchFailure?
    do throws(LaunchFailure) {
      try await awaitWork(work, number: number, at: step)
    } catch {
      failed = error
    }
    runner.workEnded(failure: failed?.message)
    await waitForWhatItStarted(started: [], step: number, leaving: handed)
    handed.seal()
    poll(final: .step(number))
    signals.watchers.disarm { $0.owner == .step(number) }
    signals.endings[number] = nil
    await waitForBodies(of: Set(options.map(\.1.key)))
    if quitSignal != nil { return }
    // docs/extensions/extension-protocol.md § "Watching" - a watch it armed failed.
    if let message = signals.watchFailures.removeValue(forKey: number) {
      throw failure(node, message)
    }
    if let (done, signal) = signals.endedBy.removeValue(forKey: number) {
      if done { return }
      throw failure(node, "its --fail-when signal \(signal) triggered, so it was ended")
    }
    if let failed { throw failed }
  }

  /// What a runner's `RUN` process's signals are armed with, once its work says which
  /// program it started; one that can't be armed ends it.
  private func armRunnerStep(
    _ options: [(String, LaunchSignalDecl)], number: Int, monitored: MonitoredProcess,
    at node: LaunchNode
  ) {
    do throws(LaunchFailure) {
      try armStep(options, step: number, process: monitored, at: node)
    } catch {
      log?.line("\(node.named): \(error.message)")
      endRunningStep(number)
    }
  }

  /// A `START` a runner runs: its work started, and left running; the `START` moves on
  /// once it has said which program it started, and once it's ready, when its step
  /// declared `ready` and no `--ready-when` decides instead.
  private func startRunner(_ node: LaunchNode, _ step: LaunchNode, handler: JSONValue)
    async throws(LaunchFailure)
  {
    let options = try stepSignals(node)
    stepsStarted += 1
    let number = stepsStarted
    let temp = try handlerTemp(number, at: step)
    let stop = step.json["stop"].flatMap { $0 == .null ? nil : $0 }
    guard let executable = try launchHandler(handler, at: step) else {
      throw failure(step, "its handler isn't in the app")
    }
    let (log, environment) = (self.log, environment(step: number))
    let hello = settings.helloLimit
    let runner = RunnerProcess(
      stopInput: stop, stopLimit: .seconds(60), container: nil,
      askStop: { input, pid in
        try await Self.askStop(
          executable, input: input, pid: pid, temp: temp, environment: environment, log: log,
          helloLimit: hello)
      }, onWarning: { log?.line("\(node.named): \($0)") })
    let handlerPid = Locked<pid_t?>(nil)
    let own = LaunchHanded(step: number, processes: processes, handler: handlerPid)
    let hooks = ProcessHooks(
      started: { path, pid in Self.started(pid, path: path, runner: runner, step: own) },
      ready: { runner.ready() })
    let outputFiles = try processOutput(
      temp.appending(path: "process", directoryHint: .isDirectory), at: step)
    let work = try executeWork(
      step, handler: handler, number: number, temp: temp, hooks: hooks, handlerPid: handlerPid,
      outputFiles: outputFiles)
    handlerWork[number] = work
    Task {
      do {
        try await work.value
        runner.workEnded(failure: nil)
      } catch {
        runner.workEnded(failure: "\(error)")
      }
      try? FileManager.default.removeItem(at: temp)
      await self.runnerEnded(number)
    }
    runner.cancelling { work.cancel() }
    // A quit ends it while it's waited for, as a START's wait is ended.
    let started = await withTaskCancellationHandler {
      await runner.waitStarted()
    } onCancel: {
      work.cancel()
    }
    guard let pid = started, let path = runner.path else {
      await runner.end(gracefully: false)
      if quitSignal != nil { return }
      throw failure(
        node, runner.failure ?? "its runner's work ended before it said which program it started")
    }
    let monitored = MonitoredProcess(
      name: node.asName, pid: pid, path: path,
      folder: temp.appending(path: "process", directoryHint: .isDirectory),
      exitStatus: { runner.exitStatus })
    alive.append(
      AliveProcess(
        name: node.asName, runner: runner, pid: pid, step: number, monitored: monitored,
        node: node, signals: Set(options.map(\.1.key))))
    if let name = node.asName { startedByName[name] = monitored }
    log?.line("\(node.named) started (pid \(pid)), run by its command runner")
    watchForTheFirstWindow()
    Task {
      _ = await runner.wait()
      await self.processEnded(pid)
    }
    let ready = try armStart(options, pid: pid, monitored: monitored, step: number, at: node)
    if let ready {
      try await waitUntilReady(node, ready, step: number) { _ = await runner.wait() }
    } else if step.json["ready"]?.boolValue == true {
      let ready = await withTaskCancellationHandler {
        await runner.waitReady()
      } onCancel: {
        Task { await runner.end(gracefully: false) }
      }
      guard ready else {
        if quitSignal != nil { return }
        throw failure(
          node,
          "its process ended before its command runner said it was ready"
            + (runner.failure.map { ": \($0)" } ?? ""))
      }
    }
  }

  /// A process's output files, in its folder: what its work writes, its `stdout`,
  /// `stderr` and `output` (docs/extensions/executable-handlers.md § "As a process").
  private func processOutput(_ folder: URL, at node: LaunchNode) throws(LaunchFailure)
    -> ProcessOutputFiles
  {
    do {
      return try ProcessOutputFiles(folder: folder)
    } catch {
      throw failure(node, "its process's output files can't be made: \(error)")
    }
  }

  /// A runner's `START`ed process's work has ended.
  private func runnerEnded(_ number: Int) {
    handlerWork[number] = nil
  }

  /// How a runner's work for a `RUN` hands programs to a started process it runs, by its
  /// place among the processes alive, oldest first
  /// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
  /// `process` indexes `snapshot`, what was alive when its `execute` was sent.
  private func handOver(by: String, snapshot: [AliveProcess], into handed: LaunchHanded)
    -> @Sendable ([pid_t], Int) async -> String?
  {
    { pids, index in
      Self.handOver(pids, to: index, by: by, snapshot: snapshot, into: handed)
    }
  }

  private static func handOver(
    _ pids: [pid_t], to index: Int, by: String, snapshot: [AliveProcess],
    into handed: LaunchHanded
  ) -> String? {
    guard snapshot.indices.contains(index) else {
      return "there's no process \(index) alive: \(snapshot.count) were"
    }
    let entry = snapshot[index]
    let named = entry.name ?? "unnamed"
    let runBy = Self.commandRunner(of: entry.node)?["by"]?.stringValue
    guard let runner = entry.runner, runBy == by else {
      return "process \(index) (\(named)) isn't one it runs"
    }
    guard runner.isAlive else { return "process \(index) (\(named)) isn't alive" }
    // Only programs its command started, of its step's, are handed over, each to the
    // process named alone, and only while that process can't be stopping, so none is left
    // with no one to end it:
    // docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs"
    let key = ObjectIdentifier(runner)
    guard
      let refused = runner.adopt(
        handed.share(for: key), handing: { handed.handOver(pids, to: key) })
    else { return "process \(index) (\(named)) is being stopped" }
    guard refused.isEmpty else {
      return "\(refused.map(String.init).joined(separator: ", ")) "
        + (refused.count == 1 ? "isn't a program" : "aren't programs")
        + " its command started"
    }
    return nil
  }

  /// The runner's `stop`, sent to a fresh process of the app's copy of its handler, in the
  /// `launch` phase; answered once the process has ended.
  static func askStop(
    _ executable: HandlerImplementation, input: JSONValue, pid: pid_t, temp: URL,
    environment: [String: String], log: LaunchLog?, helloLimit: Duration
  ) async throws {
    let folder = temp.appending(path: "stop-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var request = ExecuteRequest(
      name: "", phase: .launch, input: input, tree: folder, temp: folder, granted: [:])
    request.provider = .commandRunner
    request.action = "stop"
    request.sent = ["input": input, "pid": .number(Double(pid))]
    let responder = ExecuteResponder(
      rules: ExecuteRules(
        calls: [], downloads: [], unlistedDownloads: false, signals: [:], process: false,
        ready: false),
      named: "the command runner's stop", runCall: { _ in ["ok": false] },
      fetch: { _, _, _ in throw ExecuteFailed("a stop downloads nothing") },
      trigger: { _, _ in })
    try await ExecuteWork.run(
      executable, request: request, sandbox: nil, environment: environment,
      responder: responder, output: { _, line in log?.line("stop: \(line)") },
      helloTimeLimit: helloLimit)
  }

  /// Stops a started process a runner runs: the runner's `stop` first, then `SIGTERM`
  /// and `SIGKILL` for what's left of its step; it ends once that has.
  func stopRunner(_ entry: AliveProcess, _ runner: RunnerProcess) async {
    log?.line("stopping \(entry.name ?? "the process") (pid \(entry.pid))")
    await runner.stop()
    LaunchProcesses.signal(processes.members(step: entry.step), SIGTERM)
    let (grace, step, processes) = (settings.quitGrace, entry.step, self.processes)
    let killer = Task {
      do { try await Task.sleep(for: .seconds(grace)) } catch { return }
      LaunchProcesses.signal(processes.members(step: step), SIGKILL)
    }
    await waitForWhatItStarted(started: [], step: entry.step)
    killer.cancel()
    poll(final: .process(entry.pid))
  }
}
