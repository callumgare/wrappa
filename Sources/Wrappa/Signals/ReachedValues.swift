import Foundation
import WrappaExtensionKit
import WrappaPlanner
import WrappaSyntax

/// Works out, as the build runs, a value known only when reached: the tagged JSON a plan
/// keeps for it (`{"read": …}`, `{"op": …}`, `{"text": …}`, `{"index": …}`, `{"list": …}`),
/// with the same operators planning uses on known values
/// (docs/execution-model.md § "When a value is known").
enum ReachedValues {
  /// A value worked out, its reads given by `resolve`; throws a problem naming what went
  /// wrong, as planning would have.
  static func evaluate(
    _ tagged: JSONValue, at location: SourceLocation, resolve: (String) -> JSONValue?
  ) throws(Problem) -> JSONValue {
    if let value = tagged["value"] { return value }
    if let name = tagged["read"]?.stringValue {
      guard let value = resolve(name) else {
        throw Problem(
          check: "known-when-reached", message: "\(name) has no value here", location: location)
      }
      return value
    }
    if let name = tagged["op"]?.stringValue, let args = tagged["args"]?.arrayValue {
      var values: [JSONValue] = []
      for arg in args { values.append(try evaluate(arg, at: location, resolve: resolve)) }
      switch (name, values.count) {
      case ("NOT", 1): return try Operators.not(values[0], at: location)
      case ("-", 1): return try Operators.negate(values[0], at: location)
      default:
        guard let binary = BinaryOperator(rawValue: name), values.count == 2 else {
          throw Problem(
            check: "wrong-operand", message: "\(name) isn't an operator", location: location)
        }
        return try Operators.apply(binary, values[0], values[1], at: location)
      }
    }
    if let pieces = tagged["text"]?.arrayValue {
      var text = ""
      for piece in pieces {
        // A known piece is text as it is; one known only when reached is tagged.
        if case .string(let known) = piece {
          text += known
        } else {
          text += try Evaluator.text(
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
    throw Problem(
      check: "wrong-operand", message: "a value the plan doesn't say how to work out: \(tagged)",
      location: location)
  }
}
