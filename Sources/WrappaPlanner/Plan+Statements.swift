import Foundation
import WrappaExtensionKit
import WrappaSyntax

// A build's statements as the plan lists them, steps and those worked out while
// planning, in the run order (docs/formats/plan.md § "The run order").

extension PlannedStatement {
  /// A statement worked out while planning, as its point and the plan carry it: no
  /// options, arguments or body (docs/formats/plan.md § "Its schema").
  package static func planned(
    keyword: String, written: String, at: SourceLocation, via: [String] = [],
    result: JSONValue? = nil, run: Int? = nil
  ) -> PlannedStatement {
    var statement = PlannedStatement(keyword: keyword, options: [], arguments: [], at: at, via: via)
    statement.run = run
    statement.written = written
    statement.when = .planned
    statement.result = result
    return statement
  }
}

extension Plan {
  /// What the app keeps as `Contents/Resources/wrappa/launch.json`: the parts of the plan
  /// the launcher reads (docs/formats/plan.md § "Its schema").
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
  /// are (docs/execution-model.md § "The run order").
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

  /// Every step the build runs: those in the run order, then the target's `ON BUILD END`
  /// steps, each with the name of the stage it's of (docs/building/planning.md
  /// § "The space it needs").
  package var stepsToRun: [(stage: String?, step: PlannedStatement)] {
    runOrder.map { (stages[$0.stage].name, $0.step) }
      + endSteps.map { ($0.end?.stage, $0) }
  }

  /// The steps the target's `ON BUILD END`s run, in order.
  package var endSteps: [PlannedStatement] {
    buildEnd.flatMap(\.executed).filter(\.isStep)
  }
}
