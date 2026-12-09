import WrappaExtensionKit

/// Kinds as a Wrappfile writes them, read into the schema language's JSON form
/// (docs/wrappfile/types.md § "Kinds", § "The JSON form").
package enum Kinds {
  /// What `--kind=<name>` (or `--of=<name>`) names, or why it names nothing.
  package enum Named: Equatable {
    case schema(Schema)
    /// A module's kind (`wine::session`), read with modules.
    case module(String)
    case unknown
  }

  /// The kind a name gives: `text`, `number`, `integer`, `bool`, `list`, `object`, `any`,
  /// text with a meaning, a handle's kind, or a module's.
  package static func named(_ name: String) -> Named {
    switch name {
    case "text": return .schema(.text)
    case "number": return .schema(.number)
    case "integer": return .schema(.integer)
    case "bool": return .schema(.bool)
    case "list": return .schema(Schema(json: ["type": "array"]))
    case "object": return .schema(.object)
    case "any": return .schema(.any)
    default:
      if let meaning = Schema.Meaning(rawValue: name) { return .schema(.text(meaning)) }
      if let handle = Schema.HandleKind(rawValue: name) { return .schema(.handle(handle)) }
      if name.contains("::") { return .module(name) }
      return .unknown
    }
  }

  /// The kinds a Wrappfile can name, for a message.
  package static let names =
    ["text", "number", "integer", "bool", "list", "object", "any"]
    + Schema.Meaning.allCases.map(\.rawValue) + Schema.HandleKind.allCases.map(\.rawValue)

  /// A word written out, read by its slot's kind: text for a slot of text or of text with
  /// a meaning; JSON otherwise, and text for a slot of kind `any` when it isn't JSON
  /// (docs/wrappfile/types.md § "A value in a word"). A word that isn't JSON, for a slot
  /// of another kind, is text, which the slot's kind then refuses.
  package static func read(_ text: String, as schema: Schema) -> JSONValue {
    if schema.takesText { return .string(text) }
    // Deeper than an expression may nest, it isn't read: whoever gave it is told so.
    guard JSONText.depth(of: text) <= ExpressionParser.deepest else { return .string(text) }
    return (try? JSONValue(json: text)) ?? .string(text)
  }

  /// The kind a `STATE` or `CONST` without `--kind` takes from its value, or nil when the
  /// value says nothing: `null`, an empty list, or one whose items differ in kind, and
  /// any value holding one (docs/wrappfile/types.md § "A state's or constant's kind").
  package static func inferred(from value: JSONValue) -> Schema? {
    switch value {
    case .null: return nil
    case .bool: return .bool
    case .number: return .number
    case .string: return .text
    case .array(let items):
      guard let first = items.first, let kind = inferred(from: first) else { return nil }
      for item in items.dropFirst() where inferred(from: item) != kind { return nil }
      return .list(of: kind)
    case .object(let fields):
      var properties: [String: JSONValue] = [:]
      for (name, field) in fields {
        guard let kind = inferred(from: field) else { return nil }
        properties[name] = kind.json
      }
      // An object takes exactly its fields, each of its value's kind.
      return Schema(json: [
        "type": "object", "properties": .object(properties),
        "required": .array(fields.keys.sorted().map(JSONValue.string)),
        "additionalProperties": false,
      ])
    }
  }
}
