import WrappaExtensionKit

/// Works out a value known only when reached: the tagged JSON a plan keeps for it
/// (`{"read": …}`, `{"op": …}`, `{"text": …}`, `{"index": …}`, `{"list": …}`,
/// `{"object": …}`, `{"value": …}`), with the operators planning uses on known values.
/// A build works out its signals' values with it as it runs, and the launcher a
/// launch's (docs/execution-model.md § "When a value is known";
/// docs/building/planning.md § "Its schema" - the expression table).
package enum TaggedValues {
  /// A value worked out, its reads given by `resolve`; throws a problem naming what went
  /// wrong, as planning would have.
  package static func evaluate(
    _ tagged: JSONValue, at location: PlanLocation, resolve: (String) -> JSONValue?
  ) throws(ValueProblem) -> JSONValue {
    if let value = tagged["value"] { return value }
    if let name = tagged["read"]?.stringValue {
      return try read(name, at: location, resolve: resolve)
    }
    if let name = tagged["op"]?.stringValue, let args = tagged["args"]?.arrayValue {
      var values: [JSONValue] = []
      for arg in args { values.append(try evaluate(arg, at: location, resolve: resolve)) }
      return try operate(name, values, at: location)
    }
    if let pieces = tagged["text"]?.arrayValue {
      var text = ""
      for piece in pieces {
        // A known piece is text as it is; one known only when reached is tagged.
        if case .string(let known) = piece {
          text += known
        } else {
          text += try ValueText.text(
            of: try evaluate(piece, at: location, resolve: resolve), at: location)
        }
      }
      return .string(text)
    }
    if let base = tagged["index"], let key = tagged["key"] {
      return try Operators.index(
        try evaluate(base, at: location, resolve: resolve),
        try evaluate(key, at: location, resolve: resolve), at: location, reading: "a value")
    }
    if let items = tagged["list"]?.arrayValue {
      var values: [JSONValue] = []
      for item in items { values.append(try evaluate(item, at: location, resolve: resolve)) }
      return .array(values)
    }
    if let entries = tagged["object"]?.objectValue {
      var values: [String: JSONValue] = [:]
      for (key, entry) in entries {
        values[key] = try evaluate(entry, at: location, resolve: resolve)
      }
      return .object(values)
    }
    throw ValueProblem(
      check: "wrong-operand", message: "a value the plan doesn't say how to work out: \(tagged)",
      at: location)
  }

  /// A read: its value, or, for a read with fields after its name
  /// (`state.settings.mode`), its name's value indexed as brackets are.
  private static func read(
    _ name: String, at location: PlanLocation, resolve: (String) -> JSONValue?
  ) throws(ValueProblem) -> JSONValue {
    if let value = resolve(name) { return value }
    let (base, fields) = split(name)
    guard !fields.isEmpty, var value = resolve(base) else {
      throw ValueProblem(
        check: "known-when-reached", message: "\(name) has no value here", at: location)
    }
    var reading = base
    for field in fields {
      value = try Operators.index(value, .string(field), at: location, reading: reading)
      reading += "." + field
    }
    return value
  }

  /// An operator applied to its operands, worked out.
  private static func operate(_ name: String, _ values: [JSONValue], at location: PlanLocation)
    throws(ValueProblem) -> JSONValue
  {
    switch (name, values.count) {
    case ("NOT", 1): return try Operators.not(values[0], at: location)
    case ("-", 1): return try Operators.negate(values[0], at: location)
    default:
      guard let binary = BinaryOperator(rawValue: name), values.count == 2 else {
        throw ValueProblem(
          check: "wrong-operand", message: "\(name) isn't an operator", at: location)
      }
      return try Operators.apply(binary, values[0], values[1], at: location)
    }
  }

  /// A read's name, `[<module>::…]<namespace>.<name>`, and the fields after it.
  package static func split(_ read: String) -> (base: String, fields: [String]) {
    let modules = read.range(of: "::", options: .backwards).map { read[..<$0.upperBound] } ?? ""
    let parts = read.dropFirst(modules.count).split(
      separator: ".", omittingEmptySubsequences: false)
    guard parts.count > 2 else { return (read, []) }
    return (modules + parts[0] + "." + parts[1], parts.dropFirst(2).map(String.init))
  }
}
