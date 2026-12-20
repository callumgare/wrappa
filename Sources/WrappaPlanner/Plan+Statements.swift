import Foundation
import WrappaExtensionKit
import WrappaSyntax

// A build's statements as the plan lists them, steps and those worked out while
// planning, in the run order (docs/building/planning.md § "The run order").

extension PlannedStatement {
  /// A statement worked out while planning, as its point and the plan carry it: no
  /// options, arguments or body (docs/building/planning.md § "Its schema").
  package static func planned(
    keyword: String, written: String, at: SourceLocation, via: [String] = [],
    decided: String? = nil, result: JSONValue? = nil, run: Int? = nil
  ) -> PlannedStatement {
    var statement = PlannedStatement(keyword: keyword, options: [], arguments: [], at: at, via: via)
    statement.run = run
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
