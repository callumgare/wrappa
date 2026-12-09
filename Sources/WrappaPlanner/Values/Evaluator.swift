import Foundation
import WrappaExtensionKit
import WrappaSyntax

/// What an expression works out to where it's read
/// (docs/execution-model.md § "When a value is known").
package enum Evaluated: Sendable, Hashable {
  /// Known when planned.
  case value(JSONValue)
  /// Known only when reached: the expression, as planning.md's tagged JSON, the known
  /// parts filled in (docs/building/planning.md § "Its schema" - `{"read": …}`, `{"op": …}`).
  case reached(JSONValue)
  /// Not known, and nothing wrong said about it: an input `lint` wasn't given, or a value
  /// whose own problem was already reported.
  case unknown

  /// The value as planning.md's tagged JSON: `{"value": …}` or the expression.
  package var tagged: JSONValue? {
    switch self {
    case .value(let value): ["value": value]
    case .reached(let expression): expression
    case .unknown: nil
    }
  }
}

/// Where an expression's names are read: a namespace's values, as they stand where it's
/// read (docs/wrappfile/value-expressions.md).
package protocol ValueEnvironment: AnyObject {
  /// A lookup's base, `namespace.name`, without its path: its value, or a problem
  /// (`undeclared-name`, `missing-input`, `state-not-set`, …).
  func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated
}

/// Works expressions out (docs/wrappfile/value-expressions.md § "Expressions"). Every
/// operand is worked out, so a name read in either side of an `AND` is checked.
package struct Evaluator {
  package let environment: any ValueEnvironment

  package init(_ environment: any ValueEnvironment) {
    self.environment = environment
  }

  package func evaluate(_ expression: ValueExpression) throws(Problem) -> Evaluated {
    let location = expression.location
    switch expression.form {
    case .literal(let value):
      return .value(value)
    case .text(let parts):
      return try text(parts)
    case .lookup(let lookup):
      return try read(lookup, at: location)
    case .list(let items):
      var values: [Evaluated] = []
      for item in items { values.append(try evaluate(item)) }
      return Self.combine(values, tag: "list") { .array($0) }
    case .object(let entries):
      var values: [Evaluated] = []
      for entry in entries { values.append(try evaluate(entry.value)) }
      let keys = entries.map(\.key)
      return Self.combine(values, tag: "object") { known in
        .object(Dictionary(uniqueKeysWithValues: zip(keys, known)))
      }
    case .not(let operand):
      let value = try evaluate(operand)
      return try Self.apply("NOT", [value], at: location) { values throws(Problem) in
        try Operators.not(values[0], at: location)
      }
    case .negate(let operand):
      let value = try evaluate(operand)
      return try Self.apply("-", [value], at: location) { values throws(Problem) in
        try Operators.negate(values[0], at: location)
      }
    case .binary:
      // A chain of operators leans left (`1 + 2 + 3` is `(1 + 2) + 3`): it's walked down
      // its left side here, not recursed into once for each operator.
      var spine: [(BinaryOperator, ValueExpression, SourceLocation)] = []
      var leftmost = expression
      while case .binary(let binary, let left, let right) = leftmost.form {
        spine.append((binary, right, leftmost.location))
        leftmost = left
      }
      var value = try evaluate(leftmost)
      for (binary, right, at) in spine.reversed() {
        let values = [value, try evaluate(right)]
        value = try Self.apply(binary.rawValue, values, at: at) { known throws(Problem) in
          try Operators.apply(binary, known[0], known[1], at: at)
        }
      }
      return value
    }
  }

  /// A quoted text, or a word with `${…}` and anything else in it: text, each value read
  /// into it written as text (docs/wrappfile/types.md § "A value in a word").
  package func text(_ parts: [TextPart]) throws(Problem) -> Evaluated {
    var pieces: [Evaluated] = []
    for part in parts {
      switch part {
      case .text(let text): pieces.append(.value(.string(text)))
      case .value(let expression):
        let value = try evaluate(expression)
        if case .value(let known) = value {
          pieces.append(.value(.string(try Self.text(of: known, at: expression.location))))
        } else {
          pieces.append(value)
        }
      }
    }
    if pieces.contains(.unknown) { return .unknown }
    if pieces.allSatisfy({ if case .value = $0 { true } else { false } }) {
      return .value(.string(pieces.compactMap { $0.tagged?["value"]?.stringValue }.joined()))
    }
    return .reached([
      "text": .array(
        pieces.map { piece in
          if case .value(let value) = piece { value } else { piece.tagged ?? .null }
        })
    ])
  }

  /// A value read into text: text as it is, a number, a boolean or `null` as JSON writes
  /// it, and a list or object an error, as it has no text of its own
  /// (docs/wrappfile/types.md § "A value in a word").
  package static func text(of value: JSONValue, at location: SourceLocation) throws(Problem)
    -> String
  {
    switch value {
    case .string(let text): return text
    case .array, .object:
      throw Problem(
        check: "value-not-text",
        message: "\(value.kindName.withArticle) has no text of its own, so it can't be read into "
          + "text: \(value)", location: location)
    default: return value.jsonText
    }
  }

  private func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated {
    var value = try environment.read(lookup, at: location)
    var readName = lookup.base
    for accessor in lookup.path {
      let key: Evaluated
      switch accessor {
      case .field(let field): key = .value(.string(field))
      case .key(let expression): key = try evaluate(expression)
      }
      switch (value, key) {
      case (.unknown, _), (_, .unknown):
        value = .unknown
      case (.value(let base), .value(let known)):
        value = .value(try Operators.index(base, known, at: location, reading: readName))
      case (.reached(let base), .value(.string(let field))) where base["read"] != nil:
        if case .field = accessor, let name = base["read"]?.stringValue {
          value = .reached(["read": .string(name + "." + field)])
        } else {
          value = .reached(["index": base, "key": ["value": .string(field)]])
        }
      default:
        value = .reached(["index": value.tagged ?? .null, "key": key.tagged ?? .null])
      }
      if case .field(let field) = accessor { readName += "." + field } else { readName += "[…]" }
    }
    return value
  }

  /// Operands combined: worked out when all are known, an expression when one is known
  /// only when reached.
  static func combine(
    _ values: [Evaluated], tag: String, _ make: ([JSONValue]) -> JSONValue
  ) -> Evaluated {
    if values.contains(.unknown) { return .unknown }
    let known = values.compactMap { if case .value(let value) = $0 { value } else { nil } }
    if known.count == values.count { return .value(make(known)) }
    return .reached([tag: .array(values.map { $0.tagged ?? .null })])
  }

  /// An operator applied when its operands are known, or kept as `{"op": …}`.
  static func apply(
    _ name: String, _ values: [Evaluated], at location: SourceLocation,
    _ operate: ([JSONValue]) throws(Problem) -> JSONValue
  ) throws(Problem) -> Evaluated {
    if values.contains(.unknown) { return .unknown }
    let known = values.compactMap { if case .value(let value) = $0 { value } else { nil } }
    if known.count == values.count { return .value(try operate(known)) }
    return .reached(["op": .string(name), "args": .array(values.map { $0.tagged ?? .null })])
  }
}

/// The operators on known values (docs/wrappfile/value-expressions.md § "Expressions",
/// docs/wrappfile/types.md § "Values" - nothing is converted).
package enum Operators {
  package static func apply(
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: SourceLocation
  ) throws(Problem) -> JSONValue {
    switch binary {
    case .or, .and:
      guard let one = left.boolValue, let other = right.boolValue else {
        throw wrong(binary, "two booleans", left, right, at: location)
      }
      return .bool(binary == .or ? one || other : one && other)
    case .equal: return .bool(left == right)
    case .notEqual: return .bool(left != right)
    case .less, .lessOrEqual, .greater, .greaterOrEqual:
      return try order(binary, left, right, at: location)
    case .isIn, .has:
      return try membership(binary, left, right, at: location)
    case .add:
      switch (left, right) {
      case (.number(let one), .number(let other)): return try number(one + other, at: location)
      case (.string(let one), .string(let other)): return .string(one + other)
      case (.array(let one), .array(let other)): return .array(one + other)
      default: throw wrong(binary, "two numbers, two texts or two lists", left, right, at: location)
      }
    case .subtract, .multiply, .divide, .remainder:
      return try arithmetic(binary, left, right, at: location)
    }
  }

  /// `<`, `<=`, `>`, `>=`: numbers only, as text isn't ordered.
  private static func order(
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: SourceLocation
  ) throws(Problem) -> JSONValue {
    guard let one = left.numberValue, let other = right.numberValue else {
      throw wrong(binary, "two numbers", left, right, at: location)
    }
    switch binary {
    case .less: return .bool(one < other)
    case .lessOrEqual: return .bool(one <= other)
    case .greater: return .bool(one > other)
    default: return .bool(one >= other)
    }
  }

  /// `IN`, an item in a list or a key in an object; `HAS`, text in text or an item in a list.
  private static func membership(
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: SourceLocation
  ) throws(Problem) -> JSONValue {
    if binary == .isIn {
      if let items = right.arrayValue { return .bool(items.contains(left)) }
      if let object = right.objectValue, let key = left.stringValue {
        return .bool(object[key] != nil)
      }
      throw wrong(binary, "an item and a list, or text and an object", left, right, at: location)
    }
    if let text = left.stringValue, let part = right.stringValue {
      return .bool(part.isEmpty || text.contains(part))
    }
    if let items = left.arrayValue { return .bool(items.contains(right)) }
    throw wrong(binary, "text and text, or a list and an item", left, right, at: location)
  }

  private static func arithmetic(
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: SourceLocation
  ) throws(Problem) -> JSONValue {
    guard let one = left.numberValue, let other = right.numberValue else {
      throw wrong(binary, "two numbers", left, right, at: location)
    }
    switch binary {
    case .subtract: return try number(one - other, at: location)
    case .multiply: return try number(one * other, at: location)
    default:
      guard other != 0 else {
        throw Problem(
          check: "divide-by-zero", message: "\(left) \(binary.rawValue) 0 divides by zero",
          location: location)
      }
      return try number(
        binary == .divide ? one / other : one.truncatingRemainder(dividingBy: other),
        at: location)
    }
  }

  package static func not(_ value: JSONValue, at location: SourceLocation) throws(Problem)
    -> JSONValue
  {
    guard let bool = value.boolValue else {
      throw Problem(
        check: "wrong-operand", message: "NOT takes a boolean, not \(value.kindName) \(value)",
        location: location)
    }
    return .bool(!bool)
  }

  package static func negate(_ value: JSONValue, at location: SourceLocation) throws(Problem)
    -> JSONValue
  {
    guard let number = value.numberValue else {
      throw Problem(
        check: "wrong-operand", message: "- takes a number, not \(value.kindName) \(value)",
        location: location)
    }
    return .number(number == 0 ? 0 : -number)
  }

  /// A field or key of an object, or an item of a list by its position from 0
  /// (docs/wrappfile/value-expressions.md § "Values").
  package static func index(
    _ base: JSONValue, _ key: JSONValue, at location: SourceLocation, reading name: String
  ) throws(Problem) -> JSONValue {
    switch (base, key) {
    case (.object(let object), .string(let field)):
      guard let value = object[field] else {
        let fields = object.keys.sorted().joined(separator: ", ")
        throw Problem(
          check: "missing-key",
          message: "\(name) has no key \(field)\(fields.isEmpty ? "" : ": it has \(fields)")",
          location: location)
      }
      return value
    case (.array(let items), .number):
      guard let position = key.intValue, position >= 0 else {
        throw Problem(
          check: "wrong-operand",
          message: "a list's item is read by its position, a whole number from 0, not \(key)",
          location: location)
      }
      guard position < items.count else {
        throw Problem(
          check: "missing-key",
          message: "\(name) has \(items.count) item\(items.count == 1 ? "" : "s"), so none at "
            + "\(position)", location: location)
      }
      return items[position]
    default:
      throw Problem(
        check: "wrong-operand",
        message: "\(name) is \(base.kindName) \(base), which has no key \(key)",
        location: location)
    }
  }

  private static func number(_ value: Double, at location: SourceLocation) throws(Problem)
    -> JSONValue
  {
    guard value.isFinite else {
      throw Problem(
        check: "wrong-operand", message: "the number is too large to be a value",
        location: location)
    }
    return .number(value == 0 ? 0 : value)
  }

  private static func wrong(
    _ binary: BinaryOperator, _ takes: String, _ left: JSONValue, _ right: JSONValue,
    at location: SourceLocation
  ) -> Problem {
    Problem(
      check: "wrong-operand",
      message: "\(binary.rawValue) takes \(takes), not \(left.kindName) \(left) and "
        + "\(right.kindName) \(right): nothing is converted",
      location: location)
  }
}

extension String {
  /// The word with `a` or `an` before it, for a message: `a list`, `an object`.
  var withArticle: String {
    let vowel = first.map { "aeiou".contains($0.lowercased()) } ?? false
    return (vowel ? "an " : "a ") + self
  }
}
