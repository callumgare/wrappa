import WrappaSyntax

extension Highlighter {
  /// A word, by what's in it: quoted text, `""`, `$$`, and `${…}`, whose expression is
  /// coloured as one (docs/wrapp/syntax.md § "Words and quoting").
  mutating func word(_ word: Word) {
    let row = word.location.line - 1
    let start = word.location.column - 1
    wordParts(
      row: row, start: start, end: min(start + word.text.unicodeScalars.count, lines[row].count))
  }

  /// What's in a word between two columns of a row: quoted text, `""`, `$$`, `${…}`.
  mutating func wordParts(row: Int, start: Int, end: Int) {
    var column = start
    while column < end {
      switch lines[row][column] {
      case "\"": column = quoted(row: row, from: column, end: end)
      case "$": column = dollar(row: row, at: column, end: end)
      default: column += 1
      }
    }
  }

  /// Quoted text from its opening `"`, to its closing one or `end`; the column after it.
  mutating func quoted(row: Int, from open: Int, end: Int) -> Int {
    var runStart = open
    var column = open + 1
    let line = lines[row]
    while column < end {
      if line[column] == "\"" && column + 1 < end && line[column + 1] == "\"" {
        add(.string, row: row, column: runStart, length: column - runStart)
        add(.escape, row: row, column: column, length: 2)
        column += 2
        runStart = column
      } else if line[column] == "\"" {
        column += 1
        break
      } else if line[column] == "$" {
        add(.string, row: row, column: runStart, length: column - runStart)
        column = dollar(row: row, at: column, end: end)
        runStart = column
      } else {
        column += 1
      }
    }
    add(.string, row: row, column: runStart, length: column - runStart)
    return column
  }

  /// A `$` in a word: `$$`, `${…}`, or one that starts no value; the column after it.
  mutating func dollar(row: Int, at column: Int, end: Int) -> Int {
    let next = column + 1 < end ? lines[row][column + 1] : nil
    switch next {
    case "$":
      add(.escape, row: row, column: column, length: 2)
      return column + 2
    case "{":
      return interpolation(row: row, at: column, end: end)
    default:
      add(.invalid, row: row, column: column, length: 1)
      return column + 1
    }
  }

  /// A `${…}` from its `$`, to its matching `}` or `end`, its expression coloured; the
  /// column after it. Brackets in it are counted and quoted text skipped, as the parser
  /// reads it.
  mutating func interpolation(row: Int, at column: Int, end: Int) -> Int {
    add(.interpolationBegin, row: row, column: column, length: 2)
    let close = matchingBrace(row: row, from: column + 2, end: end)
    var scan = ExpressionHighlight(row: row, column: column + 2)
    scan.run(in: &self, endRow: row, endColumn: close ?? end)
    guard let close else { return end }
    add(.interpolationEnd, row: row, column: close, length: 1)
    return close + 1
  }

  /// The column of the `}` that closes a `${` whose expression starts at `start`.
  func matchingBrace(row: Int, from start: Int, end: Int) -> Int? {
    var depth = 1
    var inQuote = false
    var column = start
    while column < end {
      let character = lines[row][column]
      if inQuote {
        inQuote = character != "\""
      } else if character == "\"" {
        inQuote = true
      } else if character.isOpeningBracket {
        depth += 1
      } else if character.isClosingBracket {
        depth -= 1
        if depth == 0 { return column }
      }
      column += 1
    }
    return nil
  }
}

extension Unicode.Scalar {
  var isOpeningBracket: Bool { self == "[" || self == "{" || self == "(" }
  var isClosingBracket: Bool { self == "]" || self == "}" || self == ")" }
}
