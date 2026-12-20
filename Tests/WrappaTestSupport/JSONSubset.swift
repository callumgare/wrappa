/// Compares an output with a fixture's expected JSON, which states only what its
/// case is about.
///
/// - Every key in `expected` must be in `actual` with a matching value; other keys
///   in `actual` are ignored.
/// - Arrays match element by element, and by length.
/// - `null` means present and null.
/// - `{"$absent": true}` means the key mustn't be there.
/// - `{"$matches": "<regex>"}` matches a string the regex finds a match in.
/// - `{"$any": true}` matches any value, as long as it's there.
/// - `{"$not": null}` matches any value but `null`, as long as it's there.
/// - `{"$includes": [ … ]}` matches an array with an element matching each, in that order,
///   with any others between them.
public enum JSONSubset {
  /// The first difference found, or `nil` when `actual` matches.
  public static func difference(expected: JSONValue, actual: JSONValue) -> Difference? {
    compare(expected, actual, path: "$")
  }

  /// Where and how an output differs from what was expected.
  public struct Difference: Equatable, Sendable, CustomStringConvertible {
    /// The JSON path of the difference, such as `$.steps[2].network`.
    public var path: String
    /// What was wrong there.
    public var reason: String

    public var description: String { "\(path): \(reason)" }
  }

  /// Compares a build's events with an `events.json`: a list of expectations, each
  /// checked against the whole list on its own (Tests/Fixtures/README.md, under "Events").
  ///
  /// - `{"$inOrder": [ … ]}`: each element matches an event as a subset, in that order,
  ///   with any others between them.
  /// - `{"$inOrder": [ … ], "$only": <pattern>}`: the events matching the pattern, as a
  ///   subset, are exactly those listed, in that order.
  public static func eventsDifference(expected: JSONValue, events: [JSONValue]) -> Difference? {
    guard case .array(let expectations) = expected else {
      return Difference(path: "$", reason: "events.json is a list of expectations")
    }
    for (index, expectation) in expectations.enumerated() {
      let path = "$[\(index)]"
      guard case .object(let object) = expectation, case .array(let inOrder)? = object["$inOrder"]
      else {
        return Difference(path: path, reason: "an expectation is {\"$inOrder\": [ … ]}")
      }
      if let only = object["$only"] {
        let matching = events.filter { compare(only, $0, path: "$") == nil }
        if let difference = compareArrays(inOrder, matching, path: path + ".$inOrder") {
          return Difference(
            path: difference.path,
            reason: difference.reason + "; the events matching $only: \(matching)")
        }
        continue
      }
      var next = 0
      for event in events where next < inOrder.count {
        if compare(inOrder[next], event, path: "$") == nil { next += 1 }
      }
      if next < inOrder.count {
        let after = next == 0 ? "" : ", after the events matching those before it"
        return Difference(
          path: "\(path).$inOrder[\(next)]",
          reason: "no event matches \(inOrder[next])\(after)")
      }
    }
    return nil
  }

  private static let absent: JSONValue = .object(["$absent": .bool(true)])

  private static func compare(_ expected: JSONValue, _ actual: JSONValue, path: String)
    -> Difference?
  {
    if case .object(let object) = expected, object.count == 1, object["$any"] == .bool(true) {
      return nil
    }
    if case .object(let object) = expected, object.count == 1, object["$not"] == .null {
      return actual == .null ? Difference(path: path, reason: "expected a value, found null") : nil
    }
    if case .object(let object) = expected, object.count == 1,
      case .string(let pattern)? = object["$matches"]
    {
      guard case .string(let text) = actual else {
        return Difference(
          path: path, reason: "expected a string matching /\(pattern)/, found \(actual)")
      }
      guard let regex = try? Regex(pattern) else {
        return Difference(path: path, reason: "/\(pattern)/ isn't a regex")
      }
      return text.contains(regex)
        ? nil : Difference(path: path, reason: "expected a match of /\(pattern)/, found \(actual)")
    }
    if case .object(let object) = expected, object.count == 1,
      case .array(let included)? = object["$includes"]
    {
      guard case .array(let elements) = actual else {
        return Difference(path: path, reason: "expected an array, found \(actual)")
      }
      var next = 0
      for element in elements where next < included.count {
        if compare(included[next], element, path: path) == nil { next += 1 }
      }
      return next == included.count
        ? nil
        : Difference(
          path: "\(path)", reason: "no element, after those before it, matches \(included[next])")
    }
    switch (expected, actual) {
    case (.object(let expectedObject), .object(let actualObject)):
      return compareObjects(expectedObject, actualObject, path: path)
    case (.array(let expectedArray), .array(let actualArray)):
      return compareArrays(expectedArray, actualArray, path: path)
    default:
      return expected == actual
        ? nil : Difference(path: path, reason: "expected \(expected), found \(actual)")
    }
  }

  private static func compareObjects(
    _ expected: [String: JSONValue], _ actual: [String: JSONValue], path: String
  ) -> Difference? {
    for key in expected.keys.sorted() {
      let expectedValue = expected[key]!
      let keyPath = path + "." + key
      if expectedValue == absent {
        if let found = actual[key] {
          return Difference(path: keyPath, reason: "expected no key, found \(found)")
        }
        continue
      }
      guard let actualValue = actual[key] else {
        return Difference(path: keyPath, reason: "missing; expected \(expectedValue)")
      }
      if let difference = compare(expectedValue, actualValue, path: keyPath) {
        return difference
      }
    }
    return nil
  }

  private static func compareArrays(_ expected: [JSONValue], _ actual: [JSONValue], path: String)
    -> Difference?
  {
    if let index = expected.firstIndex(of: absent) {
      return Difference(
        path: "\(path)[\(index)]", reason: "$absent means a missing key, not an item")
    }
    for (index, (expectedElement, actualElement)) in zip(expected, actual).enumerated() {
      if let difference = compare(expectedElement, actualElement, path: "\(path)[\(index)]") {
        return difference
      }
    }
    if expected.count != actual.count {
      return Difference(
        path: path, reason: "expected \(expected.count) elements, found \(actual.count)")
    }
    return nil
  }
}
