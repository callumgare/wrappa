import Foundation
import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

/// What an expression works out to where it's read
/// (docs/execution-model.md § "When a value is known").
package enum Evaluated: Sendable, Hashable {
  /// Known when planned.
  case value(JSONValue)
  /// Known only when reached: the expression, as planning.md's tagged JSON, the known
  /// parts filled in
  /// (docs/formats/plan.md § "A launch's nodes" - `{"read": …}`, `{"op": …}`).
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
/// read (docs/wrapp/value-expressions.md).
package protocol ValueEnvironment: AnyObject {
  /// A lookup's base, `namespace.name`, without its path: its value, or a problem
  /// (`undeclared-name`, `missing-input`, `var-not-set`, …).
  func read(_ lookup: Lookup, at location: SourceLocation) throws(Problem) -> Evaluated

  /// Whether a read known only when reached (`event.done`) is text a regex found, with no
  /// kind of its own.
  func isFoundText(_ read: String) -> Bool
}

extension ValueEnvironment {
  package func isFoundText(_ read: String) -> Bool { false }
}

/// Works expressions out (docs/wrapp/value-expressions.md § "Expressions"). Every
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
      if values.contains(.unknown) { return .unknown }
      let known = values.compactMap { if case .value(let value) = $0 { value } else { nil } }
      if known.count == values.count {
        return .value(.object(Dictionary(uniqueKeysWithValues: zip(keys, known))))
      }
      // docs/formats/plan.md § "A launch's nodes" - `{"object": { "<key>": … }}`.
      return .reached([
        "object": .object(
          Dictionary(uniqueKeysWithValues: zip(keys, values.map { $0.tagged ?? .null })))
      ])
    case .not(let operand):
      let value = try evaluate(operand)
      try checkFoundText([value], of: "NOT", takesText: false, at: location)
      return try Self.apply("NOT", [value], at: location) { values throws(Problem) in
        try lifting { () throws(ValueProblem) in try Operators.not(values[0], at: location.plan) }
      }
    case .negate(let operand):
      let value = try evaluate(operand)
      try checkFoundText([value], of: "-", takesText: false, at: location)
      return try Self.apply("-", [value], at: location) { values throws(Problem) in
        try lifting { () throws(ValueProblem) in
          try Operators.negate(values[0], at: location.plan)
        }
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
        try checkFoundText(
          values, of: binary.rawValue, takesText: Self.takesText(binary, values), at: at)
        value = try Self.apply(binary.rawValue, values, at: at) { known throws(Problem) in
          try lifting { () throws(ValueProblem) in
            try Operators.apply(binary, known[0], known[1], at: at.plan)
          }
        }
      }
      return value
    }
  }

  /// Text a regex found is text in an operator, so one that takes numbers, or compares it to
  /// something that isn't text, can never work: it's an error when planned, not left for
  /// when the line is found (docs/wrapp/variables-and-signals.md § "A trigger's data").
  private func checkFoundText(
    _ values: [Evaluated], of name: String, takesText: Bool, at location: SourceLocation
  ) throws(Problem) {
    guard !takesText else { return }
    let found = values.compactMap { value -> String? in
      guard case .reached(let expression) = value, let read = expression["read"]?.stringValue,
        environment.isFoundText(read)
      else { return nil }
      return read
    }
    guard let read = found.first else { return }
    throw Problem(
      check: "wrong-operand",
      message: "\(read) is text its regex found, so \(name) can't take it as anything "
        + "else: give it a kind first, with a SIGNAL's FIELD, a TRIGGER's option or a SET",
      location: location)
  }

  /// Whether an operator can take text among these operands, as far as they're known.
  private static func takesText(_ binary: BinaryOperator, _ values: [Evaluated]) -> Bool {
    switch binary {
    case .less, .lessOrEqual, .greater, .greaterOrEqual, .subtract, .multiply, .divide,
      .remainder, .and, .or:
      false
    case .equal, .notEqual, .add:
      // An optional group left out is `null`, which `==` may look for.
      values.allSatisfy {
        guard case .value(let known) = $0 else { return true }
        return known.stringValue != nil || (known == .null && binary != .add)
      }
    case .isIn, .has: true
    }
  }

  /// A quoted text, or a word with `${…}` and anything else in it: text, each value read
  /// into it written as text (docs/wrapp/types.md § "A value in a word").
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

  /// A value read into text (docs/wrapp/types.md § "A value in a word"), as
  /// `ValueText` writes it.
  package static func text(of value: JSONValue, at location: SourceLocation) throws(Problem)
    -> String
  {
    try lifting { () throws(ValueProblem) in try ValueText.text(of: value, at: location.plan) }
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
        value = .value(
          try lifting { () throws(ValueProblem) in
            try Operators.index(base, known, at: location.plan, reading: readName)
          })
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

/// A value's problem, as the planner reports it.
func lifting<T>(_ body: () throws(ValueProblem) -> T) throws(Problem) -> T {
  do {
    return try body()
  } catch {
    throw Problem(error)
  }
}

extension Problem {
  /// A value's problem, its place the syntax tree's.
  package init(_ problem: ValueProblem) {
    self.init(
      check: problem.check, message: problem.message,
      location: SourceLocation(
        file: problem.at.file, line: problem.at.line, column: problem.at.column))
  }
}

extension SourceLocation {
  /// The place as the plan's JSON, and what reads it, give it.
  package var plan: PlanLocation { PlanLocation(file: file, line: line, column: column) }
}
