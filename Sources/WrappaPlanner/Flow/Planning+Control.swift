import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

// `IF`, `FOR` and `LAYER-HINT` in a build, planned away into the steps they come to
// (docs/building/planning.md § "Its schema" - in a build, an IF and a FOR are planned away
// into the steps they come to; a LAYER-HINT is kept as a node with its body).
extension Planning {
  /// A declaration made here: by where it's written, and which use of a custom instruction
  /// made it, as each use declares its own.
  func declID(_ location: SourceLocation) -> DeclID {
    DeclID(scope.file, location, expansion: expansion.id)
  }

  /// An `IF` decided while planning: only the taken branch's nodes are planned. What's
  /// declared only in a branch not taken has no value, so reading it is an error; when the
  /// condition isn't known (`lint` without an input), nothing is planned and what the
  /// branches declare is unknown.
  /// See docs/wrapp/instructions.md § "IF", docs/wrapp/blocks-and-scope.md
  /// § "In an `IF`".
  mutating func planIf(_ node: BoundStatement) async {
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
    // docs/swift-api.md § "The builder's events" - what it decided,
    // reported before its branch's statements.
    if decided {
      noteStatement(
        node,
        decided: PlannedStatement.ifDecided(
          taken: taken, branches: conditions.count, lastIsElse: conditions.last! == nil))
    }
    // docs/building/planning.md § "The run order" - branch-taken; § "Values" - a span in a
    // chunk after it wasn't worked out.
    if decided, let run = recorder.current, recordsRuns {
      recorder.set("branch-taken", taken.map { .number(Double($0)) } ?? .null, on: run)
      workOutValues(of: run, chunks: taken)
    }
    if let taken { await planNodes(bodies[taken]) }
    // What's alive after an IF nothing decided isn't known.
    if !decided { processes.unknown = true }
    for (index, body) in bodies.enumerated() where index != taken {
      markUntaken(body, known: decided)
    }
  }

  /// A condition known when planned: true or false; nil when it's unknown or wrong, which
  /// is reported.
  mutating func decide(_ condition: Expression) -> Bool? {
    switch evaluate(condition) {
    case .value(.bool(let holds)):
      return holds
    case .value(let other):
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "a condition is true or false, not \(other.kindName.withArticle) \(other)",
          location: condition.location))
      return nil
    case .reached:
      // Never reached: a build's IF, and an ON body's where the run order reaches what it
      // hears, are planned in a build's scope, where `Scope` refuses every read known only
      // when reached first (`known-when-reached`): a process's fields, read only where
      // `reachedAllowed` is set, which a watcher's arguments and a build's `ON` body
      // compiled for the build (whose IFs `compiledNodes` keeps) set; a launch's values,
      // read only once `inLaunch` is set, while launch nodes are planned, or a block
      // scheme's download, which a launch never plans (`resolve`). See
      // docs/execution-model.md § "When a value is known" - an IF is decided when its
      // context's values are known: while planning, in a build.
      preconditionFailure("a build's IF condition known only when reached")
    case .unknown:
      return nil
    }
  }

  /// The values a branch not taken declares: in the stage, with no value, so reading one
  /// is an error; or unknown, when nothing decided the branch.
  private mutating func markUntaken(_ nodes: [BoundStatement], known: Bool) {
    var seen: Set<String> = []
    let declared = untakenDeclarations(nodes, prefix: "", seen: &seen, uses: 0)
    for (key, keyword, location) in declared {
      guard scope.names[key] == nil else { continue }
      let id = declID(location)
      scope.names[key] = NameEntry(id: id)
      if known {
        scope.notTaken.insert(id)
      } else {
        switch keyword {
        case "INPUT": scope.inputs[id] = Scope.InputSlot(value: .unknown)
        case "CONST": scope.consts[id] = .unknown
        default: scope.states[id] = Scope.StateSlot(value: .unknown)
        }
      }
    }
  }

  /// The values nodes declare, in their `IF`s and `LAYER-HINT`s, and through the custom
  /// instructions they use, a module's under its name. Each instruction's body is read once
  /// under each prefix: `seen` holds those read, so a cycle ends, and one used many times
  /// over, in each branch of an `IF`, isn't read again for each way to reach it. Every
  /// eighth use deep it goes on on a deep stack, as a chain of uses is followed as deep as
  /// it goes, so a shallow one, as most are, never pays for a thread.
  private func untakenDeclarations(
    _ nodes: [BoundStatement], prefix: String, seen: inout Set<String>, uses: Int
  ) -> [(String, String, SourceLocation)] {
    var found: [(String, String, SourceLocation)] = []
    for node in nodes {
      if case .custom(let name) = node.meaning,
        case (let id, let definition)?? = definition(named: name)
      {
        let parts = name.components(separatedBy: "::").dropLast()
        let inner =
          definition.file == scope.file ? "" : parts.map { $0.lowercased() + "::" }.joined()
        guard seen.insert("\(id)|\(prefix + inner)").inserted else { continue }
        let body = definition.node.body ?? []
        if (uses + 1) % 8 == 0 {
          let planning = self
          let before = seen
          let (deep, after) = DeepStack.run {
            var seen = before
            let found = planning.untakenDeclarations(
              body, prefix: prefix + inner, seen: &seen, uses: uses + 1)
            return (found, seen)
          }
          found += deep
          seen = after
        } else {
          found += untakenDeclarations(body, prefix: prefix + inner, seen: &seen, uses: uses + 1)
        }
        continue
      }
      guard case .keyword(let keyword) = node.meaning else { continue }
      switch keyword.name {
      case "INPUT", "CONST", "STATE":
        guard let name = Self.name(of: node.syntax) else { continue }
        found.append(
          (
            prefix + NameKey.value([], keyword.name.lowercased(), name), keyword.name,
            node.syntax.location
          ))
      case "IF", "LAYER-HINT":
        for body in [node.body ?? []] + node.branches {
          found += untakenDeclarations(body, prefix: prefix, seen: &seen, uses: uses)
        }
      default:
        continue
      }
    }
    return found
  }

  /// A `FOR` over a list known when planned, unrolled: its body planned once for each
  /// item, the item read as `${const.<name>}` until its `END`. A name a `CONST` around it
  /// already has is declared twice.
  /// See docs/wrapp/instructions.md § "FOR", docs/wrapp/blocks-and-scope.md
  /// § "In a `FOR`".
  mutating func planFor(_ node: BoundStatement) async {
    guard let name = node.syntax.firstPlainWord?.literal, let list = node.syntax.expression else {
      return
    }
    let key = NameKey.value([], "const", name)
    guard scope.names[key] == nil else {
      problems.append(forClash(name, at: node.syntax.location))
      return
    }
    let items: [JSONValue]
    switch evaluate(list) {
    case .value(.array(let known)):
      items = known
    case .value(let other):
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "FOR goes through a list, not \(other.kindName.withArticle) \(other)",
          location: list.location))
      return
    case .reached:
      // Never reached, as for `decide`'s: a build's FOR is planned in a build's scope,
      // where `Scope` refuses every read known only when reached first. See
      // docs/wrapp/instructions.md § "FOR" - known when planned, in a build.
      preconditionFailure("a build's FOR list known only when reached")
    case .unknown:
      return
    }
    noteStatement(node, decided: items.count == 1 ? "1 round" : "\(items.count) rounds")
    let id = declID(node.syntax.location)
    flow.loops.append((expansion.via.count, "FOR"))
    // docs/building/planning.md § "The run order" - rounds, and each run in a round's.
    let run = recordsRuns ? recorder.current : nil
    recorder.set("rounds", .array(items), on: run)
    for (round, item) in items.enumerated() {
      scope.names[key] = NameEntry(id: id)
      scope.consts[id] = .value(item)
      if let run { recorder.rounds[run] = round }
      await planNodes(node.body ?? [])
    }
    if let run { recorder.rounds[run] = nil }
    flow.loops.removeLast()
    scope.names[key] = nil
  }

  func forClash(_ name: String, at location: SourceLocation) -> Problem {
    Problem(
      check: "declared-twice",
      message: "const.\(name) is declared already: a FOR's name is one no CONST around it has, "
        + "as nothing is shadowed", location: location)
  }

  /// A `LAYER-HINT`, kept as a node with its body's steps, as its layer is the build's to
  /// keep; where there's no tree its steps are skipped, and it's dropped
  /// (docs/wrapp/instructions.md § "LAYER-HINT").
  mutating func planLayerHint(_ node: BoundStatement) async {
    // docs/wrapp/blocks-and-scope.md § "Contexts" - a LAYER-HINT is never in another.
    if let outer = flow.layerHints.last {
      let chain = ["LAYER-HINT"] + expansion.via.dropFirst(outer) + ["LAYER-HINT"]
      problems.append(
        Problem(
          check: "wrong-context",
          message: "a LAYER-HINT is never in another, and a custom instruction's body counts as "
            + "written where it's used: \(chain.joined(separator: " › "))",
          location: expansion.uses[outer]))
      return
    }
    // docs/swift-api.md § "The builder's events" - its statement, before
    // its body's; the node takes what the run order reached before it, and the builder
    // reaches the node itself after that. Where there's no tree its statement is noted.
    if !hasTree { noteStatement(node) }
    let reached = signals.pending
    signals.pending = []
    let outside = steps
    steps = []
    flow.layerHints.append(expansion.via.count)
    await planNodes(node.body ?? [])
    flow.layerHints.removeLast()
    let body = steps
    steps = outside
    guard hasTree else {
      signals.pending = reached + signals.pending
      return
    }
    var hint = PlannedStatement(
      keyword: "LAYER-HINT", options: [], arguments: [], at: node.syntax.location,
      via: expansion.via, body: body)
    hint.written = writtenLine(node)
    hint.when = .planned
    hint.before = reached
    hint.run = recorder.current
    steps.append(hint)
  }
}

// What a custom instruction's body brings into a block, as it counts as written where it's
// used (docs/wrapp/blocks-and-scope.md § "Contexts" - a custom instruction's body counts
// as written where it's used, naming the chain).
extension Planning {
  /// The most nodes a plan holds: an expansion growing past it stops the plan.
  static let mostNodes = 50_000

  /// Counts a node planned; false once there are too many, reported once.
  mutating func countNode(at location: SourceLocation) -> Bool {
    guard !flow.tooMany else { return false }
    flow.planned += 1
    guard flow.planned > Self.mostNodes else { return true }
    flow.tooMany = true
    problems.append(
      Problem(
        check: "too-many-steps",
        message: "the plan holds more than \(Self.mostNodes) statements here: custom instructions "
          + "using each other many times over expand to more than wrappa plans",
        location: location))
    return false
  }

  /// Whether a declaration a body brings into a loop's body is refused: a loop's body
  /// declares nothing, as it would be declared again on each pass
  /// (docs/wrapp/blocks-and-scope.md § "In a `FOR`").
  mutating func declaresInLoop(_ keyword: String, at location: SourceLocation) -> Bool {
    guard let loop = flow.loops.last, expansion.via.count > loop.depth else { return false }
    let chain = [loop.keyword] + expansion.via.dropFirst(loop.depth) + [keyword]
    problems.append(
      Problem(
        check: "wrong-context",
        message: "a loop's body declares nothing, and a custom instruction's body counts as "
          + "written where it's used: \(chain.joined(separator: " › "))",
        location: expansion.uses[loop.depth]))
    return true
  }
}
