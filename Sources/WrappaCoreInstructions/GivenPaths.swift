import Foundation
import WrappaExtensionKit

/// The paths a value given for a kind holds, written in full where it's given, by the
/// planner for a value known when planned and by the launcher for one known only when a
/// launch reaches it (docs/wrappfile/types.md § "Text with a meaning" - checked, and
/// resolved, where it's given).
package enum GivenPaths {
  /// The value, each path in it in full: one of the Mac's from `folder`, one in the app
  /// normalized, one with a scheme as written; through a list's items, a map's values and
  /// a record's fields, a kind a `$ref` names included. `wrong` is told of a path in the
  /// app that isn't one, which is left as it was.
  package static func full(
    _ value: JSONValue, schema given: Schema, folder: URL, wrong: (String) -> Void
  ) -> JSONValue {
    let schema = given.dereferenced
    switch value {
    case .array(let items):
      guard let item = schema.items else { return value }
      return .array(items.map { full($0, schema: item, folder: folder, wrong: wrong) })
    case .object(var fields):
      let properties = schema.json["properties"]?.objectValue ?? [:]
      let other = schema.json["additionalProperties"].flatMap {
        $0.objectValue == nil ? nil : schema.part($0)
      }
      for (name, field) in fields {
        guard let kind = properties[name].map(schema.part) ?? other else { continue }
        fields[name] = full(field, schema: kind, folder: folder, wrong: wrong)
      }
      return .object(fields)
    default:
      return fullForm(value, meaning: schema.meaning, folder: folder, wrong: wrong)
    }
  }

  /// One path written in full by its meaning (docs/building/planning.md - "Every path
  /// comes out in full form"): one of the Mac's absolute, one in the app normalized. One
  /// with a scheme stays as written (docs/wrappfile/types.md § "Text with a meaning" - a
  /// path with a scheme stays as written where it's given).
  package static func fullForm(
    _ value: JSONValue, meaning: Schema.Meaning?, folder: URL, wrong: (String) -> Void
  ) -> JSONValue {
    guard let text = value.stringValue, !text.contains("://") else { return value }
    switch meaning {
    case .hostRelativePath:
      return .string(HostPath.full(text, folder: folder))
    case .wrappRelativePath:
      do {
        return .string(try AppPath.normalize(text))
      } catch {
        wrong("\(error)")
        return value
      }
    default:
      return value
    }
  }
}
