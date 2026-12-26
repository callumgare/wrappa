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
// - docs/extensions/executable-handlers.md § "As a process"
// - docs/extensions/protocol/actions.md § "Running a command"
// - docs/extensions/protocol/actions.md § "Stopping a started process"
// - docs/wrapp/processes-and-mounts.md § "Command runners"
// - docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"
extension Builder {
  /// The step's command runner, if one runs its command itself.
  static func commandRunner(of planned: PlannedStatement) -> PlannedHandling? {
    guard ["RUN", "START"].contains(planned.keyword), planned.execute == nil else { return nil }
    return planned.handledBy.first { $0.point == .commandRunner }
  }

  /// Runs the runner's steps in the step's place.
  func runCommandRunner(
    _ planned: PlannedStatement, _ handling: PlannedHandling, at place: HandlingPlace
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
      // docs/wrapp/instructions/run.md § "RUN" - `--timeout` ends a handled RUN's work as
      // it ends a RUN's command, and fails the step.
      let limit = planned.options.first { $0.name == "timeout" }?.value?.stringValue
        .flatMap(DurationText.seconds)
      if planned.keyword == "RUN", let limit {
        try await Self.within(limit) { try await self.runnerSteps(planned, handling, at: place) }
      } else {
        try await runnerSteps(planned, handling, at: place)
      }
    } catch {
      await context.removeMounts(placed)
      throw error
    }
    await context.removeMounts(placed)
  }

  private func runnerSteps(
    _ planned: PlannedStatement, _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let isProcess =
      planned.keyword == "START" || planned.with?.hears == true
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
  /// (docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes").
  private func runRunnerWork(
    _ planned: PlannedStatement, _ node: PlannedStatement, _ execute: PlannedExecute,
    _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let container = try Container(folder: containment(place))
    // What it handed to a started process keeps the files until that process is done.
    defer { container.release() }
    let hooks = ProcessHooks(
      belongsTo: belongsTo(planned, handling, container: container, session: place.execute.session))
    do {
      try await runExecute(
        node, execute, context: place.context, at: place.execute, lines: place.lines,
        runner: RunnerWork(container: container, hooks: hooks))
    } catch {
      _ = await container.stop()
      container.seal()
      throw error
    }
    let left = await container.settle()
    container.seal()
    if !left.isEmpty {
      warning(at: place.execute.step.at, run: place.execute.step.run)(
        Container.leftMessage(left, of: "the step"))
    }
  }

  /// How a runner's work says which program it started: a process in its own sandbox,
  /// never one outside it.
  /// - docs/extensions/protocol/needs.md § "`started`: the process's program"
  static func started(
    _ pid: pid_t, path: String, runner: RunnerProcess, container: Container
  ) -> String? {
    // Read once, and checked to be in the sandbox, so the process kept is the one checked:
    // docs/internals/sandbox-and-processes.md § "Programs a handler names"
    guard let found = container.member(pid) else {
      return "it isn't a process its work started"
    }
    runner.started(path: path, identity: found.identity)
    return nil
  }

  /// A runner's work for a `RUN` given a signal that takes its process: the program it
  /// says it started is the process its signals watch, and a `--done-when` or
  /// `--fail-when` ends it.
  /// - docs/wrapp/processes-and-mounts.md § "Ending a process early"
  private func runRunnerProcess(
    _ planned: PlannedStatement, _ node: PlannedStatement, _ execute: PlannedExecute,
    _ handling: PlannedHandling, at place: HandlingPlace
  ) async throws {
    let container = try Container(folder: containment(place))
    defer { container.release() }
    let runner = RunnerProcess(
      stopInput: nil, stopLimit: wrappa.handlers.limits.stop, container: container,
      askStop: { _, _ in },
      onWarning: warning(at: place.execute.step.at, run: place.execute.step.run))
    let (folder, outputFiles) = try processOutput(place)
    defer { try? FileManager.default.removeItem(at: folder) }
    let signals = await place.context.signals
    let endedBy = Locked<StepEnding?>(nil)
    let watching = Locked<(MonitoredProcess, Task<Void, Never>)?>(nil)
    let cancelled = Flag()
    var hooks = ProcessHooks(
      started: { path, pid in
        if let why = Self.started(pid, path: path, runner: runner, container: container) {
          return why
        }
        guard let signals else { return nil }
        let monitored = MonitoredProcess(
          name: nil, pid: pid, path: path, folder: folder,
          exitStatus: { runner.exitStatus }, isBeingEnded: { cancelled.isSet })
        await signals.started(monitored)
        let ending = Task {
          guard let reason = await signals.ending() else { return }
          endedBy.set(reason)
          await runner.end(gracefully: true)
        }
        watching.set((monitored, ending))
        return nil
      },
      belongsTo: belongsTo(planned, handling, container: container, session: place.execute.session))
    hooks.ready = nil
    var failure: (any Error)?
    do {
      try await runExecute(
        node, execute, context: place.context, at: place.execute, lines: place.lines,
        runner: RunnerWork(container: container, hooks: hooks, outputFiles: outputFiles))
    } catch {
      failure = error
    }
    runner.workEnded(failure: failure.map { "\($0)" })
    if Task.isCancelled { cancelled.set() }
    // What it left is waited for, as a RUN's is, or stopped at once once it failed or a
    // signal ended it; what it handed to a started process is left to that process.
    let left =
      failure != nil || endedBy.get() != nil
      ? await container.stop() : await container.settle()
    container.seal()
    if !left.isEmpty {
      warning(at: place.execute.step.at, run: place.execute.step.run)(
        Container.leftMessage(left, of: "the step"))
    }
    // Read a last time once the program has ended too, which its work may answer before.
    if let (monitored, ending) = watching.get() {
      await signals?.ended(monitored)
      ending.cancel()
      await ending.value
    }
    switch endedBy.get() {
    case .done?, .stoppedByOwn?: break
    case .failed(let signal)?: throw EndedBySignal(signal: signal)
    case .failedByOwn(let reason)?: throw FailedByOwn(reason)
    case nil: if let failure { throw failure }
    }
  }

  /// A `START` a runner runs: its work started, and left running; the `START` moves on
  /// once it has said which program it started, and once it's ready, when its step
  /// declared `ready` and no `--ready-when` decides instead
  /// (docs/extensions/protocol/needs.md § "`ready`: the process is ready").
  private func startRunnerProcess(
    _ planned: PlannedStatement, _ node: PlannedStatement, _ execute: PlannedExecute,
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
    let onWarning = warning(at: place.execute.step.at, run: place.execute.step.run)
    // docs/formats/events.md § "Every run is in the plan" - a started process's output is on
    // its START's run, by its name.
    let processName = Self.processName(planned)
    let stop = RunnerStop(
      implementation: implementation, tree: place.execute.contents, temporary: temporary,
      containment: folder, helloTimeLimit: wrappa.handlers.limits.hello,
      output: stepOutput(place.execute.step, lines: place.lines, process: processName),
      onWarning: onWarning)
    let runner = RunnerProcess(
      stopInput: execute.stop, stopLimit: wrappa.handlers.limits.stop, container: container,
      askStop: { input, pid in
        guard let made = made.get() else { return }
        try await stop.ask(input: input, pid: pid, under: made)
      }, onWarning: onWarning)
    let work = RunnerWork(
      container: container,
      hooks: ProcessHooks(
        started: { path, pid in
          Self.started(pid, path: path, runner: runner, container: container)
        },
        ready: { runner.ready() }),
      temporary: temporary, made: { made.set(($0, $1)) },
      outputFiles: try ProcessOutputFiles(folder: folder), process: processName)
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
    _ planned: PlannedStatement, runner: RunnerProcess, pid: pid_t, path: String, folder: URL,
    ready declared: Bool, at place: HandlingPlace
  ) async throws {
    let session = place.execute.session
    let signals = await place.context.signals
    // docs/formats/events.md § "Runs reached and ended" - every started process has its
    // process-ended, a runner's too.
    let startedEvents = self.startedEvents(planned, step: place.execute.step)
    let beingEnded = Flag()
    let monitored = MonitoredProcess(
      name: planned.asName, pid: pid, path: path, folder: folder,
      exitStatus: { runner.exitStatus }, isBeingEnded: { beingEnded.isSet })
    let started = StartedProcess(
      name: planned.asName, stage: place.execute.stage, runner: runner,
      origin: Self.origin(planned.at, via: planned.via), beingEnded: beingEnded,
      onWarning: warning(at: place.execute.step.at, run: place.execute.step.run),
      onEnd: { await signals?.processEnded(monitored) },
      onEnded: { ending in startedEvents?.ended(ending) })
    await session.processes.add(started)
    let table = session.processes
    if let signals {
      await signals.started(monitored)
      await signals.stoppable(monitored, by: started) {
        if await table.remove(started) { await started.stop() }
      }
    }
    // Waiting until it's ready ends it when the build is cancelled, as a START's wait
    // does, so a cancel never waits on a process that won't be ready.
    let readyWhen =
      planned.with?.waitsForReady == true
      || planned.options.contains { $0.name == "ready-when" }
    if readyWhen, let signals {
      let ready = await withTaskCancellationHandler {
        await signals.ready(monitored)
      } onCancel: {
        started.end()
      }
      if Task.isCancelled { throw CancellationError() }
      guard ready else {
        if await table.remove(started) { await started.stop() }
        throw ExecuteFailed("the process ended before it was ready")
      }
    } else if declared {
      let ready = await withTaskCancellationHandler {
        await runner.waitReady()
      } onCancel: {
        started.end()
      }
      if Task.isCancelled { throw CancellationError() }
      guard ready || started.wasStoppedByOwn else {
        if await table.remove(started) { await started.stop() }
        throw ExecuteFailed(
          "the process ended before its command runner said it was ready"
            + (runner.failure.map { ": \($0)" } ?? ""))
      }
    }
  }

  /// How a runner's work for a `RUN` hands programs to a started process it runs, by its
  /// place among the processes alive at the step, oldest first
  /// (docs/extensions/protocol/needs.md § "`belongs-to`: a started process's programs").
  private func belongsTo(
    _ planned: PlannedStatement, _ handling: PlannedHandling, container: Container,
    session: BuildSession
  ) -> @Sendable ([pid_t], Int) async -> String? {
    let processes = (planned.alive ?? []).reversed().filter { $0.kind == .process }
    let by = handling.by
    return { pids, index in
      guard processes.indices.contains(index) else {
        return "there's no process \(index) alive: \(processes.count) are"
      }
      let entry = processes[index]
      let named = entry.name ?? "unnamed"
      guard entry.runBy == by else {
        return "process \(index) (\(named)) isn't one it runs"
      }
      // Which of those alive planned at its place it is, as a START in a loop is planned
      // there more than once.
      let origin = Self.origin(entry.at, via: entry.via)
      let occurrence = processes[..<index].filter {
        Self.origin($0.at, via: $0.via) == origin
      }.count
      guard
        let started = await session.processes.started(at: origin, occurrence: occurrence),
        let runner = started.runner, runner.isAlive
      else { return "process \(index) (\(named)) isn't alive" }
      // Only programs its command started, in its sandbox, are handed over, each to the
      // process named alone, and only while that process can't be stopping, so none is
      // left with no one to end it:
      // docs/extensions/protocol/needs.md § "`belongs-to`: a started process's programs"
      let key = ObjectIdentifier(runner)
      guard
        let refused = runner.adopt(
          container.share(for: key), handing: { container.handOver(pids, to: key) })
      else {
        return "process \(index) (\(named)) is being stopped"
      }
      guard refused.isEmpty else {
        return "\(refused.map(String.init).joined(separator: ", ")) "
          + (refused.count == 1 ? "isn't a program" : "aren't programs")
          + " its command started"
      }
      return nil
    }
  }

  /// Where a `START` was planned, as what's alive beside a later step names it.
  static func origin(_ at: SourceLocation, via: [String]) -> String {
    ([at.description] + via).joined(separator: "\u{0}")
  }

  /// A folder of its own for a runner's work's marker and control files.
  func containment(_ place: HandlingPlace) -> URL {
    place.execute.work.appending(
      path: "containment/\(place.execute.step.number)-runner-\(UUID().uuidString)",
      directoryHint: .isDirectory)
  }
}
