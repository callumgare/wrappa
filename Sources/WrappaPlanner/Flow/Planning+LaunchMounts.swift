import WrappaExtensionKit
import WrappaSyntax

// A mount in a launch: wrappa's own types place something in the signed app, so they
// fail the plan there; a registered type usable at launch is planned as its type's place
// and remove steps.
// - docs/wrapp/instructions/launch.md § "The block form"
// - docs/wrapp/stores.md § "At launch"
// - docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE"
extension Planning {
  /// wrappa's own mount types, none of which is taken in a launch.
  static let ownMountTypes: Set<String> = ["store", "bind", "fetch"]

  /// Whether a launch's `RUN` or `MOUNT` may be planned for its mounts: false, reported,
  /// when one is of wrappa's own types (`mount-type-not-at-launch`), or isn't a mount of
  /// a type written where it's planned (`wrong-kind`). One of a registered type is checked
  /// against its type as it's planned.
  mutating func launchMountsAllowed(_ node: BoundStatement, _ keyword: String) -> Bool {
    for (value, written) in writtenMounts(node, keyword, .launch) {
      let problem: (check: String, message: String)?
      if let type = written?.type {
        problem = Self.ownMountTypes.contains(type) ? Self.ownTypeAtLaunch(type, keyword) : nil
      } else {
        var type = evaluated(value)
        if keyword == "MOUNT", case .value(let known) = type { type = .value(["type": known]) }
        problem = Self.launchMountProblem(type, keyword)
      }
      guard let problem else { continue }
      problems.append(
        Problem(check: problem.check, message: problem.message, location: node.syntax.location))
      return false
    }
    return true
  }

  /// A `MOUNT` in a launch: its type's place and remove steps, kept until its `UNMOUNT`
  /// or the launch's end (docs/wrapp/instructions/mount.md § "MOUNT").
  mutating func launchMount(_ node: BoundStatement) async -> PlannedStatement? {
    guard let typed = await planTypeMounts("MOUNT", node) else { return nil }
    guard let mount = typed.first else {
      problems.append(
        Problem(
          check: "wrong-kind",
          message: "MOUNT in a launch is of a registered mount type usable at launch, "
            + "MOUNT <module>::<type>", location: node.syntax.location))
      return nil
    }
    var step = launchMountNode(node)
    step.asName = node.syntax.asName?.literal.flatMap(planName)
    step.handledBy = [mount.handling]
    return step
  }

  /// A `MOUNT` as a launch's node, without its type's steps.
  /// docs/formats/plan.md § "A launch's nodes" - its type its argument, its settings its
  /// options, as written.
  mutating func launchMountNode(_ node: BoundStatement) -> PlannedStatement {
    var step = launchNodeShell(node, "MOUNT")
    step.arguments = node.arguments.compactMap { launchValue($0.value, slot: $0.slot) }
    step.options = node.options.map { option in
      .init(name: option.name, value: option.value.flatMap { launchValue($0) })
    }
    return step
  }

  /// A mount of wrappa's own type in a launch.
  static func ownTypeAtLaunch(_ type: String, _ keyword: String) -> (
    check: String, message: String
  ) {
    (
      "mount-type-not-at-launch",
      "\(keyword) of a \(type) mount in a launch: wrappa's own mounts place "
        + "something in the app, which is signed and never written to once built; a "
        + "launch reaches a store through its folder, ${store.<name>}"
    )
  }

  /// What's wrong with a mount in a launch with no type of its own written: one known
  /// only when reached, whose type can't be checked (`wrong-kind`); or one that's no
  /// mount at all, as a build's would be (`wrong-kind`, with `MountSpec`'s message). Nil
  /// for a value not known, whose own problem, if any, is reported elsewhere.
  static func launchMountProblem(_ value: Evaluated, _ keyword: String) -> (
    check: String, message: String
  )? {
    let written: JSONValue
    switch value {
    case .unknown:
      return nil
    case .reached:
      return (
        "wrong-kind",
        "a mount in a launch is written with its type, known when the app is "
          + "built: one known only when it's reached can't be checked against its type"
      )
    case .value(let value):
      written = value
    }
    if let type = mountType(written) {
      if ownMountTypes.contains(type) { return ownTypeAtLaunch(type, keyword) }
      return nil
    }
    // No type: read as a build reads one, for its message.
    do {
      _ = try MountSpec.parse(written)
      return nil
    } catch {
      return (error.check, error.message)
    }
  }

  /// A mount's `type`, as written: a word's `type=` setting, or an object's field.
  static func mountType(_ written: JSONValue) -> String? {
    switch written {
    case .string(let word):
      for part in word.split(separator: ",") where part.hasPrefix("type=") {
        return String(part.dropFirst("type=".count))
      }
      return nil
    case .object(let fields):
      return fields["type"]?.stringValue
    default:
      return nil
    }
  }
}
