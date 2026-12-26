import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

// A statement's `WITH` in a launch, planned as nodes the launcher runs:
// - docs/wrapp/syntax.md § "`WITH`: what's attached to a statement"
// - docs/formats/plan.md § "A launch's nodes" - `with`
extension Planning {
  /// A `WITH`'s nodes: its `ON`s, and its `MOUNT`s as written; nil with none.
  mutating func launchWith(_ node: BoundStatement) async -> [PlannedStatement]? {
    let body = Self.withBody(of: node)
    guard !body.isEmpty else { return nil }
    var nodes: [PlannedStatement] = []
    for statement in body {
      guard case .keyword(let keyword) = statement.meaning else { continue }
      var made: PlannedStatement?
      if keyword.name == "MOUNT" {
        made = launchMountNode(statement)
      } else {
        made = await launchOn(
          statement, keyword, WatcherScope(isInWith: true, events: events(of: node)))
      }
      made?.when = .launch
      made?.written = writtenLine(statement)
      if let made { nodes.append(made) }
    }
    reportQuietAlone(nodes)
    return nodes
  }

  /// A `QUIET` naming no signals needs another event in its `WITH` to listen to.
  private mutating func reportQuietAlone(_ nodes: [PlannedStatement]) {
    let ons = nodes.filter { $0.keyword == "ON" }
    let quiet = ons.filter { on in
      let watcher = on.launchFields["listens"]?["watcher"]
      return watcher?["watchable"] == "QUIET" && watcher?["signals"] == .null
    }
    guard quiet.count == ons.count else { return }
    for on in quiet { problems.append(quietAlone(at: on.at)) }
  }

  /// `FAIL` in a launch: its reason tagged, worked out when it's reached.
  mutating func launchFail(_ node: BoundStatement) -> PlannedStatement? {
    var step = launchNodeShell(node, "FAIL")
    if let reason = node.arguments.first {
      guard let value = tagged(slotted(evaluated(reason.value), .text)) else { return nil }
      step.arguments = [value]
    }
    return step
  }

  /// Each `MOUNT` of a `RUN`'s `WITH` in a launch, as a command runner is given it, and
  /// its registered type's handling; nil when one fails, which is reported.
  mutating func launchWithMounts(_ node: BoundStatement) async -> [(
    sent: RunnerOption, typed: PlannedHandling?
  )]? {
    var mounts: [(sent: RunnerOption, typed: PlannedHandling?)] = []
    for mount in Self.withMounts(of: node) {
      guard launchMountsAllowed(mount, "MOUNT"),
        let typed = await planTypeMounts("MOUNT", mount, of: node.syntax.keyword.uppercased())
      else { return nil }
      var fields: [String: JSONValue] = [:]
      if let type = mount.arguments.first { fields["type"] = sent(type.value) }
      for option in mount.options {
        fields[option.name] = option.value.map { sent($0) } ?? true
      }
      let option = RunnerOption(
        name: "mount", sent: .object(fields), value: .value(.object(fields)),
        location: mount.syntax.location, wrappas: true)
      mounts.append((option, typed.first?.handling))
    }
    return mounts
  }

  /// A value as a handler is sent it: `{"unknown": …}` for one only the launch knows.
  private mutating func sent(_ value: BoundValue) -> JSONValue {
    if case .value(let known) = evaluated(value) { return known }
    return ["unknown": .string(Self.sourceText(value))]
  }
}
