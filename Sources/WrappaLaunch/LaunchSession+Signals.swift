import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A launch's signals: each `SIGNAL` it declares or names, armed as it's reached; its
// `ON`s, each listening from its line until the launch ends, their bodies run beside the
// steps, one trigger at a time; `TRIGGER`; and what a watcher's trigger ends or fails.
// - docs/wrappfile/states-and-signals.md § "Where `ON` can be written"
// - docs/wrappfile/states-and-signals.md § "Arming a signal"
// - docs/wrappfile/instructions.md § "ON", § "TRIGGER"
extension LaunchSession {
  /// How often the watchers are read: once a second
  /// (docs/wrappfile/states-and-signals.md § "Signals").
  static let watchInterval = 1.0

  // MARK: Declaring and arming

  /// A `SIGNAL`, the launch's own or one declared outside it that it names: known from
  /// here, and, with no parameters, its watcher armed until the launch ends.
  func declareSignal(_ node: LaunchNode) throws(LaunchFailure) {
    guard let decl = LaunchSignalDecl(node) else { throw failure(node, "it names no signal") }
    signals.decls[decl.key] = decl
    guard decl.params.isEmpty, let watcher = decl.watcher else { return }
    try arm(decl.key, watcher, owner: .launch, at: node)
  }

  /// Arms a watcher for `key`, its paths worked out now with `params` given; a `QUIET`
  /// listens to its signals by their names.
  func arm(
    _ key: String, _ watcher: JSONValue, owner: LaunchArmOwner,
    params: [String: MonitoredProcess] = [:], endsWith: MonitoredProcess? = nil,
    at node: LaunchNode
  ) throws(LaunchFailure) {
    if watcher["watchable"]?.stringValue == "QUIET" {
      let names = watcher["signals"]?.arrayValue?.compactMap(\.stringValue) ?? []
      signals.watchers.addQuiet(
        key, members: Set(names.map(LaunchSignalDecl.key)),
        seconds: watcher["for"]?.numberValue ?? 0)
      return
    }
    let probe = try makeProbe(watcher, key: key, params: params, at: node)
    signals.watchers.add(
      .init(key: key, owner: owner, probe: probe, endsWith: endsWith, at: node.at))
  }

  /// What reads a watcher: its path in the app from `Contents/`, in one of the launch's
  /// stores (`store://`), or on the Mac.
  /// A watcher that reads a started process (its output, its end) makes its signal one of
  /// that process's, whose bodies its `STOP` or `WAIT` waits for
  /// (docs/wrappfile/states-and-signals.md § "Watching a process").
  private func makeProbe(
    _ watcher: JSONValue, key: String, params: [String: MonitoredProcess], at node: LaunchNode
  ) throws(LaunchFailure) -> any WatcherProbe {
    func reads(_ process: (AliveProcess) -> Bool) {
      for index in alive.indices where process(alive[index]) {
        alive[index].signals.insert(key)
      }
    }
    var scope = self.scope
    scope.params = params
    func path() throws(LaunchFailure) -> (url: URL, written: String) {
      let value: JSONValue
      do throws(ValueProblem) {
        value = try scope.evaluate(watcher["path"] ?? .null, at: node.at)
      } catch {
        throw failure(node, error.message)
      }
      guard let text = value.stringValue else {
        throw failure(node, "a watched path is text, not \(value.kindName.withArticle)")
      }
      if let (store, rest) = StorePath.split(text) {
        let folder = try storeFolder(store, path: text, at: node)
        // docs/wrappfile/paths.md § "`store://`" - it's in the store's folder, never its
        // lock or store.json beside it.
        guard let inside = StorePath.normalize(rest) else {
          throw failure(node, "\(text) leaves its store's folder")
        }
        return (inside.isEmpty ? folder : folder.appending(path: inside), text)
      }
      if text.hasPrefix("/") { return (URL(fileURLWithPath: text), text) }
      return (settings.app.contents.appending(path: text), text)
    }
    switch watcher["watchable"]?.stringValue {
    case "LOG":
      let (url, written) = try path()
      // docs/wrappfile/states-and-signals.md § "Watching a process" - a process's own
      // output is read from its first line.
      reads { $0.monitored.isOwnOutput(written) }
      let ownOutput =
        params.values.contains { $0.isOwnOutput(written) }
        || alive.contains { $0.monitored.isOwnOutput(written) }
      if let pattern = watcher["matches"]?.stringValue {
        return LogProbe(
          file: url, match: .regex(pattern), groups: RegexGroups.names(in: pattern),
          fromStart: ownOutput)
      }
      return LogProbe(
        file: url, match: .contains(watcher["contains"]?.stringValue ?? ""), fromStart: ownOutput)
    case "FILE":
      let (url, written) = try path()
      return FileProbe(file: url, written: written)
    case "GROWS":
      return SizeProbe(folder: try path().url)
    case "STALLED":
      return SizeProbe(folder: try path().url, stalledFor: watcher["for"]?.numberValue ?? 0)
    case "PROCESS":
      let event = ProcessProbe.Event(rawValue: watcher["event"]?.stringValue ?? "") ?? .end
      if let name = watcher["named"]?.stringValue {
        return ProcessProbe(target: .named(name), event: event)
      }
      let read = watcher["process"]?.stringValue ?? ""
      let (namespace, name) = LaunchScope.nameAndField(read)
      guard let process = namespace == "param" ? params[name ?? ""] : startedByName[name ?? ""]
      else {
        throw failure(node, "\(read) isn't a process the launch has started")
      }
      reads { $0.process.pid == process.pid }
      return ProcessProbe(target: .started(process), event: event)
    default:
      throw failure(node, "its watcher can't be read: \(watcher.jsonText)")
    }
  }

  /// The folder of a store a `store://` path names, which the launch must have locked.
  /// docs/wrappfile/paths.md § "`store://`" - a store named only by a value known when
  /// reached isn't made the launch's by it.
  func storeFolder(_ store: String, path: String, at node: LaunchNode) throws(LaunchFailure)
    -> URL
  {
    guard let folder = stores?.contents(read: Self.storeRead(store)) else {
      throw failure(
        node,
        "\(path): the launch has no store \(store) (a store:// path makes its store the "
          + "launch's only when the store is written in it, not read from a value)")
    }
    return folder
  }

  /// A store's name, as `store://` writes it, as `${store.…}` reads it.
  static func storeRead(_ name: String) -> String {
    guard let range = name.range(of: "::", options: .backwards) else { return "store.\(name)" }
    return name[..<range.lowerBound] + "::store." + name[range.upperBound...]
  }

  /// The watchers are read once each interval until the launch ends.
  func startPolling() {
    guard signals.polling == nil else { return }
    signals.polling = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(Self.watchInterval))
        self.poll()
      }
    }
  }

  /// Reads every watcher armed, a last time for those `final` names, and each `QUIET`.
  func poll(final owner: LaunchArmOwner? = nil) {
    guard !signals.ended else { return }
    let read = signals.watchers.read {
      $0.owner == owner
    } firstOnly: { watcher in
      if case .once = watcher.owner { true } else { false }
    }
    for (key, found, at) in read.found { moment(key, found, at: at) }
    for key in read.quiet { deliver(key, [:]) }
  }

  /// A moment a watcher found: its data converted by its signal's fields, or, when it
  /// doesn't fit them, a failure of the launch naming the watcher's line
  /// (docs/wrappfile/states-and-signals.md § "Declaring a signal").
  private func moment(_ key: String, _ found: Found, at: PlanLocation) {
    guard let decl = signals.decls[key] else {
      // An `ON`'s watcher written in place: its data can't be read.
      deliver(key, [:])
      return
    }
    switch SignalWatchers<LaunchArmOwner, PlanLocation>.data(
      found, kinds: decl.kinds, defaults: decl.defaults, schema: decl.schema)
    {
    case .success(let data): deliver(key, data)
    case .failure(let mismatch):
      failLaunch(
        LaunchFailure(
          "the signal \(decl.name)'s watcher at \(at.step) found data that doesn't fit its "
            + "fields: \(mismatch.message)", step: at))
    }
  }

  // MARK: `ON`

  /// An `ON` reached: it listens from here until the launch ends.
  func listen(_ node: LaunchNode) throws(LaunchFailure) {
    let listens = node.json["listens"] ?? .null
    let index = signals.listeners.count
    var listener = LaunchListener(
      node: node, listens: .watcher, key: "on:\(index)", when: node.options("when").first,
      latest: node.has("latest"))
    if let name = listens["signal"]?.stringValue {
      guard signals.decls[LaunchSignalDecl.key(name)] != nil else {
        throw failure(node, "it listens to \(name), which the launch doesn't know")
      }
      listener.listens = .signal(name)
      listener.key = LaunchSignalDecl.key(name)
    } else if let name = listens["state"]?.stringValue {
      listener.listens = .state(name)
      listener.key = "state:\(name)"
    } else if let condition = listens["condition"] {
      listener.listens = .condition(condition)
      // It triggers when the condition comes to hold at a SET, not where it already does.
      listener.holds = (try? holds(condition, at: node)) ?? false
    } else if let watcher = listens["watcher"] {
      try arm(listener.key, watcher, owner: .launch, at: node)
    } else {
      throw failure(node, "it listens to nothing")
    }
    signals.listeners.append(listener)
  }

  /// docs/wrappfile/instructions.md § "ON" - a `SET` that changes a state is heard by each
  /// `ON STATE CHANGE` of it, and by each `ON CONDITION` whose condition comes to hold.
  func stateSet(_ name: String, from before: JSONValue?) {
    guard states[name] != before else { return }
    let root = bodyRoot
    deliver("state:\(name)", [:], root: root)
    for index in signals.listeners.indices {
      guard case .condition(let condition) = signals.listeners[index].listens else { continue }
      let now = (try? holds(condition, at: signals.listeners[index].node)) ?? false
      let held = signals.listeners[index].holds
      signals.listeners[index].holds = now
      if now && !held { deliver(signals.listeners[index].key, [:], root: root) }
    }
  }

  // MARK: Triggers

  /// `TRIGGER <signal>`: its data, each field given or its default, checked against the
  /// signal's fields (docs/wrappfile/instructions.md § "TRIGGER").
  func trigger(_ node: LaunchNode) throws(LaunchFailure) {
    guard let name = node.declaredName, let decl = signals.decls[LaunchSignalDecl.key(name)]
    else { throw failure(node, "it triggers a signal the launch doesn't know") }
    var data = decl.defaults
    for (field, tagged) in node.allOptions {
      guard let tagged else { continue }
      data[field] = try value(tagged, at: node)
    }
    if let problem = SignalWatchers<LaunchArmOwner, PlanLocation>.problem(
      .object(data), schema: decl.schema)
    {
      throw failure(node, "TRIGGER \(name)'s data doesn't fit its fields: \(problem)")
    }
    deliver(decl.key, .object(data), root: bodyRoot)
  }

  /// The root of the trigger whose body is making a trigger now (a `TRIGGER` or a `SET` in
  /// it); nil on the main steps.
  private var bodyRoot: Int? {
    Self.strand == 1 ? signals.current?.root : nil
  }

  /// A trigger: what waits for it ends, a `--fail-when`'s fails the launch, a step it ends
  /// is ended, and each `ON` hearing it queues its body, while the launch's steps run.
  /// After a quit or the launch's end, a trigger still reaches what waits for it, as the
  /// body's step left to finish may (`--ready-when`, `--done-when`), but queues no body.
  func deliver(_ key: String, _ data: JSONValue, root: Int? = nil) {
    guard !signals.ended else { return }
    signals.watchers.heard(key, data)
    // --ready-when and --fail-when arm it until its first trigger.
    signals.watchers.disarm { if case .once = $0.owner { $0.key == key } else { false } }
    for (id, failWhen) in signals.failWhens where failWhen.key == key {
      signals.failWhens[id] = nil
      // docs/wrappfile/processes-and-mounts.md § "Ending a process early" - it ends the
      // started process, then fails the launch, whose end waits for it in its turn.
      if let entry = alive.first(where: { $0.process.pid == failWhen.pid }) {
        endWhole(entry.process, step: entry.step)
      }
      failLaunch(
        LaunchFailure(
          "\(failWhen.node.named) failed: its --fail-when signal \(failWhen.signal) triggered",
          step: failWhen.node.at))
    }
    for (step, endings) in signals.endings {
      guard let done = endings[key], signals.endedBy[step] == nil else { continue }
      signals.endedBy[step] = (done, signals.decls[key]?.name ?? key)
      endRunningStep(step)
    }
    guard quitSignal == nil, !signals.closing, sideFailure == nil else { return }
    for (index, listener) in signals.listeners.enumerated() where listener.key == key {
      // docs/wrappfile/instructions.md § "ON" - --latest: a trigger waiting for it is
      // dropped for a newer one.
      if listener.latest { signals.queue.removeAll { $0.listener == index } }
      let id = signals.nextTrigger
      signals.nextTrigger += 1
      signals.queue.append(
        QueuedTrigger(key: key, data: data, listener: index, root: root ?? id))
    }
    runBodies()
  }

  /// A step a signal ends: its command and what it started get SIGTERM, then SIGKILL after
  /// the grace (docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block").
  private func endRunningStep(_ step: Int) {
    guard let process = running[step] else { return }
    log?.line("step \(step) is ended by its signal")
    endWhole(process, step: step)
  }

  /// Ends a step's command and what it started: SIGTERM, then SIGKILL after the grace
  /// to what's left.
  func endWhole(_ process: SpawnedProcess, step: Int) {
    signalWhole(process, step: step, SIGTERM)
    let grace = settings.quitGrace
    Task {
      try? await Task.sleep(for: .seconds(grace))
      self.signalWhole(process, step: step, SIGKILL)
    }
  }

  func signalWhole(_ process: SpawnedProcess, step: Int, _ signal: Int32) {
    process.signalGroup(signal)
    let exited: Set<pid_t> = process.exitStatus == nil ? [] : [process.pid]
    LaunchProcesses.signal(
      processes.members(step: step, roots: [process.pid], exited: exited), signal)
  }

  // MARK: Bodies

  /// Runs the bodies of the `ON`s that heard a trigger, one at a time, in order, beside
  /// the steps (docs/wrappfile/states-and-signals.md § "Where `ON` can be written").
  private func runBodies() {
    guard signals.bodyRunner == nil, !signals.queue.isEmpty, quitSignal == nil,
      sideFailure == nil
    else { return }
    signals.bodyRunner = Task {
      await Self.$strand.withValue(1) { await self.drainBodies() }
    }
  }

  /// Each body yields once it's done, so a body that runs nothing that waits (a `TRIGGER`
  /// of its own signal, which loops, as a launch allows) never holds the launch: a quit,
  /// the watchers and the main steps get their turn between its passes.
  /// docs/wrappfile/states-and-signals.md § "Signals" - neither limit applies to a launch
  private func drainBodies() async {
    while quitSignal == nil, sideFailure == nil, !signals.queue.isEmpty {
      let next = signals.queue.removeFirst()
      signals.current = next
      await runBody(next)
      signals.current = nil
      await Task.yield()
    }
    signals.bodyRunner = nil
  }

  private func runBody(_ trigger: QueuedTrigger) async {
    let listener = signals.listeners[trigger.listener]
    var heard: (name: String, data: JSONValue)?
    if case .signal(let name) = listener.listens { heard = (name, trigger.data) }
    bodyFrame = LaunchFrame(heard: heard)
    do throws(LaunchFailure) {
      if let when = listener.when, try !holds(when, at: listener.node) { return }
      log?.line("\(listener.node.named) heard its trigger: running its body")
      _ = try await run(listener.node.body)
    } catch {
      // docs/wrappfile/states-and-signals.md § "Where `ON` can be written" - a step that
      // fails in a body fails the launch, unless it's in a TRY in the body.
      if quitSignal == nil { failLaunch(error) }
    }
  }

  /// A main step waits for the `ON` bodies of its own signals' triggers: those waiting or
  /// running as it ends, and what their bodies trigger in turn. Triggers after that, and
  /// other signals', aren't waited for. A step in a body doesn't wait: bodies run one at
  /// a time, so those come after its own
  /// (docs/wrappfile/states-and-signals.md § "Watching a process").
  func waitForBodies(of keys: Set<String>) async {
    guard Self.strand == 0, !keys.isEmpty else { return }
    var roots = Set(signals.queue.filter { keys.contains($0.key) }.map(\.root))
    if let current = signals.current, keys.contains(current.key) { roots.insert(current.root) }
    guard !roots.isEmpty else { return }
    log?.line("waiting for the ON bodies its signals' triggers run")
    while quitSignal == nil, sideFailure == nil {
      let pending =
        signals.queue.contains { roots.contains($0.root) }
        || signals.current.map { roots.contains($0.root) } ?? false
      if !pending { return }
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  // MARK: Failing and ending

  /// Something beside the steps failed the launch: a body's step, a `--fail-when`, a
  /// watcher's data.
  func failLaunch(_ failure: LaunchFailure) {
    guard sideFailure == nil, quitSignal == nil else { return }
    log?.line("the launch failed beside its steps: \(failure.message)")
    fail(failure)
  }

  /// The launch has failed: the triggers waiting are dropped, nothing waits for a signal
  /// any longer, and the steps running (the main one, and a body's) are ended whole. What
  /// `START` started is stopped at the launch's end, newest first, each ended before the
  /// next, as at a build's failed step
  /// (docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block").
  private func fail(_ failure: LaunchFailure) {
    guard sideFailure == nil else { return }
    sideFailure = failure
    signals.queue = []
    signals.watchers.cancelWaits()
    for (step, process) in running { endWhole(process, step: step) }
  }

  /// The launch's end, however it ends: triggers waiting are dropped, an `ON` body running
  /// is left to finish (its step ended first if the launch failed), its signals working
  /// for it, and what's still alive is stopped, newest first, each ended before the next
  /// is stopped (docs/wrappfile/processes-and-mounts.md § "In a `LAUNCH` block").
  func endTheLaunch(failure: LaunchFailure?) async {
    signals.queue = []
    signals.closing = true
    if let failure, quitSignal == nil { fail(failure) }
    if let runner = signals.bodyRunner { await runner.value }
    signals.ended = true
    signals.polling?.cancel()
    signals.polling = nil
    while let entry = alive.popLast() {
      await stopProcess(entry)
    }
    signals.watchers.close()
  }
}
