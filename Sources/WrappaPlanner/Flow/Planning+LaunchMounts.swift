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
  /// when one is of wrappa's own types (`mount-type-not-at-launch`), or, for now, of a
  /// module's (`not-yet-supported`).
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
      guard case .value(let written) = evaluated(value), let type = Self.mountType(written)
      else { continue }
      if Self.ownMountTypes.contains(type) {
        problems.append(
          Problem(
            check: "mount-type-not-at-launch",
            message: "\(keyword) of a type=\(type) mount in a launch: wrappa's own mounts place "
              + "something in the app, which is signed and never written to once built; a "
              + "launch reaches a store through its folder, ${store.<name>}",
            location: node.syntax.location))
        return false
      }
      problems.append(
        Problem(
          check: "not-yet-supported",
          message: "a mount of a module's type (type=\(type)) in a launch is planned from M5",
          location: node.syntax.location))
      return false
    }
    return true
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
