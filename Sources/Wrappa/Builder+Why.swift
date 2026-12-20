import Foundation
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

// Why a step ran rather than being restored, found from the record of the step after each
// key, and that record written (docs/building/layers.md § "Why a step ran").
extension Builder {
  /// Works out why a step that runs wasn't restored, once, before its `statement-reached`,
  /// which carries it as `cache-miss-reason`; and logs, in the `layers` category, what
  /// differs from the record. Nothing with the cache off, or with no earlier build of this
  /// `.wap` file and target to compare with.
  /// docs/building/layers.md § "Build layers" - every step that runs keeps its key's
  /// inputs, so a miss is explained
  func noteWhy(
    _ planned: PlannedStatement, step: BuildStep, keys position: (stage: Int, position: Int),
    built: BuiltStages
  ) {
    guard planned.isStep, let run = step.run, built.whyNoted.insert(run).inserted else { return }
    let earlier = built.earlier!
    guard let store = earlier.store, let stageKeys = built.keys.stages[position.stage] else {
      return
    }
    let inputs = stageKeys.inputs[position.position]
    let key = stageKeys.keys[position.position]
    if let session = inputs?["session"], session != .null {
      wrappa.log(
        .info, "layers",
        "\(step.label) (\(planned.at.file):\(planned.at.line)) runs on every build: it writes a "
          + "session store, which is new with each build", build: buildID)
      if earlier.comparable {
        built.missReasons[run] = ["kind": "always", "reason": "session-store"]
      }
      return
    }
    guard let before = stageKeys.key(before: position.position) else { return }
    guard let key, let inputs else {
      // A key that reads a stage not built yet, whose own key is known only once it's
      // built: that stage's step has the reason.
      let readsUnknown = planned.stagesNeeded.contains { name in
        plan.stages.firstIndex { $0.name == name }.map { built.keys.stages[$0]?.last == nil }
          ?? false
      }
      if earlier.comparable, !readsUnknown {
        built.missReasons[run] = ["kind": "always", "reason": "known-when-built"]
      }
      return
    }
    let record = store.stepRecord(earlier.build, stage: step.stage, before: before)
    if let record, record["key"]?.stringValue == key { built.ranUnchanged.insert(run) }
    guard earlier.comparable else { return }
    let found =
      if let record {
        reason(
          against: record, planned, step: step, keys: position, key: key, inputs: inputs,
          built: built)
      } else {
        reasonWithoutRecord(before: before, keys: position, built: built)
      }
    if let found { built.missReasons[run] = found }
  }

  /// Why a step ran, by the record of the step after the key before it: pruned, ran
  /// unchanged (no reason), new for a different step, or changed.
  private func reason(
    against record: JSONValue, _ planned: PlannedStatement, step: BuildStep,
    keys position: (stage: Int, position: Int), key: String, inputs: JSONValue,
    built: BuiltStages
  ) -> JSONValue? {
    let earlier = built.earlier!
    guard let run = step.run, let store = earlier.store else { return nil }
    if record["key"]?.stringValue == key {
      // docs/building/layers.md § "The record of the step after each key" - it ran though
      // unchanged: pruned when a layer is kept after it and the cache holds none.
      let kept = layersKept(after: position, key: key, built: built)
      return kept.contains { !store.has($0) } ? ["kind": "pruned"] : nil
    }
    if isDifferentStep(
      record, planned, run: run, steps: earlier.places.stepRuns[position.stage] ?? [])
    {
      return ["kind": "new"]
    }
    if let old = record["inputs"] {
      let differences = Self.differences(old, inputs, naming: inputName(of:))
      wrappa.log(
        .info, "layers",
        "\(step.label) (\(planned.at.file):\(planned.at.line)) has no layer: since it was "
          + "last built, \(differences.isEmpty ? "its key" : differences.joined(separator: "; ")) "
          + "changed", build: buildID)
    }
    return ["kind": "changed", "differs": .array(differs(record, inputs, planned, run: run))]
  }

  /// The keys of the layers kept after a step: its own, where one's kept after it; its
  /// stage's end layer, after its stage's last step, where another stage reads it or one is
  /// owed; and the build's end layer, after the last end step, or the target's last step
  /// with none (docs/building/layers.md § "Build layers").
  private func layersKept(
    after position: (stage: Int, position: Int), key: String, built: BuiltStages
  ) -> [String] {
    guard let stageKeys = built.keys.stages[position.stage] else { return [] }
    var kept: [String] = []
    let isLast = stageKeys.nodes.lastIndex(where: \.isStep) == position.position
    if position.stage < plan.stages.count {
      let layout = StageLayout(plan.stages[position.stage].steps)
      if position.position < layout.keepAfter.count, layout.keepAfter[position.position] {
        kept.append(key)
      }
      if isLast, built.readByOthers.contains(position.stage) || layout.owedAtEnd {
        kept.append(layout.aliveAtEnd ? LayerKey.stageEnd(key) : key)
      }
    }
    let endsBuild =
      position.stage == plan.stages.count
      || (position.stage == plan.stages.count - 1
        && !plan.buildEnd.flatMap(\.executed).contains(where: \.isStep))
    if isLast, endsBuild { kept.append(LayerKey.buildEnd(key)) }
    return kept
  }

  /// Why a step ran with no record after the key before it: new when an earlier build
  /// reached that key; for a stage's first step, what it's built `FROM` changed; else none,
  /// as the step that changed that key has a reason.
  private func reasonWithoutRecord(
    before: String, keys position: (stage: Int, position: Int), built: BuiltStages
  ) -> JSONValue? {
    if built.earlier.reachedKeys.contains(before) { return ["kind": "new"] }
    guard let stageKeys = built.keys.stages[position.stage],
      !stageKeys.nodes[..<position.position].contains(where: \.isStep),
      position.stage < plan.stages.count
    else { return nil }
    switch plan.stages[position.stage].from {
    case .stage(let name)?: return ["kind": "from", "stage": .string(name)]
    case .path(let path)?: return ["kind": "from", "folder": .string(path)]
    case nil: return ["kind": "new"]
    }
  }

  /// Records a step that ran under the key before it, for the next build: its key, its
  /// key's inputs, and its statement's planned text and values; and notes its key reached
  /// before when it's the record's. Nothing with the cache off.
  /// docs/building/layers.md § "The record of the step after each key"
  func recordRan(
    _ planned: PlannedStatement, step: BuildStep, keys position: (stage: Int, position: Int),
    built: BuiltStages
  ) {
    guard planned.isStep else { return }
    let earlier = built.earlier!
    earlier.ranIn.insert(position.stage)
    guard let store = earlier.store, let stageKeys = built.keys.stages[position.stage],
      let before = stageKeys.key(before: position.position),
      let key = stageKeys.keys[position.position],
      let inputs = stageKeys.inputs[position.position], let run = step.run
    else { return }
    if built.ranUnchanged.contains(run) { earlier.reachedKeys.insert(key) }
    guard inputs["session"] == nil || inputs["session"] == .null,
      let planRun = plan.run(run)
    else { return }
    let record: JSONValue = [
      "key": .string(key), "inputs": inputs, "instruction": .string(planned.keyword),
      "text": plan.plannedText(of: planRun).map(JSONValue.string) ?? .null,
      "display": plan.displayText(of: planRun).map(JSONValue.string) ?? .null,
      "values": .array(
        plan.expressions(of: planRun).map {
          ["expression": .string($0.expression), "value": $0.value]
        }
      ),
    ]
    store.recordStep(earlier.build, stage: step.stage, before: before, record)
  }

  /// Notes a step restored: its key reached, and its record marked reached without being
  /// written again (docs/building/layers.md § "The record of the step after each key" -
  /// restoring a step marks its record as reached).
  func noteRestored(_ stage: Int, position: Int, step: BuildStep, built: BuiltStages) {
    guard let earlier = built.earlier, let stageKeys = built.keys.stages[stage],
      position < stageKeys.nodes.count, stageKeys.nodes[position].isStep
    else { return }
    if let key = stageKeys.keys[position] { earlier.reachedKeys.insert(key) }
    if let store = earlier.store, let before = stageKeys.key(before: position) {
      store.touchStep(earlier.build, stage: step.stage, before: before)
    }
  }

  /// Whether the record after the key before a step is of a different step: another
  /// instruction, or the planned text of a step after it in its stage, one inserted
  /// before it (docs/building/layers.md § "A different step").
  private func isDifferentStep(
    _ record: JSONValue, _ planned: PlannedStatement, run: Int, steps: [Int]
  ) -> Bool {
    if let instruction = record["instruction"]?.stringValue, instruction != planned.keyword {
      return true
    }
    guard let text = record["text"]?.stringValue else { return false }
    return steps.contains { later in
      later > run && plan.run(later).flatMap { plan.plannedText(of: $0) } == text
    }
  }

  /// Each input of a step's key that differs from its record's, as `differs` gives it: the
  /// part, what it is, and its values before and after where there are some to read
  /// (docs/swift-api.md § "Why a step ran").
  private func differs(
    _ record: JSONValue, _ inputs: JSONValue, _ planned: PlannedStatement, run: Int
  ) -> [JSONValue] {
    let old = record["inputs"] ?? .null
    var found: [JSONValue] = []
    func add(
      _ input: String, name: String? = nil, before: JSONValue? = nil, after: JSONValue? = nil
    ) {
      var entry: [String: JSONValue] = ["input": .string(input)]
      if let name { entry["name"] = .string(name) }
      if let before { entry["before"] = before }
      if let after { entry["after"] = after }
      let value = JSONValue.object(entry)
      if !found.contains(value) { found.append(value) }
    }
    if old["node"] != inputs["node"] {
      found += textDiffers(record, run: run)
    }
    let wapFolder = Access.realPath(request.file).deletingLastPathComponent().path(
      percentEncoded: false)
    for field in ["sources", "stores", "programs"] where old[field] != inputs[field] {
      let before = old[field]?.arrayValue ?? []
      let after = inputs[field]?.arrayValue ?? []
      let changed = after.filter { !before.contains($0) } + before.filter { !after.contains($0) }
      for entry in changed {
        switch field {
        case "sources": add("source", name: sourceName(entry, folder: wapFolder))
        case "stores":
          let key = entry["key"]?.stringValue
          add("store", name: plan.stores.first { $0.key == key }?.names.first ?? key)
        default: add("program", name: entry["path"]?.stringValue)
        }
      }
    }
    for (field, input) in [
      ("path", "path"), ("alive", "alive"), ("unpacker", "unpacker"), ("revision", "revision"),
    ] where old[field] != inputs[field] {
      add(input)
    }
    // What else a key holds: the handlers that take part are programs, an unpacker's
    // candidates its unpacker, and what a call or a runner's steps read its sources.
    let known: Set<String> = [
      "parent", "node", "sources", "stores", "programs", "path", "alive", "unpacker", "revision",
      "session",
    ]
    let fields = Set((old.objectValue ?? [:]).keys).union((inputs.objectValue ?? [:]).keys)
    for field in fields.subtracting(known).sorted() where old[field] != inputs[field] {
      switch field {
      case "handled-by", "resolved-by": add("program")
      case "unpacking", "candidates": add("unpacker")
      default: add("source")
      }
    }
    if found.isEmpty { add("text") }
    return found
  }

  /// How a step's text differs from its record's: each `${…}` whose value differs, by its
  /// expression, when the text as written is the same; else the planned texts, before and
  /// after.
  private func textDiffers(_ record: JSONValue, run: Int) -> [JSONValue] {
    let planRun = plan.run(run)
    let text = planRun.flatMap { plan.plannedText(of: $0) }
    let display = planRun.flatMap { plan.displayText(of: $0) }
    let values = planRun.map { plan.expressions(of: $0) } ?? []
    let oldValues = record["values"]?.arrayValue ?? []
    var found: [JSONValue] = []
    if display != nil, record["display"]?.stringValue == display, oldValues.count == values.count {
      for (index, value) in values.enumerated() where oldValues[index]["value"] != value.value {
        found.append([
          "input": "text", "name": .string(Self.expressionName(value.expression)),
          "before": oldValues[index]["value"] ?? .null, "after": value.value,
        ])
      }
    }
    guard found.isEmpty else { return found }
    if let text, let was = record["text"]?.stringValue, was != text {
      return [["input": "text", "before": .string(was), "after": .string(text)]]
    }
    return [["input": "text"]]
  }

  /// A `${…}` named by its expression, without `${` and `}`.
  static func expressionName(_ written: String) -> String {
    guard written.hasPrefix("${"), written.hasSuffix("}") else { return written }
    return String(written.dropFirst(2).dropLast())
  }

  /// A source as `differs` names it: an input by its name, a file in the `.wap` file's
  /// folder by its path from there, a download by its URL, another stage's tree by it.
  private func sourceName(_ entry: JSONValue, folder: String) -> String? {
    if let path = entry["path"]?.stringValue {
      for (name, value) in plan.inputs.sorted(by: { $0.key < $1.key })
      where value.stringValue == path {
        return name
      }
      let base = folder.hasSuffix("/") ? folder : folder + "/"
      guard path.hasPrefix(base) else { return path }
      // The `.wap` file's folder itself, as `--allow-path .` allows it.
      let relative = String(path.dropFirst(base.count))
      return relative.isEmpty ? "." : relative
    }
    return entry["download"]?.stringValue ?? entry["stage"]?.stringValue.map { "stage://\($0)" }
  }
}
