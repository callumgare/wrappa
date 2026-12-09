import WrappaExtensionKit
import WrappaSyntax

/// An expression, parsed: what a `${…}` holds, and what follows ` = ` or makes an `IF`'s
/// condition (docs/wrappfile/value-expressions.md § "Expressions").
package struct ValueExpression: Sendable, Hashable {
  package indirect enum Form: Sendable, Hashable {
    /// A value written in it: a number, `true`, `false` or `null`.
    case literal(JSONValue)
    /// A quoted text, which may read values into itself with `${…}`.
    case text([TextPart])
    /// A value read by its name: `state.attempt`, `wine::const.bin`, `const.patches[x].url`.
    case lookup(Lookup)
    /// A list, each item an expression.
    case list([ValueExpression])
    /// An object, each field's value an expression, in the order written.
    case object([ObjectEntry])
    /// `NOT <expression>`.
    case not(ValueExpression)
    /// `-<expression>`.
    case negate(ValueExpression)
    /// An operator between two expressions.
    case binary(BinaryOperator, ValueExpression, ValueExpression)
  }

  package var form: Form
  /// Where it starts; an operator's, where the operator is, so a problem with it points
  /// there.
  package var location: SourceLocation

  package init(_ form: Form, at location: SourceLocation) {
    self.form = form
    self.location = location
  }
}

/// A piece of a quoted text, or of a word with `${…}` and anything else in it.
package enum TextPart: Sendable, Hashable {
  case text(String)
  case value(ValueExpression)
}

/// A field of an object written in an expression.
package struct ObjectEntry: Sendable, Hashable {
  package var key: String
  package var value: ValueExpression
}

/// `name ("::" name)* "." name ("." name | "[" expression "]")*`: a value read through
/// its namespace, a module's through the module's name.
package struct Lookup: Sendable, Hashable, CustomStringConvertible {
  /// The modules it's read through, outermost first; empty for the file's own.
  package var modules: [String]
  /// `input`, `const`, `state`, `param`, `platform`, …
  package var namespace: String
  /// The name declared in the namespace.
  package var name: String
  /// What's read from its value after it: fields, and keys in brackets.
  package var path: [Accessor]

  /// A field after a `.`, or a key worked out in brackets.
  package enum Accessor: Sendable, Hashable {
    case field(String)
    case key(ValueExpression)
  }

  /// `namespace.name`, a module's with its modules: what a `{"read": …}` names.
  package var base: String {
    (modules.map { $0 + "::" }.joined()) + namespace + "." + name
  }

  package var description: String { base }
}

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

extension ValueExpression {
  /// Every lookup in it, in the order written, those in brackets and quoted text too. It's
  /// walked with a stack, not recursed into, as an operator chain can be long.
  package var lookups: [Lookup] { located.map(\.lookup) }

  /// Every lookup in it with where it's written, in the order written.
  package var located: [(lookup: Lookup, location: SourceLocation)] {
    var found: [(lookup: Lookup, location: SourceLocation)] = []
    var pending: [ValueExpression] = [self]
    while let expression = pending.popLast() {
      // Pushed in reverse, so they come off the stack in the order written.
      var children: [ValueExpression] = []
      switch expression.form {
      case .literal: break
      case .text(let parts):
        for case .value(let value) in parts { children.append(value) }
      case .lookup(let lookup):
        found.append((lookup, expression.location))
        for case .key(let key) in lookup.path { children.append(key) }
      case .list(let items): children = items
      case .object(let entries): children = entries.map(\.value)
      case .not(let operand), .negate(let operand): children = [operand]
      case .binary(_, let left, let right): children = [left, right]
      }
      pending += children.reversed()
    }
    return found
  }
}
