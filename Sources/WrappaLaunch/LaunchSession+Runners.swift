import Darwin
import Foundation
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

  /// The runner's steps, in the step's place.
  func runHandled(_ node: LaunchNode, by handling: JSONValue) async throws(LaunchFailure)
    -> Flow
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
    let handed = Locked<Set<pid_t>>([])
    let hooks = ProcessHooks(belongsTo: handOver(by: by, into: handed))
    let work = try executeWork(step, handler: handler, number: number, temp: temp, hooks: hooks)
    try await awaitWork(work, number: number, at: step)
    await waitForWhatItStarted(started: [], step: number, leaving: handed.get())
  }

  /// A runner's work for a `RUN` given a signal that takes its process: the program it
  /// says it started is the process its signals watch, and a `--done-when` or
  /// `--fail-when` ends it.
  /// - docs/wrappfile/processes-and-mounts.md § "Ending a process early"
  private func runRunnerProcess(
    _ node: LaunchNode, _ step: LaunchNode, handler: JSONValue, by: String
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
    let handed = Locked<Set<pid_t>>([])
    let folder = temp.appending(path: "process", directoryHint: .isDirectory)
    let hooks = ProcessHooks(
      started: { path, pid in
        runner.started(path: path, pid: pid)
        let monitored = MonitoredProcess(
          name: nil, pid: pid, path: path, folder: folder,
          exitStatus: { RunnerProcess.alive(pid) ? nil : 0 })
        await self.armRunnerStep(options, number: number, monitored: monitored, at: node)
      },
      belongsTo: handOver(by: by, into: handed))
    let work = try executeWork(step, handler: handler, number: number, temp: temp, hooks: hooks)
    var failed: LaunchFailure?
    do throws(LaunchFailure) {
      try await awaitWork(work, number: number, at: step)
    } catch {
      failed = error
    }
    runner.workEnded(failure: failed?.message)
    await waitForWhatItStarted(started: [], step: number, leaving: handed.get())
    poll(final: .step(number))
    signals.watchers.disarm { $0.owner == .step(number) }
    signals.endings[number] = nil
    await waitForBodies(of: Set(options.map(\.1.key)))
    if quitSignal != nil { return }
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
    let program = handler["program"]?.stringValue ?? ""
    let executable = settings.app.contents.appending(path: program)
    let (log, environment) = (self.log, environment(step: number))
    let runner = RunnerProcess(
      stopInput: stop, stopLimit: .seconds(60), container: nil,
      askStop: { input, pid in
        try await Self.askStop(
          executable, input: input, pid: pid, temp: temp, environment: environment, log: log)
      }, onWarning: { log?.line("\(node.named): \($0)") })
    let hooks = ProcessHooks(
      started: { path, pid in runner.started(path: path, pid: pid) },
      ready: { runner.ready() })
    let work = try executeWork(step, handler: handler, number: number, temp: temp, hooks: hooks)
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
    guard let pid = await runner.waitStarted(), let path = runner.path else {
      await runner.end(gracefully: false)
      if quitSignal != nil { return }
      throw failure(
        node, runner.failure ?? "its runner's work ended before it said which program it started")
    }
    let monitored = MonitoredProcess(
      name: node.asName, pid: pid, path: path,
      folder: temp.appending(path: "process", directoryHint: .isDirectory),
      exitStatus: { runner.isAlive ? nil : 0 })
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
    let ready = try armStart(options, pid: pid, monitored: monitored, at: node)
    if let ready {
      try await waitUntilReady(node, ready) { _ = await runner.wait() }
    } else if step.json["ready"]?.boolValue == true {
      guard await runner.waitReady() else {
        if quitSignal != nil { return }
        throw failure(
          node,
          "its process ended before its command runner said it was ready"
            + (runner.failure.map { ": \($0)" } ?? ""))
      }
    }
  }

  /// A runner's `START`ed process's work has ended.
  private func runnerEnded(_ number: Int) {
    handlerWork[number] = nil
  }

  /// How a runner's work for a `RUN` hands programs to a started process it runs, by its
  /// place among the processes alive, oldest first
  /// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
  private func handOver(by: String, into handed: Locked<Set<pid_t>>)
    -> @Sendable ([pid_t], Int) async -> String?
  {
    { pids, index in
      await self.handOver(pids, to: index, by: by, into: handed)
    }
  }

  private func handOver(
    _ pids: [pid_t], to index: Int, by: String, into handed: Locked<Set<pid_t>>
  ) -> String? {
    guard alive.indices.contains(index) else {
      return "there's no process \(index) alive: \(alive.count) are"
    }
    let entry = alive[index]
    let runBy = Self.commandRunner(of: entry.node)?["by"]?.stringValue
    guard let runner = entry.runner, runBy == by else {
      return "process \(index) (\(entry.name ?? "unnamed")) isn't one it runs"
    }
    runner.adopt(pids)
    handed.update { $0.formUnion(pids) }
    return nil
  }

  /// The runner's `stop`, sent to a fresh process of the app's copy of its handler, in the
  /// `launch` phase; answered once the process has ended.
  static func askStop(
    _ executable: URL, input: JSONValue, pid: pid_t, temp: URL,
    environment: [String: String], log: LaunchLog?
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
      .executable(executable), request: request, sandbox: nil, environment: environment,
      responder: responder, output: { _, line in log?.line("stop: \(line)") })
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
