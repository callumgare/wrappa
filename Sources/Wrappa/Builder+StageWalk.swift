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
  /// Whether a layer was restored as the stage started.
  let restored: Bool
  /// The last node the restored layer covers; -1 for none.
  var restoredThrough: Int
  /// Watchers armed in a restored stretch, armed where a step runs again.
  var deferred: [PlannedArming]
  /// The next node, and the next step's position among the steps.
  var offset = 0
  var position = 0
  /// The steps run since the link-out check last ran.
  var sinceCheck: [String] = []

  var nodes: [PlannedStatement] { layout.nodes }
  /// Where its statements are reported: its stage, and its steps.
  var place: StatementPlace { StatementPlace(stage: stage.name, of: steps) }
  var contents: URL { app.appending(path: "Contents", directoryHint: .isDirectory) }
  var steps: Int { nodes.filter(\.isStep).count }
  /// Whether every node came from a layer.
  var restoredAll: Bool { restored && restoredThrough >= nodes.count - 1 }
}

// One stage built, from the deepest layer it has kept (docs/building/layers.md).
extension Builder {
  /// One stage, once, and what it needs first: from the deepest layer it has kept, or
  /// `whole`, the build's end layer, for the target, restoring it all.
  func buildStage(_ index: Int, run: StageRun, built: BuiltStages, whole: LayerLease? = nil)
    async throws
  {
    guard built.trees[index] == nil else { return }
    var walk = try await openStage(index, run: run, built: built, whole: whole)
    let stageName = walk.stage.name.map(JSONValue.string) ?? .null
    built.inProgress[walk.stage.name ?? ""] = walk.contents
    defer { built.inProgress[walk.stage.name ?? ""] = nil }
    emit(.stageStarted, ["stage": stageName])
    placeNow.set(walk.place)
    do {
      while walk.offset < walk.nodes.count {
        try await walkNode(&walk, run: run, built: built)
      }
      try await closeStage(walk, run: run, built: built)
      emit(
        .stageFinished, ["stage": stageName, "outcome": walk.restoredAll ? "restored" : "built"])
    } catch {
      // docs/wrapp/states-and-signals.md § "The builder's events" - a stage that
      // started has its end, failed or cancelled, however it ends.
      emit(
        .stageFinished,
        ["stage": stageName, "outcome": error is CancellationError ? "cancelled" : "failed"])
      throw error
    }
    built.trees[index] = walk.contents
  }

  /// A stage's tree as it starts: the deepest layer restored (the end layer covers every
  /// node; a stage's own, those up to it), or built from what it's `FROM`; and what the
  /// run order reached before it, its `FROM` stage's included.
  private func openStage(_ index: Int, run: StageRun, built: BuiltStages, whole: LayerLease?)
    async throws -> StageWalk
  {
    let stage = plan.stages[index]
    let keys = await built.keys.stage(index)
    let layout = StageLayout(stage.steps)
    var restore: (through: Int, lease: LayerLease)?
    if let whole {
      restore = (layout.nodes.count - 1, whole)
    } else if let found = try restorePoint(index, keys: keys, layout: layout, built: built) {
      restore = found
    }
    let deferred = await reach(
      stage.before, bus: run.bus, built: built, replayed: restore != nil,
      place: StatementPlace(stage: stage.name, of: layout.nodes.filter(\.isStep).count))
    let folder = run.work.appending(path: "stages/\(index)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let app = folder.appending(path: run.appName, directoryHint: .isDirectory)
    let walk = StageWalk(
      index: index, stage: stage, layout: layout, app: app, restored: restore != nil,
      restoredThrough: restore?.through ?? -1, deferred: deferred)
    if let restore {
      if case .stage(let parent)? = stage.from,
        let parentIndex = plan.stages.firstIndex(where: { $0.name == parent })
      {
        await replayCovered(parentIndex, run: run, built: built)
      }
      try restoreLayer(restore.lease, to: app, built: built)
    } else {
      try await startTree(stage, app: app, contents: walk.contents, run: run, built: built)
    }
    return walk
  }

  /// The next node: reported restored, when the restored layer covers it, or run, with
  /// the stages it needs built first, and a layer kept after it where one is.
  private func walkNode(_ walk: inout StageWalk, run: StageRun, built: BuiltStages)
    async throws
  {
    var planned = walk.nodes[walk.offset]
    let step = BuildStep(
      planned, number: built.number(stage: walk.index, position: walk.position),
      stage: walk.stage.name, position: walk.position + 1, of: walk.steps)
    if walk.offset <= walk.restoredThrough {
      if planned.isStep {
        walk.deferred += await restoredStep(planned, step: step, run: run, built: built)
        built.recordSlot(
          planned, key: built.keys.stages[walk.index]?.keys[walk.offset],
          stage: walk.stage.name)
        walk.position += 1
      } else {
        walk.deferred += await restoredMount(planned, step: step, run: run, built: built)
      }
      walk.offset += 1
      return
    }
    // docs/wrapp/states-and-signals.md § "The builder's events" - the statements
    // reached before a node are its stage's, reported before a stage it needs is built.
    if !planned.stagesNeeded.isEmpty {
      await reach(
        planned.before.filter { $0.statement != nil }, bus: run.bus, built: built,
        place: walk.place)
      planned.before.removeAll { $0.statement != nil }
    }
    for needed in planned.stagesNeeded {
      guard let neededIndex = plan.stages.firstIndex(where: { $0.name == needed }) else {
        continue
      }
      try await buildStage(neededIndex, run: run, built: built)
    }
    // What a restored layer's steps armed is armed where a step runs again.
    for arming in walk.deferred { await run.bus.arm(arming, contents: walk.contents) }
    walk.deferred = []
    if try await restoreDeeper(&walk, planned, built: built) { return }
    try await runNode(
      planned, step: step, in: (walk.index, walk.contents), run: run, built: built,
      keys: (walk.index, walk.offset))
    if planned.isStep {
      walk.position += 1
      built.ranAny = true
      walk.sinceCheck.append(step.label)
    }
    try afterNode(&walk, built: built)
    walk.offset += 1
  }

  /// A key worked out when built is worked out as the build reaches its node, and a
  /// deeper layer, if one's kept, restored from there: true when one was.
  /// docs/building/layers.md § "A script's interpreter"
  /// docs/building/layers.md § "What a source adds to a key"
  private func restoreDeeper(
    _ walk: inout StageWalk, _ planned: PlannedStatement, built: BuiltStages
  )
    async throws -> Bool
  {
    guard built.keys.stages[walk.index]?.inputs[walk.offset] == nil,
      await built.keys.reach(walk.index, walk.offset, contents: walk.contents) != nil,
      planned.isStep, (planned.alive ?? []).isEmpty,
      let keys = built.keys.stages[walk.index],
      let deeper = try restorePoint(
        walk.index, keys: keys, layout: walk.layout, built: built, from: walk.offset)
    else { return false }
    try AppTree.removeTree(walk.app)
    try restoreLayer(deeper.lease, to: walk.app, built: built)
    walk.restoredThrough = deeper.through
    return true
  }

  /// What follows a node that ran: the link-out check where a layer could be kept, a
  /// hint not followed, and a layer kept where one is.
  private func afterNode(_ walk: inout StageWalk, built: BuiltStages) throws {
    let offset = walk.offset
    // docs/cli.md § "Signing" - a link leading out of the app is checked wherever a
    // layer could be kept, inside a LAYER-HINT too.
    if !walk.layout.aliveAfter[offset] {
      try checkLinks(in: walk.app, since: walk.sinceCheck)
      walk.sinceCheck = []
    }
    if let hint = walk.layout.hintNotFollowed[offset] {
      hintNotFollowed(at: hint)
    }
    if walk.layout.keepAfter[offset], request.cache == .all,
      let key = built.keys.stages[walk.index]?.keys[offset]
    {
      keepLayer(walk.app, key: key, stage: walk.stage.name, built: built)
    }
  }

  /// A stage's end: its `after` points, what's still alive stopped, its signals checked,
  /// and its layer kept when another stage reads it or one is owed.
  private func closeStage(_ walk: StageWalk, run: StageRun, built: BuiltStages) async throws {
    await reach(
      walk.layout.trailing + walk.stage.after, bus: run.bus, built: built,
      replayed: walk.restoredAll, place: walk.place)
    // docs/wrapp/processes-and-mounts.md § "What ends them" - what's still alive at
    // the end of a stage is stopped or removed, newest first, before a stage built FROM it
    // starts.
    await endAlive(stage: walk.index, processes: run.session.processes, mounts: run.mounts)
    await run.bus.stageFinished(walk.stage.name)
    try await checkSignals(run.bus)
    try Task.checkCancellation()
    // docs/building/layers.md § "Build layers" - a layer at the end of a stage another
    // is built or copied from, or owed since something was alive.
    guard !walk.restoredAll, request.cache == .all,
      built.readByOthers.contains(walk.index) || walk.layout.owedAtEnd,
      let key = built.keys.stages[walk.index]?.last
    else { return }
    if walk.layout.aliveAtEnd { try checkLinks(in: walk.app, since: walk.sinceCheck) }
    keepLayer(
      walk.app, key: walk.layout.aliveAtEnd ? LayerKey.stageEnd(key) : key,
      stage: walk.stage.name, built: built)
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
      let tree = built.trees[parentIndex]!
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
