import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

// A launch's signals: each `SIGNAL` it declares or names, armed as it's reached; its
// `ON`s, each listening from its line until the launch ends, their bodies run beside the
// steps, one trigger at a time; `TRIGGER`; and what a watcher's trigger ends or fails.
// - docs/wrapp/states-and-signals.md § "Where `ON` can be written"
// - docs/wrapp/states-and-signals.md § "Arming a signal"
// - docs/wrapp/instructions/on.md § "ON", docs/wrapp/instructions/trigger.md § "TRIGGER"
extension LaunchSession {
  /// How often the watchers are read: once a second
  /// (docs/wrapp/states-and-signals.md § "Signals").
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
  /// `step` is the step arming it, if one does: a `RUN`'s or a `START`'s; `others`, what a
  /// `QUIET` naming no signals listens to: its `WITH`'s other events.
  func arm(
    _ key: String, _ watcher: JSONValue, owner: LaunchArmOwner,
    params: [String: MonitoredProcess] = [:], endsWith: MonitoredProcess? = nil,
    step: Int? = nil, others: Set<String> = [], at node: LaunchNode
  ) throws(LaunchFailure) {
    if watcher["watchable"]?.stringValue == "QUIET" {
      let names = watcher["signals"]?.arrayValue?.compactMap(\.stringValue)
      signals.watchers.addQuiet(
        key, members: names.map { Set($0.map(LaunchSignalDecl.key)) } ?? others,
        seconds: watcher["for"]?.numberValue ?? 0, alwaysCounts: params[""] != nil)
      return
    }
    var arming = step
    if case .step(let number) = owner { arming = number }
    let probe = try makeProbe(watcher, key: key, params: params, step: arming, at: node)
    signals.watchers.add(
      .init(key: key, owner: owner, probe: probe, endsWith: endsWith, at: node.at))
  }

  /// What reads a watcher: its path in the app from `Contents/`, in one of the launch's
  /// stores (`store://`), or on the Mac.
  /// A watcher that reads a started process (its output, its end) makes its signal one of
  /// that process's, whose bodies its `STOP` or `WAIT` waits for
  /// (docs/wrapp/states-and-signals.md § "Watching a process").
  private func makeProbe(
    _ watcher: JSONValue, key: String, params: [String: MonitoredProcess], step: Int?,
    at node: LaunchNode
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
        // docs/wrapp/paths.md § "`store://`" - it's in the store's folder, never its
        // lock or store.json beside it.
        guard let inside = StorePath.normalize(rest) else {
          throw failure(node, "\(text) leaves its store's folder")
        }
        return (inside.isEmpty ? folder : folder.appending(path: inside), text)
      }
      // docs/wrapp/paths.md § "Where a path can have a scheme" - a watcher's path known
      // only when reached isn't resolved through a scheme, nor read as a relative path.
      if let scheme = Self.schemeName(of: text) {
        throw failure(
          node,
          "\(text) is a path with a scheme (\(scheme)://), which a watcher's path known only "
            + "when a launch reaches it isn't resolved through: write it where it's known "
            + "when planned")
      }
      if text.hasPrefix("/") { return (URL(fileURLWithPath: text), text) }
      return (settings.app.contents.appending(path: text), text)
    }
    switch watcher["watchable"]?.stringValue {
    case "LOG":
      let (url, written) = try path()
      // docs/wrapp/states-and-signals.md § "Watching a process" - a process's own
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
      reads { $0.pid == process.pid }
      return ProcessProbe(target: .started(process), event: event)
    // docs/wrapp/states-and-signals.md § "Events of a statement's own" - of the process of
    // the statement whose `WITH` it's in.
    case "OUTPUT", "EXIT", "WINDOW":
      guard let process = params[""] else { throw failure(node, "there's no process to watch") }
      return Self.ownProbe(watcher, process)
    default:
      if watcher["handler"] != nil {
        return try watchProbe(watcher, params: params, step: step, at: node)
      }
      throw failure(node, "its watcher can't be read: \(watcher.jsonText)")
    }
  }

  /// The folder of a store a `store://` path names, which the launch must have locked.
  /// docs/wrapp/paths.md § "`store://`" - a store named only by a value known when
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
  /// (docs/wrapp/instructions/signal.md § "SIGNAL").
  private func moment(_ key: String, _ found: Found, at: PlanLocation) {
    guard let decl = signals.decls[key] else {
      // An `ON`'s watcher written in place: its data as found, a regex group text.
      deliver(key, found.data)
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

  /// An `ON` reached: it listens from here until the launch ends, or, in the `WITH` of
  /// `statement`, while its process is alive.
  func listen(_ node: LaunchNode, of statement: AttachedProcess? = nil) throws(LaunchFailure) {
    let listens = node.json["listens"] ?? .null
    let id = signals.nextListener
    signals.nextListener += 1
    var listener = LaunchListener(
      id: id, node: node, listens: .watcher,
      key: statement?.key(of: node) ?? "on:\(id)", when: node.options("when").first,
      latest: node.has("latest"), step: statement?.step)
    listener.frame = frames[Self.strand] ?? LaunchFrame()
    // One reached in a body is part of what that body's trigger led to.
    listener.root = bodyTrigger?.root
    listener.origins = (bodyTrigger?.origins ?? []).union(statement.map { [$0.step] } ?? [])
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
      if let statement {
        try arm(
          listener.key, watcher, owner: statement.owner, params: ["": statement.process],
          endsWith: statement.isStart ? statement.process : nil, step: statement.step,
          others: statement.events, at: node)
      } else {
        try arm(listener.key, watcher, owner: .launch, at: node)
      }
    } else {
      throw failure(node, "it listens to nothing")
    }
    signals.listeners[id] = listener
  }

  /// docs/wrapp/states-and-signals.md § "Signals" - a `SET` that changes a state is heard by each
  /// `ON STATE CHANGE` of it, and by each `ON CONDITION` whose condition comes to hold.
  func stateSet(_ name: String, from before: JSONValue?) {
    guard states[name] != before else { return }
    let cause = bodyTrigger
    deliver("state:\(name)", [:], from: cause)
    for (id, listener) in signals.listeners.sorted(by: { $0.key < $1.key }) {
      guard case .condition(let condition) = listener.listens else { continue }
      let now = inFrame(listener.frame) { (try? holds(condition, at: listener.node)) ?? false }
      signals.listeners[id]?.holds = now
      if now && !listener.holds { deliver(listener.key, [:], from: cause) }
    }
  }

  /// Works something out with the constants an `ON` reads: those of where it was reached,
  /// whoever's line runs it.
  private func inFrame<Value>(_ frame: LaunchFrame, _ work: () -> Value) -> Value {
    let running = frames[Self.strand]
    frames[Self.strand] = frame
    defer { frames[Self.strand] = running }
    return work()
  }

  // MARK: Triggers

  /// `TRIGGER <signal>`: its data, each field given or its default, checked against the
  /// signal's fields (docs/wrapp/instructions/trigger.md § "TRIGGER").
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
    let schema = Schema(json: decl.schema).dereferenced
    for (field, tagged) in node.allOptions {
      guard let tagged, let value = data[field],
        let kind = schema.json["properties"]?[field].map(schema.part)
      else { continue }
      data[field] = try givenPaths(value, tagged, schema: kind, at: node, naming: "--\(field)")
    }
    // docs/wrapp/types.md § "Kinds" - a field of a record left out is its default,
    // wherever the value is checked against its kind.
    deliver(decl.key, Schema(json: decl.schema).filled(.object(data)), from: bodyTrigger)
  }

  /// The trigger whose body is making a trigger now (a `TRIGGER` or a `SET` in it); nil on
  /// the main steps.
  private var bodyTrigger: QueuedTrigger? { signals.strands[Self.strand]?.current }

  /// A trigger: what waits for it ends, a `--fail-when`'s fails the launch, a step it ends
  /// is ended, and each `ON` hearing it queues its body, while the launch's steps run.
  /// After a quit or the launch's end, a trigger still reaches what waits for it, as the
  /// body's step left to finish may (`--ready-when`, `--done-when`, a `WITH`'s commands),
  /// but queues no body.
  func deliver(_ key: String, _ data: JSONValue, from cause: QueuedTrigger? = nil) {
    guard !signals.ended else { return }
    signals.watchers.heard(key, data)
    // --ready-when and --fail-when arm it until its first trigger.
    signals.watchers.disarm { if case .once = $0.owner { $0.key == key } else { false } }
    for (id, failWhen) in signals.failWhens where failWhen.key == key {
      signals.failWhens[id] = nil
      // docs/wrapp/processes-and-mounts.md § "Ending a process early" - it ends the
      // started process, then fails the launch, whose end waits for it in its turn.
      // The first to end it decides how it ended.
      let statement = signals.statements.values.first { $0.isStart && $0.pid == failWhen.pid }
      if statement?.ending != nil { continue }
      if let entry = alive.first(where: { $0.pid == failWhen.pid }) {
        if let process = entry.process {
          endWhole(process, step: entry.step)
        } else if let runner = entry.runner {
          Task { await runner.end(gracefully: true) }
        }
      }
      failLaunch(
        LaunchFailure(
          "\(failWhen.node.named) failed: its --fail-when signal \(failWhen.signal) triggered",
          step: failWhen.node.at))
    }
    for (step, endings) in signals.endings {
      guard let done = endings[key], signals.endedBy[step] == nil,
        signals.statements[step]?.ending == nil
      else { continue }
      signals.endedBy[step] = (done, signals.decls[key]?.name ?? key)
      endRunningStep(step)
    }
    let hearing = signals.listeners.values.filter { $0.key == key }.sorted { $0.id < $1.id }
    for listener in hearing where listener.onlyCommands { command(listener, hearing: data) }
    guard quitSignal == nil, sideFailure == nil else { return }
    for listener in hearing where !listener.onlyCommands && isLeftToRun(listener) {
      let strand = listener.strand
      // docs/wrapp/instructions/on.md § "ON" - --latest: a trigger waiting for it is
      // dropped for a newer one.
      if listener.latest {
        signals.strands[strand]?.queue.removeAll { $0.listener.id == listener.id }
      }
      let id = signals.nextTrigger
      signals.nextTrigger += 1
      signals.strands[strand, default: LaunchStrand()].queue.append(
        QueuedTrigger(
          key: key, data: data, listener: listener, root: cause?.root ?? listener.root ?? id,
          origins: listener.origins.union(cause?.origins ?? [])))
      runBodies(on: strand)
    }
  }

  /// A step a signal ends: its command and what it started get SIGTERM, then SIGKILL after
  /// the grace (docs/wrapp/processes-and-mounts.md § "In a `LAUNCH` block").
  func endRunningStep(_ step: Int) {
    if let runner = runnerSteps[step] {
      log?.line("step \(step) is ended by its signal")
      Task { await runner.end(gracefully: true) }
      return
    }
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
}
