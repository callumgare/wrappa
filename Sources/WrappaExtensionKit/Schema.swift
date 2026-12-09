import Foundation

/// What a slot takes, in the schema language's JSON form: a strict subset of JSON
/// Schema 2020-12, with wrappa's own additions prefixed `wrappa:`.
///
/// See docs/wrappfile/types.md § "The JSON form".
public struct Schema: Sendable, Hashable {
  /// The schema as JSON.
  public var json: JSONValue

  public init(json: JSONValue) {
    self.json = json
  }

  /// Any value: `--kind=any`.
  public static let any = Schema(json: [:])
  /// Text: `--kind=text`.
  public static let text = Schema(json: ["type": "string"])
  /// A number.
  public static let number = Schema(json: ["type": "number"])
  /// A number with no fraction.
  public static let integer = Schema(json: ["type": "integer"])
  /// `true` or `false`.
  public static let bool = Schema(json: ["type": "boolean"])
  /// An object with any fields.
  public static let object = Schema(json: ["type": "object"])

  /// A list, each item of one kind.
  public static func list(of item: Schema) -> Schema {
    Schema(json: ["type": "array", "items": item.json])
  }

  /// Text with a meaning (docs/wrappfile/types.md § "Text with a meaning").
  public static func text(_ meaning: Meaning) -> Schema {
    Schema(json: ["type": "string", "format": .string("wrappa:" + meaning.rawValue)])
  }

  /// A handle of a kind (docs/wrappfile/types.md § "Handles").
  public static func handle(_ kind: HandleKind) -> Schema {
    Schema(json: ["wrappa:handle": .string(kind.rawValue)])
  }

  /// Only text matching a regular expression.
  public func pattern(_ regex: String) -> Schema {
    var json = self.json.objectValue ?? [:]
    json["pattern"] = .string(regex)
    return Schema(json: .object(json))
  }

  /// Only these values.
  public func oneOf(_ values: [JSONValue]) -> Schema {
    var json = self.json.objectValue ?? [:]
    json["enum"] = .array(values)
    return Schema(json: .object(json))
  }

  /// The meanings text can have.
  public enum Meaning: String, Sendable, CaseIterable {
    case wrappRelativePath = "wrapp-relative-path"
    case hostRelativePath = "host-relative-path"
    case anyPath = "any-path"
    case url
    case regex
    case checksum
    case duration
  }

  /// The kinds of handle.
  public enum HandleKind: String, Sendable, CaseIterable {
    case state, signal, process, store, lock, stage, mount
  }

  /// The JSON Schema `type`, if it names one.
  public var type: String? { json["type"]?.stringValue }

  /// The `wrappa:` meaning of text, if it has one.
  public var meaning: Meaning? {
    guard let format = json["format"]?.stringValue, format.hasPrefix("wrappa:") else {
      return nil
    }
    return Meaning(rawValue: String(format.dropFirst("wrappa:".count)))
  }

  /// The kind of handle, if it takes one.
  public var handleKind: HandleKind? {
    json["wrappa:handle"]?.stringValue.flatMap(HandleKind.init(rawValue:))
  }

  /// The schema of a list's items.
  public var items: Schema? { json["items"].map(Schema.init(json:)) }

  /// Whether a word given to this slot is kept as text rather than read as JSON
  /// (docs/wrappfile/types.md § "A value in a word"): text, and text with a meaning.
  public var takesText: Bool { type == "string" }

  /// Why a value doesn't match, or `nil` when it does. Checks `type`, `enum` and a list's
  /// items; what a meaning requires is checked where the value is resolved.
  public func problem(with value: JSONValue) -> String? {
    // A handle is given by its name, bare, and which one it names is resolved where it's
    // planned: docs/wrappfile/syntax.md § "Handles and values".
    if let kind = handleKind {
      guard let name = value.stringValue, Schema.isHandleName(name) else {
        return "a \(kind.rawValue) is a handle, written by its name"
      }
      return nil
    }
    if let type, !Schema.matches(value, type: type) {
      return "expected \(Schema.kindName(of: self)), got \(value.kindName) \(value)"
    }
    if let allowed = json["enum"]?.arrayValue, !allowed.contains(value) {
      let list = allowed.map(\.description).joined(separator: ", ")
      return "expected one of \(list), got \(value)"
    }
    if let pattern = json["pattern"]?.stringValue, let text = value.stringValue,
      text.range(of: pattern, options: .regularExpression) == nil
    {
      return "\(value) doesn't match \(pattern)"
    }
    if let items, let array = value.arrayValue {
      for (index, item) in array.enumerated() {
        if let problem = items.problem(with: item) {
          return "item \(index + 1): \(problem)"
        }
      }
    }
    return nil
  }

  /// Whether text can name a handle: names joined by `::`, each of letters, digits, `-`,
  /// `_` and `.` (docs/wrappfile/syntax.md § "Names and `AS`").
  public static func isHandleName(_ text: String) -> Bool {
    text.split(separator: "::", omittingEmptySubsequences: false).allSatisfy { part in
      !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) }
    }
  }

  private static func matches(_ value: JSONValue, type: String) -> Bool {
    switch type {
    case "string": value.stringValue != nil
    case "number": value.numberValue != nil
    case "integer": value.intValue != nil
    case "boolean": value.boolValue != nil
    case "array": value.arrayValue != nil
    case "object": value.objectValue != nil
    case "null": value == .null
    default: false
    }
  }

  /// The kind's name as a Wrappfile writes it (`text`, `wrapp-relative-path`, `list`).
  public static func kindName(of schema: Schema) -> String {
    if let meaning = schema.meaning { return meaning.rawValue }
    if let handle = schema.handleKind { return handle.rawValue }
    switch schema.type {
    case "string": return "text"
    case "boolean": return "bool"
    case "array": return "list"
    case let type?: return type
    case nil: return "any"
    }
  }
}
