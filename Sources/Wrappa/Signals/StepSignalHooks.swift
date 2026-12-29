import Foundation
import WrappaExecutor
import WrappaPlanner

/// One step's `WITH` as it runs: its `ON`s, listening while its process is alive, and the
/// `STOP`, `FAIL` and `READY` they give it
/// (docs/wrapp/variables-and-signals.md § "Events of a statement's own").
actor StepSignalHooks: StepSignals {
  let bus: SignalBus
  /// Whether it's a `RUN --detach`: its process outlives the step.
  private let isDetached: Bool
  let step: BuildStep
  /// The tree the step runs in, which a relative path a watcher reads is in.
  let contents: URL
  nonisolated let keepsOutput: Bool
  /// Whether its `WITH` holds an `ON`, and one of them a `READY`.
  private let hears: Bool
  private let waitsForReady: Bool
  /// Whether it's a code instruction's use run as a process.
  private let isProcess: Bool
  private var endingWait: UUID?
  private var readyWait: UUID?

  init(bus: SignalBus, planned: PlannedStatement, step: BuildStep, contents: URL) {
    self.bus = bus
    isDetached = planned.isDetachedRun
    self.step = step
    self.contents = contents
    hears = planned.with?.hears == true
    waitsForReady = planned.with?.waitsForReady == true
    isProcess = planned.execute?.process == true
    keepsOutput = planned.keyword == "RUN" && !planned.isDetachedRun && hears
  }

  /// A code instruction's use's work is about to start: its `WITH`'s `ON`s hear its events
  /// from here, and, when it isn't run as a process, all they listen to.
  func useStarted() async {
    guard hears else { return }
    if isProcess {
      await bus.listenForEvents(of: step.number)
    } else {
      await attach(nil, started: nil)
    }
  }

  func started(_ process: MonitoredProcess) async {
    await bus.processStarted(process)
    if hears && !isDetached { endingWait = await bus.expect([SignalBus.endKey(step.number)]) }
    if waitsForReady { readyWait = await bus.expect([SignalBus.readyKey(step.number)]) }
    if hears && !isDetached { await attach(process, started: nil) }
  }

  /// Its `WITH`'s `ON`s listen from here, before the process writes anything.
  private func attach(_ process: MonitoredProcess?, started: StartedProcess?) async {
    await bus.attach(
      AttachedStatement(step: step, process: process, started: started), contents: contents)
  }

  func ending() async -> StepEnding? {
    guard let endingWait, await bus.wait(endingWait) != nil else { return nil }
    return await bus.ending(of: step.number)
  }

  func ready(_ process: MonitoredProcess) async -> Bool {
    guard let readyWait else { return true }
    let bus = self.bus
    // Its READY, or the process ending first, which fails the step.
    return await withTaskGroup(of: Bool.self) { group in
      group.addTask { await bus.wait(readyWait) != nil }
      group.addTask {
        // Until it has ended and its output has all been read, then one last look, as its
        // READY may have come as it ended.
        while !process.finished() && !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(100))
        }
        if process.finished() { await bus.processEnded(process) }
        return false
      }
      var ready = false
      for await result in group {
        ready = result
        if result { break }
        // The process ended: wait no longer than the read that came with it.
        await bus.cancelWait(readyWait)
      }
      group.cancelAll()
      return ready
    }
  }

  func stoppable(_ process: MonitoredProcess, by started: StartedProcess) async {
    if hears && isDetached { await attach(process, started: started) }
  }

  /// A `RUN`'s process has ended: its watchers read a last time, and its `WITH`'s commands
  /// hear what that read found.
  func ended(_ process: MonitoredProcess) async {
    await bus.poll(finalFor: .step(step.number))
  }

  func processEnded(_ process: MonitoredProcess) async {
    await bus.processEnded(process)
  }

  func failed(_ message: String) async {
    await bus.fail(SignalFailure(message: message, step: step))
  }
}
