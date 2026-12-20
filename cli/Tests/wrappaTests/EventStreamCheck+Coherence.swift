import Foundation
import WrappaExtensionKit

/// The rules that tie one event to others of the stream: blocks' outcomes, chains, why a step
/// ran, layers, a step's own events, downloads and warnings.
extension EventStreamCheck {
  // MARK: - The plan's shape

  /// The run of the `STAGE` a run is in, or `nil` at the top level.
  func stageRun(of run: Int) -> Int? {
    var current: Int? = run
    while let id = current, let planned = runs[id] {
      if planned["stage"] != nil { return id }
      current = planned["in"]?.intValue
    }
    return nil
  }

  /// A stage's chain: its own name, then the stages it's built `FROM`, by their runs.
  func chain(ofStage stage: Int) -> [Int] {
    var found: [Int] = []
    var current: Int? = stage
    while let id = current, !found.contains(id) {
      found.append(id)
      let from = runs[id]?["from"]?["stage"]?.stringValue
      current = runs.first { $0.value["stage"]?.stringValue == from && from != nil }?.key
    }
    return found
  }

  /// The runs in a block's body, however deep.
  func descendants(of block: Int) -> [Int] {
    runs.keys.filter { run in
      var current = runs[run]?["in"]?.intValue
      while let id = current {
        if id == block { return true }
        current = runs[id]?["in"]?.intValue
      }
      return false
    }
  }

  // MARK: - The rules

  /// What caused a trigger is one shape: `{"trigger"}`, `{"on", "trigger"}`, `{"set"}`,
  /// `{"watcher"}` or `{"handler"}`; `set` names a `SET`, `handler` a code instruction's use.
  /// (docs/swift-api.md § "Triggers" - by)
  mutating func checkCause(_ index: Int, _ by: JSONValue) {
    let keys = Set(by.objectValue?.keys.map { $0 } ?? [])
    let shapes: [Set<String>] = [
      ["trigger"], ["on", "trigger"], ["set"], ["watcher"], ["handler"],
    ]
    if !shapes.contains(keys) { fail(index, "by is \(keys.sorted()), not one of its shapes") }
    if let set = by["set"]?.intValue, instruction(of: set) != "SET" {
      fail(index, "by.set \(set) isn't a SET")
    }
    if let handler = by["handler"]?.intValue, runs[handler]?["handler"] == nil {
      fail(index, "by.handler \(handler) isn't a code instruction's use")
    }
  }

  /// A block ends `failed` when a run in it failed, `cancelled` only in a cancelled build,
  /// `restored` when every step in it was restored, and `ran` otherwise.
  /// (docs/swift-api.md § "Runs reached and ended" - a block's outcome; § "An error" - a block
  /// that failed because a run in it did)
  mutating func checkBlockOutcomes() {
    let cancelled = events.last?["outcome"] == "cancelled"
    for (index, event) in events.enumerated() where event["kind"] == "statement-ended" {
      guard let block = event["run"]?.intValue, bodies.contains(block), !isStep(block),
        let outcome = event["outcome"]?.stringValue
      else { continue }
      let inside = descendants(of: block)
      let failed = inside.contains { outcomes[$0] == "failed" }
      let steps = inside.filter { isStep($0) && outcomes[$0] != nil }
      let expected: String
      if failed {
        expected = "failed"
      } else if outcome == "cancelled" && cancelled {
        expected = "cancelled"
      } else if !steps.isEmpty && steps.allSatisfy({ outcomes[$0] == "restored" }) {
        expected = "restored"
      } else {
        expected = "ran"
      }
      if outcome != expected { fail(index, "block \(block) ended \(outcome), not \(expected)") }
    }
  }

  /// Once a step ran in a chain, no later run in it is unchanged.
  /// (docs/swift-api.md § "Runs reached and ended" - unchanged)
  mutating func checkUnchangedChains() {
    var ranIn: Set<Int> = []
    for (index, event) in events.enumerated() {
      guard let run = event["run"]?.intValue else { continue }
      if event["kind"] == "statement-reached", event["unchanged"] == true,
        let stage = stageRun(of: run), !ranIn.isDisjoint(with: chain(ofStage: stage))
      {
        fail(index, "run \(run) is unchanged after a step of its chain ran")
      }
      if event["kind"] == "statement-ended", isStep(run), event["outcome"] != "restored",
        let stage = stageRun(of: run)
      {
        ranIn.insert(stage)
      }
    }
  }

  /// Each reason has the fields its kind has; a stage has at most one, on a step that ran,
  /// after none that ran and kept a layer; `from` is on a stage's first step that ran; none
  /// with `--cache off`. (docs/swift-api.md § "Why a step ran")
  mutating func checkReasons() {
    var kept: Set<Int> = []
    for event in events where event["kind"]?.stringValue?.hasPrefix("layer-keeping") == true {
      if let step = event["after"]?.intValue ?? event["run"]?.intValue { kept.insert(step) }
    }
    var ranInStage: [Int: [Int]] = [:]
    var reasonInStage: Set<Int> = []
    for (index, event) in events.enumerated() where event["kind"] == "statement-reached" {
      guard let run = event["run"]?.intValue, isStep(run) else { continue }
      let stage = stageRun(of: run) ?? 0
      let ranBefore = ranInStage[stage] ?? []
      if outcomes[run] != "restored" { ranInStage[stage, default: []].append(run) }
      guard let reason = event["cache-miss-reason"] else { continue }
      if cache == "off" { fail(index, "a reason with --cache off") }
      if !reasonInStage.insert(stage).inserted { fail(index, "a second reason in its stage") }
      if ranBefore.contains(where: kept.contains) {
        fail(index, "a reason after a step of its stage that ran and kept a layer")
      }
      if reason["kind"] == "from", !ranBefore.isEmpty {
        fail(index, "from on a step that isn't its stage's first that ran")
      }
      if let problem = Self.reasonProblem(reason) { fail(index, problem) }
    }
  }

  /// Why a reason's fields don't fit its kind, or `nil` when they do.
  static func reasonProblem(_ reason: JSONValue) -> String? {
    let fields = Set(reason.objectValue?.keys.map { $0 } ?? []).subtracting(["kind"])
    let allowed: [String: [Set<String>]] = [
      "changed": [["differs"]], "new": [[]], "pruned": [[]],
      "from": [["stage"], ["folder"]], "always": [["reason"]],
    ]
    guard let kind = reason["kind"]?.stringValue, let shapes = allowed[kind] else {
      return "a reason of no kind"
    }
    return shapes.contains(fields) ? nil : "a \(kind) reason with \(fields.sorted())"
  }

  /// A layer kept is on a step that ran, after its end, or, kept later as something was
  /// alive, on the run at whose end it is, `after` naming that step. A restore is on a step
  /// not yet ended, which then ends `restored`, as its restore succeeded.
  /// (docs/swift-api.md § "Runs reached and ended" - a restored step; § "The builder's events")
  mutating func checkLayers() {
    var ended: Set<Int> = []
    for (index, event) in events.enumerated() {
      guard let run = event["run"]?.intValue else { continue }
      switch event["kind"]?.stringValue {
      case "statement-ended": ended.insert(run)
      case "layer-keeping-started":
        let step = event["after"]?.intValue ?? run
        if !isStep(step) || outcomes[step] != "ran" || !ended.contains(step) {
          fail(index, "a layer kept after run \(step), which isn't a step that ran and ended")
        }
        if event["after"] != nil && (!ended.contains(run) || run == step) {
          fail(index, "a layer kept later on run \(run), which hasn't ended or is its step")
        }
      case "layer-restoring-started":
        if !isStep(run) || ended.contains(run) {
          fail(index, "a restore on run \(run), which isn't a step yet to end")
        }
      case "layer-restoring-finished" where event["outcome"] == "succeeded":
        if outcomes[run] != "restored" {
          fail(index, "run \(run)'s layer is restored, but it isn't")
        }
      default: break
      }
    }
  }

  /// A restored step's duration is 0; a run's own output is between its reached and its
  /// ended; ended's `handled-by` starts with reached's; a trigger is `replayed` when the step
  /// before it was restored, and a watcher's never is.
  /// (docs/swift-api.md § "Runs reached and ended", § "Handlers a step uses", § "Triggers")
  mutating func checkStepEvents() {
    var open: Set<Int> = []
    var handlers: [Int: [JSONValue]] = [:]
    var lastStep: String?
    for (index, event) in events.enumerated() {
      let run = event["run"]?.intValue ?? 0
      switch event["kind"]?.stringValue {
      case "statement-reached":
        open.insert(run)
        handlers[run] = event["handled-by"]?.arrayValue
      case "statement-ended":
        open.remove(run)
        if event["outcome"] == "restored", isStep(run), event["duration"]?.numberValue != 0 {
          fail(index, "restored step \(run) took time")
        }
        if let reached = handlers[run], let all = event["handled-by"]?.arrayValue,
          !all.starts(with: reached)
        {
          fail(index, "run \(run)'s handled-by doesn't start with its reached's")
        }
        if isStep(run) { lastStep = event["outcome"]?.stringValue }
      case "output" where event["process"] == nil:
        if !open.contains(run) { fail(index, "run \(run)'s own output while it isn't running") }
      case "signal-triggered":
        let watched = event["by"]?["watcher"] != nil
        let replayed = event["replayed"]?.boolValue ?? false
        if replayed != (!watched && lastStep == "restored") {
          fail(index, "replayed is \(replayed)")
        }
      default: break
      }
    }
  }

  /// A download from the download cache has no progress.
  /// (docs/swift-api.md § "The builder's events" - download-progress)
  mutating func checkDownloads() {
    var progressed: Set<Int> = []
    for (index, event) in events.enumerated() {
      let run = event["run"]?.intValue ?? 0
      switch event["kind"]?.stringValue {
      case "download-started": progressed.remove(run)
      case "download-progress": progressed.insert(run)
      case "download-finished":
        if event["from-cache"] == true, progressed.contains(run) {
          fail(index, "from the download cache, but with progress")
        }
        if event["outcome"] != "succeeded", event["size"] != nil {
          fail(index, "a size for a download that didn't succeed")
        }
      default: break
      }
    }
  }

  /// A warning's statement is in the plan, and its run, when it has one, that statement's.
  /// (docs/swift-api.md § "Runs reached and ended" - warnings)
  mutating func checkWarnings() {
    for (index, event) in events.enumerated() where event["kind"] == "warning" {
      if let statement = event["statement"]?.intValue {
        if statements[statement] == nil { fail(index, "a statement the plan doesn't hold") }
        if let run = event["run"]?.intValue, runs[run]?["statement"]?.intValue != statement {
          fail(index, "its run isn't its statement's")
        }
      } else if event["run"] != nil {
        fail(index, "a run with no statement")
      }
    }
  }
}
