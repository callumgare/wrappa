import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// What a stage has once it's planned: its names, and what it records, which a stage
/// built `FROM` it starts from (docs/wrapp/blocks-and-scope.md § "Inherited scope").
struct StageResult {
  var names: NameTable
  var app: AppRecord
  var launch: PlannedLaunch?
  var armings: [PlannedArming] = []
  var endBlocks: [EndBlock] = []
}

/// The built `.wap` file's top-level `FROM` as planned: what it names, the names it passed
/// on, and where the top level's own `APP` values and `LAUNCH` above it were written
/// (docs/wrapp/instructions.md § "FROM").
struct TopFrom {
  var from: PlannedStage.From?
  /// Whether one was reached, planned or skipped.
  var reached = false
  /// Whether it was skipped, with a target: what only its stage registers is skipped too.
  var skipped = false
  var passedOn: Set<String> = []
  /// What each of them stands for, by its name: what a statement that takes effect with a
  /// target may not use.
  var passedIDs: [String: DeclID] = [:]
  /// Each `APP` option above it, with where it's written; and a `LAUNCH` above it.
  var appAbove: [(option: String, at: SourceLocation)] = []
  var launchAbove: SourceLocation?
  /// Whether a body all of whose steps run with a target is being planned, written at the
  /// top level: everything in it is restricted (`Planning.fromOnly(for:)`).
  var restrictAll = false
}

/// A module's one instance in a build: the values its `USE` gave it, and what its top
/// level declared, run once (docs/modules/overview.md § "Its params").
struct ModuleInstance {
  var values: [String: Evaluated]
  var names: NameTable
  var at: SourceLocation
}

/// Where the planning is, put aside while a stage it needs is planned.
struct PlanningPlace {
  var names: NameTable
  var params: [String: Evaluated]
  var file: Int
  var steps: [PlannedStatement]
  var app: AppRecord
  var launch: PlannedLaunch?
  var hasTree: Bool
  var stage: StageKey?
  var expansion: Expansion
  var processes = AliveState()
  var armings: [PlannedArming] = []
  var endBlocks: [EndBlock] = []
}

// Planning in the run order: the top level, and each stage where the run order reaches it.
// - docs/execution-model.md § "The phases" - the run order
// - docs/wrapp/states-and-signals.md § "The run order"
// - docs/execution-model.md § "The top level and the tree"
extension Planning {
  var place: PlanningPlace {
    PlanningPlace(
      names: scope.names, params: scope.params, file: scope.file, steps: steps, app: app,
      launch: launch, hasTree: hasTree, stage: stage, expansion: expansion,
      processes: processes, armings: armings, endBlocks: endBlocks)
  }

  mutating func enter(_ place: PlanningPlace) {
    scope.names = place.names
    scope.params = place.params
    scope.file = place.file
    steps = place.steps
    app = place.app
    launch = place.launch
    hasTree = place.hasTree
    stage = place.stage
    expansion = place.expansion
    processes = place.processes
    armings = place.armings
    endBlocks = place.endBlocks
  }

  /// Whether the built `.wap` file's top level is being planned.
  var atTopLevel: Bool { stage == nil && scope.file == 0 }

  /// Plans the built `.wap` file's top level, with a tree (the default build) or without
  /// one (a target's, run first).
  mutating func planTopLevel(hasTree: Bool) async {
    self.hasTree = hasTree
    scope.params = rootParams()
    noteParams(of: program.files[0].bound.nodes)
    await planNodes(program.files[0].bound.nodes)
  }

  /// Plans nodes in order; one binding found wrong is reported once, by binding.
  mutating func planNodes(_ nodes: [BoundStatement]) async {
    for node in nodes {
      guard countNode(at: node.syntax.location) else { return }
      if node.isWellFormed {
        await planNode(node)
      } else {
        declareFailed(node)
      }
    }
  }

  /// A stage, planned once, where the run order first needs it: what it's built `FROM`
  /// first, then its body, seeing the top level as it stands where it runs
  /// (docs/wrapp/blocks-and-scope.md § "Inherited scope"). Nil for a stage that needs
  /// itself, which the scope check reports.
  mutating func planStage(_ key: StageKey) async -> StageResult? {
    if let done = stageResults[key] { return done }
    guard let info = graph.stages[key], !running.contains(key) else { return nil }
    running.insert(key)
    defer { running.remove(key) }
    let blocks = (flow.loops, flow.layerHints)
    (flow.loops, flow.layerHints) = ([], [])
    defer { (flow.loops, flow.layerHints) = blocks }
    // A stage never sees what the top level's FROM passes on, so restricts none of it.
    let restricted = (scope.fromOnly, topFrom.restrictAll)
    (scope.fromOnly, topFrom.restrictAll) = ([:], false)
    defer { (scope.fromOnly, topFrom.restrictAll) = restricted }
    let outside = place
    if atTopLevel {
      // docs/wrapp/instructions.md § "FROM" - what the top level's FROM passes on reaches
      // the top level alone: another stage starts from its own declarations.
      topNames = scope.names.filter { !topFrom.passedOn.contains($0.key) }
      topRecords = (app, launch)
    }
    // A stage of the built `.wap` file starts from its top level, and its records with a
    // target; a module's from its module's top level, whose records are its own default
    // build's (docs/execution-model.md § "A module's top level").
    var start = PlanningPlace(
      names: key.file == 0 ? topNames : instances[key.file]?.names ?? [:],
      params: key.file == 0 ? rootParams() : instances[key.file]?.values ?? [:],
      file: key.file, steps: [], app: AppRecord(), launch: nil, hasTree: true, stage: key,
      expansion: Expansion())
    if key.file == 0 && request.target != nil { (start.app, start.launch) = topRecords }
    // docs/wrapp/states-and-signals.md § "Its signals" - what the run order reached
    // before the stage starts is reported before it; but the statements reached before
    // it, which are the stage's that needs it, and stay there
    // (docs/swift-api.md § "The builder's events").
    let held = takePendingStatements()
    let before = signals.pending
    signals.pending = []
    enter(start)
    startStageSignals(key)
    let from = await planFrom(info.from)
    await planNodes(info.node.body ?? [])
    await describeRemovalsAtEnd()
    warnAliveAtEnd()
    endListeners(of: key)
    let result = StageResult(
      names: scope.names, app: app, launch: launch, armings: armings, endBlocks: endBlocks)
    var stage = PlannedStage(name: info.display, from: from, steps: steps)
    stage.before = before
    stage.after = signals.pending
    signals.pending = held
    planned.append(stage)
    enter(outside)
    stageResults[key] = result
    return result
  }

  /// What a stage is built `FROM`: another stage, planned first, whose names, records and
  /// tree it starts from; or a folder of the Mac's, cloned, passing on nothing
  /// (docs/wrapp/instructions.md § "STAGE").
  private mutating func planFrom(_ word: Word?) async -> PlannedStage.From? {
    guard let word else { return nil }
    let text: String
    if let literal = word.literal {
      text = literal
    } else {
      guard case .value(.string(let value)) = value(of: word) else { return nil }
      // docs/wrapp/instructions.md § "STAGE" - a value with a / in it is a path; a
      // value naming a stage is an error.
      guard value.contains("/") else {
        problems.append(
          Problem(
            check: "wrong-kind",
            message: "FROM \(value): a value given to FROM is a path, with a / in it, never a "
              + "stage's name, as which stage passes on what it declares can't hang on a value",
            location: word.location))
        return nil
      }
      text = value
    }
    if text.contains("/") { return fromPath(text, at: word.location) }
    guard let (target, prefix) = resolveStage(text, file: scope.file, names: scope.names) else {
      problems.append(undeclaredStage(text, at: word.location))
      return nil
    }
    let here = place
    guard let parent = await planStage(target) else { return nil }
    enter(here)
    let topLevel = atTopLevel
    for (key, entry) in NameKey.prefixed(parent.names, prefix) where scope.names[key] == nil {
      scope.names[key] = entry
      if topLevel {
        topFrom.passedOn.insert(key)
        topFrom.passedIDs[key] = entry.id
      }
    }
    if topLevel { warnOverriddenByFrom(parent) }
    // The parent's records go over the ones the stage started from: the same for a stage
    // of this file, which started from them too; for a module's, which records only its
    // own, the top level's with a target are kept beneath them
    // (docs/wrapp/instructions.md § "STAGE").
    merge(parent.app)
    launch = parent.launch ?? launch
    inheritSignals(parent)
    return .stage(graph.stages[target]!.display)
  }

  /// The top level's own `FROM`: planned where it's reached in the default build, the
  /// stage it names run there; skipped, as a step is, where there's no tree: with a target,
  /// and at a module's top level (docs/wrapp/instructions.md § "FROM").
  mutating func planTopLevelFrom(_ node: BoundStatement) async {
    guard atTopLevel && expansion.via.isEmpty else { return }
    // A second FROM, or one below a step, is planned nothing: lint reported it.
    let misplaced = problems.contains {
      ["from-twice", "from-below-step"].contains($0.check) && $0.location == node.syntax.location
    }
    guard !misplaced else { return }
    topFrom.reached = true
    guard hasTree else {
      topFrom.skipped = true
      return
    }
    topFrom.from = await planFrom(node.syntax.firstPlainWord)
  }

  /// A top-level `APP` value or `LAUNCH` above `FROM` that the stage's replaces, as records
  /// combine in the run order (docs/wrapp/instructions.md § "FROM").
  private mutating func warnOverriddenByFrom(_ parent: StageResult) {
    let given: [String: Bool] = [
      "default-id": parent.app.defaultID != nil, "name": parent.app.name != nil,
      "icon": parent.app.icon != nil, "icon-checksum": parent.app.icon != nil,
      "executable": parent.app.executable != nil, "store": parent.app.executable != nil,
    ]
    var warned: Set<String> = []
    for (option, location) in topFrom.appAbove where given[option] == true {
      guard warned.insert("\(location)").inserted else { continue }
      warnings.append(
        Problem(
          check: "overridden-by-from",
          message: "APP --\(option) above FROM: the stage FROM names gives its own, which "
            + "replaces this one, as records combine in the run order; write the APP below FROM",
          location: location))
    }
    if let location = topFrom.launchAbove, parent.launch != nil {
      warnings.append(
        Problem(
          check: "overridden-by-from",
          message: "LAUNCH above FROM: the stage FROM names has its own, which replaces this "
            + "one, as records combine in the run order; write the LAUNCH below FROM",
          location: location))
    }
  }

  /// `FROM <path>`: a folder of the Mac's, in the `.wap` file's folder when relative, read
  /// only when it's allowed (docs/isolation.md § "Paths outside the app").
  private mutating func fromPath(_ path: String, at location: SourceLocation) -> PlannedStage.From?
  {
    let full = HostPath.full(path, folder: folder)
    let url = URL(fileURLWithPath: full)
    guard access.allows(url) else {
      problems.append(
        Problem(
          check: "path-not-allowed",
          message: "FROM \(full): the folder is outside the app, and nothing allows reading it: "
            + "allow it (--allow-path), or give it as an input", location: location))
      return nil
    }
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: full, isDirectory: &isFolder), isFolder.boolValue
    else {
      problems.append(
        Problem(
          check: "file-missing", message: "FROM \(full): there's no folder there",
          location: location))
      return nil
    }
    // A link is followed: its folder is what's cloned, never the link.
    let real = Access.realPath(url).path(percentEncoded: false)
    return .path(real.count > 1 && real.hasSuffix("/") ? String(real.dropLast()) : real)
  }

  /// An `ADD`'s `stage://` source, and an `APP --icon`'s, each written as the plan writes
  /// it, its stage planned first; false when one names no stage there is.
  mutating func planStageSources(_ keyword: String, _ planned: inout PlannedUse) async -> Bool {
    if keyword == "ADD", case .string(let path)? = planned.use.arguments.first,
      StagePath.split(path) != nil
    {
      guard let written = await stageSource(path, at: planned.arguments[0]) else { return false }
      planned.use.arguments[0] = .string(written)
    }
    // docs/wrapp/instructions.md § "APP" - --icon may be another stage's
    // (stage://…), which is planned, and built, as a stage an ADD adds from is.
    if keyword == "APP",
      let index = planned.use.options.firstIndex(where: { $0.name == "icon" }),
      case .string(let path)? = planned.use.options[index].value, StagePath.split(path) != nil
    {
      guard let written = await stageSource(path, at: planned.options[index]) else {
        return false
      }
      planned.use.options[index].value = .string(written)
    }
    return true
  }

  /// The stage an `ADD stage://<stage>/…` source names, planned first, as the step adding
  /// from it waits for it (docs/wrapp/paths.md § "`stage://`"); the source as the plan
  /// writes it: the stage as its `STAGE` declares it, the path in full.
  mutating func stageSource(_ source: String, at location: SourceLocation) async -> String? {
    guard let (name, path) = StagePath.split(source) else { return source }
    // docs/wrapp/instructions.md § "PARAM" - the closest PARAM of a name is the one
    // read: a stage param hides a stage of its name.
    let param = scope.handles[name].flatMap { $0.kind == .stage ? $0.entry?.stage : nil }
    guard
      let key = param ?? resolveStage(name, file: scope.file, names: scope.names)?.0
    else {
      problems.append(undeclaredStage(name, at: location))
      return nil
    }
    let normalized: String
    do {
      normalized = try AppPath.normalize(path)
    } catch {
      problems.append(Problem(check: "wrong-kind", message: "\(error)", location: location))
      return nil
    }
    guard await planStage(key) != nil else { return nil }
    return "stage://\(graph.stages[key]!.display)/\(normalized)"
  }

  /// The built `.wap` file's own `PARAM`s, built rather than imported: each its default
  /// (docs/modules/overview.md § "Its params").
  mutating func rootParams() -> [String: Evaluated] {
    if let known = rootParamValues { return known }
    var values: [String: Evaluated] = [:]
    for node in program.files[0].tree.nodes.prefix(while: { $0.keyword.uppercased() == "PARAM" }) {
      let param = ParamLine(node)
      guard let name = param.name else { continue }
      let (schema, defaultValue) = kind(of: node, "PARAM", value: nil)
      if let defaultValue {
        values[name] = defaultValue
      } else if schema?.type == "boolean" {
        values[name] = .value(false)
      } else {
        problems.append(
          Problem(
            check: "missing-option",
            message: "PARAM \(name) has no default: a file built rather than imported gives "
              + "each PARAM its default", location: node.location))
        values[name] = .unknown
      }
    }
    rootParamValues = values
    return values
  }
}

extension Planning {
  /// The stage `--target` names, or nil for the default build; a name that's no stage, or
  /// a default build with no top-level steps, is a problem.
  mutating func resolvedTarget() -> StageKey? {
    var target: StageKey?
    if let name = request.target {
      target = graph.target(name)
      if target == nil {
        problems.append(
          Problem(
            check: "unknown-target",
            message: "--target \(name) names no stage: "
              + (graph.order.isEmpty
                ? "the .wap file has none"
                : "there are "
                  + graph.order.map { graph.stages[$0]!.display }.joined(separator: ", ")),
            location: nil))
      }
    } else if !Self.buildsSomething(program.files[0].bound.nodes) {
      // docs/wrapp/blocks-and-scope.md § "The top level" - a file whose top level has no
      // step can't be built without a --target, unless it has no stage and a LAUNCH.
      problems.append(
        Problem(
          check: "nothing-to-build",
          message: "the top level has no steps to build: give a --target, one of its stages, "
            + "or build on one with FROM",
          location: nil))
    }
    return target
  }
}
