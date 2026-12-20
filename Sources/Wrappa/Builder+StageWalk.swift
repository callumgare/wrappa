import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

/// A stage as the builder walks its nodes: where it is, what's restored, and what's
/// waiting for a step to run.
struct StageWalk {
  let index: Int
  let stage: PlannedStage
  let layout: StageLayout
  let app: URL
  /// Its `STAGE`'s run; nil for the default build's top level, which has none.
  let run: Int?
  /// The layer to restore as the build reaches its first node it covers, and the last node
  /// it covers; -1 for none.
  var restoring: LayerLease?
  var restoredThrough: Int
  /// Whether its tree is made: restored, or started from what it's built `FROM`.
  var started: Bool
  /// Watchers armed in a restored stretch, armed where a step runs again.
  var deferred: [PlannedArming]
  /// The next node, and the next step's position among the steps.
  var offset = 0
  var position = 0
  /// The steps run since the link-out check last ran.
  var sinceCheck: [String] = []

  var nodes: [PlannedStatement] { layout.nodes }
  var contents: URL { app.appending(path: "Contents", directoryHint: .isDirectory) }
  var steps: Int { nodes.filter(\.isStep).count }
  /// Whether every node came from a layer.
  var restoredAll: Bool { restoredThrough >= nodes.count - 1 && !nodes.isEmpty }
}

// One stage built, from the deepest layer it has kept (docs/building/layers.md).
extension Builder {
  /// A stage's `STAGE` run, by its name in the run order; nil for the default build's top
  /// level (docs/building/planning.md § "The run order" - stage).
  func stageRun(_ stage: PlannedStage) -> Int? {
    guard let name = stage.name else { return nil }
    return plan.runs.first { run in
      run.fields["stage"] == .string(name) && !plan.buildEndRunIDs.contains(run.run)
        && run.fields["from"] != nil
        && plan.statements.indices.contains(run.statement - 1)
        && plan.statements[run.statement - 1].instruction.keyword == "STAGE"
    }?.run
  }

  /// One stage, once, and what it needs first: from the deepest layer it has kept, or
  /// `whole`, the build's end layer, for the target, restoring it all. A stage a restored
  /// layer covered, reported already, that a restore that failed needs after all is built
  /// with its events dropped (docs/swift-api.md § "Runs reached and ended" - the steps it
  /// covered then run instead).
  func buildStage(_ index: Int, run: StageRun, built: BuiltStages, whole: LayerLease? = nil)
    async throws
  {
    guard built.trees[index] == nil else { return }
    if built.covered.contains(index) {
      guard let block = stageRun(plan.stages[index]) else {
        try await walkStage(index, run: run, built: built, whole: nil)
        return
      }
      do {
        try await events.muting(block) {
          try await walkStage(index, run: run, built: built, whole: nil)
        }
      } catch var failure as WrappaError {
        // Its runs were reported restored, so its failure is the failure of the run that
        // needed it, which ends failed with it.
        failure.run = nil
        failure.statement = nil
        failure.at = nil
        throw failure
      }
      return
    }
    try await walkStage(index, run: run, built: built, whole: whole)
  }

  private func walkStage(_ index: Int, run: StageRun, built: BuiltStages, whole: LayerLease?)
    async throws
  {
    var walk = try await openStage(index, run: run, built: built, whole: whole)
    built.inProgress[walk.stage.name ?? ""] = walk.contents
    defer { built.inProgress[walk.stage.name ?? ""] = nil }
    while walk.offset < walk.nodes.count {
      try await walkNode(&walk, run: run, built: built)
    }
    try await closeStage(walk, run: run, built: built)
    built.trees[index] = walk.contents
    if whole != nil { built.wholeRestored = walk.restoredAll }
  }

  /// A stage as it starts: what it's built `FROM` built first, or, when a layer will be
  /// restored, reported as restored; then what the run order reaches before it, and its
  /// `STAGE`'s run. Its tree is made here unless a layer is to be restored, which is
  /// restored as the build reaches the first node it covers.
  private func openStage(_ index: Int, run: StageRun, built: BuiltStages, whole: LayerLease?)
    async throws -> StageWalk
  {
    let stage = plan.stages[index]
    let keys = await built.keys.stage(index)
    let layout = StageLayout(stage.steps)
    var restore: (through: Int, lease: LayerLease)?
    if let whole, !layout.nodes.isEmpty {
      restore = (layout.nodes.count - 1, whole)
    } else if let found = try restorePoint(index, keys: keys, layout: layout, built: built) {
      restore = found
    }
    // docs/building/planning.md § "The run order" - a stage it's built FROM is run before
    // it.
    if case .stage(let parent)? = stage.from,
      let parentIndex = plan.stages.firstIndex(where: { $0.name == parent })
    {
      if restore != nil {
        await replayCovered(parentIndex, run: run, built: built)
      } else {
        try await buildStage(parentIndex, run: run, built: built)
      }
    }
    let deferred = await reach(
      stage.before, bus: run.bus, built: built, replayed: restore != nil)
    let stageRun = stageRun(stage)
    cursor.reach(through: stageRun, unchanged: restore != nil)
    let folder = run.work.appending(path: "stages/\(index)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let app = folder.appending(path: run.appName, directoryHint: .isDirectory)
    var walk = StageWalk(
      index: index, stage: stage, layout: layout, app: app, run: stageRun,
      restoring: restore?.lease, restoredThrough: restore?.through ?? -1, started: false,
      deferred: deferred)
    if restore == nil { try await startTree(&walk, run: run, built: built) }
    return walk
  }

  /// A stage's tree made from what it's built `FROM`, when no layer was restored.
  private func startTree(_ walk: inout StageWalk, run: StageRun, built: BuiltStages)
    async throws
  {
    guard !walk.started else { return }
    try await startTree(
      walk.stage, app: walk.app, contents: walk.contents, run: run, built: built)
    walk.started = true
  }

  /// The run a restore of the nodes from `first` through `last` is reported on: that of
  /// the last step it covers (docs/swift-api.md § "Runs reached and ended" - the restore
  /// itself is on the run of the step whose layer is restored).
  private func restoreRun(_ walk: StageWalk, through last: Int) -> Int? {
    walk.nodes[walk.offset...last].last(where: \.isStep)?.run
      ?? walk.nodes[walk.offset...last].last?.run
  }

  /// The next node: reported restored, when a restored layer covers it, or run, with the
  /// stages it needs built first, and a layer kept after it where one is.
  private func walkNode(_ walk: inout StageWalk, run: StageRun, built: BuiltStages)
    async throws
  {
    var planned = walk.nodes[walk.offset]
    let step = BuildStep(
      planned, plan: plan, number: built.number(stage: walk.index, position: walk.position),
      stage: walk.stage.name, position: walk.position + 1, of: walk.steps)
    if walk.offset <= walk.restoredThrough {
      let restored = try await walkRestored(&walk, planned, step: step, run: run, built: built)
      if restored { return }
      // The restore failed: the node, reached already, runs, and what was reached before it
      // isn't reached again.
      planned.before = []
    }
    // docs/building/planning.md § "The run order" - a stage a step needs partway through
    // runs in the step, after the step's run is reached.
    if !planned.stagesNeeded.isEmpty {
      await reach(planned.before, bus: run.bus, built: built)
      planned.before = []
      reachStep(planned, step: step)
    }
    for needed in planned.stagesNeeded {
      guard let neededIndex = plan.stages.firstIndex(where: { $0.name == needed }) else {
        continue
      }
      try await buildStage(neededIndex, run: run, built: built)
    }
    // What a restored layer's steps armed is armed where a step runs again.
    await armDeferred(&walk, run: run)
    if planned.stagesNeeded.isEmpty {
      switch try await restoreDeeper(&walk, planned, step: step, run: run, built: built) {
      case .restored: return
      case .failed:
        // Reached already, it runs, what was reached before it not reached again, and
        // what that armed armed now.
        planned.before = []
        await armDeferred(&walk, run: run)
      case .none: break
      }
    }
    try await runNode(
      planned, step: step, in: (walk.index, walk.contents), run: run, built: built,
      keys: (walk.index, walk.offset))
    if planned.isStep {
      walk.position += 1
      built.ranAny = true
      walk.sinceCheck.append(step.label)
    }
    try await afterNode(&walk, built: built)
    walk.offset += 1
  }

  /// What a restored layer's steps armed, armed where a step runs again.
  private func armDeferred(_ walk: inout StageWalk, run: StageRun) async {
    for arming in walk.deferred { await run.bus.arm(arming, contents: walk.contents) }
    walk.deferred = []
  }

  /// A node a restored layer covers: reported restored, the layer restored as the first it
  /// covers is reached. True when it was; false when the restore failed, and the steps it
  /// covered run instead, this one first, reached already, the tree as it was.
  private func walkRestored(
    _ walk: inout StageWalk, _ planned: PlannedStatement, step: BuildStep, run: StageRun,
    built: BuiltStages
  ) async throws -> Bool {
    let lease = walk.restoring
    walk.restoring = nil
    let restoreRun = lease == nil ? nil : restoreRun(walk, through: walk.restoredThrough)
    let failed = Locked(false)
    let app = walk.app
    walk.deferred += try await restoredNode(planned, step: step, run: run, built: built) {
      guard let lease else { return true }
      if try await self.restoreLayer(lease, to: app, built: built, run: restoreRun) {
        return true
      }
      failed.set(true)
      return false
    }
    if failed.get() {
      walk.restoredThrough = walk.offset - 1
      try await startTree(&walk, run: run, built: built)
      return false
    }
    walk.started = true
    if planned.isStep {
      built.recordSlot(
        planned, key: built.keys.stages[walk.index]?.keys[walk.offset], stage: walk.stage.name)
      walk.position += 1
    }
    walk.offset += 1
    return true
  }

  /// How looking for a deeper layer went: none found, restored, or failed to restore.
  private enum Deeper { case none, restored, failed }

  /// A key worked out when built is worked out as the build reaches its node, and a
  /// deeper layer, if one's kept, restored from there, as the build reaches this node:
  /// `.restored` when one was, this node reported restored; `.failed` when its restore
  /// failed, this node reached already.
  /// docs/building/layers.md § "A script's interpreter"
  /// docs/building/layers.md § "What a source adds to a key"
  /// docs/swift-api.md § "Every run is in the plan" - a step whose key is worked out when built.
  private func restoreDeeper(
    _ walk: inout StageWalk, _ planned: PlannedStatement, step: BuildStep, run: StageRun,
    built: BuiltStages
  )
    async throws -> Deeper
  {
    guard built.keys.stages[walk.index]?.inputs[walk.offset] == nil,
      await built.keys.reach(walk.index, walk.offset, contents: walk.contents) != nil,
      planned.isStep, (planned.alive ?? []).isEmpty,
      let keys = built.keys.stages[walk.index],
      let deeper = try restorePoint(
        walk.index, keys: keys, layout: walk.layout, built: built, from: walk.offset)
    else { return .none }
    walk.restoring = deeper.lease
    walk.restoredThrough = deeper.through
    return try await walkRestored(&walk, planned, step: step, run: run, built: built)
      ? .restored : .failed
  }

  /// What follows a node that ran: the link-out check where a layer could be kept, a
  /// hint not followed, and a layer kept where one is, on the node's run.
  private func afterNode(_ walk: inout StageWalk, built: BuiltStages) async throws {
    let offset = walk.offset
    let node = walk.nodes[offset]
    // docs/cli.md § "Signing" - a link leading out of the app is checked wherever a
    // layer could be kept, inside a LAYER-HINT too.
    if !walk.layout.aliveAfter[offset] {
      try checkLinks(in: walk.app, since: walk.sinceCheck)
      walk.sinceCheck = []
    }
    if let hint = walk.layout.hintNotFollowed[offset] {
      hintNotFollowed(at: hint, run: node.run.flatMap { plan.run($0)?.parent })
    }
    if walk.layout.keepAfter[offset], request.cache == .all,
      let key = built.keys.stages[walk.index]?.keys[offset]
    {
      try await keepLayer(
        walk.app, key: key, stage: walk.stage.name, built: built, run: node.run,
        after: walk.layout.keptFor[offset].flatMap { walk.nodes[$0].run })
    }
  }

  /// A stage's end: its `after` points, what's still alive stopped, its signals checked,
  /// its layer kept when another stage reads it or one is owed, on its `STAGE`'s run, and
  /// that run ended.
  private func closeStage(_ walk: StageWalk, run: StageRun, built: BuiltStages) async throws {
    await reach(
      walk.layout.trailing + walk.stage.after, bus: run.bus, built: built,
      replayed: walk.restoredAll)
    // docs/wrapp/processes-and-mounts.md § "What ends them" - what's still alive at
    // the end of a stage is stopped or removed, newest first, before a stage built FROM it
    // starts.
    await endAlive(stage: walk.index, processes: run.session.processes, mounts: run.mounts)
    await run.bus.stageFinished(walk.stage.name)
    try await checkSignals(run.bus)
    try Task.checkCancellation()
    cursor.reachRest(of: walk.run)
    // docs/building/layers.md § "Build layers" - a layer at the end of a stage another
    // is built or copied from, or owed since something was alive.
    if !walk.restoredAll, request.cache == .all,
      built.readByOthers.contains(walk.index) || walk.layout.owedAtEnd,
      let key = built.keys.stages[walk.index]?.last
    {
      if walk.layout.aliveAtEnd { try checkLinks(in: walk.app, since: walk.sinceCheck) }
      let owing =
        walk.layout.owedAtEnd ? walk.layout.owedAtEndBy.flatMap { walk.nodes[$0].run } : nil
      try await keepLayer(
        walk.app, key: walk.layout.aliveAtEnd ? LayerKey.stageEnd(key) : key,
        stage: walk.stage.name, built: built,
        run: walk.run ?? owing ?? walk.nodes.last(where: \.isStep)?.run, after: owing)
    }
    cursor.close(walk.run)
  }

  /// A stage's tree before its first step: a clone of its `FROM` stage's, built first, a
  /// clone of a folder of the Mac's, or empty.
  func startTree(
    _ stage: PlannedStage, app: URL, contents: URL, run: StageRun, built: BuiltStages
  ) async throws {
    let manager = FileManager.default
    switch stage.from {
    case .stage(let parent)?:
      guard let parentIndex = plan.stages.firstIndex(where: { $0.name == parent }) else {
        throw WrappaError(
          code: .stepFailed, summary: "the stage \(parent) isn't in the plan, to build on")
      }
      try await buildStage(parentIndex, run: run, built: built)
      guard let tree = built.trees[parentIndex] else {
        throw WrappaError(
          code: .stepFailed, summary: "the stage \(parent) wasn't built, to build on")
      }
      try Self.checkSpecialFiles(in: tree, stage: parent)
      try manager.copyItem(at: tree.deletingLastPathComponent(), to: app)
    case .path(let path)?:
      let source = URL(fileURLWithPath: path)
      try Self.checkSpecialFiles(in: source, stage: stage.name ?? "")
      try manager.createDirectory(at: app, withIntermediateDirectories: true)
      try manager.copyItem(at: source, to: contents)
    case nil:
      try manager.createDirectory(at: contents, withIntermediateDirectories: true)
    }
  }

  /// A special file (a FIFO, a socket, a device) left in a tree fails the build where the
  /// tree is cloned, or becomes the app, naming the stage and the file: nothing can copy
  /// one, and an app can't hold one.
  static func checkSpecialFiles(in tree: URL, stage: String) throws {
    let keys: [URLResourceKey] = [.fileResourceTypeKey]
    let special: Set<URLFileResourceType> = [.namedPipe, .socket, .characterSpecial, .blockSpecial]
    guard
      let enumerator = FileManager.default.enumerator(at: tree, includingPropertiesForKeys: keys)
    else { return }
    let base = Access.realPath(tree).path(percentEncoded: false)
    for case let url as URL in enumerator {
      guard let type = try? url.resourceValues(forKeys: Set(keys)).fileResourceType,
        special.contains(type)
      else { continue }
      let path = Access.realPath(url).path(percentEncoded: false)
      let relative = String(path.hasPrefix(base) ? path.dropFirst(base.count) : Substring(path))
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      let named = stage.isEmpty ? "the build's tree" : "the stage \(stage)'s tree"
      throw WrappaError(
        code: .specialFile,
        summary: "\(named) holds \(relative), a special file (a FIFO, socket or device), which "
          + "a tree can't keep: remove it in the step that made it", path: relative)
    }
  }
}

/// What every stage of one build shares as it's built.
struct StageRun {
  let work: URL
  let appName: String
  let session: BuildSession
  let mounts: BuildMounts
  let bus: SignalBus
}
