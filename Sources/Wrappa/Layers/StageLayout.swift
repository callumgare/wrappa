import WrappaPlanner
import WrappaSyntax

/// Where a stage's layers are kept, and where something's alive
/// (docs/building/layers.md § "Build layers" - today, a layer is kept after a step where
/// one is worth it).
///
/// - after a `RUN` or an execute step, but not inside a `LAYER-HINT`;
/// - at the end of a `LAYER-HINT`, whatever its steps are;
/// - never while a started process is alive or a mount in place: the next is kept at the
///   first point after where nothing is, a hint's end not followed warning at the
///   `LAYER-HINT`; and at the stage's end, where what's alive is stopped, if nothing was
///   till then.
///
/// A stage another is built or copied from keeps one at its end too, which the builder
/// knows from the plan.
struct StageLayout {
  /// The nodes it runs, steps and `MOUNT`s, in order.
  var nodes: [PlannedStep]
  /// Whether a layer is kept after each node.
  var keepAfter: [Bool]
  /// Whether something's alive after each node: no layer is kept there, nor the links
  /// checked (docs/cli.md § "Signing").
  var aliveAfter: [Bool]
  /// The `LAYER-HINT`s whose last node leaves something alive, by that node: where the
  /// warning is.
  var hintNotFollowed: [Int: SourceLocation] = [:]
  /// Whether a layer that couldn't be kept is still owed at the stage's end.
  var owedAtEnd = false

  /// The core instructions that keep no layer of their own; `RUN` and every execute
  /// step do.
  static let keepNone: Set<String> = ["ADD", "EDIT", "START", "STOP", "WAIT", "MOUNT", "UNMOUNT"]

  init(_ steps: [PlannedStep]) {
    var nodes: [PlannedStep] = []
    var inHint: [Bool] = []
    var hintEnds: [SourceLocation?] = []
    for step in steps {
      switch step.keyword {
      case "LAYER-HINT":
        let inner = (step.body ?? []).flatMap(\.executed)
        for (offset, node) in inner.enumerated() {
          nodes.append(node)
          inHint.append(true)
          hintEnds.append(offset == inner.count - 1 ? step.at : nil)
        }
      case "TRIGGER":
        continue
      default:
        // A code instruction's use runs its steps, each a node of its own
        // (docs/extensions/executable-handlers.md § "When it's built").
        for node in step.codeSteps == nil ? [step] : step.executed {
          nodes.append(node)
          inHint.append(false)
          hintEnds.append(nil)
        }
      }
    }
    self.nodes = nodes
    aliveAfter = nodes.map { !Self.alive(after: $0).isEmpty }
    keepAfter = Array(repeating: false, count: nodes.count)
    var owed = false
    for (index, node) in nodes.enumerated() {
      let hintEnd = hintEnds[index]
      let insideHint = inHint[index] && hintEnd == nil
      let worth = (!inHint[index] && !Self.keepNone.contains(node.keyword)) || hintEnd != nil
      guard worth || owed, !insideHint else { continue }
      if !aliveAfter[index] && node.isStep {
        keepAfter[index] = true
        owed = false
      } else {
        owed = true
        if let hintEnd { hintNotFollowed[index] = hintEnd }
      }
    }
    owedAtEnd = owed
  }

  /// Whether something's alive at the stage's end, which the end stops.
  var aliveAtEnd: Bool { aliveAfter.last ?? false }

  /// What's alive after a node: what was beside it, and what it starts or ends.
  static func alive(after node: PlannedStep) -> [AliveEntry] {
    var alive = node.alive ?? []
    let name = node.arguments.first?.stringValue
    switch node.keyword {
    case "START":
      alive.insert(AliveEntry(kind: .process, name: node.asName, at: node.at), at: 0)
    case "MOUNT":
      alive.insert(AliveEntry(kind: .mount, name: node.asName, at: node.at), at: 0)
    case "STOP", "WAIT":
      if let index = alive.firstIndex(where: { $0.kind == .process && $0.name == name }) {
        alive.remove(at: index)
      }
    case "UNMOUNT":
      if let index = alive.firstIndex(where: { $0.kind == .mount && $0.name == name }) {
        alive.remove(at: index)
      }
    default:
      break
    }
    return alive
  }
}
