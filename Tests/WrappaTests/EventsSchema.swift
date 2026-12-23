import Foundation
import WrappaExtensionKit
import WrappaTestSupport

/// The builder's events' JSON Schema, `docs/building/wrappa-events-1.schema.json`, checked
/// with `WrappaExtensionKit`'s `Schema`: each of its `$defs` keeps to the subset of JSON
/// Schema wrappa's kinds take (docs/wrapp/types.md § "The JSON form"), and its top level is
/// a `oneOf` naming each event's, which is checked against the one its `kind` names.
/// The published schema is open, as a later wrappa may add fields; `load(strict: true)`
/// closes each object it describes (but a plan's, which docs/formats/plan.md
/// describes), so a test finds a field the spec doesn't have. The CLI's tests keep a copy
/// of their own (`cli/Tests/wrappaTests/EventsSchema.swift`), as the CLI's package can't
/// reach this one; it isn't in `WrappaTestSupport`, which would then depend on
/// `WrappaExtensionKit`, changing `Package.swift` and so the launcher's revision.
/// (See docs/formats/events.md § "The builder's events".)
struct EventsSchema: Sendable {
  /// The `$defs`, by name.
  let defs: [String: WrappaExtensionKit.JSONValue]
  /// The event kinds, in the order the top level's `oneOf` names them.
  let kinds: [String]

  /// The schema's file.
  static var file: URL {
    Repo.docs.appending(path: "building/wrappa-events-1.schema.json")
  }

  struct Malformed: Error, CustomStringConvertible {
    let description: String
  }

  /// The schema, read from its file; strict, every object it describes but a plan closed.
  static func load(strict: Bool = true) throws -> EventsSchema {
    let document = try WrappaExtensionKit.JSONValue(
      json: String(contentsOf: file, encoding: .utf8))
    guard var defs = document["$defs"]?.objectValue, let oneOf = document["oneOf"]?.arrayValue
    else { throw Malformed(description: "the schema has no $defs or no oneOf") }
    if strict { defs = defs.mapValues(closed) }
    let kinds = try oneOf.map { branch in
      guard let ref = branch["$ref"]?.stringValue, ref.hasPrefix("#/$defs/"),
        defs[String(ref.dropFirst("#/$defs/".count))] != nil
      else { throw Malformed(description: "oneOf's \(branch) isn't a $ref to one of $defs") }
      return String(ref.dropFirst("#/$defs/".count))
    }
    return EventsSchema(defs: defs, kinds: kinds)
  }

  /// A schema with every object it describes closed to the properties it lists, but a plan.
  static func closed(_ schema: WrappaExtensionKit.JSONValue) -> WrappaExtensionKit.JSONValue {
    guard var object = schema.objectValue else { return schema }
    if var properties = object["properties"]?.objectValue {
      for (name, property) in properties where name != "plan" {
        properties[name] = closed(property)
      }
      object["properties"] = .object(properties)
      object["additionalProperties"] = false
    }
    if let items = object["items"] { object["items"] = closed(items) }
    return .object(object)
  }

  /// One of the `$defs`, as a schema of its own whose `$ref`s reach the rest.
  func schema(named name: String) -> Schema {
    Schema(json: ["$ref": .string("#/$defs/\(name)"), "$defs": .object(defs)])
  }

  /// Why an event doesn't fit, or `nil` when it does.
  func problem(with event: WrappaExtensionKit.JSONValue) -> String? {
    guard let kind = event["kind"]?.stringValue else { return "an event with no kind: \(event)" }
    guard kinds.contains(kind) else { return "\(kind) isn't a kind of wrappa-events/1" }
    return schema(named: kind).problem(with: event).map { "\(kind): \($0)" }
  }

  /// Why an event, as JSON text, doesn't fit, or `nil` when it does.
  func problem(withJSON text: String) -> String? {
    do {
      return problem(with: try WrappaExtensionKit.JSONValue(json: text))
    } catch {
      return "not JSON: \(error)"
    }
  }
}
