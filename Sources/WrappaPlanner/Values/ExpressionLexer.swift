import WrappaExtensionKit
import WrappaSyntax

/// A token of an expression (docs/wrapp/value-expressions.md § "Expressions").
struct ExpressionToken: Equatable {
  enum Kind: Equatable {
    /// Letters, digits, `-` and `_`, starting with a letter or `_`: a name, an operator
    /// word (`AND`), or `true`, `false` or `null`.
    case name(String)
    case number(Double)
    /// A quoted text: its pieces, a `${…}`'s expression kept as text to parse.
    case quoted([QuotedPiece])
    /// `==`, `::`, `${`, `(`, …
    case symbol(String)
    case end
  }

  /// A piece of a quoted text.
  enum QuotedPiece: Equatable {
    case text(String)
    case value(Expression)
  }

  var kind: Kind
  var location: SourceLocation

  /// The token's name, upper-cased, when it's a name: for operator words, which are
  /// case-insensitive.
  var word: String? {
    if case .name(let name) = kind { name.uppercased() } else { nil }
  }

  func isSymbol(_ symbol: String) -> Bool { kind == .symbol(symbol) }
}

/// Splits an expression's text into tokens, each with where it is.
struct ExpressionLexer {
  let characters: [Unicode.Scalar]
  /// Where each Unicode scalar is: the expression continues onto a further line after each
  /// line break in its text.
  let locations: [SourceLocation]
  var index = 0

  init(_ expression: Expression) {
    characters = Array(expression.text.unicodeScalars)
    var locations: [SourceLocation] = []
    var location = expression.location
    for character in characters {
      locations.append(location)
      if character == "\n" {
        location.line += 1
        location.column = 1
      } else {
        location.column += 1
      }
    }
    locations.append(location)
    self.locations = locations
  }

  /// The two-character symbols, tried before one-character ones.
  static let pairs: Set<String> = ["==", "!=", "<=", ">=", "::", "${"]
  static let singles: Set<Unicode.Scalar> = [
    "<", ">", "+", "-", "*", "/", "%", "(", ")", "[", "]", "{", "}", ",", ":", ".", "=", "!",
  ]

  mutating func tokens() throws(Problem) -> [ExpressionToken] {
    var tokens: [ExpressionToken] = []
    while true {
      while index < characters.count, characters[index].isWhitespace { index += 1 }
      let location = locations[index]
      guard index < characters.count else {
        tokens.append(ExpressionToken(kind: .end, location: location))
        return tokens
      }
      tokens.append(ExpressionToken(kind: try next(), location: location))
    }
  }

  private mutating func next() throws(Problem) -> ExpressionToken.Kind {
    let character = characters[index]
    if character == "\"" { return try quoted() }
    // docs/wrapp/syntax.md § "Names' rules" - a letter in a name is an ASCII one.
    if character.isASCIIName && !character.isNumber { return .name(name()) }
    if character.isASCII && character.isNumber { return try number() }
    if index + 1 < characters.count,
      Self.pairs.contains(String(scalars: [character, characters[index + 1]]))
    {
      index += 2
      return .symbol(String(scalars: [character, characters[index - 1]]))
    }
    if character == "$" {
      throw Problem(
        check: "bad-dollar",
        message: "A `$` here must start `${…}`, which reads a value, or be written `$$` for a "
          + "`$` itself.", location: locations[index])
    }
    guard Self.singles.contains(character) else {
      throw Problem(
        check: "bad-expression", message: "`\(character)` isn't part of an expression",
        location: locations[index])
    }
    index += 1
    return .symbol(String(character))
  }

  /// A name keeps its dashes: a `-` followed by a letter, digit or `_` is part of it
  /// (docs/wrapp/value-expressions.md § "Expressions" - `state.running-jobs`).
  private mutating func name() -> String {
    var name = ""
    while index < characters.count {
      let character = characters[index]
      if character.isASCIIName {
        name.unicodeScalars.append(character)
      } else if character == "-", index + 1 < characters.count, characters[index + 1].isASCIIName {
        name.unicodeScalars.append(character)
      } else {
        break
      }
      index += 1
    }
    return name
  }

  /// A number as JSON writes one: digits, a fraction, an exponent.
  private mutating func number() throws(Problem) -> ExpressionToken.Kind {
    let start = index
    func digits() {
      while index < characters.count, characters[index].isASCII, characters[index].isNumber {
        index += 1
      }
    }
    digits()
    if index + 1 < characters.count, characters[index] == ".",
      characters[index + 1].isASCII, characters[index + 1].isNumber
    {
      index += 1
      digits()
    }
    if index < characters.count, characters[index] == "e" || characters[index] == "E" {
      index += 1
      if index < characters.count, characters[index] == "+" || characters[index] == "-" {
        index += 1
      }
      digits()
    }
    let text = String(scalars: characters[start..<index])
    // JSON writes no leading zero before another digit: `01` isn't a number.
    let leadingZero = text.count > 1 && text.hasPrefix("0") && characters[start + 1].isNumber
    guard !leadingZero, let value = Double(text), value.isFinite else {
      throw Problem(
        check: "bad-expression", message: "`\(text)` isn't a number", location: locations[start])
    }
    if let problem = JSONValue.tooLarge(value, written: text, at: locations[start]) {
      throw problem
    }
    return .number(value)
  }

  /// A quoted text: `""` is a quote, `$$` a `$`, and `${…}` reads a value, its own quotes
  /// not ending the text (docs/wrapp/syntax.md § "After `=`" - no other escapes).
  private mutating func quoted() throws(Problem) -> ExpressionToken.Kind {
    let open = locations[index]
    index += 1
    var pieces: [ExpressionToken.QuotedPiece] = []
    var text = ""
    while index < characters.count {
      let character = characters[index]
      switch character {
      case "\"" where index + 1 < characters.count && characters[index + 1] == "\"":
        text.append("\"")
        index += 2
      case "\"":
        index += 1
        if text.hasSuffix("\\"), index < characters.count,
          !characters[index].isWhitespace,
          !",)]}+-*/%=!<>:".unicodeScalars.contains(characters[index])
        {
          // docs/wrapp/syntax.md § "After `=`" - lint points at a `\"`, which JSON
          // would read as a quote. One ending the text is a path's `\` (`"C:\Games\"`).
          throw Problem(
            check: "escaped-quote",
            message: "A quote in quoted text is written \"\", not \\\": the `\\` is an "
              + "ordinary character here, so this quote ends the text.",
            location: locations[index - 2])
        }
        if !text.isEmpty || pieces.isEmpty { pieces.append(.text(text)) }
        return .quoted(pieces)
      case "$" where index + 1 < characters.count && characters[index + 1] == "$":
        text.append("$")
        index += 2
      case "$" where index + 1 < characters.count && characters[index + 1] == "{":
        if !text.isEmpty { pieces.append(.text(text)) }
        text = ""
        pieces.append(.value(try valueInQuotes()))
      case "$":
        throw Problem(
          check: "bad-dollar",
          message: "A `$` here must start `${…}`, which reads a value, or be written `$$` for "
            + "a `$` itself.", location: locations[index])
      default:
        text.unicodeScalars.append(character)
        index += 1
      }
    }
    throw Problem(
      check: "unclosed-quote", message: "This quote isn't closed.", location: open)
  }

  /// A `${…}` in quoted text, to its matching `}`: brackets in it counted, and quoted text
  /// in it skipped.
  private mutating func valueInQuotes() throws(Problem) -> Expression {
    let open = locations[index]
    index += 2
    let start = index
    var depth = 1
    var inQuote = false
    while index < characters.count {
      let character = characters[index]
      index += 1
      if inQuote {
        inQuote = character != "\""
      } else if character == "\"" {
        inQuote = true
      } else if "([{".unicodeScalars.contains(character) {
        depth += 1
      } else if ")]}".unicodeScalars.contains(character) {
        depth -= 1
        if depth == 0 {
          return Expression(
            text: String(scalars: characters[start..<index - 1]), location: locations[start])
        }
      }
    }
    throw Problem(
      check: "unclosed-bracket", message: "This `${` isn't closed by a `}`.", location: open)
  }
}

extension Unicode.Scalar {
  /// A character a name is made of, besides its dashes: an ASCII letter, digit or `_`.
  var isASCIIName: Bool { isASCII && (isLetter || isNumber || self == "_") }
}

extension JSONValue {
  /// The first whole number a value can't tell from its neighbour: 2^53, as a value is a double.
  static let firstInexact: Double = 9_007_199_254_740_992

  /// A number of ±2^53 or beyond, which a double can't keep exactly, refused
  /// rather than rounded (docs/wrapp/types.md § "Values").
  static func tooLarge(_ value: Double, written: String, at location: SourceLocation?) -> Problem? {
    guard abs(value) >= firstInexact else { return nil }
    return Problem(
      check: "number-too-large",
      message: "\(written) is ±2^53 (9007199254740992) or beyond, so it can't be kept exactly: "
        + "write it as text", location: location)
  }
}
