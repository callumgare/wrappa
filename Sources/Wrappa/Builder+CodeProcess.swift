import Foundation
import WrappaExecutor
import WrappaPlanner

// A handler's work run as its step's process, built.
// - docs/extensions/executable-handlers.md § "As a process"
extension Builder {
  /// A handler's work run as its step's process, contained: a code instruction's use's, or a
  /// command runner's for a `RUN`. The program it says it started is the process the
  /// step's signals and its `WITH` watch, and which a `--done-when`, a `--fail-when`, a
  /// `STOP` or a `FAIL` ends.
  /// - docs/extensions/executable-handlers.md § "As a process"
  /// - docs/wrapp/processes-and-mounts.md § "Ending a process early"
  func runWorkProcess(
    _ planned: PlannedStatement, _ execute: PlannedExecute,
    runner: (statement: PlannedStatement, handling: PlannedHandling)?, at place: HandlingPlace
  ) async throws {
    let container = try Container(folder: containment(place))
    defer { container.release() }
    let process = RunnerProcess(
      stopInput: nil, stopLimit: wrappa.handlers.limits.stop, container: container,
      askStop: { _, _ in },
      onWarning: warning(at: place.execute.step.at, run: place.execute.step.run))
    let (folder, outputFiles) = try processOutput(place)
    defer { try? FileManager.default.removeItem(at: folder) }
    let signals = await place.context.signals
    let endedBy = Locked<StepEnding?>(nil)
    let watching = Locked<(MonitoredProcess, Task<Void, Never>)?>(nil)
    let cancelled = Flag()
    let hooks = ProcessHooks(
      started: { path, pid in
        if let why = Self.started(pid, path: path, runner: process, container: container) {
          return why
        }
        guard let signals else { return nil }
        let monitored = MonitoredProcess(
          name: nil, pid: pid, path: path, folder: folder,
          exitStatus: { process.exitStatus }, isBeingEnded: { cancelled.isSet })
        await signals.started(monitored)
        let ending = Task {
          guard let reason = await signals.ending() else { return }
          endedBy.set(reason)
          await process.end(gracefully: true)
        }
        watching.set((monitored, ending))
        return nil
      },
      belongsTo: runner.map {
        belongsTo(
          $0.statement, $0.handling, container: container, session: place.execute.session)
      })
    var failure: (any Error)?
    do {
      try await runExecute(
        planned, execute, context: place.context, at: place.execute, lines: place.lines,
        runner: RunnerWork(container: container, hooks: hooks, outputFiles: outputFiles))
    } catch {
      failure = error
    }
    process.workEnded(failure: failure.map { "\($0)" })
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

  /// A folder of its own for a process a handler's work runs, outside every sandbox's
  /// reach, and its output files there, which its signals' watchers read.
  func processOutput(_ place: HandlingPlace) throws -> (URL, ProcessOutputFiles) {
    let folder = place.execute.work.appending(
      path: "handler-processes/\(place.execute.step.number)-\(UUID().uuidString)",
      directoryHint: .isDirectory)
    return (folder, try ProcessOutputFiles(folder: folder))
  }
}
