import WrappaExtensionKit
import WrappaSyntax

// What a plan has to build, and its problems each said once.
extension Planning {
  /// Problems with each said once: the scope check and the run order can find the same
  /// one, at the same place.
  static func once(_ problems: [Problem]) -> [Problem] {
    var seen: Set<String> = []
    return problems.filter { problem in
      let place = problem.location.map { "\($0)" } ?? problem.message
      return seen.insert("\(problem.check)@\(place)").inserted
    }
  }

  /// Whether a file's top level builds something without a target: a step, in any branch,
  /// or something that may be one, a custom or module instruction's use; or, in a file with
  /// no stage, a `LAUNCH` (docs/wrapp/instructions/stage.md § "STAGE" - a file with
  /// no stage whose top level has a LAUNCH and no step builds an app that runs a program
  /// already on the Mac).
  static func buildsSomething(_ nodes: [BoundStatement]) -> Bool {
    let staged = nodes.contains { node in
      if case .keyword(let keyword) = node.meaning { return keyword.name == "STAGE" }
      return false
    }
    return hasSteps(nodes, orLaunch: !staged)
  }

  private static func hasSteps(_ nodes: [BoundStatement], orLaunch: Bool) -> Bool {
    nodes.contains { node in
      switch node.meaning {
      // An unknown keyword's been reported, and may have been meant as a step.
      case .custom, .unchecked, .unknown: return true
      case .keyword(let keyword):
        if keyword.name == "LAUNCH" { return orLaunch }
        // docs/wrapp/instructions/from.md § "FROM" - a top level with a FROM has something to
        // build, with steps or none.
        if keyword.name == "FROM" { return true }
        if treeKeywords.contains(keyword.name) { return true }
        if keyword.name == "STAGE" || keyword.words[0] == "REGISTER" { return false }
        return hasSteps(node.body ?? [], orLaunch: orLaunch)
          || node.branches.contains { hasSteps($0, orLaunch: orLaunch) }
      }
    }
  }

  /// Plans one node. What runs a process or changes the tree is skipped where there's
  /// none (docs/execution-model.md § "The top level and the tree"). What M2 binds but
  /// doesn't plan yet fails the plan, naming the part that plans it, never silently.
  mutating func planNode(_ node: BoundStatement) async {
    // docs/formats/plan.md § "The run order" - every statement the run order reaches
    // has a run, what's planned while it's reached in it.
    let run = beginRun(of: node)
    await planReached(node, run: run)
    endRun(run)
  }

  /// An `INPUT`, `CONST`, `VAR` or `SET`, planned and noted with what it came to.
  mutating func planValueDeclaration(_ keyword: String, _ node: BoundStatement, run: Int?) {
    // docs/formats/events.md § "The builder's events" - result: what it
    // came to, when it isn't its expression as written; an INPUT's value.
    let noted = noteStatement(node)
    planDeclaration(keyword, node)
    let value = declaredValue(keyword, node.syntax)
    noteResult(at: noted, value, written: keyword == "INPUT" ? nil : node.syntax.assignment)
    // docs/formats/plan.md § "Values" - result: what a declaration or SET came to.
    if case .value(let known)? = value {
      recorder.set("result", known, on: run)
    } else {
      recorder.set("result", .null, on: run)
    }
  }

  mutating func planReached(_ node: BoundStatement, run: Int?) async {
    recorder.reached.append(run)
    defer { recorder.reached.removeLast() }
    // docs/wrapp/instructions/from.md § "FROM" - a top-level statement that takes effect with a
    // target uses nothing only FROM gives; a step may.
    let restricted = scope.fromOnly
    scope.fromOnly = fromOnly(for: node)
    defer { scope.fromOnly = restricted }
    switch node.meaning {
    case .keyword(let keyword):
      if ["INPUT", "CONST", "VAR", "SET"].contains(keyword.name) {
        planValueDeclaration(keyword.name, node, run: run)
      } else if keyword.name == "TRIGGER" {
        planTrigger(node)
      } else if let instruction = keyword.instruction {
        // A step skipped where there's no tree has no effect at all, so isn't reported
        // (docs/formats/events.md § "The builder's events").
        guard hasTree || !Self.treeKeywords.contains(keyword.name) else { return }
        // APP is the one instruction worked out while planning; the rest are run.
        if keyword.name == "APP" {
          noteStatement(node)
          noteRecordAboveFrom(node)
        }
        await planInstruction(instruction, node)
      } else if keyword.name == "FROM" {
        await planTopLevelFrom(node)
      } else {
        // An IF and a FOR are noted once decided; a STAGE has events of its own.
        if !["IF", "FOR", "STAGE", "PARAM", "LAYER-HINT"].contains(keyword.name) {
          noteStatement(node)
        }
        await planOther(keyword, node)
      }
    case .custom(let name):
      // docs/wrapp/instructions/from.md § "FROM" - a use of an instruction only the skipped
      // FROM's stage registers is skipped whole, as a step is.
      if atTopLevel && topFrom.skipped
        && checked.rootFromPassedOn.contains(NameKey.instruction(name))
      {
        return
      }
      // A code instruction's use isn't reported apart from its steps
      // (docs/formats/events.md § "The builder's events").
      if codeDefinition(named: name) == nil { noteStatement(node) }
      await planUse(of: node, name: name)
    case .unchecked(let name):
      // A code instruction's: one with no signature fails here; one whose REGISTER failed
      // isn't reported again (docs/extensions/extension-points.md § "REGISTER").
      if definition(named: name) != nil {
        if let code = codeDefinition(named: name) {
          await planCodeUse(node, code: code)
        }
        return
      }
      reportUnregistered(name, at: node.syntax.location)
    case .unknown:
      return
    }
  }

  /// Notes a top-level `APP`'s options, or a `LAUNCH`, written above the default build's
  /// `FROM`, for `overridden-by-from` (docs/wrapp/instructions/from.md § "FROM").
  private mutating func noteRecordAboveFrom(_ node: BoundStatement) {
    guard atTopLevel && hasTree && !topFrom.reached && expansion.via.isEmpty else { return }
    if node.syntax.keyword.uppercased() == "LAUNCH" {
      topFrom.launchAbove = node.syntax.location
      return
    }
    for case .option(let option) in node.syntax.items {
      topFrom.appAbove.append((option.name, node.syntax.location))
    }
  }

  /// A use of an instruction nothing registers: one through a module that wasn't read was
  /// reported where its `USE` failed; any other is undeclared
  /// (docs/wrapp/blocks-and-scope.md § "Finding a name").
  mutating func reportUnregistered(_ name: String, at location: SourceLocation) {
    guard !name.contains("::") else { return }
    problems.append(
      Problem(
        check: "undeclared-name", message: "\(name) isn't an instruction registered here",
        location: location))
  }

  /// A node of a keyword with no instruction of its own: a block, a `USE`, a `REGISTER`,
  /// a `LAUNCH`, a `RETURN`.
  private mutating func planOther(_ keyword: Keyword, _ node: BoundStatement) async {
    switch keyword.name {
    case "STAGE", "PARAM":
      // A stage is planned where the run order needs it
      // (docs/wrapp/instructions/stage.md § "STAGE"); a PARAM is its signature's.
      return
    case "USE": await planUse(node)
    case "IF": await planIf(node)
    case "FOR": await planFor(node)
    case "LAYER-HINT": await planLayerHint(node)
    case "RETURN": await planReturn(node)
    case "STORE": planStore(node)
    case "LOCK": planLock(node)
    case "LAUNCH":
      // Every one-program LAUNCH reached is checked at its line, even one a later LAUNCH
      // replaces; the one that wins is planned at the build's end.
      noteRecordAboveFrom(node)
      if node.syntax.body == nil { _ = await planLaunch(node.syntax, when: .atItsLine) }
      recordLaunchBlock(node)
    case "SIGNAL": await planSignal(node)
    case "ON BUILD END": recordEndBlock(node)
    case _ where keyword.words[0] == "ON": await planOn(node, keyword)
    case _ where keyword.words[0] == "REGISTER": await planRegister(node, keyword)
    default:
      let form = node.syntax.body == nil ? "" : "'s block"
      problems.append(
        Problem(
          check: "not-yet-supported",
          message: "\(keyword.name)\(form) isn't planned by this version of wrappa",
          location: node.syntax.location))
    }
  }

  /// A use planned as a step: with what planning found for it
  /// (docs/formats/plan.md § "A step's run").
  mutating func recordStep(
    _ keyword: String, use: InstructionUse, node: Node, context: PlanStepContext,
    mounts: (stores: [String: PlannedStore], stages: [String: String]) = ([:], [:]),
    written: String? = nil, with: PlannedWith? = nil
  ) async {
    var step = PlannedStatement(
      keyword: keyword,
      options: use.options.map { .init(name: $0.name, value: $0.value) },
      arguments: use.arguments, at: node.location, via: expansion.via)
    step.run = recordsRuns ? recorder.reachedRun : nil
    if keyword == "ADD" {
      // docs/formats/plan.md § "A step's run" - a download no checksum pins has its
      // key worked out when built, from what it got; and which unpacker unpacks it
      // (docs/extensions/extension-points.md § "Which one is used").
      step.keyWorkedOutWhenBuilt = await context.unpinnedDownload
      step.handledBy = flow.handlings
      flow.handlings = []
      if use.options.contains(where: { $0.name == "unpack" }) {
        await planUnpacking(&step, use: use, at: node.location)
      }
    }
    // docs/extensions/extension-points.md § "Which one is used" - the registrations that
    // download what it reads.
    step.handledBy += flow.handlings
    flow.handlings = []
    step.resolvedBy = flow.resolvedBy
    flow.resolvedBy = []
    step.rewrittenBy = flow.rewrittenBy
    flow.rewrittenBy = []
    if ["RUN", "MOUNT"].contains(keyword) {
      await planFetchUnpacking(&step, mountSpecs(keyword, use), at: node.location)
    }
    step.stores = mounts.stores
    step.stageSources = mounts.stages
    // What a scheme's download needs, its step's too.
    for handling in step.handledBy {
      step.stores.merge(handling.stores) { first, _ in first }
      step.stageSources.merge(handling.stageSources) { first, _ in first }
    }
    if ["RUN", "MOUNT"].contains(keyword) { step.folder = folder.path(percentEncoded: false) }
    step.with = with
    step.programs = await context.programs
    step.searchPath = await context.searchPath
    // docs/wrapp/instructions/mount.md § "MOUNT" - it isn't a step: not counted, and what
    // the run order reaches before it is reached before the step after it, but the
    // statements before it, which are reported before it
    // (docs/formats/events.md § "The builder's events").
    if step.isStep { countStep(&step) } else { step.before = takePendingStatements() }
    step.written = written ?? writtenLine(node)
    track(&step, asName: node.asName?.literal)
    steps.append(step)
    if ["UNMOUNT", "STOP", "WAIT"].contains(keyword) { await describeUnmounted(at: node.location) }
  }
}

extension Problem {
  /// A problem the parser found.
  init(_ problem: SyntaxProblem) {
    self.init(check: problem.check, message: problem.message, location: problem.location)
  }
}
