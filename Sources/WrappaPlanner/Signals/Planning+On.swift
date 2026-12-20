import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

// `ON` along the run order, and the records of those that hear moments as the build runs.
extension Planning {
  /// An `ON` reached: it listens from here to its stage's end
  /// (docs/wrapp/instructions.md § "ON").
  mutating func planOn(_ node: BoundStatement, _ keyword: Keyword) async {
    let syntax = node.syntax
    var listener = ActiveListener(
      hears: .inline, node: node, owner: stage, context: signalContext)
    switch keyword.name {
    case "ON SIGNAL":
      guard let word = syntax.firstPlainWord, let name = word.literal else { return }
      if holdForCode(listener, name: name, at: word.location) { return }
      guard let decl = signalDecl(named: name, at: word.location)
      else { return }
      listener.hears = .signal(key: decl.key, id: decl.id)
      record(&listener, key: decl.key, heard: decl.id)
    case "ON STATE CHANGE":
      guard let word = syntax.firstPlainWord, let name = word.literal else { return }
      let parts = name.components(separatedBy: "::")
      guard let id = scope.declaration(Array(parts.dropLast()), "state", parts.last!) else {
        problems.append(
          scope.undeclared(
            Lookup(
              modules: Array(parts.dropLast()), namespace: "state", name: parts.last!, path: []),
            at: word.location))
        return
      }
      listener.hears = .stateChange(id)
      check(listener)
    case "ON CONDITION":
      guard let condition = syntax.expression else { return }
      // One already true at its line doesn't trigger there.
      listener.hears = .condition(condition, holds: conditionHolds(condition))
      _ = evaluate(condition)
      check(listener)
    case "ON MANUAL TRIGGER":
      problems.append(
        Problem(
          check: "wrong-context",
          message: "MANUAL TRIGGER is a SIGNAL block's watcher: an ON listens to a signal, "
            + "a state, a condition or a watcher", location: syntax.location))
      return
    default:
      guard await planInlineWatcher(&listener) else { return }
    }
    signals.active.append(listener)
  }

  /// An `ON` with its watcher written in place: an unnamed signal with no parameters,
  /// armed from its line, whose data can't be read
  /// (docs/wrapp/states-and-signals.md § "Arming a signal").
  mutating func planInlineWatcher(_ listener: inout ActiveListener) async -> Bool {
    let syntax = listener.node.syntax
    guard
      let written = WatcherWords(syntax.items, at: syntax.location, ownOptions: ["when", "latest"])
    else { return false }
    let allowed = scope.reachedAllowed
    scope.reachedAllowed = true
    let planned = await watcher(written, WatcherScope())
    scope.reachedAllowed = allowed
    guard let planned else { return false }
    // docs/wrapp/states-and-signals.md § "A trigger's data" - an inline watcher's data
    // can't be read, so one that finds some is an error, suggesting a SIGNAL.
    if case .log(_, let pattern, true) = planned.kind, !Self.namedGroups(pattern).isEmpty {
      problems.append(
        Problem(
          check: "unreadable-watcher-data",
          message: "this regex's named groups are data no ON can read, as a watcher written in "
            + "place is unnamed: declare it with SIGNAL, and listen with ON SIGNAL",
          location: syntax.location))
      return false
    }
    if stage == nil && planned.readsTree {
      problems.append(topLevelReadsTree(at: syntax.location))
      return false
    }
    let key = "inline:" + Self.signalKey(declID(syntax.location))
    arm(PlannedArming(key: key, name: nil, watcher: planned, wholeBuild: stage == nil))
    record(&listener, key: key, heard: nil)
    return true
  }

  /// The record of an `ON` that hears moments as the build runs: its body with what's
  /// known when planned worked out, the trigger's data and the states it reads read
  /// when it's heard.
  mutating func record(_ listener: inout ActiveListener, key: String, heard: DeclID?) {
    let (when, body, reads) = compile(listener, heard: heard)
    listener.stateReads = reads
    listener.runtime = signals.listeners.count
    signals.listeners.append(
      PlannedListener(
        key: key, from: signals.counter, to: signals.counter, when: when,
        latest: Self.option("latest", of: listener.node.syntax) != nil, body: body,
        states: [signals.counter: stateValues(reads)], at: listener.node.syntax.location))
  }

  /// Checks an `ON`'s body where it's written, as one heard as the build runs is.
  mutating func check(_ listener: ActiveListener) {
    _ = compile(listener, heard: nil)
  }

  mutating func compile(_ listener: ActiveListener, heard: DeclID?) -> (
    JSONValue?, [ListenerNode], [String: DeclID]
  ) {
    within(listener.context) { planning in
      let saved = (planning.scope.heard, planning.scope.reachedAllowed, planning.scope.stateReads)
      defer {
        (planning.scope.heard, planning.scope.reachedAllowed, planning.scope.stateReads) = saved
      }
      planning.scope.heard = heard.map { ($0, .reached([:])) }
      planning.scope.reachedAllowed = true
      planning.scope.stateReads = [:]
      var when: JSONValue?
      if let option = Self.option("when", of: listener.node.syntax),
        case .word(let word)? = option.value
      {
        when = planning.value(of: word).tagged
      }
      let body = planning.compiledNodes(listener.node.body ?? [])
      return (when, body, planning.scope.stateReads ?? [:])
    }
  }

  /// A build's `ON` body's nodes as the build runs them: an `IF` whose condition is known
  /// decided here, others kept, every value tagged.
  mutating func compiledNodes(_ nodes: [BoundStatement]) -> [ListenerNode] {
    var compiled: [ListenerNode] = []
    for node in nodes where node.isWellFormed {
      switch node.syntax.keyword.uppercased() {
      case "IF":
        let conditions = [node.syntax.expression] + node.syntax.branches.map(\.expression)
        let bodies = [node.body ?? []] + node.branches
        var branches: [ListenerBranch] = []
        for (index, (condition, body)) in zip(conditions, bodies).enumerated() {
          guard let condition else {
            branches.append(
              ListenerBranch(condition: nil, body: compiledNodes(body), index: index))
            break
          }
          let value = evaluate(condition)
          if case .value(.bool(let holds)) = value {
            if holds {
              branches.append(
                ListenerBranch(condition: nil, body: compiledNodes(body), index: index))
              break
            }
            continue
          }
          if case .reached(let expression) = value {
            branches.append(
              ListenerBranch(condition: expression, body: compiledNodes(body), index: index))
          } else if case .value(let other) = value {
            problems.append(
              Problem(
                check: "wrong-kind",
                message: "a condition is true or false, not \(other.kindName.withArticle) \(other)",
                location: condition.location))
          }
        }
        // docs/swift-api.md § "The builder's events" - an ON's body's
        // statements are reported each time it runs, an IF with what it decided.
        let decision = IfDecision(
          statement: .planned(
            keyword: "IF", written: writtenLine(node), at: node.syntax.location,
            via: expansion.via),
          branches: conditions.count, lastIsElse: conditions.last! == nil)
        if branches.count == 1, branches[0].condition == nil {
          compiled.append(.statement(decision.decided(taken: branches[0].index)))
          compiled += branches[0].body
        } else if branches.isEmpty {
          compiled.append(.statement(decision.decided(taken: nil)))
        } else {
          compiled.append(.branches(branches, decision: decision))
        }
      case "TRIGGER":
        guard let word = node.syntax.firstPlainWord, let name = word.literal,
          let decl = manualSignal(name, at: word.location, line: node.syntax.location),
          let data = triggerData(node.syntax, decl)
        else { continue }
        compiled.append(
          .statement(
            .planned(
              keyword: "TRIGGER", written: writtenLine(node), at: node.syntax.location,
              via: expansion.via)))
        compiled.append(
          .trigger(
            key: decl.key, signal: decl.name, fields: data.compactMapValues(\.tagged),
            at: node.syntax.location))
      default:
        continue
      }
    }
    return compiled
  }

  /// The states a body reads, at their values here.
  func stateValues(_ reads: [String: DeclID]) -> [String: JSONValue] {
    var values: [String: JSONValue] = [:]
    for (name, id) in reads {
      if case .value(let value)? = scope.states[id]?.value { values[name] = value }
    }
    return values
  }

  /// The listeners of a stage, or of the top levels (nil), stop listening at its end
  /// (docs/wrapp/states-and-signals.md § "Where `ON` can be written").
  mutating func endListeners(of owner: StageKey?, all: Bool = false) {
    signals.active.removeAll { listener in
      guard all || listener.owner == owner else { return false }
      if let index = listener.runtime { signals.listeners[index].to = signals.counter }
      return true
    }
  }

  /// A step reached: counted, given what the run order reached before it, and the states
  /// each `ON` hearing moments reads, at their values while it runs.
  mutating func countStep(_ step: inout PlannedStatement) {
    signals.counter += 1
    // docs/building/planning.md § "Its schema" - a trigger's after-step is a step's run.
    if let run = step.run { recorder.stepRuns[signals.counter] = run }
    step.before = signals.pending
    signals.pending = []
    step.signals = signals.nextStepSignals
    signals.nextStepSignals = []
    for listener in signals.active where !listener.stateReads.isEmpty {
      guard let index = listener.runtime else { continue }
      signals.listeners[index].states[signals.counter] = stateValues(listener.stateReads)
    }
  }
}
