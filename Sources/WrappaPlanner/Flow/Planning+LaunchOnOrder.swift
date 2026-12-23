import WrappaExtensionKit
import WrappaSyntax

// A launch's `ON`s for one trigger, which run in the order they're written.
extension Planning {
  /// An `ON` in a launch, with the branch it's in of each `IF` around it.
  private struct PlacedOn {
    var on: PlannedStatement
    var branches: [SourceLocation: Int]
  }

  /// Warns of an `ON` that reads a state which one below it, listening to the same signal
  /// or state, sets: it reads the value from before that trigger.
  ///
  /// docs/wrapp/instructions/on.md § "ON"
  mutating func warnOnsReadingStatesSetBelow(in steps: [PlannedStatement]) {
    let placed = Self.ons(in: steps, branches: [:])
    for (index, upper) in placed.enumerated() {
      guard let heard = Self.namedListen(upper.on) else { continue }
      let read = Self.statesRead(by: upper.on).subtracting(Self.statesSet(in: upper.on.body ?? []))
      for lower in placed.dropFirst(index + 1)
      where Self.namedListen(lower.on) == heard && Self.canBothRun(upper, lower) {
        for name in read.intersection(Self.statesSet(in: lower.on.body ?? [])).sorted() {
          warnings.append(
            Problem(
              check: "on-reads-state-set-below",
              message: "this ON reads state.\(name) before the ON on line \(lower.on.at.line), "
                + "which listens to the same trigger, sets it: ONs run in the order they're "
                + "written, so write that one first", location: upper.on.at))
        }
      }
    }
  }

  private static func ons(in steps: [PlannedStatement], branches: [SourceLocation: Int])
    -> [PlacedOn]
  {
    steps.flatMap { step -> [PlacedOn] in
      if step.keyword == "ON" { return [PlacedOn(on: step, branches: branches)] }
      var found = ons(in: (step.body ?? []) + (step.codeSteps ?? []), branches: branches)
      for (index, branch) in (step.branches ?? []).enumerated() {
        var inside = branches
        if step.keyword == "IF" { inside[step.at] = index }
        found += ons(in: branch.body, branches: inside)
      }
      return found
    }
  }

  /// Whether two `ON`s aren't in two branches of one `IF`, of which only one runs.
  private static func canBothRun(_ one: PlacedOn, _ other: PlacedOn) -> Bool {
    one.branches.allSatisfy { at, branch in (other.branches[at] ?? branch) == branch }
  }

  /// The signal or state an `ON` listens to by name; nil for a watcher written in place,
  /// which is a signal of its own.
  private static func namedListen(_ on: PlannedStatement) -> JSONValue? {
    guard let listens = on.launchFields["listens"]?.objectValue,
      listens["signal"] != nil || listens["state"] != nil
    else { return nil }
    return .object(listens)
  }

  /// The states an `ON`'s `--when` and body read, by the names a launch has them by.
  private static func statesRead(by on: PlannedStatement) -> Set<String> {
    let read = on.options.compactMap(\.value) + (on.body ?? []).map(\.json)
    return Set(read.flatMap(readInTags).compactMap(stateName))
  }

  /// The names every tagged expression in a node's JSON reads.
  private static func readInTags(_ json: JSONValue) -> [String] {
    if let items = json.arrayValue { return items.flatMap(readInTags) }
    guard let object = json.objectValue else { return [] }
    if let expression = object["expression"] { return reads(in: expression) }
    return object.values.flatMap(readInTags)
  }

  private static func statesSet(in steps: [PlannedStatement]) -> Set<String> {
    Set(
      steps.flatMap { step -> [String] in
        if step.keyword == "SET" {
          return step.arguments.compactMap { $0.objectValue?["value"]?.stringValue }
        }
        let inside =
          (step.body ?? []) + (step.codeSteps ?? []) + (step.branches ?? []).flatMap(\.body)
        return Array(statesSet(in: inside))
      })
  }
}
