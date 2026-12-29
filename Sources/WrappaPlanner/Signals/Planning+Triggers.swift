import WrappaExtensionKit
import WrappaSyntax

// `TRIGGER` between steps, the triggers that follow the run order, and `SET`'s:
// - docs/wrapp/variables-and-signals.md § "Its signals"
// - docs/wrapp/variables-and-signals.md § "Where `ON` can be written"
extension Planning {
  // MARK: TRIGGER

  /// `TRIGGER` between steps: a node among the stage's steps, but no step, its trigger
  /// reported where the run order reaches it (docs/wrapp/instructions/trigger.md § "TRIGGER").
  mutating func planTrigger(_ node: BoundStatement) {
    let syntax = node.syntax
    guard let word = syntax.firstPlainWord, let name = word.literal,
      let decl = manualSignal(name, at: word.location, line: syntax.location),
      let data = triggerData(syntax, decl)
    else { return }
    var known: [String: JSONValue] = [:]
    for (field, value) in data { if case .value(let value) = value { known[field] = value } }
    guard known.count == data.count else { return }
    // docs/formats/events.md § "The builder's events" - its statement, then
    // its trigger. The node takes what the run order reached before it, which the builder
    // reaches, and the node itself, before the next node it runs. Where there's no tree
    // (a top level with a target, a module's), no node is kept, nothing is taken, and its
    // statement is noted where it is.
    guard hasTree else {
      noteStatement(node)
      var trigger = PlannedTrigger(
        signal: decl.name, data: .object(known), afterStep: signals.counter,
        at: syntax.location, via: expansion.via, key: decl.key)
      trigger.run = recordsRuns ? recorder.reachedRun : nil
      fire(trigger)
      return
    }
    var step = PlannedStatement(
      keyword: "TRIGGER",
      options: syntax.items.compactMap { item in
        guard case .option(let option) = item, let value = known[option.name] else { return nil }
        return PlannedStatement.Option(name: option.name, value: value)
      },
      arguments: [.string(decl.name)], at: syntax.location, via: expansion.via)
    step.written = writtenLine(node)
    step.when = .planned
    step.run = recordsRuns ? recorder.reachedRun : nil
    step.before = signals.pending
    signals.pending = []
    steps.append(step)
    var trigger = PlannedTrigger(
      signal: decl.name, data: .object(known), afterStep: signals.counter, at: syntax.location,
      via: expansion.via, key: decl.key)
    trigger.run = step.run
    fire(trigger)
  }

  /// The signal a `TRIGGER` names, which must be a `MANUAL TRIGGER` one.
  mutating func manualSignal(
    _ name: String, at location: SourceLocation, line: SourceLocation
  ) -> SignalDecl? {
    guard let decl = signalDecl(named: name, at: location) else { return nil }
    guard decl.watcher == nil else {
      problems.append(
        Problem(
          check: "manual-trigger-only",
          message: "TRIGGER \(name): \(name)'s watcher isn't MANUAL TRIGGER, so only its watcher "
            + "triggers it", location: line))
      return nil
    }
    return decl
  }

  /// A `TRIGGER`'s data: each option one of its signal's fields, of its kind, and every
  /// field with no default given (docs/wrapp/instructions/trigger.md § "TRIGGER"). Nil when
  /// something's wrong, which is reported.
  mutating func triggerData(_ node: Node, _ decl: SignalDecl) -> [String: Evaluated]? {
    var data: [String: Evaluated] = [:]
    var good = true
    for case .option(let option) in node.items {
      guard let field = decl.fields.first(where: { $0.name == option.name }) else {
        problems.append(
          Problem(
            check: "unknown-option",
            message: "--\(option.name) isn't a field of \(decl.name)'s data"
              + (decl.fields.isEmpty
                ? ": it has none" : ": it has " + decl.fields.map(\.name).joined(separator: ", ")),
            location: option.location))
        good = false
        continue
      }
      guard data[field.name] == nil else {
        problems.append(
          Problem(
            check: "repeated-option", message: "--\(option.name) is given twice",
            location: option.location))
        good = false
        continue
      }
      let value = optionEvaluated(option, field.schema)
      if case .value(let known) = value, let problem = field.schema.problem(with: known) {
        problems.append(
          Problem(
            check: "wrong-kind", message: "--\(option.name): \(problem)", location: option.location)
        )
        good = false
        data[field.name] = .unknown
        continue
      }
      if value == .unknown { good = false }
      // docs/wrapp/types.md § "Kinds" - a field left out is its default, wherever the
      // value is checked against its kind; its paths are resolved
      // where it's given (docs/wrapp/types.md § "Text with a meaning").
      if case .value(let known) = value {
        data[field.name] = resolved(
          .value(field.schema.filled(known)), field.schema, at: option.location)
        continue
      }
      data[field.name] = value
    }
    for field in decl.fields where data[field.name] == nil {
      if let value = field.defaultValue {
        data[field.name] = .value(value)
      } else {
        problems.append(
          Problem(
            check: "missing-option",
            message: "TRIGGER \(decl.name) needs --\(field.name): the field has no --default",
            location: node.location))
        good = false
      }
    }
    return good ? data : nil
  }

  /// A trigger that follows the run order: queued, and handled once those before it have
  /// reached every `ON` listening, never inside another's handling
  /// (docs/wrapp/variables-and-signals.md § "Signals" - triggers queue).
  mutating func fire(_ trigger: PlannedTrigger) {
    signals.queue.append(trigger)
    drain()
  }

  /// Handles the triggers queued: each reported, then heard by every `ON` listening to it,
  /// in the order they're written, what they trigger queued behind it.
  mutating func drain() {
    guard !signals.draining else { return }
    signals.draining = true
    defer { signals.draining = false }
    while !signals.queue.isEmpty {
      let trigger = signals.queue.removeFirst()
      signals.fired += 1
      guard signals.fired <= mostTriggers else {
        problems.append(
          Problem(
            check: "too-many-steps",
            message: "the plan holds more than \(mostTriggers) triggers here: an ON triggers a "
              + "signal it hears, without end", location: trigger.at))
        signals.queue = []
        return
      }
      signals.lasting[trigger.key, default: []].append(trigger)
      signals.pending.append(.trigger(trigger))
      for listener in signals.active {
        guard case .signal(let key, _) = listener.hears, key == trigger.key else { continue }
        runBody(listener, heard: trigger.data)
      }
    }
  }

  /// An `ON`'s body run where the run order reaches what it hears: its `--when`, then its
  /// `IF`s decided and its `TRIGGER`s queued, with the trigger's data heard.
  mutating func runBody(_ listener: ActiveListener, heard: JSONValue?) {
    signals.hearing.append(listener.node.syntax.location)
    defer { signals.hearing.removeLast() }
    within(listener.context) { planning in
      let saved = planning.scope.event
      defer { planning.scope.event = saved }
      switch listener.hears {
      case .signal(let key, _):
        planning.scope.event = planning.signals.decls[key].map {
          planning.event(of: $0, data: heard ?? [:])
        }
      case .varChange: planning.scope.event = .varChange
      case .condition, .inline: planning.scope.event = .condition
      }
      if let when = Self.option("when", of: listener.node.syntax) {
        guard case .word(let word)? = when.value, planning.value(of: word) == .value(.bool(true))
        else { return }
      }
      planning.lastingNodes(listener.node.body ?? [])
    }
  }

  /// A build's `ON` body's nodes where the run order reaches what it hears: every value
  /// known, each `IF` decided.
  mutating func lastingNodes(_ nodes: [BoundStatement]) {
    for node in nodes where node.isWellFormed {
      switch node.syntax.keyword.uppercased() {
      case "IF":
        let conditions = [node.syntax.expression] + node.syntax.branches.map(\.expression)
        let bodies = [node.body ?? []] + node.branches
        var taken: Int?
        var decided = true
        for (index, condition) in conditions.enumerated() {
          guard let condition else {
            taken = index
            break
          }
          guard let holds = decide(condition) else {
            decided = false
            break
          }
          if holds {
            taken = index
            break
          }
        }
        // docs/formats/events.md § "The builder's events" - an ON's body's
        // statements are reported each time it runs.
        guard decided else { break }
        noteStatement(node)
        if let taken { lastingNodes(bodies[taken]) }
      case "TRIGGER":
        guard let word = node.syntax.firstPlainWord, let name = word.literal,
          let decl = manualSignal(name, at: word.location, line: node.syntax.location),
          let data = triggerData(node.syntax, decl)
        else { continue }
        var known: [String: JSONValue] = [:]
        for (field, value) in data { if case .value(let value) = value { known[field] = value } }
        guard known.count == data.count else { continue }
        noteStatement(node)
        var trigger = PlannedTrigger(
          signal: decl.name, data: .object(known), afterStep: signals.counter,
          at: node.syntax.location, via: expansion.via, key: decl.key)
        trigger.on = signals.hearing.last
        trigger.run = recordsRuns ? recorder.reachedRun : nil
        signals.queue.append(trigger)
      default:
        continue
      }
    }
  }

  static func option(_ name: String, of node: Node) -> OptionItem? {
    for case .option(let option) in node.items where option.name == name { return option }
    return nil
  }

  // MARK: SET

  /// A `SET` reached: each `ON VAR CHANGE` listening to the variable runs its body, when the
  /// value changed, and each `ON CONDITION` whose condition it makes true, before the next
  /// line (docs/wrapp/variables-and-signals.md § "Where `ON` can be written").
  mutating func varSet(_ id: DeclID, from old: Evaluated?) {
    let new = scope.vars[id]?.value
    signals.draining = true
    for index in signals.active.indices {
      let listener = signals.active[index]
      switch listener.hears {
      case .varChange(let variable) where variable == id:
        guard case .value? = new, new != old else { continue }
        runBody(listener, heard: nil)
      case .condition(let condition, let held):
        let holds = within(listener.context) { $0.conditionHolds(condition) }
        signals.active[index].hears = .condition(condition, holds: holds)
        if holds && !held { runBody(listener, heard: nil) }
      default:
        continue
      }
    }
    signals.draining = false
    drain()
  }

  /// Whether a condition holds, quietly: one that can't be worked out doesn't.
  mutating func conditionHolds(_ condition: Expression) -> Bool {
    let before = problems.count
    defer { problems.removeSubrange(before...) }
    return evaluate(condition) == .value(.bool(true))
  }
}
