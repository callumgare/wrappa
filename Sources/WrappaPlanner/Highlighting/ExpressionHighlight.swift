import WrappaSyntax

// An expression's parts, as the expression lexer reads them (Values/ExpressionLexer.swift),
// but from the file's text and never failing: docs/wrapp/value-expressions.md
// § "Expressions" and docs/wrapp/syntax.md § "After `=`".

extension Highlighter {
  /// An expression from a location: to the line's end, continuing onto the next while a
  /// bracket is open or after a lone ` \`, up to `lastRow` and the `AS` at `stop`; or,
  /// when `toMatchingBracket`, from its opening bracket to its match.
  mutating func expression(
    from location: SourceLocation, lastRow: Int, stop: SourceLocation? = nil,
    toMatchingBracket: Bool = false
  ) {
    var scan = ExpressionHighlight(row: location.line - 1, column: location.column - 1)
    scan.toMatchingBracket = toMatchingBracket
    scan.stop = stop
    scan.run(in: &self, lastRow: lastRow)
  }
}

/// An expression's scan through the text.
struct ExpressionHighlight {
  var row: Int
  var column: Int
  /// Where it ends on its last row, if before the row's end: a `${…}`'s `}`.
  var endColumn: Int?
  /// Where an `AS <name>` ending the statement starts.
  var stop: SourceLocation?
  /// Whether it's an option's value, which ends at its opening bracket's match.
  var toMatchingBracket = false
  /// The open brackets, innermost last: `(`, `[`, `{`, or `$` for a `${`.
  var brackets: [Unicode.Scalar] = []
  /// Whether the last part was a `.`, so a name is a lookup's field.
  var afterDot = false

  init(row: Int, column: Int) {
    self.row = row
    self.column = column
  }

  /// The namespaces a value is read through, as the parser has them.
  static let namespaces = ExpressionParser.namespaces
  static let operatorWords: Set<String> = ["AND", "OR", "NOT", "IN", "HAS"]
  static let constants: Set<String> = ["TRUE", "FALSE", "NULL"]
  static let operatorPairs: Set<String> = ["==", "!=", "<=", ">="]
  static let operators: Set<Unicode.Scalar> = ["<", ">", "+", "-", "*", "/", "%", "!", "="]

  /// Scans a `${…}`'s expression, on one row, up to its `}` at `endColumn`.
  mutating func run(in highlighter: inout Highlighter, endRow: Int, endColumn: Int) {
    self.endColumn = endColumn
    run(in: &highlighter, lastRow: endRow)
  }

  /// Scans to the expression's end.
  mutating func run(in highlighter: inout Highlighter, lastRow: Int) {
    while row < highlighter.lines.count {
      let line = highlighter.lines[row]
      let limit = self.limit(line, lastRow: lastRow)
      if column >= limit {
        guard limit == line.count, !brackets.isEmpty,
          let next = highlighter.continuedRow(after: row, upTo: lastRow)
        else { return }
        (row, column) = (next, 0)
        continue
      }
      let character = line[column]
      if character.isBlank {
        column += 1
      } else if character == "#" && endColumn != nil {
        // In a `${…}` inside a word or a raw command, `#` is text, as the parser reads it.
        column += 1
      } else if character == "#" && (column == 0 || line[column - 1].isBlank) {
        highlighter.add(
          .comment, row: row, column: column, length: highlighter.trimmedEnd(row) - column)
        column = line.count
      } else if brackets.isEmpty && highlighter.isContinuation(row: row, column: column) {
        highlighter.add(.lineContinuation, row: row, column: column, length: 1)
        guard let next = highlighter.continuedRow(after: row, upTo: lastRow) else { return }
        (row, column) = (next, 0)
      } else if !part(character, line: line, limit: limit, in: &highlighter) {
        return
      }
    }
  }

  /// Where the scan stops on the current row.
  func limit(_ line: [Unicode.Scalar], lastRow: Int) -> Int {
    var limit = line.count
    if row == lastRow, let endColumn { limit = min(limit, endColumn) }
    if let stop, stop.line - 1 == row { limit = min(limit, stop.column - 1) }
    return limit
  }

  /// One part, from a character that isn't blank; false when the expression ends after it.
  mutating func part(
    _ character: Unicode.Scalar, line: [Unicode.Scalar], limit: Int,
    in highlighter: inout Highlighter
  ) -> Bool {
    let wasAfterDot = afterDot
    afterDot = false
    if character == "\"" {
      column = highlighter.quoted(row: row, from: column, end: limit)
    } else if character == "$" {
      dollar(line: line, limit: limit, in: &highlighter)
    } else if character.isASCII && character.isNumber {
      number(line: line, limit: limit, in: &highlighter)
    } else if character.isASCII && (character.isLetter || character == "_") {
      name(line: line, limit: limit, afterDot: wasAfterDot, in: &highlighter)
    } else if character.isOpeningBracket || character.isClosingBracket {
      return bracket(character, in: &highlighter)
    } else {
      symbol(character, line: line, limit: limit, in: &highlighter)
    }
    return true
  }

  mutating func dollar(line: [Unicode.Scalar], limit: Int, in highlighter: inout Highlighter) {
    if column + 1 < limit && line[column + 1] == "{" {
      highlighter.add(.interpolationBegin, row: row, column: column, length: 2)
      brackets.append("$")
      column += 2
    } else {
      highlighter.add(.invalid, row: row, column: column, length: 1)
      column += 1
    }
  }

  /// A bracket; false when it closes an option's value.
  mutating func bracket(_ character: Unicode.Scalar, in highlighter: inout Highlighter) -> Bool {
    if character.isOpeningBracket {
      brackets.append(character)
    } else if brackets.popLast() == "$" {
      highlighter.add(.interpolationEnd, row: row, column: column, length: 1)
    }
    column += 1
    return !(toMatchingBracket && brackets.isEmpty)
  }

  mutating func symbol(
    _ character: Unicode.Scalar, line: [Unicode.Scalar], limit: Int,
    in highlighter: inout Highlighter
  ) {
    let pair = column + 1 < limit ? String(scalars: [character, line[column + 1]]) : ""
    if Self.operatorPairs.contains(pair) {
      highlighter.add(.operator, row: row, column: column, length: 2)
      column += 2
    } else if pair == "::" {
      column += 2
    } else {
      if Self.operators.contains(character) {
        highlighter.add(.operator, row: row, column: column, length: 1)
      }
      afterDot = character == "."
      column += 1
    }
  }

  /// A number as JSON writes one: digits, a fraction, an exponent.
  mutating func number(line: [Unicode.Scalar], limit: Int, in highlighter: inout Highlighter) {
    let start = column
    func digits() {
      while column < limit, line[column].isASCII, line[column].isNumber { column += 1 }
    }
    digits()
    if column + 1 < limit, line[column] == ".", line[column + 1].isASCII,
      line[column + 1].isNumber
    {
      column += 1
      digits()
    }
    if column < limit, line[column] == "e" || line[column] == "E" {
      column += 1
      if column < limit, line[column] == "+" || line[column] == "-" { column += 1 }
      digits()
    }
    highlighter.add(.number, row: row, column: start, length: column - start)
  }

  /// A name, which keeps its dashes (`state.running-jobs`), coloured by what it is.
  mutating func name(
    line: [Unicode.Scalar], limit: Int, afterDot: Bool, in highlighter: inout Highlighter
  ) {
    let start = column
    while column < limit {
      let character = line[column]
      let isName =
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
      let isDash =
        character == "-" && column + 1 < limit && line[column + 1].isASCII
        && (line[column + 1].isLetter || line[column + 1].isNumber || line[column + 1] == "_")
      guard isName || isDash else { break }
      column += 1
    }
    let name = String(scalars: line[start..<column])
    let scope = scope(of: name, line: line, limit: limit, afterDot: afterDot)
    highlighter.add(scope, row: row, column: start, length: column - start)
  }

  func scope(of name: String, line: [Unicode.Scalar], limit: Int, afterDot: Bool) -> HighlightScope
  {
    let next = column < limit ? line[column] : nil
    let afterNext = column + 1 < limit ? line[column + 1] : nil
    if afterDot { return .name }
    if next == ":" && afterNext == ":" { return .namespace }
    if next == "." {
      return Self.namespaces.contains(name.lowercased()) ? .valueNamespace : .name
    }
    if Self.operatorWords.contains(name.uppercased()) { return .operator }
    if Self.constants.contains(name.uppercased()) { return .constant }
    if brackets.last == "{" {
      var index = column
      while index < limit, line[index].isBlank { index += 1 }
      if index < limit, line[index] == ":", index + 1 >= limit || line[index + 1] != ":" {
        return .property
      }
    }
    return .name
  }
}
