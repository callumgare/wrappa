import Foundation
import WrappaExtensionKit

/// One `--plist=<key>[:<type>]=<value>`: split at the first `=`, and the key at its last
/// `:` when a type follows it (docs/wrapp/instructions/edit.md § "EDIT").
package struct PlistSetting: Sendable, Hashable {
  /// The four types a key may be set as.
  package enum ValueType: String, Sendable, Hashable {
    case bool, int, real, string
  }

  package var key: String
  package var type: ValueType?
  package var value: String

  package init(key: String, type: ValueType?, value: String) {
    self.key = key
    self.type = type
    self.value = value
  }

  /// The setting an option's value gives, or nil when it has no `=` or no key.
  package init?(_ option: String) {
    guard let equals = option.firstIndex(of: "=") else { return nil }
    var key = String(option[..<equals])
    var type: ValueType?
    if let colon = key.lastIndex(of: ":"),
      let named = ValueType(rawValue: String(key[key.index(after: colon)...]))
    {
      type = named
      key = String(key[..<colon])
    }
    guard !key.isEmpty else { return nil }
    self.key = key
    self.type = type
    value = String(option[option.index(after: equals)...])
  }
}

/// `EDIT --plist`'s editor: sets top-level keys of a property list, keeping its format
/// (XML or binary) and its keys' types (docs/wrapp/instructions/edit.md § "EDIT").
package enum PlistEditor {
  /// A new property list, as `--create` makes one: an empty dictionary, in XML.
  package static let empty = Data(
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict/>
    </plist>

    """.utf8)

  /// A property list's data with the settings made, in its own format.
  package static func edit(_ data: Data, settings: [PlistSetting]) throws -> Data {
    var format = PropertyListSerialization.PropertyListFormat.xml
    let read: Any
    do {
      read = try PropertyListSerialization.propertyList(from: data, format: &format)
    } catch {
      throw Refusal("it isn't a property list")
    }
    guard var dictionary = read as? [String: Any] else {
      throw Refusal("its top level isn't a dictionary, so it has no keys to set")
    }
    guard format == .xml || format == .binary else {
      throw Refusal("it's an old-style (OpenStep) property list, which can't be written")
    }
    for setting in settings {
      dictionary[setting.key] = try value(for: setting, existing: dictionary[setting.key])
    }
    return try PropertyListSerialization.data(
      fromPropertyList: dictionary, format: format, options: 0)
  }

  /// The type a value in a property list has, of the four a key may be set as; nil for
  /// another (an array, a dictionary, a date, data).
  package static func type(of value: Any) -> PlistSetting.ValueType? {
    let object = value as AnyObject
    if CFGetTypeID(object) == CFBooleanGetTypeID() { return .bool }
    if CFGetTypeID(object) == CFNumberGetTypeID(), let number = object as? NSNumber {
      return CFNumberIsFloatType(number as CFNumber) ? .real : .int
    }
    if value is String { return .string }
    return nil
  }

  /// The value a setting writes: as the existing key's type, which a `:<type>` must be;
  /// or, for a new key, its `:<type>`, a string without one.
  static func value(for setting: PlistSetting, existing: Any?) throws -> Any {
    var type = setting.type ?? .string
    if let existing {
      guard let found = Self.type(of: existing) else {
        throw Refusal(
          "\(setting.key) is \(described(existing)), which --plist can't set: only a "
            + "boolean, an integer, a real or a string")
      }
      if let given = setting.type, given != found {
        throw Refusal("\(setting.key) is \(found.described), not \(given.described)")
      }
      type = found
    }
    let text = setting.value
    switch type {
    case .string: return text
    case .bool:
      guard text == "true" || text == "false" else {
        throw Refusal("\(setting.key) is a boolean, which takes true or false, not \(text)")
      }
      return text == "true"
    case .int:
      guard text.wholeMatch(of: /-?[0-9]+/) != nil, let number = Int64(text) else {
        throw Refusal("\(setting.key) is an integer, which takes a whole number, not \(text)")
      }
      return NSNumber(value: number)
    case .real:
      guard text.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?/) != nil,
        let number = Double(text)
      else {
        throw Refusal("\(setting.key) is a real, which takes a number, not \(text)")
      }
      // 1e400 is infinite and 1e-400 is 0 as a double: neither is the number written.
      let mantissa = text.split(whereSeparator: { $0 == "e" || $0 == "E" })[0]
      guard number.isFinite, number != 0 || !mantissa.contains(where: { ("1"..."9").contains($0) })
      else {
        throw Refusal("\(setting.key): \(text) isn't a number a real can store")
      }
      return NSNumber(value: number)
    }
  }

  private static func described(_ value: Any) -> String {
    switch value {
    case is [Any]: "an array"
    case is [String: Any]: "a dictionary"
    case is Date: "a date"
    case is Data: "data"
    default: "of another type"
    }
  }
}

extension PlistSetting.ValueType {
  var described: String {
    switch self {
    case .bool: "a boolean"
    case .int: "an integer"
    case .real: "a real"
    case .string: "a string"
    }
  }
}
