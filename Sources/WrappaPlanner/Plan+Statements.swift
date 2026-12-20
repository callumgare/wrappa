import Foundation
import WrappaExtensionKit
import WrappaSyntax

// A build's statements as the plan lists them, steps and those worked out while
// planning, in the run order (docs/building/planning.md § "The run order").

extension PlannedStatement {
  /// A build's statements as the plan lists them: each node after the statements reached
  /// before it, then those after the last (docs/building/planning.md § "The run order").
  static func listed(_ nodes: [PlannedStatement], after: [PlannedPoint]) -> [PlannedStatement] {
    var list: [PlannedStatement] = []
    for node in nodes {
      list += node.before.compactMap(\.statement)
      // A signal's PARAMs where the step arms it (docs/building/planning.md § "The run order").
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

extension PlanReader {
  /// A build's statements in a launch's node form (docs/building/planning.md § "A launch's nodes"): its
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
      // A node's when, as listed.
      if entry["when"]?.stringValue == "planned" { node.when = .planned }
      node.before = pending
      pending = []
      steps.append(node)
    }
    return (steps, pending)
  }
}
