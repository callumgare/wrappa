/// A position in a Wrappfile's physical lines, which the parser moves through.
struct Cursor {
  let file: String
  /// The physical lines, as characters, without a carriage return ending one.
  let lines: [[Character]]
  /// The line, from 0.
  var row = 0
  /// The column in the line, from 0.
  var column = 0

  init(file: String, lines: [String]) {
    self.file = file
    self.lines = lines.map { line in
      var characters = Array(line)
      if characters.last == "\r" { characters.removeLast() }
      return characters
    }
  }

  var line: [Character] { lines[row] }
  var atLineEnd: Bool { column >= line.count }
  var current: Character? { atLineEnd ? nil : line[column] }
  var location: SourceLocation { SourceLocation(file: file, line: row + 1, column: column + 1) }

  /// The character `offset` after the current one, if the line has one.
  func peek(_ offset: Int = 1) -> Character? {
    let index = column + offset
    return index < line.count ? line[index] : nil
  }

  /// The rest of the line, from the cursor.
  var restOfLine: String { String(line[min(column, line.count)...]) }

  mutating func advance(by count: Int = 1) { column += count }

  mutating func skipBlanks() {
    while let character = current, character.isBlank { column += 1 }
  }

  mutating func moveToLineEnd() { column = line.count }

  /// Whether the cursor is on a lone `\` ending the line (a `\` with a space or tab
  /// before it, after a word), which continues the line on the next. A line that's only
  /// a `\` doesn't continue.
  ///
  /// See docs/wrappfile/syntax.md § "Words and quoting".
  var atContinuation: Bool {
    current == "\\" && Self.continues(line, at: column)
  }

  /// Whether a row ends with a lone `\` that continues it.
  func endsWithContinuation(_ row: Int) -> Bool {
    let line = lines[row]
    guard let last = line.lastIndex(where: { !$0.isBlank }), line[last] == "\\" else {
      return false
    }
    return Self.continues(line, at: last)
  }

  private static func continues(_ line: [Character], at column: Int) -> Bool {
    column > 0 && line[column - 1].isBlank
      && line[..<column].contains { !$0.isBlank }
      && line[(column + 1)...].allSatisfy(\.isBlank)
  }

  /// Skips the lines a line ending in a lone `\` continues onto, without reading them:
  /// after a problem that leaves the rest of the line unreadable, so they don't become
  /// nodes of their own.
  mutating func skipContinuedLines() {
    while endsWithContinuation(row), continueLine() {}
    moveToLineEnd()
  }

  /// Whether a line is only a comment: its first character that isn't blank is `#`.
  func isCommentLine(_ row: Int) -> Bool {
    lines[row].first(where: { !$0.isBlank }) == "#"
  }

  /// Moves to the start of the line after this one; false, at the line's end, if there's
  /// none.
  mutating func moveToNextLine() -> Bool {
    guard row + 1 < lines.count else {
      moveToLineEnd()
      return false
    }
    row += 1
    column = 0
    return true
  }

  /// Continues a line ended by a lone `\` on the next one that isn't only a comment, as
  /// a Dockerfile does; false, at the line's end, if there's none.
  mutating func continueLine() -> Bool {
    var next = row + 1
    while next < lines.count, isCommentLine(next) { next += 1 }
    guard next < lines.count else {
      moveToLineEnd()
      return false
    }
    row = next
    column = 0
    return true
  }
}

extension Character {
  /// A space or a tab, which split words.
  var isBlank: Bool { self == " " || self == "\t" }

  /// A bracket an expression may open: `[`, `{` or `(`.
  var isOpeningBracket: Bool { self == "[" || self == "{" || self == "(" }

  /// A bracket an expression may close: `]`, `}` or `)`.
  var isClosingBracket: Bool { self == "]" || self == "}" || self == ")" }
}

/// Whether text is a name `AS` can give: `name(::name)*`, each name of letters, digits,
/// `-`, `_` and `.`.
func isName(_ text: String) -> Bool {
  text.split(separator: "::", omittingEmptySubsequences: false).allSatisfy { part in
    !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) }
  }
}
