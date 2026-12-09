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
  /// The tree its paths in the app are in; nil for a top level's with a target.
  var contents: URL?
  /// Where its watcher is written.
  var at: SourceLocation
}

/// What the build's signals fail it with, whatever step is running then: a `START`'s
/// `--fail-when` signal triggering, a trigger whose data doesn't fit its signal, an `ON`
/// that couldn't run, or triggers without end.
struct SignalFailure: Error, Sendable {
  var message: String
  /// The step it's about: a `START`'s, for its `--fail-when`; nil for the step running.
  var step: BuildEvent.Step?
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
  let warn: @Sendable (String, SourceLocation?) -> Void
  let interval: Double

  var armed: [ArmedWatcher] = []
  /// The watchers of stages that have ended, by their signals, for a stage built `FROM`
  /// one to carry on with: a signal with no parameters is one signal, never a copy.
  var parked: [String: (probe: any WatcherProbe, contents: URL?)] = [:]
  var quietSince: [String: Date] = [:]
  var quietFired: Set<String> = []
  /// The number of the step started last: an `ON` hears what happens while the steps it
  /// listens through run.
  var step = 0
  var processes: [String: MonitoredProcess] = [:]
  /// The triggers waiting, each with the moment it comes from, which the triggers `ON`s
  /// make on hearing it share.
  var queue: [Queued] = []
  var moments = 0
  /// The moment whose trigger is being handled, which what an `ON` triggers comes from.
  var current = 0
  var waits: [UUID: Wait] = [:]
  var failHandlers: [UUID: FailHandler] = [:]
  /// What failed the build, once something has.
  var failure: SignalFailure?
  var cancelRunning: (@Sendable () -> Void)?
  var polling: Task<Void, Never>?
  var closed = false

  struct Queued {
    var key: String
    var data: JSONValue
    var moment: Int
  }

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
    /// The process it ends, with which it ends.
    var process: MonitoredProcess
    var stop: @Sendable () async -> Void
  }

  init(
    plan: Plan, interval: Double, report: @escaping @Sendable (String, JSONValue) -> Void,
    warn: @escaping @Sendable (String, SourceLocation?) -> Void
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
    parked = [:]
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

  /// A stage's end disarms what it armed (§ "Arming a signal" - while that stage is built),
  /// keeping each watcher for a stage built `FROM` it, which carries on with it.
  func stageFinished(_ name: String?) {
    poll()
    let owner = ArmOwner.stage(name ?? "")
    for watcher in armed where watcher.owner == owner {
      parked[watcher.key] = (watcher.probe, watcher.contents)
    }
    armed.removeAll { $0.owner == owner }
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

  /// A started process has ended: what's armed with it is read a last time and disarmed,
  /// and its `--fail-when` no longer fails the build
  /// (docs/wrappfile/states-and-signals.md § "Arming a signal" - armed while it's alive).
  func processEnded(_ process: MonitoredProcess) {
    guard !closed else { return }
    poll(finalFor: .process(process.pid))
    armed.removeAll { $0.owner == .process(process.pid) || $0.endsWith?.pid == process.pid }
    failHandlers = failHandlers.filter { $0.value.process.pid != process.pid }
  }

  // MARK: Arming

  /// A signal with no parameters armed by its declaration, or an `ON`'s watcher written
  /// in place, in the tree of the stage it's in; a top level's, with a target, has no
  /// tree, and never reads one. One armed again in a stage built `FROM` the stage that
  /// armed it carries on with that stage's watcher, in this tree.
  func arm(_ arming: PlannedArming, contents: URL?) {
    guard !closed else { return }
    let owner: ArmOwner = arming.wholeBuild ? .build : .stage(arming.stage ?? "")
    if !arming.wholeBuild, let carried = parked.removeValue(forKey: arming.key) {
      var probe = carried.probe
      if let old = carried.contents, let contents { probe.rebase(from: old, to: contents) }
      armed.append(
        ArmedWatcher(
          key: arming.key, owner: owner, probe: probe, contents: contents,
          at: arming.watcher.at))
      return
    }
    add(arming.key, arming.watcher, owner: owner, contents: contents, params: [:])
  }

  /// A signal a step arms with its process (`--monitor-process`, and a `--ready-when`,
  /// `--fail-when` or `--done-when` given one with parameters). One a `START` arms ends
  /// with its process.
  func arm(
    _ signal: StepSignal, process: MonitoredProcess, owner: ArmOwner, contents: URL,
    endsWithProcess: Bool
  ) {
    guard !closed, let watcher = signal.watcher else { return }
    let params = signal.processParam.map { [$0: process] } ?? [:]
    add(
      signal.key, watcher, owner: owner, contents: contents, params: params,
      endsWith: endsWithProcess ? process : nil)
  }

  func add(
    _ key: String, _ watcher: PlannedWatcher, owner: ArmOwner, contents: URL?,
    params: [String: MonitoredProcess], endsWith: MonitoredProcess? = nil
  ) {
    // QUIET is armed while any of its signals is: it's worked out as they're polled.
    if case .quiet = watcher.kind { return }
    do {
      let probe = try makeProbe(watcher, key: key, contents: contents, params: params)
      armed.append(
        ArmedWatcher(
          key: key, owner: owner, probe: probe, endsWith: endsWith, contents: contents,
          at: watcher.at))
    } catch {
      warn("this watcher can't watch: \(error.message)", watcher.at)
    }
  }

  // MARK: Reading the watchers

  /// Reads every watcher armed, then works out each `QUIET`, then hands on what they
  /// found. The watchers whose process has ended are read a last time and disarmed, and
  /// a `START`'s `--fail-when` whose process has ended no longer fails the build.
  func poll(finalFor owner: ArmOwner? = nil) {
    guard !closed else { return }
    let now = Date()
    var found: [(String, Found, SourceLocation)] = []
    var ended: [Int] = []
    for index in armed.indices {
      let watcher = armed[index]
      let processEnded = watcher.endsWith.map { $0.finished() } ?? false
      var final = processEnded || watcher.owner == owner
      if case .process(let pid)? = owner, watcher.endsWith?.pid == pid { final = true }
      for data in armed[index].probe.read(now: now, final: final) {
        found.append((watcher.key, data, watcher.at))
      }
      if processEnded { ended.append(index) }
    }
    for index in ended.reversed() { armed.remove(at: index) }
    for (key, data, at) in found { moment(key, data, at: at) }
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
        enqueueMoment(key, [:])
      }
    }
    drain()
    failHandlers = failHandlers.filter { !$0.value.process.finished() }
  }

  /// A moment a watcher found: queued, the first of what the `ON`s hearing it trigger.
  func enqueueMoment(_ key: String, _ data: JSONValue) {
    moments += 1
    queue.append(Queued(key: key, data: data, moment: moments))
  }

  /// Hands on the triggers queued, each to everything waiting for it, then to every `ON`
  /// listening, before the next. More than the plan's limit of triggers coming from one
  /// moment, as an `ON` triggering a signal it hears makes, fails the build, naming the
  /// signals (docs/wrappfile/states-and-signals.md § "Signals" - triggers without end).
  func drain() {
    var counts: [Int: Int] = [:]
    var looping: [Int: Set<String>] = [:]
    var head = 0
    defer { queue = [] }
    while head < queue.count {
      let next = queue[head]
      head += 1
      let count = (counts[next.moment] ?? 0) + 1
      counts[next.moment] = count
      if count > mostTriggers - 100, let name = signals[next.key]?.name {
        looping[next.moment, default: []].insert(name)
      }
      if count > mostTriggers {
        let names = (looping[next.moment] ?? []).sorted().joined(separator: ", ")
        fail(
          SignalFailure(
            message: "more than \(mostTriggers) triggers came, one after another, from one "
              + "trigger as the build ran: an ON triggers a signal it hears, without end"
              + (names.isEmpty ? "" : " (\(names))")))
        return
      }
      current = next.moment
      deliver(next.key, next.data, lasting: false)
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
      fail(
        SignalFailure(
          message: "its --fail-when signal \(handler.signal) triggered, so its process was "
            + "ended", step: handler.step))
    }
    guard !lasting else { return }
    for listener in listeners
    where listener.key == key && listener.from < step && step <= listener.to {
      hear(listener, data)
    }
  }
}
