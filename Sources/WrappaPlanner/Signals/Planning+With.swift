import WrappaExtensionKit
import WrappaSyntax

// A statement's `WITH` in a build: a `RUN`'s mounts, and its `ON`s, armed with the
// statement's process (docs/wrapp/syntax.md § "`WITH`: what's attached to a statement").
extension Planning {
  /// The statements of a `WITH`; none without one.
  static func withBody(of node: BoundStatement) -> [BoundStatement] {
    if node.syntax.withKeyword != nil { return (node.body ?? []).filter(\.isWellFormed) }
    guard node.syntax.raw != nil else { return [] }
    return node.branches.flatMap { $0 }.filter(\.isWellFormed)
  }

  /// A `WITH`'s `MOUNT`s, in the order written.
  static func withMounts(of node: BoundStatement) -> [BoundStatement] {
    withBody(of: node).filter { $0.syntax.keyword.uppercased() == "MOUNT" }
  }

  /// Whether a `WITH` holds an `ON`, which makes its command one process a runner runs.
  static func hearsItsProcess(_ node: BoundStatement) -> Bool {
    withBody(of: node).contains { $0.syntax.keyword.uppercased().hasPrefix("ON") }
  }

  /// The events of the code instruction a statement uses; none of any other statement.
  func events(of node: BoundStatement) -> [String: JSONValue] {
    guard node.syntax.withKeyword != nil,
      let code = codeDefinition(named: node.syntax.keyword.uppercased())
    else { return [:] }
    return code.definition.code?.signature?.events ?? [:]
  }

  /// Whether a code instruction's use's `WITH` holds what only a process has, so the use is
  /// run as one: an `ON` of its output, its end or its windows, or of a registered
  /// watchable, which is given the process, or a `STOP` or `FAIL`.
  /// - docs/extensions/executable-handlers.md § "As a process"
  func needsProcess(_ node: BoundStatement, events: [String: JSONValue]) -> Bool {
    guard node.syntax.withKeyword != nil else { return false }
    func commands(_ nodes: [BoundStatement]) -> Bool {
      nodes.contains { node in
        let keyword = node.syntax.keyword.uppercased()
        if keyword == "FAIL" || (keyword == "STOP" && node.syntax.firstPlainWord == nil) {
          return true
        }
        // A WITH inside it gives its commands to its own statement.
        guard Self.withBody(of: node).isEmpty else { return false }
        return commands((node.body ?? []) + node.branches.flatMap { $0 })
      }
    }
    return Self.withBody(of: node).contains { on in
      if commands(on.body ?? []) { return true }
      guard case .keyword(let keyword) = on.meaning, keyword.name == "ON",
        let written = WatcherWords(
          on.syntax.items, at: on.syntax.location, ownOptions: ["when", "latest"])
      else { return false }
      return WatcherWords.ownWatchables.contains(written.watchable)
        || events[written.watchable] == nil && watchableRegistration(written.watchable) != nil
    }
  }

  // MARK: Its `ON`s

  /// A step's `WITH`'s `ON`s, planned for the step counted next; what the step keeps of
  /// them, nil when there are none, or one is wrong, which is reported.
  mutating func planWithListeners(_ node: BoundStatement) async -> PlannedWith? {
    signals.nextStepListeners = []
    guard Self.hearsItsProcess(node) else { return nil }
    // docs/wrapp/syntax.md § "`WITH`: what's attached to a statement" - a handler's steps
    // are part of the statement they're run for, which has the process.
    guard recorder.suspended == 0 else {
      problems.append(
        Problem(
          check: "wrong-context",
          message: "\(node.syntax.keyword.uppercased()) in a registered handler's block is part "
            + "of the statement the handler works for, so its WITH takes no ON: give that "
            + "statement one", location: node.syntax.location))
      return nil
    }
    let before = problems.count
    var listeners: [WithListener] = []
    let watcherScope = WatcherScope(isInWith: true, events: events(of: node))
    for on in Self.withBody(of: node) {
      guard case .keyword(let keyword) = on.meaning, keyword.words[0] == "ON" else { continue }
      let run = beginRun(of: on)
      recorder.reached.append(run)
      if let listener = await withListener(
        on, keyword, index: listeners.count, watcherScope)
      {
        listeners.append(listener)
      }
      recorder.reached.removeLast()
      endRun(run)
    }
    fillQuiet(&listeners)
    guard problems.count == before else { return nil }
    signals.nextStepListeners = listeners
    var with = PlannedWith(hears: true)
    with.waitsForReady = Self.withBody(of: node).contains(where: Self.holdsReady)
    with.keyed = keyed(listeners)
    return with
  }

  /// One `ON` of a `WITH`: what it listens to, and its body.
  private mutating func withListener(
    _ node: BoundStatement, _ keyword: Keyword, index: Int, _ watcherScope: WatcherScope
  ) async -> WithListener? {
    let syntax = node.syntax
    var active = ActiveListener(hears: .inline, node: node, owner: stage, context: signalContext)
    let key: String
    let event: HeardEvent
    var watcher: PlannedWatcher?
    if keyword.name == "ON SIGNAL" {
      guard let word = syntax.firstPlainWord, let name = word.literal,
        let decl = signalDecl(named: name, at: word.location)
      else { return nil }
      key = decl.key
      event = self.event(of: decl)
    } else {
      guard
        let written = WatcherWords(
          syntax.items, at: syntax.location, ownOptions: ["when", "latest"])
      else { return nil }
      let allowed = scope.reachedAllowed
      scope.reachedAllowed = true
      let planned = await self.watcher(written, watcherScope)
      scope.reachedAllowed = allowed
      guard let planned else { return nil }
      // One statement can be reached twice, in a FOR: each step's is its own.
      key = "with:\(signals.counter + 1):\(index)"
      event = Self.event(of: planned, named: written.watchable)
      watcher = planned
    }
    let (when, body, reads) = compile(active, event: event)
    active.varReads = reads
    let number = signals.counter + 1
    var planned = PlannedListener(
      key: key, from: signals.counter, to: number, when: when,
      latest: Self.option("latest", of: syntax) != nil, body: body,
      vars: [number: varValues(reads)], at: syntax.location)
    planned.step = number
    planned.watcher = watcher
    return WithListener(active: active, planned: planned)
  }

  /// A `QUIET` naming no signals listens to every other event of its `WITH`
  /// (docs/wrapp/variables-and-signals.md § "`QUIET`: nothing for a while").
  private mutating func fillQuiet(_ listeners: inout [WithListener]) {
    let quiet = listeners.indices.filter {
      if case .quiet(let named, _)? = listeners[$0].planned.watcher?.kind { return named.isEmpty }
      return false
    }
    let others = listeners.indices.filter { !quiet.contains($0) }.map { listeners[$0].planned.key }
    for index in quiet {
      guard case .quiet(_, let seconds)? = listeners[index].planned.watcher?.kind else { continue }
      if others.isEmpty {
        problems.append(quietAlone(at: listeners[index].planned.at))
      }
      listeners[index].planned.watcher?.kind = .quiet(signals: others, seconds: seconds)
    }
  }

  func quietAlone(at location: SourceLocation) -> Problem {
    Problem(
      check: "wrong-argument-count",
      message: "QUIET naming no signals is quiet once none of its WITH's other events has "
        + "triggered for a while, and this WITH has no other", location: location)
  }

  /// The step counted has started: its `WITH`'s `ON`s are the plan's, and, for a
  /// `RUN --detach`,
  /// whose process lasts, given each later step's variables.
  mutating func listenWithStep(isDetached: Bool) {
    for var listener in signals.nextStepListeners {
      listener.active.runtime = signals.listeners.count
      signals.listeners.append(listener.planned)
      if isDetached { signals.active.append(listener.active) }
    }
    signals.nextStepListeners = []
  }

  // MARK: Its commands

  /// `STOP`, `FAIL` or `READY` in a `WITH`'s `ON`, a `FAIL`'s reason tagged; nil when that's
  /// wrong, which is reported.
  mutating func ownCommand(_ node: BoundStatement) -> OwnCommand? {
    switch node.syntax.keyword.uppercased() {
    case "STOP": return .stop
    case "READY": return .ready
    default:
      guard let reason = node.arguments.first else { return .fail(nil) }
      let value = slotted(evaluated(reason.value), .text)
      if case .unknown = value { return nil }
      return .fail(value.tagged)
    }
  }

  /// The commands an `ON`'s body may give its own statement, in any branch.
  static func commands(in nodes: [ListenerNode]) -> [OwnCommand] {
    nodes.flatMap { node -> [OwnCommand] in
      switch node {
      case .command(let command, _): return [command]
      case .branches(let branches, _): return branches.flatMap { commands(in: $0.body) }
      case .trigger, .statement: return []
      }
    }
  }

  /// Whether a `READY` is written in it, whether or not an `IF` keeps it from being reached
  /// (docs/wrapp/instructions/ready.md § "READY").
  private static func holdsReady(_ node: BoundStatement) -> Bool {
    node.syntax.keyword.uppercased() == "READY"
      || ((node.body ?? []) + node.branches.flatMap { $0 }).contains(where: holdsReady)
  }
}
