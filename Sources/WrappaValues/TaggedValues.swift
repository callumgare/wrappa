import Foundation
import WrappaExtensionKit

/// Works out a value known only when reached: the tagged JSON a plan keeps for it
/// (`{"read": …}`, `{"op": …}`, `{"text": …}`, `{"index": …}`, `{"list": …}`,
/// `{"object": …}`, `{"value": …}`, `{"given": …}`, `{"word": …}`), with the operators planning uses on
/// known values. A build works out its signals' values with it as it runs, and the
/// launcher a launch's (docs/execution-model.md § "When a value is known";
/// docs/formats/plan.md § "A launch's nodes" - the expression table).
package enum TaggedValues {
  /// Writes a value's paths in full for its kind, from a folder, telling `wrong` of one
  /// that can't be: `GivenPaths.full`, which the launcher and the builder link and this
  /// target doesn't.
  package typealias PathResolver = (
    _ value: JSONValue, _ schema: Schema, _ folder: URL, _ wrong: (String) -> Void
  ) -> JSONValue

  /// A value worked out, its reads given by `resolve`; throws a problem naming what went
  /// wrong, as planning would have. `paths` resolves the paths in a value given a
  /// custom instruction's `PARAM` (`{"given": …}`).
  package static func evaluate(
    _ tagged: JSONValue, at location: PlanLocation, paths: PathResolver? = nil,
    resolve: (String) -> JSONValue?
  ) throws(ValueProblem) -> JSONValue {
    func inner(_ tagged: JSONValue) throws(ValueProblem) -> JSONValue {
      try evaluate(tagged, at: location, paths: paths, resolve: resolve)
    }
    if let value = tagged["value"] { return value }
    if let name = tagged["read"]?.stringValue {
      return try read(name, at: location, resolve: resolve)
    }
    if let expression = tagged["given"], let schema = tagged["schema"] {
      return try given(
        try inner(expression), Schema(json: schema), tagged, at: location, paths: paths)
    }
    if let expression = tagged["word"], let schema = tagged["schema"] {
      // docs/wrapp/variables-and-signals.md § "Text a watcher found" - it's read by the kind of
      // the slot it's given to.
      let found = try inner(expression)
      return found.stringValue.map { WordText.found($0, as: Schema(json: schema)) } ?? found
    }
    if let name = tagged["op"]?.stringValue, let args = tagged["args"]?.arrayValue {
      var values: [JSONValue] = []
      for arg in args { values.append(try inner(arg)) }
      return try operate(name, values, at: location)
    }
    if let pieces = tagged["text"]?.arrayValue {
      var text = ""
      for piece in pieces {
        // A known piece is text as it is; one known only when reached is tagged.
        if case .string(let known) = piece {
          text += known
        } else {
          text += try ValueText.text(of: try inner(piece), at: location)
        }
      }
      return .string(text)
    }
    if let base = tagged["index"], let key = tagged["key"] {
      return try Operators.index(
        try inner(base), try inner(key), at: location, reading: "a value")
    }
    if let items = tagged["list"]?.arrayValue {
      var values: [JSONValue] = []
      for item in items { values.append(try inner(item)) }
      return .array(values)
    }
    if let entries = tagged["object"]?.objectValue {
      var values: [String: JSONValue] = [:]
      for (key, entry) in entries { values[key] = try inner(entry) }
      return .object(values)
    }
    throw ValueProblem(
      check: "wrong-operand", message: "a value the plan doesn't say how to work out: \(tagged)",
      at: location)
  }

  /// A value given a custom instruction's `PARAM`, worked out where it's used: checked
  /// against the param's kind, its paths written in full from `folder`, if the plan gives
  /// one, and its fields left out filled in, as one known when planned is; one that isn't
  /// of its kind is a problem naming the param and the value
  /// (docs/wrapp/types.md § "Text with a meaning" - checked, and resolved, where it's
  /// given; docs/formats/plan.md § "A launch's nodes" - `given`).
  private static func given(
    _ value: JSONValue, _ schema: Schema, _ tagged: JSONValue, at location: PlanLocation,
    paths: PathResolver?
  ) throws(ValueProblem) -> JSONValue {
    let naming = tagged["param"]?.stringValue ?? "a param"
    if let problem = schema.problem(with: value) {
      throw ValueProblem(
        check: "wrong-kind", message: "\(naming) = \(value.jsonText): \(problem)", at: location)
    }
    var full = value
    if let folder = tagged["folder"]?.stringValue, let paths {
      var wrong: String?
      full = paths(value, schema, URL(fileURLWithPath: folder)) { wrong = wrong ?? $0 }
      if let wrong {
        throw ValueProblem(
          check: "wrong-kind", message: "\(naming) = \(value.jsonText): \(wrong)", at: location)
      }
    }
    // docs/wrapp/types.md § "Kinds" - a field left out is its default.
    return schema.filled(full)
  }

  /// A read: its value, or, for a read with fields after its name
  /// (`var.settings.mode`), its name's value indexed as brackets are.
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
