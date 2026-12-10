import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// A `RUN` or `START` whose command a command runner runs itself, built: the runner's
// steps in the `RUN`'s place, part of its step, its mounts in place for all of them; a
// process its runner's work runs, started, ready and stopped as the runner says.
// - docs/extensions/extension-points.md § "Its forms"
// - docs/extensions/executable-handlers.md § "Command runners"
// - docs/extensions/executable-handlers.md § "As a process"
// - docs/extensions/extension-protocol.md § "Running a command"
// - docs/extensions/extension-protocol.md § "Stopping a started process"
// - docs/wrappfile/processes-and-mounts.md § "Command runners"
// - docs/wrappfile/processes-and-mounts.md § "A `RUN`'s processes"
extension Builder {
  /// The step's command runner, if one runs its command itself.
  static func commandRunner(of planned: PlannedStep) -> PlannedHandling? {
    guard ["RUN", "START"].contains(planned.keyword), planned.execute == nil else { return nil }
    return planned.handledBy.first { $0.point == .commandRunner }
  }

  /// Runs the runner's steps in the step's place.
  func runCommandRunner(
    _ planned: PlannedStep, _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let context = place.context
    var specs: [MountSpec] = []
    for option in planned.options where option.name == "mount" {
      guard let value = option.value else { continue }
      do {
        specs.append(try MountSpec.parse(value))
      } catch {
        throw ExecuteFailed("its --mount: \(error.message)")
      }
    }
    // docs/extensions/extension-points.md § "Its forms" - the RUN's mounts are in place
    // for all of its runner's steps.
    let placed = try await context.placeMounts(specs)
    do {
      try await runnerSteps(planned, handling, at: place)
    } catch {
      await context.removeMounts(placed)
      throw error
    }
    await context.removeMounts(placed)
  }

  private func runnerSteps(
    _ planned: PlannedStep, _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let isProcess =
      planned.keyword == "START"
      || planned.options.contains {
        ["monitor-process", "fail-when", "done-when"].contains($0.name)
      }
    for node in handling.steps.flatMap(\.runnable) {
      let node = node.replacingStepTemp(with: place.stepTemp)
      guard let execute = node.execute else {
        try await run(
          node, step: place.execute.step, contents: place.execute.contents,
          work: place.execute.work, stages: place.execute.stages,
          session: place.execute.session, mounts: place.execute.mounts,
          stage: place.execute.stage, prefetched: place.execute.prefetched,
          bus: place.execute.bus, lines: place.lines, sharing: place.temporary)
        continue
      }
      if isProcess && execute.process {
        if planned.keyword == "START" {
          try await startRunnerProcess(planned, node, execute, handling, at: place)
        } else {
          try await runRunnerProcess(planned, node, execute, handling, at: place)
        }
      } else {
        try await runRunnerWork(planned, node, execute, handling, at: place)
      }
    }
  }

  /// A runner's work for a `RUN`, contained: what it leaves once it answers is waited
  /// for, then stopped, but what it handed to a started process with `belongs-to`
  /// (docs/wrappfile/processes-and-mounts.md § "A `RUN`'s processes").
  private func runRunnerWork(
    _ planned: PlannedStep, _ node: PlannedStep, _ execute: PlannedExecute,
    _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let container = try Container(folder: containment(place))
    defer { container.remove() }
    let hooks = ProcessHooks(
      belongsTo: belongsTo(planned, handling, container: container, session: place.execute.session))
    do {
      try await runExecute(
        node, execute, context: place.context, at: place.execute, lines: place.lines,
        runner: RunnerWork(container: container, hooks: hooks))
    } catch {
      _ = await container.stop()
      throw error
    }
    let left = await container.settle()
    if !left.isEmpty {
      warning(at: place.execute.step.at)(Container.leftMessage(left, of: "the step"))
    }
  }

  /// A runner's work for a `RUN` given a signal that takes its process: the program it
  /// says it started is the process its signals watch, and a `--done-when` or
  /// `--fail-when` ends it.
  /// - docs/wrappfile/processes-and-mounts.md § "Ending a process early"
  private func runRunnerProcess(
    _ planned: PlannedStep, _ node: PlannedStep, _ execute: PlannedExecute,
    _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let container = try Container(folder: containment(place))
    defer { container.remove() }
    let runner = RunnerProcess(
      stopInput: nil, stopLimit: wrappa.handlers.limits.stop, container: container,
      askStop: { _, _ in }, onWarning: warning(at: place.execute.step.at))
    let signals = await place.context.signals
    let endedBy = Locked<StepEnding?>(nil)
    let watching = Locked<(MonitoredProcess, Task<Void, Never>)?>(nil)
    var hooks = ProcessHooks(
      started: { path, pid in
        runner.started(path: path, pid: pid)
        guard let signals else { return }
        let monitored = MonitoredProcess(
          name: nil, pid: pid, path: path, folder: place.temporary,
          exitStatus: { RunnerProcess.alive(pid) ? nil : 0 })
        await signals.started(monitored)
        let ending = Task {
          guard let reason = await signals.ending() else { return }
          endedBy.set(reason)
          await runner.end(gracefully: true)
        }
        watching.set((monitored, ending))
      },
      belongsTo: belongsTo(planned, handling, container: container, session: place.execute.session))
    hooks.ready = nil
    var failure: (any Error)?
    do {
      try await runExecute(
        node, execute, context: place.context, at: place.execute, lines: place.lines,
        runner: RunnerWork(container: container, hooks: hooks))
    } catch {
      failure = error
    }
    runner.workEnded(failure: failure.map { "\($0)" })
    if let (monitored, ending) = watching.get() {
      await signals?.ended(monitored)
      ending.cancel()
      await ending.value
    }
    switch endedBy.get() {
    case .done?: break
    case .failed(let signal)?: throw EndedBySignal(signal: signal)
    case nil: if let failure { throw failure }
    }
    let left = await container.settle()
    if !left.isEmpty {
      warning(at: place.execute.step.at)(Container.leftMessage(left, of: "the step"))
    }
  }

  /// A `START` a runner runs: its work started, and left running; the `START` moves on
  /// once it has said which program it started, and once it's ready, when its step
  /// declared `ready` and no `--ready-when` decides instead
  /// (docs/extensions/extension-protocol.md § "`ready`: the process is ready").
  private func startRunnerProcess(
    _ planned: PlannedStep, _ node: PlannedStep, _ execute: PlannedExecute,
    _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let session = place.execute.session
    let folder = session.folder.appending(
      path: "processes/\(place.execute.step.number)", directoryHint: .isDirectory)
    let temporary = folder.appending(path: "tmp", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    let container = try Container(
      folder: folder.appending(path: "containment", directoryHint: .isDirectory))
    let made = Locked<(SandboxProfile, [String: String])?>(nil)
    guard let implementation = node.handler?.implementation else {
      throw ExecuteFailed("its command runner \(handling.by)'s handler wasn't read")
    }
    let onWarning = warning(at: place.execute.step.at)
    let helloLimit = wrappa.handlers.limits.hello
    let tree = place.execute.contents
    let output = stepOutput(place.execute.step, lines: place.lines)
    let runner = RunnerProcess(
      stopInput: execute.stop, stopLimit: wrappa.handlers.limits.stop, container: container,
      askStop: { input, pid in
        guard let made = made.get() else { return }
        try await Self.askStop(
          implementation, input: input, pid: pid, under: made, tree: tree, temporary: temporary,
          helloTimeLimit: helloLimit, output: output)
      }, onWarning: onWarning)
    let work = RunnerWork(
      container: container,
      hooks: ProcessHooks(
        started: { path, pid in runner.started(path: path, pid: pid) },
        ready: { runner.ready() }),
      temporary: temporary, made: { made.set(($0, $1)) })
    let (context, at, lines) = (place.context, place.execute, place.lines)
    let task = Task {
      do {
        try await self.runExecute(
          node, execute, context: context, at: at, lines: lines, runner: work)
        runner.workEnded(failure: nil)
      } catch {
        runner.workEnded(failure: "\(error)")
      }
    }
    runner.cancelling { task.cancel() }
    let pid = await withTaskCancellationHandler {
      await runner.waitStarted()
    } onCancel: {
      task.cancel()
    }
    guard let pid, let path = runner.path else {
      await runner.end(gracefully: false)
      throw ExecuteFailed(
        runner.failure ?? "its runner's work ended before it said which program it started")
    }
    try await register(
      planned, runner: runner, pid: pid, path: path, folder: folder,
      ready: execute.ready, at: place)
  }

  /// A runner's started process, added to what's alive, armed with its signals, and
  /// waited for until it's ready.
  private func register(
    _ planned: PlannedStep, runner: RunnerProcess, pid: pid_t, path: String, folder: URL,
    ready declared: Bool, at place: HandlingPlace
  ) async throws {
    let session = place.execute.session
    let signals = await place.context.signals
    let monitored = MonitoredProcess(
      name: planned.asName, pid: pid, path: path, folder: folder,
      exitStatus: { runner.isAlive ? nil : 0 })
    let started = StartedProcess(
      name: planned.asName, stage: place.execute.stage, runner: runner,
      onWarning: warning(at: place.execute.step.at),
      onEnd: { await signals?.processEnded(monitored) })
    await session.processes.add(started)
    let table = session.processes
    if let signals {
      await signals.started(monitored)
      await signals.stoppable(monitored) {
        if await table.remove(started) { await started.stop() }
      }
    }
    let readyWhen = planned.options.contains { $0.name == "ready-when" }
    if readyWhen, let signals {
      guard await signals.ready(monitored) else {
        if await table.remove(started) { await started.stop() }
        throw ExecuteFailed("the process ended before its --ready-when signal triggered")
      }
    } else if declared {
      guard await runner.waitReady() else {
        if await table.remove(started) { await started.stop() }
        throw ExecuteFailed(
          "the process ended before its command runner said it was ready"
            + (runner.failure.map { ": \($0)" } ?? ""))
      }
    }
  }

  /// How a runner's work for a `RUN` hands programs to a started process it runs, by its
  /// place among the processes alive at the step, oldest first
  /// (docs/extensions/extension-protocol.md § "`belongs-to`: a started process's programs").
  private func belongsTo(
    _ planned: PlannedStep, _ handling: PlannedHandling, container: Container,
    session: BuildSession
  ) -> @Sendable ([pid_t], Int) async -> String? {
    let processes = (planned.alive ?? []).reversed().filter { $0.kind == .process }
    let by = handling.by
    return { pids, index in
      guard processes.indices.contains(index) else {
        return "there's no process \(index) alive: \(processes.count) are"
      }
      let entry = processes[index]
      guard entry.runBy == by else {
        return "process \(index) (\(entry.name ?? "unnamed")) isn't one it runs"
      }
      guard let name = entry.name, let started = await session.processes.named(name),
        let runner = started.runner
      else { return "process \(index) (\(entry.name ?? "unnamed")) isn't alive" }
      container.spare(pids)
      runner.adopt(pids)
      return nil
    }
  }

  /// The runner's `stop`, sent to a fresh process of its handler, under its work's
  /// sandbox, which may signal the process it stops, being in another sandbox; answered
  /// once the process has ended.
  /// - docs/extensions/extension-protocol.md § "Stopping a started process"
  static func askStop(
    _ implementation: HandlerImplementation, input: JSONValue, pid: pid_t,
    under made: (sandbox: SandboxProfile, environment: [String: String]), tree: URL,
    temporary: URL,
    helloTimeLimit: Duration,
    output: @escaping @Sendable (WrappaExecutor.OutputStream, String) -> Void
  ) async throws {
    var sandbox = made.sandbox
    sandbox.containerRules = "(allow signal)\n"
    var request = ExecuteRequest(
      name: "", phase: .build, input: input, tree: tree, temp: temporary, granted: [:])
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
      implementation, request: request, sandbox: sandbox, environment: made.environment,
      responder: responder, output: output, helloTimeLimit: helloTimeLimit)
  }

  /// What a step's handler writes, as the step's output.
  private func stepOutput(_ step: BuildEvent.Step, lines: LastLines)
    -> @Sendable (WrappaExecutor.OutputStream, String) -> Void
  {
    let (onEvent, buildID) = (self.onEvent, self.buildID)
    return { stream, line in
      lines.append(line)
      onEvent(
        BuildEvent(
          kind: .output, build: buildID, time: Date(),
          fields: [
            "source": ["step": step.json], "stream": .string(stream.rawValue),
            "line": .string(line),
          ]))
    }
  }

  /// A folder of its own for a runner's work's marker and control files.
  private func containment(_ place: HandlingPlace) -> URL {
    place.execute.work.appending(
      path: "containment/\(place.execute.step.number)-runner-\(UUID().uuidString)",
      directoryHint: .isDirectory)
  }
}
