import Foundation

/// A value, as JSON: what a state, a constant, an input or a trigger's data holds, and
/// what the extension protocol carries.
///
/// See docs/wrappfile/types.md § "Values".
public enum JSONValue: Sendable, Hashable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  /// The text, if this is text.
  public var stringValue: String? {
    if case .string(let string) = self { string } else { nil }
  }

  /// The boolean, if this is one.
  public var boolValue: Bool? {
    if case .bool(let bool) = self { bool } else { nil }
  }

  /// The number, if this is one.
  public var numberValue: Double? {
    if case .number(let number) = self { number } else { nil }
  }

  /// The integer, if this is a number with no fraction.
  public var intValue: Int? {
    guard case .number(let number) = self, number == number.rounded(),
      abs(number) < 9_007_199_254_740_992
    else { return nil }
    return Int(number)
  }

  /// The items, if this is a list.
  public var arrayValue: [JSONValue]? {
    if case .array(let array) = self { array } else { nil }
  }

  /// The fields, if this is an object.
  public var objectValue: [String: JSONValue]? {
    if case .object(let object) = self { object } else { nil }
  }

  /// A field of an object.
  public subscript(key: String) -> JSONValue? {
    objectValue?[key]
  }

  /// The name of the value's kind, for messages: `text`, `number`, `bool`, `list`,
  /// `object` or `null`.
  public var kindName: String {
    switch self {
    case .null: "null"
    case .bool: "bool"
    case .number: "number"
    case .string: "text"
    case .array: "list"
    case .object: "object"
    }
  }
}

extension JSONValue: ExpressibleByStringLiteral {
  public init(stringLiteral value: String) { self = .string(value) }
}

extension JSONValue: ExpressibleByIntegerLiteral {
  public init(integerLiteral value: Int) { self = .number(Double(value)) }
}

extension JSONValue: ExpressibleByFloatLiteral {
  public init(floatLiteral value: Double) { self = .number(value) }
}

extension JSONValue: ExpressibleByBooleanLiteral {
  public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue: ExpressibleByArrayLiteral {
  public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
}

extension JSONValue: ExpressibleByDictionaryLiteral {
  public init(dictionaryLiteral elements: (String, JSONValue)...) {
    self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
  }
}

extension JSONValue: ExpressibleByNilLiteral {
  public init(nilLiteral: ()) { self = .null }
}

extension JSONValue: Codable {
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let bool = try? container.decode(Bool.self) {
      self = .bool(bool)
    } else if let number = try? container.decode(Double.self) {
      self = .number(number)
    } else if let string = try? container.decode(String.self) {
      self = .string(string)
    } else if let array = try? container.decode([JSONValue].self) {
      self = .array(array)
    } else {
      self = .object(try container.decode([String: JSONValue].self))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null: try container.encodeNil()
    case .bool(let bool): try container.encode(bool)
    case .number(let number):
      // A whole number is written without a fraction, as JSON readers expect; one JSON
      // can't hold (NaN, an infinity) is written as null, never failing what holds it.
      if !number.isFinite {
        try container.encodeNil()
      } else if let int = intValue {
        try container.encode(int)
      } else {
        try container.encode(number)
      }
    case .string(let string): try container.encode(string)
    case .array(let array): try container.encode(array)
    case .object(let object): try container.encode(object)
    }
  }
}

extension JSONValue {
  /// Reads JSON text: a whole document, which may be a bare value (`8123`, `"x"`).
  public init(json text: String) throws {
    self = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
  }

  /// The value as compact JSON text, its keys sorted.
  public var jsonText: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(self) else { return "null" }
    return String(decoding: data, as: UTF8.self)
  }
}

extension JSONValue: CustomStringConvertible {
  public var description: String { jsonText }
}
