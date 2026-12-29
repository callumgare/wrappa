import WrappaPlanner
import WrappaSyntax

/// Where a stage's layers are kept, and where something's alive
/// (docs/building/what-builds-keep.md § "Where a layer is kept" - a layer is kept after a
/// step where one is worth it).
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
  var nodes: [PlannedStatement]
  /// Whether a layer is kept after each node.
  var keepAfter: [Bool]
  /// Whether something's alive after each node: no layer is kept there, nor the links
  /// checked (docs/cli/build.md § "Signing").
  var aliveAfter: [Bool]
  /// The `LAYER-HINT`s whose last node leaves something alive, by that node: where the
  /// warning is.
  var hintNotFollowed: [Int: SourceLocation] = [:]
  /// Whether a layer that couldn't be kept is still owed at the stage's end.
  var owedAtEnd = false
  /// For a layer kept later than the step whose result it holds, as something was alive
  /// after that step: that step's node, by the node it's kept after; and, for one owed at
  /// the stage's end, `owedAtEndBy` (docs/formats/events.md § "Runs reached and ended" -
  /// `after` names the step).
  var keptFor: [Int: Int] = [:]
  var owedAtEndBy: Int?
  /// What the run order reaches after the last node it runs, before the stage's end: what
  /// a `TRIGGER` or `LAYER-HINT` last in the stage carried.
  var trailing: [PlannedPoint] = []

  /// Whether it's of the core instructions that keep no layer of their own, a
  /// `RUN --detach` included; any other `RUN` and every execute step do.
  static func keepsNone(_ node: PlannedStatement) -> Bool {
    node.isDetachedRun
      || ["ADD", "EDIT", "STOP", "WAIT", "MOUNT", "UNMOUNT"].contains(node.keyword)
  }

  init(_ steps: [PlannedStatement]) {
    var nodes: [PlannedStatement] = []
    var inHint: [Bool] = []
    var hintEnds: [SourceLocation?] = []
    // What the run order reaches before a node the builder doesn't run (a TRIGGER, a
    // LAYER-HINT, a code instruction's use): reached before the next one it does, or at
    // the stage's end (docs/formats/events.md § "The builder's events").
    var carry: [PlannedPoint] = []
    func flatten(_ list: [PlannedStatement]) -> [PlannedStatement] {
      var flat: [PlannedStatement] = []
      for step in list {
        if step.keyword == "TRIGGER" {
          // The TRIGGER itself, after what was reached before it.
          carry += step.before + [.statement(Self.reported(step))]
        } else if let codeSteps = step.codeSteps {
          // A code instruction's use runs its steps, each a node of its own
          // (docs/extensions/executable-handlers.md § "When it's built").
          carry += step.before
          flat += flatten(codeSteps)
        } else {
          var node = step
          node.before = carry + node.before
          carry = []
          flat.append(node)
        }
      }
      return flat
    }
    for step in steps {
      if step.keyword == "LAYER-HINT" {
        carry += step.before + [.statement(Self.reported(step))]
        let inner = flatten(step.body ?? [])
        for (offset, node) in inner.enumerated() {
          nodes.append(node)
          inHint.append(true)
          hintEnds.append(offset == inner.count - 1 ? step.at : nil)
        }
      } else {
        for node in flatten([step]) {
          nodes.append(node)
          inHint.append(false)
          hintEnds.append(nil)
        }
      }
    }
    trailing = carry
    self.nodes = nodes
    aliveAfter = nodes.map { !Self.alive(after: $0).isEmpty }
    keepAfter = Array(repeating: false, count: nodes.count)
    var owed = false
    var owedBy: Int?
    // The last node whose result a layer is worth keeping for: not one that keeps none.
    var lastWorth: Int?
    for (index, node) in nodes.enumerated() {
      let hintEnd = hintEnds[index]
      let insideHint = inHint[index] && hintEnd == nil
      let ownWorth = !Self.keepsNone(node)
      if ownWorth && node.isStep { lastWorth = index }
      let worth = (!inHint[index] && ownWorth) || hintEnd != nil
      guard worth || owed, !insideHint else { continue }
      if !aliveAfter[index] && node.isStep {
        keepAfter[index] = true
        if owed, !ownWorth, let owedBy, owedBy != index { keptFor[index] = owedBy }
        owed = false
        owedBy = nil
      } else {
        if !owed { owedBy = lastWorth ?? index }
        owed = true
        if let hintEnd { hintNotFollowed[index] = hintEnd }
      }
    }
    owedAtEnd = owed
    owedAtEndBy = owedBy
  }

  /// A node the builder doesn't run (a `TRIGGER`, a `LAYER-HINT`), as the statement it
  /// reports where it's reached, worked out while planning
  /// (docs/formats/events.md § "The builder's events").
  static func reported(_ node: PlannedStatement) -> PlannedStatement {
    .planned(
      keyword: node.keyword, written: node.written ?? node.keyword, at: node.at, via: node.via,
      run: node.run)
  }

  /// Whether something's alive at the stage's end, which the end stops.
  var aliveAtEnd: Bool { aliveAfter.last ?? false }

  /// What's alive after a node: what was beside it, and what it starts or ends.
  static func alive(after node: PlannedStatement) -> [AliveEntry] {
    var alive = node.alive ?? []
    let name = node.arguments.first?.stringValue
    switch node.keyword {
    case "RUN" where node.isDetachedRun:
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
