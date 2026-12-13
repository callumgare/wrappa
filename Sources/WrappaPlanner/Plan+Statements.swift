import Foundation
import WrappaExtensionKit
import WrappaSyntax

// A build's statements as the plan lists them, steps and those worked out while
// planning, in the run order (docs/building/planning.md § "Its schema" - `statements`).

/// One of a build's statements as the plan lists it: a node (a step, a `MOUNT`, a
/// `TRIGGER`, a `LAYER-HINT`, a code instruction's use), or one worked out while planning
/// (docs/building/planning.md § "Its schema").
public enum PlannedEntry: Sendable {
  case node(PlannedStep)
  case statement(PlannedStatement)

  /// Nodes, each after the statements reached before it, then those after the last.
  static func list(_ nodes: [PlannedStep], after: [PlannedPoint]) -> [PlannedEntry] {
    var list: [PlannedEntry] = []
    for node in nodes {
      for case .statement(let statement) in node.before where !statement.isNode {
        list.append(.statement(statement))
      }
      list.append(.node(node))
    }
    for case .statement(let statement) in after where !statement.isNode {
      list.append(.statement(statement))
    }
    return list
  }
}

extension Plan {
  /// Each stage's steps' numbers, by the stage's place in `stages`, in the order the
  /// stage's steps run: as the builder numbers them, from the run order
  /// (docs/wrapp/states-and-signals.md § "The builder's events" - `number`).
  var stepNumbers: [Int: [Int]] {
    var numbers: [Int: [Int]] = [:]
    for (offset, run) in runOrder.enumerated() {
      numbers[run.stage, default: []].append(offset + 1)
    }
    return numbers
  }

  /// A build's statements in the run order, as the plan lists them: each node's
  /// statements reached before it, then the node, then those after the last
  /// (docs/building/planning.md § "Its schema" - `statements`). `number` gives a step its
  /// number and position, in the order the steps run.
  static func statementsJSON(
    _ nodes: [PlannedStep], after: [PlannedPoint],
    number: (PlannedStep) -> (number: Int?, position: Int?)
  ) -> [JSONValue] {
    var list: [JSONValue] = []
    func points(_ points: [PlannedPoint]) {
      for case .statement(let statement) in points where !statement.isNode {
        list.append(statement.json)
      }
    }
    for node in nodes {
      points(node.before)
      list.append(node.statementJSON(number: number))
    }
    points(after)
    return list
  }

  /// What the app keeps as `Contents/Resources/wrappa/launch.json`: the parts of the plan
  /// the launcher reads (docs/building/planning.md § "Its schema").
  public var launchJSON: JSONValue {
    [
      "format": "wrappa-plan/1",
      "launch": launch?.json ?? .null,
      "stores": .array(stores.map(\.json)),
      "app": app.json,
    ]
  }

  /// The plan as JSON text, pretty-printed with sorted keys.
  public func jsonData() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(json)
  }
}

extension PlannedStep {
  /// The node as a build's statement: its JSON, with `written`, `when`, a step's `number`
  /// and `position`, and `decided` and `result`, null for a node; a `LAYER-HINT`'s body
  /// and a code instruction's statements the same. `number` numbers each step, called in
  /// the order the steps run.
  /// docs/building/planning.md § "Its schema"
  func statementJSON(number: (PlannedStep) -> (number: Int?, position: Int?)) -> JSONValue {
    var json = self.json.objectValue ?? [:]
    let worked = keyword == "TRIGGER" || keyword == "LAYER-HINT"
    var place: (number: Int?, position: Int?) = (nil, nil)
    if keyword == "LAYER-HINT", let body {
      json["body"] = .array(Plan.statementsJSON(body, after: [], number: number))
    } else if let codeSteps {
      json["statements"] = .array(Plan.statementsJSON(codeSteps, after: [], number: number))
    } else if isStep {
      place = number(self)
    }
    json["written"] = .string(written ?? keyword)
    json["when"] = .string(worked ? "planned" : "built")
    json["number"] = place.number.map { .number(Double($0)) } ?? .null
    json["position"] = place.position.map { .number(Double($0)) } ?? .null
    json["decided"] = .null
    json["result"] = .null
    return .object(json)
  }
}

extension Plan {
  /// Every step in the order the build runs it, with its stage's place in `stages` and its
  /// place among its stage's steps: a stage's `FROM` first, and a stage a step adds from
  /// (`ADD stage://`) where that step is reached; a `LAYER-HINT`'s steps as the steps they
  /// are (docs/wrapp/states-and-signals.md § "The run order").
  public var runOrder: [(stage: Int, position: Int, step: PlannedStep)] {
    var order: [(stage: Int, position: Int, step: PlannedStep)] = []
    var done: Set<Int> = []
    func index(of name: String) -> Int? { stages.firstIndex { $0.name == name } }
    func visit(_ stage: Int) {
      guard done.insert(stage).inserted else { return }
      if case .stage(let parent)? = stages[stage].from, let parent = index(of: parent) {
        visit(parent)
      }
      // A stage a node needs is built where the builder reaches the node, a MOUNT's
      // included, though only steps are numbered.
      var position = 0
      for node in stages[stage].steps.flatMap(\.executed) {
        for needed in node.stagesNeeded {
          if let needed = index(of: needed) { visit(needed) }
        }
        guard node.isStep else { continue }
        order.append((stage, position, node))
        position += 1
      }
    }
    if let last = stages.indices.last { visit(last) }
    for stage in stages.indices { visit(stage) }
    return order
  }
}

extension Plan {
  /// The plan as text, a statement a line, each with where it was written, a block's
  /// nodes indented under it; one worked out while planning as written, with what it
  /// decided or came to (docs/building/planning.md).
  public var text: String {
    var lines: [String] = []
    func list(_ entries: [PlannedEntry], indent: String) {
      for entry in entries {
        switch entry {
        case .node(let step): lines += step.lines(indent: indent)
        case .statement(let statement): lines.append(indent + statement.text)
        }
      }
    }
    if let topLevel {
      lines.append("TOP LEVEL")
      list(PlannedEntry.list([], after: topLevel), indent: "  ")
    }
    for stage in stages {
      let indent = stage.name == nil ? "" : "  "
      if let name = stage.name {
        switch stage.from {
        case .stage(let parent)?: lines.append("STAGE \(name) FROM \(parent)")
        case .path(let path)?:
          lines.append("STAGE \(name) FROM \(PlannedStep.wordText(.string(path)))")
        case nil: lines.append("STAGE \(name)")
        }
      }
      list(stage.statements, indent: indent)
    }
    if !buildEnd.isEmpty {
      lines.append("BUILD END")
      list(PlannedEntry.list(buildEnd, after: buildEndAfter), indent: "  ")
    }
    if let launch {
      let place = "    # \(launch.at.file):\(launch.at.line)"
      switch launch.form {
      case .program(let path, let arguments):
        let words = arguments.map(PlannedStep.taggedText).joined(separator: " ")
        lines.append("LAUNCH \(path)\(words.isEmpty ? "" : " " + words)" + place)
      case .steps(let steps, _):
        lines.append("LAUNCH" + place)
        for step in steps { lines += step.lines(indent: "  ") }
        lines.append("END")
      }
    }
    lines.append(spaceText)
    return lines.joined(separator: "\n") + "\n"
  }
}

extension PlanReader {
  /// A build's statements (docs/building/planning.md § "Its schema" - `statements`): its
  /// nodes, each with the statements worked out while planning before it, as the points
  /// it reaches before it, and those after the last.
  func statements(_ value: JSONValue?, _ what: String) throws -> (
    steps: [PlannedStep], after: [PlannedPoint]
  ) {
    var steps: [PlannedStep] = []
    var pending: [PlannedPoint] = []
    for entry in try array(value, what) {
      // A TRIGGER or LAYER-HINT the plan keeps as a node has its own; one an ON's body ran
      // doesn't.
      if entry["when"]?.stringValue == "planned", let keyword = entry["keyword"]?.stringValue,
        !(keyword == "TRIGGER" && entry["arguments"]?.arrayValue?.isEmpty == false),
        !(keyword == "LAYER-HINT" && entry["body"] != .null)
      {
        let (at, via) = try location(entry["at"])
        pending.append(
          .statement(
            PlannedStatement(
              keyword: keyword, written: entry["written"]?.stringValue ?? keyword, at: at,
              via: via, decided: entry["decided"]?.stringValue,
              result: entry["result"] == .null ? nil : entry["result"])))
        continue
      }
      var node = try step(entry)
      node.before = pending
      pending = []
      steps.append(node)
    }
    return (steps, pending)
  }
}
