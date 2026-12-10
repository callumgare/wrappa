import WrappaExtensionKit
import WrappaSyntax

// A mount in a launch: wrappa's own types place something in the signed app, so they
// fail the plan there; a module's type usable at launch is planned from M5.
// - docs/wrappfile/instructions.md § "The block form"
// - docs/wrappfile/stores.md § "At launch"
extension Planning {
  /// wrappa's own mount types, none of which is taken in a launch.
  static let ownMountTypes: Set<String> = ["store", "bind", "fetch"]

  /// Whether a launch's `RUN` or `MOUNT` may be planned for its mounts: false, reported,
  /// when one is of wrappa's own types (`mount-type-not-at-launch`), isn't a mount at all
  /// (`wrong-kind`), or, for now, is of a module's type or known only when reached
  /// (`not-yet-supported`).
  mutating func launchMountsAllowed(_ node: BoundNode, _ keyword: String) -> Bool {
    var values: [BoundValue] = []
    switch keyword {
    case "RUN":
      values = node.options.filter { $0.name == "mount" }.compactMap(\.value)
    case "MOUNT":
      if let first = node.arguments.first {
        values = [first.value]
      } else if let assignment = node.syntax.assignment {
        values = [.expression(assignment)]
      }
    default:
      return true
    }
    for value in values {
      guard let problem = Self.launchMountProblem(evaluated(value), keyword) else { continue }
      problems.append(
        Problem(check: problem.check, message: problem.message, location: node.syntax.location))
      return false
    }
    return true
  }

  /// What's wrong with a mount in a launch, as written: one of wrappa's own types
  /// (`mount-type-not-at-launch`); a module's, named `<module>::<type>`, or one known
  /// only when reached (`not-yet-supported`, for now); or one that's no mount at all,
  /// as a build's would be (`wrong-kind`, with `MountSpec`'s message). Nil for a value
  /// not known, whose own problem, if any, is reported elsewhere.
  static func launchMountProblem(_ value: Evaluated, _ keyword: String) -> (
    check: String, message: String
  )? {
    let written: JSONValue
    switch value {
    case .unknown:
      return nil
    case .reached:
      return (
        "not-yet-supported",
        "a mount in a launch known only when it's reached is planned from M5, with a "
          + "module's mount types"
      )
    case .value(let value):
      written = value
    }
    if let type = mountType(written) {
      if ownMountTypes.contains(type) {
        return (
          "mount-type-not-at-launch",
          "\(keyword) of a type=\(type) mount in a launch: wrappa's own mounts place "
            + "something in the app, which is signed and never written to once built; a "
            + "launch reaches a store through its folder, ${store.<name>}"
        )
      }
      if type.contains("::") {
        return (
          "not-yet-supported",
          "a mount of a module's type (type=\(type)) in a launch is planned from M5"
        )
      }
      return (
        "wrong-kind",
        "type=\(type) isn't a mount type: a launch takes only a module's, "
          + "type=<module>::<type>"
      )
    }
    // No type: read as a build reads one, for its message.
    do {
      _ = try MountSpec.parse(written)
      return nil
    } catch {
      return ("wrong-kind", error.message)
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
