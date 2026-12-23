import Foundation
import WrappaExtensionKit
import WrappaPlanner

/// Where each run of a statement worked out while planning sits: the stage whose chain it's
/// in, the step its run key starts from, and the runs whose planned forms its key holds
/// (docs/internals/building.md § "A run key").
struct RunPlaces {
  struct Place {
    /// The stage it's in, by its place in the plan (`plan.stages.count` for the build's
    /// end); nil for a target's top level, which is in no stage.
    var stage: Int?
    /// How many of its stage's nodes come before it: its base is the key before the next.
    var nodesBefore: Int
    /// Its stage, then the stages it's built `FROM`: the steps that must be restored.
    var chain: [Int]
    /// The runs whose planned forms are in its key, in order, its own last.
    var forms: [Int]
  }

  /// Each run that isn't a node (a step or `MOUNT`) by its id.
  let places: [Int: Place]
  /// The runs of the nodes, which a layer restores.
  let nodeRuns: Set<Int>
  /// The runs of each stage's steps, in order, by its place in the plan (the build's end
  /// at `plan.stages.count`): nodes, less `MOUNT`s.
  let stepRuns: [Int: [Int]]

  init(plan: Plan) {
    let endIndex = plan.stages.count
    var nodeRunsOf: [Int: [Int]] = [:]
    var stepRunsOf: [Int: [Int]] = [:]
    func note(_ nodes: [PlannedStatement], at index: Int) {
      nodeRunsOf[index] = nodes.compactMap(\.run)
      stepRunsOf[index] = nodes.filter(\.isStep).compactMap(\.run)
    }
    for (index, stage) in plan.stages.enumerated() {
      note(stage.steps.flatMap(\.executed), at: index)
    }
    note(plan.buildEnd.flatMap(\.executed), at: endIndex)
    let nodeRuns = Set(nodeRunsOf.values.flatMap { $0 })
    let steps = Set(stepRunsOf.values.flatMap { $0 })
    self.nodeRuns = nodeRuns
    stepRuns = stepRunsOf
    var stageRuns: [Int: Int] = [:]
    var parent: [Int: Int] = [:]
    for run in plan.runs {
      if let up = run.parent { parent[run.run] = up }
      if let name = run.stage, !plan.buildEndRunIDs.contains(run.run),
        let index = plan.stages.firstIndex(where: { $0.name == name })
      {
        stageRuns[run.run] = index
      }
    }
    let topStage = plan.target == nil ? plan.stages.firstIndex { $0.name == nil } : nil
    func stageOf(_ run: Int) -> Int? {
      if plan.buildEndRunIDs.contains(run) { return endIndex }
      var current: Int? = run
      while let id = current {
        if let index = stageRuns[id] { return index }
        current = parent[id]
      }
      return topStage
    }
    func chain(_ index: Int?) -> [Int] {
      guard var index else { return [] }
      var found: [Int] = []
      if index == endIndex {
        found.append(endIndex)
        guard let target = plan.stages.indices.last else { return found }
        index = target
      }
      var seen: Set<Int> = []
      while seen.insert(index).inserted {
        found.append(index)
        guard case .stage(let name)? = plan.stages[index].from,
          let up = plan.stages.firstIndex(where: { $0.name == name })
        else { break }
        index = up
      }
      return found
    }
    let stages = plan.runs.map { stageOf($0.run) }
    var places: [Int: Place] = [:]
    for (offset, run) in plan.runs.enumerated() where !nodeRuns.contains(run.run) {
      let stage = stages[offset]
      let links = chain(stage)
      let inChain = Set(links)
      var forms: [Int] = []
      var back = offset
      while back >= 0 {
        let other = plan.runs[back]
        let otherStage = stages[back]
        let ours = otherStage.map { inChain.contains($0) } ?? true
        // Back to the last step, as its base is that step's key: past a `MOUNT`, which
        // isn't worked out while planning, so has no planned form in it.
        if ours {
          if steps.contains(other.run) { break }
          if !nodeRuns.contains(other.run) { forms.append(other.run) }
        }
        back -= 1
      }
      let before = stage.map { index in (nodeRunsOf[index] ?? []).filter { $0 < run.run }.count }
      places[run.run] = Place(
        stage: stage, nodesBefore: before ?? 0, chain: links, forms: forms.reversed())
    }
    self.places = places
  }
}

/// What a build knows of earlier builds of the same `.wap` file and target, and what it
/// records for later ones: whether each statement is unchanged
/// (docs/building/what-builds-keep.md § "Statements unchanged since an earlier build"), and why each
/// step ran (§ "Why a step ran"). Nothing with the cache off. Only the build's own task
/// uses it.
final class EarlierBuilds {
  let plan: Plan
  let keys: KeyWorker
  /// The layer store, nil with the cache off, which neither reads nor writes a record.
  let store: LayerStore?
  /// The built `.wap` file's real path and the target.
  let build: JSONValue
  let places: RunPlaces
  /// Whether an earlier build of this file and target recorded a step, to compare with.
  let comparable: Bool
  /// The run keys earlier builds reached, as the record held them as this build started:
  /// a build at the same time records its own as it ends, so neither counts the other's.
  let seenRuns: Set<String>
  /// The stages in which a step has run, rather than being restored.
  var ranIn: Set<Int> = []
  /// Keys an earlier build reached: an empty tree's, a step's restored, a step's that ran
  /// with its record's key, a folder's whose `STAGE` was unchanged.
  var reachedKeys: Set<String> = [LayerKey.emptyTree]
  /// The run keys this build reached, recorded as it ends.
  private var reachedRuns: Set<String> = []
  private var forms: [Int: JSONValue] = [:]
  private let runsByID: [Int: PlanRun]

  /// What's recorded of earlier builds, read off the pool: whether one of this file and
  /// target recorded a step, and the run keys they reached.
  static func read(_ store: LayerStore?, build: JSONValue) async -> (Bool, Set<String>) {
    guard let store else { return (false, []) }
    return (try? await offThePool { (store.hasStepRecords(build), store.reachedRuns()) })
      ?? (false, [])
  }

  init(
    plan: Plan, keys: KeyWorker, store: LayerStore?, build: JSONValue,
    read: (comparable: Bool, seen: Set<String>)
  ) {
    self.plan = plan
    self.keys = keys
    self.store = store
    self.build = build
    places = RunPlaces(plan: plan)
    comparable = read.comparable
    seenRuns = read.seen
    runsByID = Dictionary(plan.runs.map { ($0.run, $0) }, uniquingKeysWith: { first, _ in first })
  }

  /// Records the run keys this build reached, each as reached now, off the pool.
  func recordReached() async {
    guard let store, !reachedRuns.isEmpty else { return }
    let keys = reachedRuns
    reachedRuns = []
    _ = try? await offThePool { for key in keys { store.noteRun(key) } }
  }

  /// A run's planned form: its text as the plan shows it, its run's values, the branch an
  /// `IF` took, a `FOR`'s rounds, its result (docs/internals/building.md § "A run key").
  private func form(_ id: Int) -> JSONValue {
    if let known = forms[id] { return known }
    guard let run = runsByID[id] else { return .null }
    let form: JSONValue = [
      "text": plan.plannedText(of: run).map(JSONValue.string) ?? .null,
      "fields": .object(run.fields), "round": run.round.map { .number(Double($0)) } ?? .null,
    ]
    forms[id] = form
    return form
  }

  /// A run's run key; nil for a node, or where the key it starts from isn't known.
  func runKey(_ id: Int) -> String? {
    guard let place = places.places[id] else { return nil }
    let base: String?
    if let stage = place.stage {
      base = keys.stages[stage]?.key(before: place.nodesBefore)
    } else {
      base = LayerKey.emptyTree
    }
    guard let base else { return nil }
    return LayerKey.of([
      "build": build, "base": .string(base), "forms": .array(place.forms.map(form)),
    ])
  }

  /// Whether a run that isn't a node is unchanged: its run key an earlier build's, and no
  /// step before it in its chain run; its run key noted, to record as reached.
  /// docs/internals/building.md § "The record of run keys" - a statement is unchanged when its
  /// run key is in the record and every step before it in its chain was restored
  func unchanged(_ id: Int) -> Bool {
    guard store != nil, let place = places.places[id], let key = runKey(id) else { return false }
    reachedRuns.insert(key)
    let unchanged = seenRuns.contains(key) && !place.chain.contains { ranIn.contains($0) }
    // A stage built FROM a folder unchanged since: its fingerprint reached before.
    if unchanged, let stage = place.stage, stage < plan.stages.count,
      runsByID[id]?.stage != nil, case .path? = plan.stages[stage].from,
      let base = keys.stages[stage]?.base
    {
      reachedKeys.insert(base)
    }
    return unchanged
  }
}
