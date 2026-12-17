import Foundation
import WrappaExtensionKit
import WrappaSyntax

// A build's statements as the plan lists them, steps and those worked out while
// planning, in the run order (docs/building/planning.md § "Its schema" - `statements`).

extension PlannedStatement {
  /// A build's statements as the plan lists them: each node after the statements reached
  /// before it, then those after the last (docs/building/planning.md § "Its schema").
  static func listed(_ nodes: [PlannedStatement], after: [PlannedPoint]) -> [PlannedStatement] {
    var list: [PlannedStatement] = []
    for node in nodes {
      list += node.before.compactMap(\.statement)
      // A signal's PARAMs where the step arms it (docs/building/planning.md § "Its schema").
      list += node.signals.flatMap(\.params)
      list.append(node)
    }
    return list + after.compactMap(\.statement)
  }

  /// A statement worked out while planning, as its point and the plan carry it: no
  /// options, arguments or body (docs/building/planning.md § "Its schema").
  package static func planned(
    keyword: String, written: String, at: SourceLocation, via: [String] = [],
    decided: String? = nil, result: JSONValue? = nil
  ) -> PlannedStatement {
    var statement = PlannedStatement(keyword: keyword, options: [], arguments: [], at: at, via: via)
    statement.written = written
    statement.when = .planned
    statement.decided = decided
    statement.result = result
    return statement
  }

  /// What an `IF` decided: which branch it took, of how many.
  package static func ifDecided(taken: Int?, branches: Int, lastIsElse: Bool) -> String {
    guard branches > 1 else { return taken == nil ? "not taken" : "taken" }
    guard let taken else { return "no branch taken" }
    if lastIsElse, taken == branches - 1 { return "ELSE taken" }
    return "branch \(taken + 1) taken"
  }

  /// A statement worked out while planning, as the plan's text writes it: as written,
  /// with where, and what it decided or came to (docs/building/planning.md).
  var plannedText: String {
    let outcome = decided ?? result.map { $0.stringValue.map { "\"\($0)\"" } ?? $0.jsonText }
    let line = written ?? keyword
    return "\(line)    # \(at.file):\(at.line)" + (outcome.map { ", \($0)" } ?? "")
  }
}

extension Plan {
  /// Each stage's steps' numbers, by the stage's place in `stages`, in the order the
  /// stage's steps run: as the builder numbers them, from the run order
  /// (docs/swift-api.md § "The builder's events" - `number`).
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
    _ nodes: [PlannedStatement], after: [PlannedPoint],
    number: (PlannedStatement) -> (number: Int?, position: Int?)
  ) -> [JSONValue] {
    PlannedStatement.listed(nodes, after: after).map { $0.statementJSON(number: number) }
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

extension PlannedStatement {
  /// The node as a build's statement: its JSON, with `written`, `when`, a step's `number`
  /// and `position`, and `decided` and `result`, null for a node; a `LAYER-HINT`'s body
  /// and a code instruction's statements the same. `number` numbers each step, called in
  /// the order the steps run.
  /// docs/building/planning.md § "Its schema"
  func statementJSON(number: (PlannedStatement) -> (number: Int?, position: Int?)) -> JSONValue {
    var json = self.json.objectValue ?? [:]
    var place: (number: Int?, position: Int?) = (nil, nil)
    if keyword == "LAYER-HINT", let body {
      json["body"] = .array(Plan.statementsJSON(body, after: [], number: number))
    } else if let codeSteps {
      json["statements"] = .array(Plan.statementsJSON(codeSteps, after: [], number: number))
    } else if isStep {
      place = number(self)
    }
    json["written"] = .string(written ?? keyword)
    json["when"] = .string(when.rawValue)
    json["number"] = place.number.map { .number(Double($0)) } ?? .null
    json["position"] = place.position.map { .number(Double($0)) } ?? .null
    json["decided"] = decided.map(JSONValue.string) ?? .null
    json["result"] = result ?? .null
    return .object(json)
  }
}

extension Plan {
  /// Every step in the order the build runs it, with its stage's place in `stages` and its
  /// place among its stage's steps: a stage's `FROM` first, and a stage a step adds from
  /// (`ADD stage://`) where that step is reached; a `LAYER-HINT`'s steps as the steps they
  /// are (docs/wrapp/states-and-signals.md § "The run order").
  public var runOrder: [(stage: Int, position: Int, step: PlannedStatement)] {
    var order: [(stage: Int, position: Int, step: PlannedStatement)] = []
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
    func list(_ statements: [PlannedStatement], indent: String) {
      for statement in statements {
        // The LAUNCH the app records is written once, last, as what the app runs.
        if let launch, statement.keyword == "LAUNCH", statement.at.file == launch.at.file,
          statement.at.line == launch.at.line
        {
          continue
        }
        // A TRIGGER or LAYER-HINT the plan keeps is written as a node, its body under it.
        if statement.when == .planned && statement.body == nil && statement.arguments.isEmpty {
          lines.append(indent + statement.plannedText)
        } else {
          lines += statement.lines(indent: indent)
        }
      }
    }
    if let topLevel {
      lines.append("TOP LEVEL")
      list(PlannedStatement.listed([], after: topLevel), indent: "  ")
    }
    for stage in stages {
      let indent = stage.name == nil ? "" : "  "
      if let name = stage.name {
        switch stage.from {
        case .stage(let parent)?: lines.append("STAGE \(name) FROM \(parent)")
        case .path(let path)?:
          lines.append("STAGE \(name) FROM \(PlannedStatement.wordText(.string(path)))")
        case nil: lines.append("STAGE \(name)")
        }
      }
      list(stage.statements, indent: indent)
    }
    if !buildEnd.isEmpty {
      lines.append("BUILD END")
      list(PlannedStatement.listed(buildEnd, after: buildEndAfter), indent: "  ")
    }
    if let launch {
      let place = "    # \(launch.at.file):\(launch.at.line)"
      switch launch.form {
      case .program(let path, let arguments):
        let words = arguments.map(PlannedStatement.taggedText).joined(separator: " ")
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
    steps: [PlannedStatement], after: [PlannedPoint]
  ) {
    var steps: [PlannedStatement] = []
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
            .planned(
              keyword: keyword, written: entry["written"]?.stringValue ?? keyword, at: at,
              via: via, decided: entry["decided"]?.stringValue,
              result: entry["result"] == .null ? nil : entry["result"])))
        continue
      }
      var node = try step(entry)
      // docs/building/planning.md § "Its schema" - a node's when, as listed.
      if entry["when"]?.stringValue == "planned" { node.when = .planned }
      node.before = pending
      pending = []
      steps.append(node)
    }
    return (steps, pending)
  }
}
