import WrappaExtensionKit
import WrappaSyntax
import WrappaValues

/// Parses an expression by value-expressions.md's grammar
/// (docs/wrappfile/value-expressions.md § "Expressions"):
///
/// ```text
/// expression := or
/// or         := and ( "OR" and )*
/// and        := not ( "AND" not )*
/// not        := "NOT" not | compare
/// compare    := sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "IN" | "HAS" ) sum ]
/// sum        := product ( ( "+" | "-" ) product )*
/// product    := unary ( ( "*" | "/" | "%" ) unary )*
/// unary      := "-" unary | operand
/// operand    := lookup | literal | "(" expression ")" | list | object
/// ```
///
/// A `${…}` written where a whole expression is expected means the same as without it.
package struct ExpressionParser {
  var tokens: [ExpressionToken]
  var position = 0
  /// How deep brackets, `${…}`, `NOT` and `-` nest here, counting the expressions it's in.
  var depth = 0
  /// How many operators it has joined so far.
  var operators = 0
  /// What reads as written but may not be what was meant: a `-` between two names
  /// without spaces (`dash-between-names`).
  package private(set) var warnings: [Problem] = []

  /// The namespaces a value is read through (docs/wrappfile/value-expressions.md).
  package static let namespaces: Set<String> = [
    "input", "param", "handler", "const", "state", "signal", "process", "store", "error",
    "platform",
  ]

  /// Parses an expression, with the warnings it gives.
  package static func parse(_ expression: Expression, depth: Int = 0) throws(Problem) -> (
    ValueExpression, warnings: [Problem]
  ) {
    var lexer = ExpressionLexer(expression)
    var parser = ExpressionParser(tokens: try lexer.tokens(), depth: depth)
    guard parser.current.kind != .end else {
      throw Problem(
        check: "bad-expression", message: "an expression is needed here",
        location: expression.location)
    }
    let parsed = try parser.expression()
    guard parser.current.kind == .end else {
      throw parser.unexpected("after the expression")
    }
    return (parsed, parser.warnings)
  }

  var current: ExpressionToken { tokens[position] }

  mutating func advance() { position = min(position + 1, tokens.count - 1) }

  func unexpected(_ place: String) -> Problem {
    let what: String
    switch current.kind {
    case .end: what = "the expression ends"
    case .name(let name): what = "`\(name)` comes"
    case .number(let number): what = "`\(JSONValue.number(number))` comes"
    case .quoted: what = "a quoted text comes"
    case .symbol("="):
      return Problem(
        check: "bad-expression", message: "`=` only assigns: `==` compares",
        location: current.location)
    case .symbol(let symbol): what = "`\(symbol)` comes"
    }
    return Problem(
      check: "bad-expression", message: "\(what) \(place), where it can't",
      location: current.location)
  }

  /// How deep an expression may nest, as blocks may (`too-deep`): deeper, it's refused
  /// rather than read, so nothing recurses past it on a task's small stack.
  static let deepest = 64
  /// How many operators one expression may join.
  static let longest = 1000

  /// Goes one level deeper, or fails past `deepest`.
  mutating func enter() throws(Problem) {
    depth += 1
    guard depth <= Self.deepest else {
      throw Problem(
        check: "too-deep",
        message: "the expression nests more than \(Self.deepest) deep here: wrappa reads no "
          + "deeper", location: current.location)
    }
  }

  /// Joins two operands by an operator, at the operator, or fails past `longest`.
  mutating func joined(
    _ binary: BinaryOperator, _ left: ValueExpression, _ right: ValueExpression,
    at location: SourceLocation
  ) throws(Problem) -> ValueExpression {
    operators += 1
    guard operators <= Self.longest else {
      throw Problem(
        check: "too-deep",
        message: "the expression joins more than \(Self.longest) operators: wrappa reads no "
          + "longer", location: location)
    }
    return ValueExpression(.binary(binary, left, right), at: location)
  }

  mutating func expect(_ symbol: String, _ place: String) throws(Problem) {
    guard current.isSymbol(symbol) else { throw unexpected("where `\(symbol)` \(place)") }
    advance()
  }

  // MARK: Operators

  mutating func expression() throws(Problem) -> ValueExpression {
    var left = try and()
    while current.word == "OR" {
      let location = current.location
      advance()
      left = try joined(.or, left, try and(), at: location)
    }
    return left
  }

  private mutating func and() throws(Problem) -> ValueExpression {
    var left = try not()
    while current.word == "AND" {
      let location = current.location
      advance()
      left = try joined(.and, left, try not(), at: location)
    }
    return left
  }

  private mutating func not() throws(Problem) -> ValueExpression {
    guard current.word == "NOT" else { return try compare() }
    let location = current.location
    advance()
    try enter()
    defer { depth -= 1 }
    return ValueExpression(.not(try not()), at: location)
  }

  private mutating func compare() throws(Problem) -> ValueExpression {
    let left = try sum()
    let comparisons: [BinaryOperator] = [
      .equal, .notEqual, .less, .lessOrEqual, .greater, .greaterOrEqual, .isIn, .has,
    ]
    guard let found = comparisons.first(where: { matches($0) }) else { return left }
    let location = current.location
    advance()
    return try joined(found, left, try sum(), at: location)
  }

  private mutating func sum() throws(Problem) -> ValueExpression {
    var left = try product()
    while let found = [BinaryOperator.add, .subtract].first(where: { matches($0) }) {
      let location = current.location
      advance()
      left = try joined(found, left, try product(), at: location)
    }
    return left
  }

  private mutating func product() throws(Problem) -> ValueExpression {
    var left = try unary()
    while let found = [BinaryOperator.multiply, .divide, .remainder].first(where: { matches($0) }) {
      let location = current.location
      advance()
      left = try joined(found, left, try unary(), at: location)
    }
    return left
  }

  private mutating func unary() throws(Problem) -> ValueExpression {
    guard current.isSymbol("-") else { return try operand() }
    let location = current.location
    advance()
    try enter()
    defer { depth -= 1 }
    return ValueExpression(.negate(try unary()), at: location)
  }

  /// Whether the current token is an operator: a symbol, or a word in any case
  /// (docs/wrappfile/value-expressions.md § "Expressions" - operators are case-insensitive).
  private func matches(_ binary: BinaryOperator) -> Bool {
    switch binary {
    case .isIn, .has, .and, .or: current.word == binary.rawValue
    default: current.isSymbol(binary.rawValue)
    }
  }

  // MARK: Operands

  private mutating func operand() throws(Problem) -> ValueExpression {
    let location = current.location
    switch current.kind {
    case .number(let number):
      advance()
      return ValueExpression(.literal(.number(number)), at: location)
    case .quoted(let pieces):
      advance()
      return ValueExpression(.text(try Self.parts(of: pieces, depth: depth + 1)), at: location)
    case .name:
      return try named()
    case .symbol("("):
      advance()
      try enter()
      defer { depth -= 1 }
      let inner = try expression()
      try expect(")", "closes the bracket")
      return inner
    case .symbol("${"):
      // docs/wrappfile/value-expressions.md § "Expressions" - writing `${…}` where a
      // whole expression is expected means the same.
      advance()
      try enter()
      defer { depth -= 1 }
      let inner = try expression()
      try expect("}", "closes the `${`")
      return inner
    case .symbol("["):
      try enter()
      defer { depth -= 1 }
      return try list()
    case .symbol("{"):
      try enter()
      defer { depth -= 1 }
      return try object()
    default:
      throw unexpected("where a value should")
    }
  }

  /// A quoted text's pieces, each `${…}` in it parsed.
  static func parts(of pieces: [ExpressionToken.QuotedPiece], depth: Int = 0) throws(Problem)
    -> [TextPart]
  {
    var parts: [TextPart] = []
    for piece in pieces {
      switch piece {
      case .text(let text): parts.append(.text(text))
      case .value(let expression):
        guard depth <= deepest else {
          throw Problem(
            check: "too-deep",
            message: "the expression nests more than \(deepest) deep here: wrappa reads no deeper",
            location: expression.location)
        }
        parts.append(.value(try parse(expression, depth: depth).0))
      }
    }
    return parts
  }

  /// `true`, `false` or `null` in any case, or a lookup.
  private mutating func named() throws(Problem) -> ValueExpression {
    guard case .name(let name) = current.kind else { throw unexpected("where a name should") }
    let location = current.location
    let next = tokens[min(position + 1, tokens.count - 1)]
    if !next.isSymbol(".") && !next.isSymbol("::") {
      // docs/wrappfile/syntax.md § "Case" - read in any case.
      switch name.lowercased() {
      case "true": advance(); return ValueExpression(.literal(true), at: location)
      case "false": advance(); return ValueExpression(.literal(false), at: location)
      case "null": advance(); return ValueExpression(.literal(.null), at: location)
      default:
        if ["AND", "OR", "NOT", "IN", "HAS"].contains(name.uppercased()) {
          throw unexpected("where a value should")
        }
        throw Problem(
          check: "undeclared-name",
          message: "`\(name)` names nothing: a value is read through its namespace, as "
            + "`const.\(name)` or `state.\(name)`", location: location)
      }
    }
    return ValueExpression(.lookup(try lookup()), at: location)
  }

  /// `name ("::" name)* "." name ("." name | "[" expression "]")*`.
  private mutating func lookup() throws(Problem) -> Lookup {
    var names: [String] = [try segment()]
    while current.isSymbol("::") {
      advance()
      names.append(try segment())
    }
    try expect(".", "follows a namespace")
    let name = try segment()
    var path: [Lookup.Accessor] = []
    while true {
      if current.isSymbol(".") {
        advance()
        path.append(.field(try segment()))
      } else if current.isSymbol("[") {
        advance()
        try enter()
        path.append(.key(try expression()))
        depth -= 1
        try expect("]", "closes the bracket")
      } else {
        break
      }
    }
    return Lookup(
      modules: Array(names.dropLast()), namespace: names.last!, name: name, path: path)
  }

  /// A name in a lookup. One with a namespace after a dash, followed by `.`, reads as
  /// subtraction meant without spaces: lint warns
  /// (docs/wrappfile/value-expressions.md § "Expressions").
  private mutating func segment() throws(Problem) -> String {
    guard case .name(let name) = current.kind else { throw unexpected("where a name should") }
    let location = current.location
    advance()
    let parts = name.split(separator: "-").dropFirst()
    if (current.isSymbol(".") || current.isSymbol("::"))
      && parts.contains(where: { Self.namespaces.contains($0.lowercased()) })
    {
      warnings.append(
        Problem(
          check: "dash-between-names",
          message: "`\(name)` is one name, as names keep their dashes: to subtract, put a "
            + "space on each side of the `-`.", location: location))
    }
    return name
  }

  private mutating func list() throws(Problem) -> ValueExpression {
    let location = current.location
    advance()
    var items: [ValueExpression] = []
    while !current.isSymbol("]") {
      items.append(try expression())
      guard current.isSymbol(",") else { break }
      advance()
    }
    try expect("]", "closes the list")
    return ValueExpression(.list(items), at: location)
  }

  /// `{ [ entry ( "," entry )* [","] ] }`, a key bare or quoted: a key by where it is
  /// (docs/wrappfile/syntax.md § "After `=`").
  private mutating func object() throws(Problem) -> ValueExpression {
    let location = current.location
    advance()
    var entries: [ObjectEntry] = []
    while !current.isSymbol("}") {
      let key: String
      switch current.kind {
      case .name(let name): key = name
      case .quoted(let pieces):
        guard pieces.count == 1, case .text(let text) = pieces[0] else {
          throw Problem(
            check: "bad-expression", message: "an object's key is written out, never read",
            location: current.location)
        }
        key = text
      default: throw unexpected("where an object's key should")
      }
      if entries.contains(where: { $0.key == key }) {
        throw Problem(
          check: "bad-expression", message: "the key \(key) is given twice",
          location: current.location)
      }
      advance()
      try expect(":", "follows a key")
      entries.append(ObjectEntry(key: key, value: try expression()))
      guard current.isSymbol(",") else { break }
      advance()
    }
    try expect("}", "closes the object")
    return ValueExpression(.object(entries), at: location)
  }
}
