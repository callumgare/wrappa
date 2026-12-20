import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

/// A layer a build holds, by its key, so no pruner removes it while the build uses it.
final class LayerLease: @unchecked Sendable {
  let key: String
  let lock: LayerStore.Lock

  init(key: String, lock: LayerStore.Lock) {
    self.key = key
    self.lock = lock
  }
}

/// The stages a build has built so far, and what it knows of their layers: each tree's
/// `Contents/`, by its place in the plan, its keys, and the layers it holds. Only the
/// build's own task uses it, one step at a time.
final class BuiltStages {
  var trees: [Int: URL] = [:]
  /// The trees of the stages being built, by name (empty for the default build's top
  /// level), where what they arm watches.
  var inProgress: [String: URL] = [:]
  /// The stages a restored layer covers, which aren't built, their triggers replayed.
  var covered: Set<Int> = []
  /// Whether a step has run, rather than being restored.
  var ranAny = false
  /// Whether the build's end layer was restored as the target, so the end steps are too.
  var wholeRestored = false
  let keys: KeyWorker
  let store: LayerStore
  /// The stages another is built `FROM` or copies from, which keep a layer at their end.
  let readByOthers: Set<Int>
  /// Each step's number, as planned: its place in the run order
  /// (docs/swift-api.md § "The builder's events").
  private let numbers: [Int: [Int]]
  private let stepCount: Int
  private var leases: [String: LayerLease] = [:]
  /// What every slot of this build has in common: the `.wap` file's real path, the target.
  var slotBase: [String: JSONValue] = [:]

  init(keys: KeyWorker, store: LayerStore, plan: Plan) {
    self.keys = keys
    self.store = store
    var numbers: [Int: [Int]] = [:]
    let order = plan.runOrder
    for (offset, run) in order.enumerated() {
      numbers[run.stage, default: []].append(offset + 1)
    }
    self.numbers = numbers
    stepCount = order.count
    var read: Set<Int> = []
    for stage in plan.stages {
      if case .stage(let parent)? = stage.from,
        let parentIndex = plan.stages.firstIndex(where: { $0.name == parent })
      {
        read.insert(parentIndex)
      }
      for step in stage.steps.flatMap(\.executed) {
        for needed in step.stagesNeeded {
          if let neededIndex = plan.stages.firstIndex(where: { $0.name == needed }) {
            read.insert(neededIndex)
          }
        }
      }
    }
    readByOthers = read
  }

  /// A step's number, by its stage and its place among the stage's steps.
  func number(stage: Int, position: Int) -> Int {
    guard let list = numbers[stage], position < list.count else { return 0 }
    return list[position]
  }

  /// An end step's number: on from the target's.
  func endNumber(_ position: Int) -> Int { stepCount + position + 1 }

  /// Takes hold of a layer if it's kept, so it isn't pruned while the build uses it; nil
  /// with the cache off or without one.
  func lease(_ key: String?, cache: BuildRequest.Cache) throws -> LayerLease? {
    guard cache == .all, let key, store.has(key) else { return nil }
    if let held = leases[key] { return held }
    guard let lock = try store.lock(key, exclusive: false), store.has(key) else { return nil }
    let lease = LayerLease(key: key, lock: lock)
    leases[key] = lease
    return lease
  }

  func releaseLeases() {
    for lease in leases.values { lease.lock.release() }
    leases = [:]
  }

  /// The inputs of a key, from the stage it's in.
  func inputs(for key: String) -> JSONValue? {
    for stage in keys.stages.values {
      if let index = stage.keys.firstIndex(of: key) { return stage.inputs[index] }
      if stage.last.map(LayerKey.stageEnd) == key || keys.endLayer == key {
        return ["last": stage.last.map(JSONValue.string) ?? .null]
      }
    }
    return nil
  }

  /// A step's slot: the same step of the same build, by the built `.wap` file's real path,
  /// the target, the stage, and the step's `at` with its `via`.
  func slot(_ step: PlannedStatement, stage: String?) -> JSONValue {
    var slot = slotBase
    slot["stage"] = stage.map(JSONValue.string) ?? .null
    slot["at"] = [
      "file": .string(step.at.file), "line": .number(Double(step.at.line)),
      "column": .number(Double(step.at.column)), "via": .array(step.via.map(JSONValue.string)),
    ]
    return .object(slot)
  }

  /// Records a step's key and inputs for its slot, to explain the next build's miss.
  func recordSlot(_ step: PlannedStatement, key: String?, inputs: JSONValue? = nil, stage: String?)
  {
    guard let key, let inputs = inputs ?? self.inputs(for: key) else { return }
    store.recordSlot(slot(step, stage: stage), key: key, inputs: inputs)
  }

  /// The trees built, by their stages' names, for a step adding from one.
  func byName(_ plan: Plan) -> [String: URL] {
    var found: [String: URL] = [:]
    for (index, tree) in trees { if let name = plan.stages[index].name { found[name] = tree } }
    return found
  }
}
