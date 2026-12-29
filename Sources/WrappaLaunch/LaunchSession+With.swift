import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaValues

/// A statement's process as its `WITH`'s `ON`s are armed with it; a code instruction's use
/// not run as one has none, and is its work.
struct AttachedProcess: Sendable {
  var node: LaunchNode
  var step: Int
  var process: MonitoredProcess?

  var isDetached: Bool { node.isDetachedRun }
  var owner: LaunchArmOwner {
    if isDetached, let process { .process(process.pid) } else { .step(step) }
  }
  /// Its `ON`s, in the order they're armed: its `EXIT`s last, so what the process wrote last
  /// is found before its end is.
  var ons: [LaunchNode] {
    let ons = node.with.filter { $0.keyword == "ON" }
    let isExit = { (on: LaunchNode) in
      on.json["listens"]?["watcher"]?["watchable"]?.stringValue == "EXIT"
    }
    return ons.filter { !isExit($0) } + ons.filter(isExit)
  }

  /// What one of its `ON`s hears, when that's its own: where it's written tells it from the
  /// others.
  func key(of on: LaunchNode) -> String { "with:\(step):\(on.at.step):\(on.at.column)" }

  /// What a `QUIET` naming no signals listens to: every event of the `WITH` but those of
  /// such `QUIET`s.
  var events: Set<String> {
    Set(
      ons.filter { on in
        let watcher = on.json["listens"]?["watcher"]
        return watcher?["watchable"]?.stringValue != "QUIET"
          || watcher?["signals"]?.arrayValue != nil
      }.map { on in
        let listens = on.json["listens"]
        if let signal = listens?["signal"]?.stringValue { return LaunchSignalDecl.key(signal) }
        if let variable = listens?["var"]?.stringValue { return "variable:\(variable)" }
        return self.key(of: on)
      })
  }
}

// What's attached to a statement in a launch: its `WITH`'s `ON`s, armed with its
// process, and the commands they give it.
// - docs/wrapp/syntax.md § "`WITH`: what's attached to a statement"
// - docs/wrapp/variables-and-signals.md § "Events of a statement's own"
extension LaunchSession {
  static func ownProbe(_ watcher: JSONValue, _ process: MonitoredProcess) -> any WatcherProbe {
    switch watcher["watchable"]?.stringValue {
    case "EXIT": return ExitProbe(process: process)
    case "WINDOW": return ProcessProbe(target: .started(process), event: .window)
    default:
      let pattern = watcher["matches"]?.stringValue
      return LogProbe(
        outputOf: process,
        match: pattern.map { .regex($0) } ?? .contains(watcher["contains"]?.stringValue ?? ""),
        groups: pattern.map(RegexGroups.names(in:)) ?? [],
        stream: watcher["of"]?.stringValue.flatMap(OutputStream.init(rawValue:)))
    }
  }

  /// A statement's process has started: its `WITH`'s `ON`s listen from here, before it has
  /// run anything when wrappa started it itself.
  func attach(_ statement: AttachedProcess) throws(LaunchFailure) {
    guard statement.node.hearsItsProcess else { return }
    let listening = signals.statements[statement.step] != nil
    signals.statements[
      statement.step,
      default: LaunchStatement(node: statement.node, step: statement.step)
    ].pid = statement.process?.pid
    for on in statement.ons where !listening || on.isWatcher { try listen(on, of: statement) }
  }

  /// The work of a code instruction's use is about to start: its `WITH`'s `ON`s hear its
  /// events from here, and, when it isn't run as a process, all they listen to; the
  /// watchers of one that is are armed with its process.
  func attach(useOf node: LaunchNode, step: Int, isProcess: Bool) throws(LaunchFailure) {
    guard node.hearsItsProcess else { return }
    let use = AttachedProcess(node: node, step: step)
    signals.statements[step] = LaunchStatement(node: node, step: step)
    for on in use.ons where !(isProcess && on.isWatcher) { try listen(on, of: use) }
  }

  /// A code instruction's work triggered one of its instruction's events, its data checked:
  /// each `ON` of it in the use's `WITH` hears it
  /// (docs/extensions/protocol/needs.md § "`trigger`: an instruction's event").
  func eventTriggered(_ event: String, _ data: JSONValue, step: Int) {
    let hearing = signals.listeners.values.filter { listener in
      guard listener.step == step, case .event(event) = listener.listens else { return false }
      return true
    }
    for listener in hearing.sorted(by: { $0.id < $1.id }) { deliver(listener.key, data) }
  }

  /// A statement's process has ended, its watchers read a last time: its `ON`s hear nothing
  /// more. The bodies its triggers wait to run still run.
  func stopListening(_ step: Int) {
    stopQuiet(step)
    for (id, listener) in signals.listeners where listener.step == step {
      signals.listeners[id] = nil
    }
  }

  /// A statement's process has exited: its `WITH`'s `QUIET`s count no more, though what it
  /// wrote last is yet to be read, and what it left to be waited for.
  func stopQuiet(_ step: Int) {
    for listener in signals.listeners.values where listener.step == step {
      if case .watcher = listener.listens { signals.watchers.removeQuiet(listener.key) }
    }
  }

  /// A `RUN`'s process has ended: its step ends only once the bodies its own `WITH`'s
  /// triggers run are done, which a step in a body waits for too, as they run beside it.
  func finishWith(_ step: Int) async {
    guard signals.statements[step] != nil else { return }
    signals.statements[step]?.isFinishing = true
    stopListening(step)
    await waitWhilePending { $0.listener.step == step }
  }

  /// How a `RUN`'s own command ended it, if one did, once it's all done.
  func takeEnding(of step: Int) -> StepEnding? {
    if signals.strands[LaunchStrand.of(step: step)]?.runner == nil {
      signals.strands[LaunchStrand.of(step: step)] = nil
    }
    return signals.statements.removeValue(forKey: step)?.ending
  }

  /// What a statement its own command ended comes to: a `STOP`'s succeeds, a `FAIL`'s fails
  /// for its reason.
  func flow(_ node: LaunchNode, endedBy ending: StepEnding) throws(LaunchFailure) -> Flow {
    if case .failedByOwn(let reason) = ending { throw failure(node, reason) }
    return .next
  }

  // MARK: Its commands

  /// An `ON` that only gives its statement commands hears a trigger: they act now, ahead of
  /// any body waiting.
  func command(_ listener: LaunchListener, hearing data: JSONValue) {
    let strand = listener.strand
    let running = frames[strand]
    frames[strand] = listener.frame(hearing: data)
    defer { frames[strand] = running }
    Self.$strand.withValue(strand) {
      do throws(LaunchFailure) {
        if let when = listener.when, try !holds(when, at: listener.node) { return }
        try giveAll(listener.node.body)
      } catch {
        if quitSignal == nil { failLaunch(error) }
      }
    }
  }

  private func giveAll(_ nodes: [LaunchNode]) throws(LaunchFailure) {
    for node in nodes {
      guard node.keyword == "IF" else {
        try give(node)
        continue
      }
      for branch in node.branches {
        if let condition = branch.condition, try !holds(condition, at: node) { continue }
        try giveAll(branch.body)
        break
      }
    }
  }

  /// `STOP`, `FAIL` or `READY`, given to the statement whose `WITH` holds it. It does nothing
  /// once another has ended the statement, or something else is ending its process
  /// (docs/wrapp/instructions/stop.md § "STOP").
  func give(_ command: LaunchNode) throws(LaunchFailure) {
    guard let step = LaunchStrand.step(of: Self.strand), let statement = signals.statements[step]
    else { throw failure(command, "it's in no statement's WITH") }
    guard statement.pid != nil, statement.ending == nil, !statement.isBeingEnded
    else { return }
    switch command.keyword {
    case "READY":
      signals.watchers.heard(LaunchStatement.readyKey(step), [:])
      return
    case "STOP":
      signals.statements[step]?.ending = .stoppedByOwn
    default:
      let reason = try command.arguments.first.map { given throws(LaunchFailure) in
        let value = try value(given, at: command)
        return value.stringValue ?? value.jsonText
      }
      signals.statements[step]?.ending = .failedByOwn(
        reason ?? "the FAIL at \(command.at.step) failed it")
    }
    log?.line("step \(step) is ended by the \(command.named)")
    guard statement.isDetached else {
      endRunningStep(step)
      return
    }
    endStarted(step)
    guard case .failedByOwn(let reason)? = signals.statements[step]?.ending else {
      // One that did what it's for before it was ready is as ready as it'll be.
      signals.watchers.heard(LaunchStatement.readyKey(step), [:])
      return
    }
    // While its RUN --detach waits for it to be ready, that step fails, which a TRY can catch.
    if let id = signals.readyWaits[step] { cancelWait(id) }
    if !signals.startsWaiting.contains(step) { failLaunch(failure(statement.node, reason)) }
  }

  /// Ends a started process for its own command, beside whatever runs; its `STOP`, its `WAIT`
  /// or the launch's end finds it ended.
  func endStarted(_ step: Int) {
    guard let entry = alive.first(where: { $0.step == step }) else { return }
    if let process = entry.process {
      endWhole(process, step: step)
    } else if let runner = entry.runner {
      let stopping = Task { await self.stopRunner(entry, runner) }
      signals.statements[step]?.stopping = stopping
    }
  }
}

extension LaunchNode {
  /// Whether it's an `ON` that listens to a watcher, armed with its `WITH`'s process.
  var isWatcher: Bool { json["listens"]?["watcher"] != nil }
}

extension LaunchListener {
  /// The frame its body runs in: what it read where it was reached, and the trigger.
  func frame(hearing data: JSONValue) -> LaunchFrame {
    var frame = self.frame
    frame.heard = data
    return frame
  }
}
