import WrappaExtensionKit

/// The operators between two operands, as the tagged JSON names them.
/// See docs/wrappfile/value-expressions.md § "Expressions".
package enum BinaryOperator: String, Sendable, Hashable, CaseIterable {
  case or = "OR"
  case and = "AND"
  case equal = "=="
  case notEqual = "!="
  case less = "<"
  case lessOrEqual = "<="
  case greater = ">"
  case greaterOrEqual = ">="
  case isIn = "IN"
  case has = "HAS"
  case add = "+"
  case subtract = "-"
  case multiply = "*"
  case divide = "/"
  case remainder = "%"
}

/// The operators on known values (docs/wrappfile/value-expressions.md § "Expressions",
/// docs/wrappfile/types.md § "Values" - nothing is converted).
package enum Operators {
  package static func apply(
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: PlanLocation
  ) throws(ValueProblem) -> JSONValue {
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
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: PlanLocation
  ) throws(ValueProblem) -> JSONValue {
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
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: PlanLocation
  ) throws(ValueProblem) -> JSONValue {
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
    _ binary: BinaryOperator, _ left: JSONValue, _ right: JSONValue, at location: PlanLocation
  ) throws(ValueProblem) -> JSONValue {
    guard let one = left.numberValue, let other = right.numberValue else {
      throw wrong(binary, "two numbers", left, right, at: location)
    }
    switch binary {
    case .subtract: return try number(one - other, at: location)
    case .multiply: return try number(one * other, at: location)
    default:
      guard other != 0 else {
        throw ValueProblem(
          check: "divide-by-zero", message: "\(left) \(binary.rawValue) 0 divides by zero",
          at: location)
      }
      return try number(
        binary == .divide ? one / other : one.truncatingRemainder(dividingBy: other),
        at: location)
    }
  }

  package static func not(_ value: JSONValue, at location: PlanLocation) throws(ValueProblem)
    -> JSONValue
  {
    guard let bool = value.boolValue else {
      throw ValueProblem(
        check: "wrong-operand", message: "NOT takes a boolean, not \(value.kindName) \(value)",
        at: location)
    }
    return .bool(!bool)
  }

  package static func negate(_ value: JSONValue, at location: PlanLocation) throws(ValueProblem)
    -> JSONValue
  {
    guard let number = value.numberValue else {
      throw ValueProblem(
        check: "wrong-operand", message: "- takes a number, not \(value.kindName) \(value)",
        at: location)
    }
    return .number(number == 0 ? 0 : -number)
  }

  /// A field or key of an object, or an item of a list by its position from 0
  /// (docs/wrappfile/value-expressions.md § "Values").
  package static func index(
    _ base: JSONValue, _ key: JSONValue, at location: PlanLocation, reading name: String
  ) throws(ValueProblem) -> JSONValue {
    switch (base, key) {
    case (.object(let object), .string(let field)):
      guard let value = object[field] else {
        let fields = object.keys.sorted().joined(separator: ", ")
        throw ValueProblem(
          check: "missing-key",
          message: "\(name) has no key \(field)\(fields.isEmpty ? "" : ": it has \(fields)")",
          at: location)
      }
      return value
    case (.array(let items), .number):
      guard let position = key.intValue, position >= 0 else {
        throw ValueProblem(
          check: "wrong-operand",
          message: "a list's item is read by its position, a whole number from 0, not \(key)",
          at: location)
      }
      guard position < items.count else {
        throw ValueProblem(
          check: "missing-key",
          message: "\(name) has \(items.count) item\(items.count == 1 ? "" : "s"), so none at "
            + "\(position)", at: location)
      }
      return items[position]
    default:
      throw ValueProblem(
        check: "wrong-operand",
        message: "\(name) is \(base.kindName) \(base), which has no key \(key)",
        at: location)
    }
  }

  private static func number(_ value: Double, at location: PlanLocation) throws(ValueProblem)
    -> JSONValue
  {
    guard value.isFinite else {
      throw ValueProblem(
        check: "wrong-operand", message: "the number is too large to be a value",
        at: location)
    }
    return .number(value == 0 ? 0 : value)
  }

  private static func wrong(
    _ binary: BinaryOperator, _ takes: String, _ left: JSONValue, _ right: JSONValue,
    at location: PlanLocation
  ) -> ValueProblem {
    ValueProblem(
      check: "wrong-operand",
      message: "\(binary.rawValue) takes \(takes), not \(left.kindName) \(left) and "
        + "\(right.kindName) \(right): nothing is converted",
      at: location)
  }
}

/// Values written into text.
package enum ValueText {
  /// A value read into text: text as it is, a number, a boolean or `null` as JSON writes
  /// it, and a list or object an error, as it has no text of its own
  /// (docs/wrappfile/types.md § "A value in a word").
  package static func text(of value: JSONValue, at location: PlanLocation) throws(ValueProblem)
    -> String
  {
    switch value {
    case .string(let text): return text
    case .array, .object:
      throw ValueProblem(
        check: "value-not-text",
        message: "\(value.kindName.withArticle) has no text of its own, so it can't be read into "
          + "text: \(value)", at: location)
    default: return value.jsonText
    }
  }

}
