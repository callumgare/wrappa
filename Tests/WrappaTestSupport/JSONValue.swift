import Foundation

/// A JSON value, read without a schema, for comparing outputs with fixtures.
public enum JSONValue: Equatable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  /// Reads JSON text.
  public init(data: Data) throws {
    let any = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    self = try JSONValue(any: any)
  }

  /// Reads JSON text from a string.
  public init(text: String) throws {
    try self.init(data: Data(text.utf8))
  }

  /// Converts what `JSONSerialization` returns.
  public init(any: Any) throws {
    switch any {
    case is NSNull:
      self = .null
    case let number as NSNumber:
      // JSONSerialization gives booleans as NSNumber too; CFBoolean tells them apart.
      if CFGetTypeID(number) == CFBooleanGetTypeID() {
        self = .bool(number.boolValue)
      } else {
        self = .number(number.doubleValue)
      }
    case let string as String:
      self = .string(string)
    case let array as [Any]:
      self = .array(try array.map(JSONValue.init(any:)))
    case let object as [String: Any]:
      self = .object(try object.mapValues(JSONValue.init(any:)))
    default:
      throw JSONValueError.unsupported(String(describing: type(of: any)))
    }
  }

  /// Replaces each placeholder in every string, keys included.
  /// The longest placeholder is replaced first, so `$HOMEDIR` isn't read as `$HOME`.
  public func replacing(_ placeholders: [String: String]) -> JSONValue {
    let ordered = placeholders.sorted { $0.key.count > $1.key.count }
    func replace(_ string: String) -> String {
      ordered.reduce(string) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }
    switch self {
    case .string(let string):
      return .string(replace(string))
    case .array(let array):
      return .array(array.map { $0.replacing(placeholders) })
    case .object(let object):
      // Two keys that become the same keep the last, rather than trap.
      return .object(
        Dictionary(
          object.map { (replace($0.key), $0.value.replacing(placeholders)) },
          uniquingKeysWith: { _, last in last }))
    default:
      return self
    }
  }
}

/// Why JSON couldn't be read.
public enum JSONValueError: Error, Equatable {
  case unsupported(String)
}

extension JSONValue: CustomStringConvertible {
  /// Compact JSON, keys sorted, for failure messages.
  public var description: String {
    switch self {
    case .null: return "null"
    case .bool(let bool): return bool ? "true" : "false"
    case .number(let number):
      return number == number.rounded() && abs(number) < 1e15
        ? String(Int64(number)) : String(number)
    case .string(let string):
      let data = try? JSONSerialization.data(withJSONObject: string, options: [.fragmentsAllowed])
      return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\(string)\""
    case .array(let array): return "[" + array.map(\.description).joined(separator: ",") + "]"
    case .object(let object):
      let body = object.keys.sorted().map {
        JSONValue.string($0).description + ":" + object[$0]!.description
      }
      return "{" + body.joined(separator: ",") + "}"
    }
  }
}

extension JSONValue: Decodable {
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
}
