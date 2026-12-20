import Foundation
import WrappaExecutor
import WrappaPlanner

// A code instruction's use run as a process, built.
// - docs/extensions/executable-handlers.md § "As a process"
extension Builder {
  /// A code instruction's execute step run as a process, given `--monitor-process`: its
  /// work contained, as a runner's, so the program it says it started is one of its own,
  /// and that program armed with the signals the use names until the work ends.
  /// - docs/extensions/executable-handlers.md § "As a process"
  /// - docs/wrapp/states-and-signals.md § "Arming a signal" - a code instruction run as a process arms with the process while it runs
  func runCodeProcess(
    _ planned: PlannedStatement, _ execute: PlannedExecute, at place: HandlingPlace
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
    let watching = Locked<MonitoredProcess?>(nil)
    let hooks = ProcessHooks(
      started: { path, pid in
        if let why = Self.started(pid, path: path, runner: process, container: container) {
          return why
        }
        guard let signals else { return nil }
        let monitored = MonitoredProcess(
          name: nil, pid: pid, path: path, folder: folder,
          exitStatus: { process.exitStatus })
        await signals.started(monitored)
        watching.set(monitored)
        return nil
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
    if let monitored = watching.get() { await signals?.ended(monitored) }
    let left = failure != nil ? await container.stop() : await container.settle()
    container.seal()
    if !left.isEmpty {
      warning(at: place.execute.step.at, run: place.execute.step.run)(
        Container.leftMessage(left, of: "the step"))
    }
    if let failure { throw failure }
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
