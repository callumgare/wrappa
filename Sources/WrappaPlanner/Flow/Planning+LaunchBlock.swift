import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

// A `LAUNCH` block, planned when the app is built into the nodes the app runs: what's
// known when planned worked out, what's known only when reached kept as an expression,
// every value tagged; its `IF`s, loops and `TRY`s kept; custom instructions expanded.
// - docs/wrapp/instructions/launch.md § "The block form"
// - docs/formats/plan.md § "A launch's nodes"
// - docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block"
extension Planning {
  /// A `LAUNCH` reached, a block or one program: the launch, the last reached winning,
  /// planned once the target is, as a launch starts from the build's end.
  mutating func recordLaunchBlock(_ node: BoundStatement) {
    flow.pendingLaunches.append(
      PendingLaunch(
        node: node, file: scope.file, params: scope.params, names: scope.names,
        expansion: expansion,
        topLevel: (atTopLevel && expansion.via.isEmpty) || topFrom.restrictAll))
    launch = PlannedLaunch(
      form: .steps([], states: [:]), at: node.syntax.location,
      block: flow.pendingLaunches.count - 1)
  }

  /// Plans the launch the target reached, if it's a block, from the build's end: with
  /// everything the target has at its end, and each state at its value there, which the
  /// launch records as its `states`.
  mutating func planLaunchBlock(endNames: NameTable) async {
    guard var recorded = launch, let index = recorded.block else { return }
    let pending = flow.pendingLaunches[index]
    guard pending.node.syntax.body != nil else {
      await planLaunchProgram(pending)
      return
    }
    var states: [String: JSONValue] = [:]
    for (key, entry) in endNames {
      guard let name = Self.stateName(key), case .value(let value)? = scope.states[entry.id]?.value
      else { continue }
      states[scope.launchNames[entry.id] ?? name] = value
    }
    let outside = place
    // One in a custom instruction's body finds names where the instruction is defined,
    // their values at the build's end (docs/wrapp/blocks-and-scope.md
    // § "In a `LAUNCH` block").
    scope.names = pending.expansion.id == 0 ? endNames : pending.names
    scope.params = pending.params
    scope.file = pending.file
    expansion = pending.expansion
    // docs/wrapp/blocks-and-scope.md § "In a `LAUNCH` block" - the build's processes
    // and mounts never reach the launch, nor the names a use gave one there.
    expansion.handles = expansion.handles.filter {
      ![.process, .mount, nil].contains($0.value.kind)
    }
    flow.launchDepth = expansion.via.count
    flow.inLaunch = true
    scope.inLaunch = true
    flow.launchStarted = []
    flow.launchSignalKeys = []
    flow.launchOutside = []
    flow.heldLaunchOns = []
    flow.plannedLaunchOns = [:]
    // docs/wrapp/instructions/from.md § "FROM" - a top-level LAUNCH, wherever it's written,
    // uses nothing only FROM gives.
    let nodes = await restrictingThroughFrom(pending.topLevel) {
      await $0.launchNodes(pending.node.body ?? [])
    }
    let steps = placeHeldLaunchOns(nodes)
    warnOnsReadingStatesSetBelow(in: steps)
    scope.inLaunch = false
    flow.inLaunch = false
    enter(outside)
    recorded.form = .steps(steps, states: states)
    recorded.signals = launchOutsideSignals
    recorded.block = nil
    launch = recorded
  }

  /// A one-program `LAUNCH`, read where it's written, but with each state at its value
  /// at the build's end (docs/wrapp/states-and-signals.md § "Known when planning").
  mutating func planLaunchProgram(_ pending: PendingLaunch) async {
    let outside = place
    scope.names = pending.names
    scope.params = pending.params
    scope.file = pending.file
    expansion = pending.expansion
    // A problem found at its line too is dropped by the planner's `once`.
    let planned = await restrictingThroughFrom(pending.topLevel) {
      await $0.planLaunch(pending.node.syntax, when: .atBuildEnd)
    }
    enter(outside)
    launch = planned
  }

  /// A state's name in `states`, from its key: `mode`, a module's `engine::mode`.
  static func stateName(_ key: String) -> String? {
    if key.hasPrefix("state.") { return String(key.dropFirst("state.".count)) }
    guard let range = key.range(of: "::state.") else { return nil }
    return key[..<range.lowerBound] + "::" + key[range.upperBound...]
  }

  /// A launch's nodes, planned.
  mutating func launchNodes(_ nodes: [BoundStatement]) async -> [PlannedStatement] {
    var planned: [PlannedStatement] = []
    for node in nodes {
      guard countNode(at: node.syntax.location) else { break }
      if node.isWellFormed {
        planned += await launchNode(node)
      } else {
        declareFailed(node)
      }
    }
    return planned
  }

  mutating func launchNode(_ node: BoundStatement) async -> [PlannedStatement] {
    // docs/formats/plan.md § "A launch's nodes" - a launch's statements run when the app
    // is opened.
    var made = await launchNodeMade(node)
    for index in made.indices { made[index].when = .launch }
    return made
  }

  private mutating func launchNodeMade(_ node: BoundStatement) async -> [PlannedStatement] {
    let syntax = node.syntax
    switch node.meaning {
    case .unknown:
      return []
    case .unchecked(let name):
      if let found = definition(named: name) {
        if let code = codeDefinition(named: name) {
          return await planCodeUse(node, code: code)
        }
        _ = found
        return []
      }
      reportUnregistered(name, at: syntax.location)
      return []
    case .custom(let name):
      return await launchUse(node, name: name)
    case .keyword(let keyword):
      guard takenInLaunch(keyword) else { return [] }
      // docs/formats/plan.md § "A launch's nodes" - a launch's statements have written.
      var made = await launchKeyword(keyword, node)
      for index in made.indices
      where made[index].written == nil && made[index].at == syntax.location {
        made[index].written = writtenLine(node)
      }
      return made
    }
  }

  mutating func launchKeyword(_ keyword: Keyword, _ node: BoundStatement) async
    -> [PlannedStatement]
  {
    let syntax = node.syntax
    switch keyword.name {
    case "PARAM": return []
    case "IF": return await [launchIf(node)].compactMap { $0 }
    case "TRY": return await [launchTry(node)].compactMap { $0 }
    case "FOR": return await [launchFor(node)].compactMap { $0 }
    case "WHILE", "REPEAT": return await [launchLoop(node, keyword.name)].compactMap { $0 }
    case "BREAK": return [launchNodeShell(node, "BREAK")]
    case "CONST", "STATE", "SET": return [launchDeclaration(node, keyword.name)].compactMap { $0 }
    case "MOUNT":
      guard launchMountsAllowed(node, keyword.name) else { return [] }
      return [await launchMount(node)].compactMap { $0 }
    case "RETURN":
      if let use = returnedUse(node) {
        return await launchUse(use, name: use.syntax.keyword.uppercased())
      }
      // docs/wrapp/instructions/return.md § "RETURN" - the node it makes, as the caller names it.
      if let made = node.returned {
        guard takenInLaunch(made) else { return [] }
        let planned = madeNode(node, made)
        return await launchKeyword(made, planned)
      }
      return []
    default:
      if let planned = await launchProcessOrSignal(keyword, node) { return planned }
      problems.append(
        Problem(
          check: "not-yet-supported",
          message: "\(keyword.name) in a launch isn't planned by this version of wrappa",
          location: syntax.location))
      return []
    }
  }

  /// A node a custom instruction's body brings into a launch is one a launch takes, or
  /// it fails the plan, naming the chain that reached it (`LAUNCH › SETUP › ADD`), at the
  /// use in the launch; one written in the block was checked where it's bound.
  /// See docs/wrapp/instructions/launch.md § "The block form".
  mutating func takenInLaunch(_ keyword: Keyword) -> Bool {
    guard expansion.via.count > flow.launchDepth,
      !["RETURN", "PARAM"].contains(keyword.name), !keyword.contexts.contains(.launch),
      // A WITH's ON's own commands, which are written nowhere else.
      !keyword.contexts.isSubset(of: BodyContext.withOns)
    else { return true }
    let chain = ["LAUNCH"] + expansion.via.dropFirst(flow.launchDepth) + [keyword.name]
    problems.append(
      Problem(
        check: "wrong-context",
        message: "\(keyword.name) isn't taken in a launch, and a custom instruction's body counts "
          + "as written where it's used: \(chain.joined(separator: " › "))",
        location: expansion.uses[flow.launchDepth]))
    return false
  }

  mutating func launchUse(_ node: BoundStatement, name: String) async -> [PlannedStatement] {
    if let code = codeDefinition(named: name) {
      return await planCodeUse(node, code: code)
    }
    guard let frame = beginExpansion(node, name: name) else { return [] }
    let steps = await launchNodes(frame.definition.node.body ?? [])
    endExpansion(frame)
    return steps
  }

  /// A value tagged: `{"value": …}` known when planned, `{"expression": …}` when reached;
  /// nil when it's unknown, or wrong, which was reported.
  func tagged(_ value: Evaluated) -> JSONValue? {
    switch value {
    case .value(let value): ["value": value]
    case .reached(let expression): ["expression": expression]
    case .unknown: nil
    }
  }

  /// A value given for a kind, tagged: one known only when reached, of a kind that holds a
  /// path, with the folder of the file whose line gives it, which the launcher resolves its
  /// paths against once it's worked out, as the planner would have
  /// (docs/formats/plan.md § "A launch's nodes" - `folder`).
  func tagged(_ value: Evaluated, kind: Schema?) -> JSONValue? {
    guard case .reached(let expression) = value, let kind, Self.holdsPath(kind) else {
      return tagged(value)
    }
    return ["expression": expression, "folder": .string(Self.folderPath(folder))]
  }

  /// A condition, tagged: one known when planned is true or false.
  mutating func condition(_ expression: Expression) -> JSONValue? {
    let value = slotted(evaluate(expression), .bool)
    if case .value(let known) = value, known.boolValue == nil {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "a condition is true or false, not \(known.kindName.withArticle) \(known)",
          location: expression.location))
      return nil
    }
    return tagged(value)
  }

  /// A node with no words of its own: its keyword, where it is, what it was expanded from.
  func launchNodeShell(_ node: BoundStatement, _ keyword: String) -> PlannedStatement {
    PlannedStatement(
      keyword: keyword, options: [], arguments: [], at: node.syntax.location, via: expansion.via)
  }

  /// Bodies planned each from the names before them, as only one runs, the last of them
  /// a `TRY`'s `ELSE` when `tryElse`. After them, a name is read as declared only if every
  /// body declared it, and `complete` says one of them always runs (an `IF` with an
  /// `ELSE`, a `TRY` with one); reading one another declared is an error, as it may have
  /// no value (docs/wrapp/blocks-and-scope.md § "In an `IF`").
  mutating func launchBranches(_ bodies: [[BoundStatement]], complete: Bool, tryElse: Bool = false)
    async -> [[PlannedStatement]]
  {
    let before = scope.names
    var declared: [[String: NameEntry]] = []
    var planned: [[PlannedStatement]] = []
    flow.launchBlocks += 1
    for (index, body) in bodies.enumerated() {
      scope.names = before
      let isElse = tryElse && index == bodies.count - 1
      if isElse { scope.tryElses += 1 }
      planned.append(await launchNodes(body))
      if isElse { scope.tryElses -= 1 }
      declared.append(scope.names.filter { before[$0.key] != $0.value })
    }
    flow.launchBlocks -= 1
    var after = before
    for (key, entry) in declared.flatMap({ $0 }) where after[key] == nil {
      after[key] = entry
      let everywhere = complete && declared.allSatisfy { $0[key] != nil }
      if !everywhere { scope.notTaken.insert(entry.id) }
    }
    scope.names = after
    return planned
  }

  /// An `IF`, kept with its branches, each condition tagged, an `ELSE`'s null, decided
  /// when the app reaches it (docs/wrapp/instructions/if.md § "IF").
  mutating func launchIf(_ node: BoundStatement) async -> PlannedStatement? {
    let conditions = [node.syntax.expression] + node.syntax.branches.map(\.expression)
    let tags = conditions.map { $0.map { condition($0) } }
    let bodies = await launchBranches(
      [node.body ?? []] + node.branches, complete: conditions.last == .some(nil))
    guard !zip(conditions, tags).contains(where: { $0 != nil && $1 == .some(nil) }) else {
      return nil
    }
    var planned = launchNodeShell(node, "IF")
    planned.branches = zip(tags, bodies).map {
      PlannedBranch(condition: $0.flatMap { $0 }, body: $1)
    }
    return planned
  }

  /// A `TRY`, its body and its `ELSE` as two branches; the `ELSE` reads the failure as
  /// `${error.…}` (docs/wrapp/instructions/try.md § "TRY").
  mutating func launchTry(_ node: BoundStatement) async -> PlannedStatement? {
    let hasElse = !node.branches.isEmpty
    let bodies = await launchBranches(
      [node.body ?? []] + node.branches.prefix(1), complete: hasElse, tryElse: hasElse)
    var planned = launchNodeShell(node, "TRY")
    planned.branches = bodies.map { PlannedBranch(condition: nil, body: $0) }
    return planned
  }

  /// `WHILE <condition>`, or `REPEAT` … `UNTIL <condition>`, kept with its condition
  /// (docs/wrapp/instructions/while.md § "WHILE", docs/wrapp/instructions/repeat.md § "REPEAT").
  mutating func launchLoop(_ node: BoundStatement, _ keyword: String) async -> PlannedStatement? {
    let expression =
      keyword == "WHILE" ? node.syntax.expression : node.syntax.branches.first?.expression
    flow.launchBlocks += 1
    flow.loops.append((expansion.via.count, keyword))
    let body = await launchNodes(node.body ?? [])
    flow.loops.removeLast()
    flow.launchBlocks -= 1
    guard let expression, let condition = condition(expression) else { return nil }
    var planned = launchNodeShell(node, keyword)
    planned.condition = condition
    planned.body = body
    return planned
  }

  /// A `FOR` in a launch, kept with its name and list, its item read as an expression
  /// when reached (docs/wrapp/instructions/for.md § "FOR").
  mutating func launchFor(_ node: BoundStatement) async -> PlannedStatement? {
    guard let name = node.syntax.firstPlainWord?.literal, let expression = node.syntax.expression
    else { return nil }
    let key = NameKey.value([], "const", name)
    guard scope.names[key] == nil else {
      problems.append(forClash(name, at: node.syntax.location))
      return nil
    }
    let list = evaluate(expression)
    if case .value(let known) = list, known.arrayValue == nil {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "FOR goes through a list, not \(known.kindName.withArticle) \(known)",
          location: expression.location))
      return nil
    }
    let id = declID(node.syntax.location)
    scope.names[key] = NameEntry(id: id)
    scope.consts[id] = .reached(["read": .string(scope.readPrefix + "const.\(name)")])
    flow.launchBlocks += 1
    flow.loops.append((expansion.via.count, "FOR"))
    let body = await launchNodes(node.body ?? [])
    flow.loops.removeLast()
    flow.launchBlocks -= 1
    scope.names[key] = nil
    guard let list = tagged(list) else { return nil }
    var planned = launchNodeShell(node, "FOR")
    planned.loopName = scope.readPrefix + name
    planned.list = list
    planned.body = body
    return planned
  }
}
