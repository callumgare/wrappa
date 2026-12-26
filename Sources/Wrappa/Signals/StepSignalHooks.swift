import Foundation
import WrappaExecutor
import WrappaPlanner

/// One step's signals as it runs: what its process arms, the signals that can end it, and
/// a `START`'s `--ready-when` (docs/wrapp/states-and-signals.md § "Arming a signal").
actor StepSignalHooks: StepSignals {
  let bus: SignalBus
  let signals: [StepSignal]
  let keyword: String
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
    signals = planned.signals
    keyword = planned.keyword
    self.step = step
    self.contents = contents
    hears = planned.with?.hears == true
    waitsForReady = planned.with?.waitsForReady == true
    isProcess = planned.execute?.process == true
    keepsOutput =
      planned.keyword == "RUN" && (hears || planned.signals.contains { $0.watcher != nil })
  }

  private var isStart: Bool { keyword == "START" }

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
    var ending = Set(signals.filter { !isStart && [.fail, .done].contains($0.role) }.map(\.key))
    if hears && !isStart { ending.insert(SignalBus.endKey(step.number)) }
    if !ending.isEmpty { endingWait = await bus.expect(ending) }
    var ready = Set(signals.filter { $0.role == .ready }.map(\.key))
    // Its own STOP ends the wait too, whatever it waits for.
    if waitsForReady || (hears && !ready.isEmpty) { ready.insert(SignalBus.readyKey(step.number)) }
    if !ready.isEmpty { readyWait = await bus.expect(ready) }
    for signal in signals {
      let owner: ArmOwner
      switch (signal.role, isStart) {
      case (.monitor, true): owner = .process(process.pid)
      case (.monitor, false), (.fail, false), (.done, _): owner = .step(step.number)
      case (.ready, _): owner = .once(UUID())
      // A START's --fail-when is armed once what it ends is known.
      case (.fail, true): continue
      }
      // A START's are armed while its process is alive, at most.
      await bus.arm(
        signal, process: process, owner: owner, contents: contents, endsWithProcess: isStart,
        run: step.run)
    }
    if hears && !isStart { await attach(process, started: nil) }
  }

  /// Its `WITH`'s `ON`s listen from here, before the process writes anything.
  private func attach(_ process: MonitoredProcess?, started: StartedProcess?) async {
    await bus.attach(
      AttachedStatement(step: step, process: process, started: started), contents: contents)
  }

  func ending() async -> StepEnding? {
    guard let endingWait, let (key, _) = await bus.wait(endingWait) else { return nil }
    if key == SignalBus.endKey(step.number) { return await bus.ending(of: step.number) }
    let signal = signals.first { $0.key == key && [.fail, .done].contains($0.role) }
    guard let signal else { return nil }
    return signal.role == .done ? .done(signal.name) : .failed(signal.name)
  }

  func ready(_ process: MonitoredProcess) async -> Bool {
    guard let readyWait else { return true }
    let bus = self.bus
    // Its signal, or the process ending first, which fails the step.
    return await withTaskGroup(of: Bool.self) { group in
      group.addTask { await bus.wait(readyWait) != nil }
      group.addTask {
        // Until it has ended and its output has all been read, then one last look, as its
        // signal may have come as it ended.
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

  func stoppable(
    _ process: MonitoredProcess, by started: StartedProcess,
    stop: @escaping @Sendable () async -> Void
  ) async {
    if hears && isStart { await attach(process, started: started) }
    for signal in signals where isStart && signal.role == .fail {
      let owner = ArmOwner.once(UUID())
      await bus.failOnTrigger(
        signal.key, signal: signal.name, step: step, process: process, stop: stop)
      await bus.arm(
        signal, process: process, owner: owner, contents: contents, endsWithProcess: true,
        run: step.run)
    }
  }

  /// A `RUN`'s process has ended: its watchers read a last time. What waits for its
  /// `--fail-when` or `--done-when` hears what that read found, then stops waiting.
  func ended(_ process: MonitoredProcess) async {
    await bus.poll(finalFor: .step(step.number))
  }

  func processEnded(_ process: MonitoredProcess) async {
    await bus.processEnded(process)
  }
}
