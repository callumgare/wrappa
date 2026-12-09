import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax

/// What arms a watcher, and so what disarms it
/// (docs/wrappfile/states-and-signals.md § "Arming a signal").
enum ArmOwner: Hashable {
  /// A top-level signal's, or `ON`'s: the whole build.
  case build
  /// A stage's: until its end, by its name (empty for the default build's top level).
  case stage(String)
  /// A `RUN`'s: while the step runs.
  case step(Int)
  /// A started process's: while it's alive.
  case process(pid_t)
  /// `--ready-when`'s and `--fail-when`'s: until its first trigger.
  case once(UUID)
}

/// A watcher armed: the signal it triggers, by its declaration, and what it reads.
struct ArmedWatcher {
  var key: String
  var owner: ArmOwner
  var probe: any WatcherProbe
  /// The process whose end disarms it, once read a last time.
  var endsWith: MonitoredProcess?
}

/// A `START`'s `--fail-when` signal triggering: the step it fails, and its signal.
struct StartFailure: Error, Sendable {
  var signal: String
  var step: BuildEvent.Step
}

/// One build's signals as it runs: its watchers, polled, the triggers they find heard by
/// each `ON` listening, in order, one trigger at a time, and the steps waiting for one
/// (docs/wrappfile/states-and-signals.md § "Signals").
///
/// It's serial: a trigger reaches every listening `ON`, in the order written, before the
/// next is handled, and what an `ON` triggers is queued behind it, never handled inside
/// another's handling (§ "Signals" - triggers queue). An `ON` in a build only triggers
/// signals, so its body is worked out at once, with nothing to wait for.
actor SignalBus {
  let signals: [String: PlannedSignal]
  let listeners: [PlannedListener]
  /// Each `QUIET` signal's: the signals it listens to, and how long it waits.
  let quiet: [String: (members: Set<String>, seconds: Double)]
  /// Reports a named signal's trigger, as the builder's event.
  let report: @Sendable (String, JSONValue) -> Void
  let warn: @Sendable (String) -> Void
  let interval: Double

  var armed: [ArmedWatcher] = []
  var quietSince: [String: Date] = [:]
  var quietFired: Set<String> = []
  /// The number of the step started last: an `ON` hears what happens while the steps it
  /// listens through run.
  var step = 0
  var processes: [String: MonitoredProcess] = [:]
  var queue: [(key: String, data: JSONValue)] = []
  var waits: [UUID: Wait] = [:]
  var failHandlers: [UUID: FailHandler] = [:]
  /// The `START` whose `--fail-when` failed the build.
  var failure: StartFailure?
  var cancelRunning: (@Sendable () -> Void)?
  var polling: Task<Void, Never>?
  var closed = false

  struct Wait {
    var keys: Set<String>
    var result: (key: String, data: JSONValue)?
    var continuation: CheckedContinuation<(key: String, data: JSONValue)?, Never>?
    var cancelled = false
  }

  struct FailHandler {
    var key: String
    var signal: String
    var step: BuildEvent.Step
    var stop: @Sendable () async -> Void
  }

  init(
    plan: Plan, interval: Double, report: @escaping @Sendable (String, JSONValue) -> Void,
    warn: @escaping @Sendable (String) -> Void
  ) {
    var signals: [String: PlannedSignal] = [:]
    var quiet: [String: (members: Set<String>, seconds: Double)] = [:]
    for signal in plan.signals {
      signals[signal.key] = signal
      if case .quiet(let members, let seconds)? = signal.watcher?.kind {
        quiet[signal.key] = (Set(members), seconds)
      }
    }
    self.signals = signals
    self.quiet = quiet
    listeners = plan.listeners
    self.report = report
    self.warn = warn
    self.interval = interval
  }

  /// Starts looking at the watchers, once each interval, until the build ends.
  func start() {
    guard polling == nil else { return }
    let interval = interval
    polling = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(interval))
        guard let self, !Task.isCancelled else { return }
        await self.poll()
      }
    }
  }

  /// The build has ended: nothing's watched, and nothing waits any longer.
  func close() {
    closed = true
    polling?.cancel()
    polling = nil
    armed = []
    for (id, wait) in waits {
      wait.continuation?.resume(returning: nil)
      waits[id] = nil
    }
    failHandlers = [:]
    cancelRunning = nil
  }

  // MARK: The run order

  func stepStarted(_ number: Int) {
    step = number
  }

  /// A step has ended: every watcher read again, its own a last time, then disarmed
  /// (docs/wrappfile/states-and-signals.md § "Watching a process" - a step ends only once
  /// its signals' `ON`s are done).
  func stepFinished(_ number: Int) {
    poll(finalFor: .step(number))
    armed.removeAll { $0.owner == .step(number) }
  }

  /// A stage's end disarms what it armed (§ "Arming a signal" - while that stage is built).
  func stageFinished(_ name: String?) {
    poll()
    armed.removeAll { $0.owner == .stage(name ?? "") }
  }

  /// A lasting trigger, which the builder reports where the run order reaches it: it
  /// restarts a `QUIET`'s count and ends a wait for it, but the `ON`s hearing it were
  /// worked out when planned (§ "Its signals").
  func noteLasting(_ key: String, data: JSONValue) {
    deliver(key, data, lasting: true)
    drain()
  }

  /// A process a `START` started, whose fields `${process.<name>.…}` reads.
  func processStarted(_ process: MonitoredProcess) {
    if let name = process.name { processes[name] = process }
  }

  // MARK: Arming

  /// A signal with no parameters armed by its declaration, or an `ON`'s watcher written
  /// in place, in the tree of the stage it's in.
  func arm(_ arming: PlannedArming, contents: URL) {
    guard !closed else { return }
    let owner: ArmOwner = arming.wholeBuild ? .build : .stage(arming.stage ?? "")
    add(arming.key, arming.watcher, owner: owner, contents: contents, params: [:])
  }

  /// A signal a step arms with its process (`--monitor-process`, and a `--ready-when`,
  /// `--fail-when` or `--done-when` given one with parameters).
  func arm(
    _ signal: StepSignal, process: MonitoredProcess, owner: ArmOwner, contents: URL
  ) {
    guard !closed, let watcher = signal.watcher else { return }
    let params = signal.processParam.map { [$0: process] } ?? [:]
    add(
      signal.key, watcher, owner: owner, contents: contents, params: params,
      endsWith: owner == .process(process.pid) ? process : nil)
  }

  func add(
    _ key: String, _ watcher: PlannedWatcher, owner: ArmOwner, contents: URL,
    params: [String: MonitoredProcess], endsWith: MonitoredProcess? = nil
  ) {
    // QUIET is armed while any of its signals is: it's worked out as they're polled.
    if case .quiet = watcher.kind { return }
    do {
      let probe = try makeProbe(watcher, key: key, contents: contents, params: params)
      armed.append(ArmedWatcher(key: key, owner: owner, probe: probe, endsWith: endsWith))
    } catch {
      warn("a watcher at \(watcher.at.file):\(watcher.at.line) can't watch: \(error)")
    }
  }

  // MARK: Waiting

  /// Starts waiting for the next trigger of any of these signals, from now: a trigger
  /// before `wait` is called is kept for it.
  func expect(_ keys: Set<String>) -> UUID {
    let id = UUID()
    waits[id] = Wait(keys: keys)
    return id
  }

  /// The trigger an `expect` waited for: which signal, and its data; nil once cancelled,
  /// or when the build ends.
  func wait(_ id: UUID) async -> (key: String, data: JSONValue)? {
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        // Cancelled before it got here, its cancelling found nothing to end.
        guard var wait = waits[id], !wait.cancelled, !closed, !Task.isCancelled else {
          waits[id] = nil
          continuation.resume(returning: nil)
          return
        }
        if let result = wait.result {
          waits[id] = nil
          continuation.resume(returning: result)
          return
        }
        wait.continuation = continuation
        waits[id] = wait
      }
    } onCancel: {
      Task { await self.cancelWait(id) }
    }
  }

  func cancelWait(_ id: UUID) {
    guard var wait = waits[id] else { return }
    if let continuation = wait.continuation {
      waits[id] = nil
      continuation.resume(returning: nil)
    } else {
      wait.cancelled = true
      waits[id] = wait
    }
  }

  /// A `START`'s `--fail-when` signal: once it triggers, the process is ended and the
  /// build fails, naming it, whatever step is running then
  /// (docs/wrappfile/processes-and-mounts.md § "Ending a process early").
  func failOnTrigger(
    _ key: String, signal: String, step: BuildEvent.Step,
    stop: @escaping @Sendable () async -> Void
  ) {
    failHandlers[UUID()] = FailHandler(key: key, signal: signal, step: step, stop: stop)
  }

  /// No longer fails the build: its process has ended.
  func dropFailHandlers(for step: BuildEvent.Step) {
    failHandlers = failHandlers.filter { $0.value.step != step }
  }

  /// What cancels the step running, which a `START`'s `--fail-when` does.
  func running(_ cancel: (@Sendable () -> Void)?) {
    cancelRunning = cancel
    if failure != nil { cancel?() }
  }

  // MARK: Reading the watchers

  /// Reads every watcher armed, then works out each `QUIET`, then hands on what they
  /// found. The watchers whose process has ended are read a last time and disarmed.
  func poll(finalFor owner: ArmOwner? = nil) {
    guard !closed else { return }
    let now = Date()
    var found: [(String, Found)] = []
    var ended: [Int] = []
    for index in armed.indices {
      let processEnded = armed[index].endsWith.map { $0.exitStatus() != nil } ?? false
      let final = processEnded || armed[index].owner == owner
      for data in armed[index].probe.read(now: now, final: final) {
        found.append((armed[index].key, data))
      }
      if processEnded { ended.append(index) }
    }
    for index in ended.reversed() { armed.remove(at: index) }
    for (key, data) in found { moment(key, data) }
    for (key, quiet) in quiet {
      guard armed.contains(where: { quiet.members.contains($0.key) }) else {
        quietSince[key] = nil
        quietFired.remove(key)
        continue
      }
      let since = quietSince[key] ?? now
      quietSince[key] = since
      if !quietFired.contains(key) && now.timeIntervalSince(since) >= quiet.seconds {
        quietFired.insert(key)
        queue.append((key, [:]))
      }
    }
    drain()
  }

  /// Hands on the triggers queued, each to everything waiting for it, then to every `ON`
  /// listening, before the next.
  func drain() {
    while !queue.isEmpty {
      let (key, data) = queue.removeFirst()
      deliver(key, data, lasting: false)
    }
  }

  func deliver(_ key: String, _ data: JSONValue, lasting: Bool) {
    if !lasting, let signal = signals[key] { report(signal.name, data) }
    // docs/wrappfile/states-and-signals.md § "`QUIET`: nothing for a while" - each
    // trigger of one of its signals restarts the count.
    let now = Date()
    for (quietKey, quiet) in quiet where quiet.members.contains(key) {
      quietSince[quietKey] = now
      quietFired.remove(quietKey)
    }
    for (id, wait) in waits where wait.keys.contains(key) && wait.result == nil {
      if let continuation = wait.continuation {
        waits[id] = nil
        continuation.resume(returning: (key, data))
      } else {
        waits[id]?.result = (key, data)
      }
    }
    // --ready-when and --fail-when arm it until its first trigger.
    armed.removeAll { if case .once = $0.owner { $0.key == key } else { false } }
    for (id, handler) in failHandlers where handler.key == key {
      failHandlers[id] = nil
      Task { await handler.stop() }
      if failure == nil {
        failure = StartFailure(signal: handler.signal, step: handler.step)
        cancelRunning?()
      }
    }
    guard !lasting else { return }
    for listener in listeners
    where listener.key == key && listener.from < step && step <= listener.to {
      hear(listener, data)
    }
  }
}
