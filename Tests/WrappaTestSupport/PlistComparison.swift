import Foundation

/// Compares two property lists as a fixture's `expected-plists/` file states one: the
/// same format (XML or binary) and the same typed contents, so an integer never equals a
/// real, and a boolean never equals 1 (Tests/Fixtures/README.md).
public enum PlistComparison {
  /// Where two property lists differ, or nil when they don't.
  public static func difference(expected: Data, actual: Data) -> String? {
    var expectedFormat = PropertyListSerialization.PropertyListFormat.xml
    var actualFormat = PropertyListSerialization.PropertyListFormat.xml
    guard
      let wanted = try? PropertyListSerialization.propertyList(
        from: expected, format: &expectedFormat)
    else { return "the expected file isn't a property list" }
    guard
      let found = try? PropertyListSerialization.propertyList(from: actual, format: &actualFormat)
    else { return "it isn't a property list" }
    if expectedFormat != actualFormat {
      return "its format is \(name(actualFormat)), expected \(name(expectedFormat))"
    }
    return difference(wanted, found, at: "")
  }

  private static func name(_ format: PropertyListSerialization.PropertyListFormat) -> String {
    switch format {
    case .xml: "XML"
    case .binary: "binary"
    default: "OpenStep"
    }
  }

  /// A value's type and, for a scalar, its value, as a property list keeps them.
  private static func scalar(_ value: Any) -> String? {
    let object = value as AnyObject
    if CFGetTypeID(object) == CFBooleanGetTypeID() {
      return "boolean \((object as? NSNumber)?.boolValue ?? false)"
    }
    if CFGetTypeID(object) == CFNumberGetTypeID(), let number = object as? NSNumber {
      return CFNumberIsFloatType(number as CFNumber)
        ? "real \(number.doubleValue)" : "integer \(number.int64Value)"
    }
    if let text = value as? String { return "string \(String(reflecting: text))" }
    if let date = value as? Date { return "date \(date.timeIntervalSinceReferenceDate)" }
    if let data = value as? Data { return "data \(data.base64EncodedString())" }
    return nil
  }

  private static func difference(_ wanted: Any, _ found: Any, at path: String) -> String? {
    let place = path.isEmpty ? "the top level" : path
    if let wanted = wanted as? [String: Any] {
      guard let found = found as? [String: Any] else { return "\(place) isn't a dictionary" }
      if Set(wanted.keys) != Set(found.keys) {
        return "\(place) has keys \(found.keys.sorted()), expected \(wanted.keys.sorted())"
      }
      for key in wanted.keys.sorted() {
        if let difference = difference(wanted[key]!, found[key]!, at: "\(path)/\(key)") {
          return difference
        }
      }
      return nil
    }
    if let wanted = wanted as? [Any] {
      guard let found = found as? [Any], found.count == wanted.count else {
        return "\(place) isn't an array of \(wanted.count)"
      }
      for index in wanted.indices {
        if let difference = difference(wanted[index], found[index], at: "\(path)/\(index)") {
          return difference
        }
      }
      return nil
    }
    let (expected, actual) = (scalar(wanted), scalar(found))
    return expected == actual
      ? nil : "\(place) is \(actual ?? "something else"), expected \(expected ?? "?")"
  }
}
