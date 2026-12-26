import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

// `ON` along the run order, and the records of those that hear moments as the build runs.
extension Planning {
  /// An `ON` reached: it listens from here to its stage's end
  /// (docs/wrapp/instructions/on.md § "ON").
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
      record(&listener, key: decl.key, event: event(of: decl))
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
      _ = compile(listener, event: .stateChange)
    case "ON CONDITION":
      guard let condition = syntax.expression else { return }
      // One already true at its line doesn't trigger there.
      listener.hears = .condition(condition, holds: conditionHolds(condition))
      _ = evaluate(condition)
      _ = compile(listener, event: .condition)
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
  /// armed from its line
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
    if stage == nil && planned.readsTree {
      problems.append(topLevelReadsTree(at: syntax.location))
      return false
    }
    let key = "inline:" + Self.signalKey(declID(syntax.location))
    arm(PlannedArming(key: key, name: nil, watcher: planned, wholeBuild: stage == nil))
    record(&listener, key: key, event: Self.event(of: planned, named: written.watchable))
    return true
  }

  /// The record of an `ON` that hears moments as the build runs: its body with what's
  /// known when planned worked out, the trigger's data and the states it reads read
  /// when it's heard.
  mutating func record(_ listener: inout ActiveListener, key: String, event: HeardEvent) {
    let (when, body, reads) = compile(listener, event: event)
    listener.stateReads = reads
    listener.runtime = signals.listeners.count
    signals.listeners.append(
      PlannedListener(
        key: key, from: signals.counter, to: signals.counter, when: when,
        latest: Self.option("latest", of: listener.node.syntax) != nil, body: body,
        states: [signals.counter: stateValues(reads)], at: listener.node.syntax.location))
  }

  /// An `ON`'s body as one heard as the build runs: checked where it's written, whatever it
  /// listens to.
  mutating func compile(_ listener: ActiveListener, event: HeardEvent) -> (
    JSONValue?, [ListenerNode], [String: DeclID]
  ) {
    within(listener.context) { planning in
      let saved = (planning.scope.event, planning.scope.reachedAllowed, planning.scope.stateReads)
      defer {
        (planning.scope.event, planning.scope.reachedAllowed, planning.scope.stateReads) = saved
      }
      planning.scope.event = event
      planning.scope.reachedAllowed = true
      planning.scope.stateReads = [:]
      var when: JSONValue?
      if let option = Self.option("when", of: listener.node.syntax),
        case .word(let word)? = option.value
      {
        when = planning.condition(word)?.tagged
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
          let value = slotted(evaluate(condition), .bool)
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
        // docs/formats/events.md § "The builder's events" - an ON's body's
        // statements are reported each time it runs, an IF with what it decided.
        let decision = IfDecision(
          statement: .planned(
            keyword: "IF", written: writtenLine(node), at: node.syntax.location,
            via: expansion.via),
          branches: conditions.count, lastIsElse: conditions.last! == nil)
        if branches.count == 1, branches[0].condition == nil {
          compiled.append(.statement(decision.statement))
          compiled += branches[0].body
        } else if branches.isEmpty {
          compiled.append(.statement(decision.statement))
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
      case "STOP", "FAIL", "READY":
        guard let command = ownCommand(node) else { continue }
        compiled.append(
          .statement(
            .planned(
              keyword: node.syntax.keyword.uppercased(), written: writtenLine(node),
              at: node.syntax.location, via: expansion.via)))
        compiled.append(.command(command, at: node.syntax.location))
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
    // docs/formats/plan.md § "Its schema" - a trigger's after-step is a step's run.
    if let run = step.run { recorder.stepRuns[signals.counter] = run }
    step.before = signals.pending
    signals.pending = []
    step.signals = signals.nextStepSignals
    signals.nextStepSignals = []
    listenWithStep(isStart: step.keyword == "START")
    for listener in signals.active where !listener.stateReads.isEmpty {
      guard let index = listener.runtime else { continue }
      signals.listeners[index].states[signals.counter] = stateValues(listener.stateReads)
    }
  }
}

extension HeardEvent {
  /// docs/wrapp/instructions/on.md § "ON" - an `ON STATE CHANGE`'s body is handed no data.
  static let stateChange = HeardEvent(what: "STATE CHANGE")
  static let condition = HeardEvent(what: "CONDITION")
}

// What an `ON`'s body reads as `${event.…}`.
extension Planning {
  /// A named signal's trigger: its fields, those its watcher's regex finds that no `FIELD`
  /// gives a kind being text (docs/wrapp/states-and-signals.md § "A trigger's data").
  func event(of decl: SignalDecl, data: JSONValue? = nil) -> HeardEvent {
    let given = Set(decl.fields.map(\.name))
    let own = decl.planned.map { Self.event(of: $0, named: "") }
    var fields =
      (own?.fields ?? []) + decl.fields.map(\.name).filter { own?.fields.contains($0) != true }
    if decl.byCode { fields = decl.fieldKinds.keys.sorted() }
    return HeardEvent(
      what: "the signal \(decl.name)", fields: fields,
      found: (own?.found ?? []).subtracting(given), data: data)
  }

  /// A watcher's trigger, written in place.
  static func event(of watcher: PlannedWatcher, named watchable: String) -> HeardEvent {
    var event = HeardEvent(what: watchable, fields: ownFields(watcher).map(\.0))
    switch watcher.kind {
    case .log, .output: event.found = Set(event.fields)
    default: break
    }
    return event
  }

  /// A `--when`'s condition: true or false, a word with no `${…}` read as one.
  mutating func condition(_ word: Word) -> Evaluated? {
    let value =
      word.literal.map { .value(Kinds.read($0, as: .bool)) } ?? slotted(value(of: word), .bool)
    guard case .value(let known) = value, known.boolValue == nil else { return value }
    problems.append(
      Problem(
        check: "wrong-kind",
        message: "a condition is true or false, not \(known.kindName.withArticle) \(known)",
        location: word.location))
    return nil
  }

  /// A value known only when reached, given to a slot of a kind: any text a regex found in
  /// it, alone or as an object's field or a list's item, is read by the kind of its place,
  /// as a word written there is (docs/wrapp/states-and-signals.md § "A trigger's data";
  /// docs/formats/plan.md § "A launch's nodes" - `word`).
  func slotted(_ value: Evaluated, _ schema: Schema?) -> Evaluated {
    guard scope.event?.found.isEmpty == false, let schema, case .reached(let expression) = value
    else { return value }
    return .reached(slotted(expression, schema))
  }

  private func slotted(_ expression: JSONValue, _ schema: Schema) -> JSONValue {
    let whole = schema.dereferenced
    if let read = expression["read"]?.stringValue {
      guard scope.isFoundText(read), !whole.takesText, whole.handleKind == nil else {
        return expression
      }
      return ["word": expression, "schema": schema.json]
    }
    if let entries = expression["object"]?.objectValue {
      var read = entries
      for (key, entry) in entries {
        let kind = whole.json["properties"]?[key] ?? whole.json["additionalProperties"]
        guard let kind, kind.objectValue != nil else { continue }
        read[key] = slotted(entry, whole.part(kind))
      }
      return ["object": .object(read)]
    }
    if let items = expression["list"]?.arrayValue, let kind = whole.items {
      return ["list": .array(items.map { slotted($0, kind) })]
    }
    return expression
  }
}
