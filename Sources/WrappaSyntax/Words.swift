// Words, quotes, `${…}` and options: docs/wrapp/syntax.md § "Words and quoting" and
// § "Options".

/// A word's pieces as they're read, joining touching text.
struct PieceBuilder {
  var pieces: [Piece] = []

  mutating func append(_ text: String) {
    if case .text(let last)? = pieces.last {
      pieces[pieces.count - 1] = .text(last + text)
    } else {
      pieces.append(.text(text))
    }
  }

  mutating func append(_ value: Expression) { pieces.append(.value(value)) }
}

extension ParseState {
  /// Skips to the next word on the logical line, following continuations; false at the
  /// line's end, or at a comment, which it reads into `comment` when `comments` is set.
  mutating func skipToNextWord(comments: Bool = true) -> Bool {
    while true {
      cursor.skipBlanks()
      guard let character = cursor.current else { return false }
      if cursor.atContinuation {
        guard cursor.continueLine() else { return false }
        continue
      }
      if comments && character == "#" {
        readComment()
        return false
      }
      return true
    }
  }

  /// Reads a comment from the cursor's `#` to the line's end.
  mutating func readComment() {
    comment = String(cursor.restOfLine.reversed().drop(while: \.isBlank).reversed())
    cursor.moveToLineEnd()
  }

  /// Whether the cursor is on an option: `--` and a name's first character.
  var atOption: Bool {
    guard cursor.current == "-", cursor.peek() == "-", let first = cursor.peek(2) else {
      return false
    }
    return !first.isBlank && first != "="
  }

  /// Reads a word from the cursor, which is on its first character, to the next blank
  /// outside quotes or the line's end.
  mutating func lexWord() -> Word {
    let location = cursor.location
    let (row, start) = (cursor.row, cursor.column)
    var builder = PieceBuilder()
    while let character = cursor.current, !character.isBlank {
      switch character {
      case "\"": lexQuoted(into: &builder)
      case "$": lexDollar(into: &builder)
      default:
        builder.append(String(character))
        cursor.advance()
      }
    }
    if builder.pieces.isEmpty { builder.append("") }
    // A problem that skips continued lines leaves the cursor on a later line.
    let end = cursor.row == row ? cursor.column : cursor.lines[row].count
    let text = String(scalars: cursor.lines[row][start..<end])
    if cursor.row == row, text.hasSuffix("\\"), cursor.line[end...].allSatisfy(\.isBlank) {
      warn(
        "backslash-ends-word",
        "This line ends in a `\\` that's part of a word, so it doesn't continue on the next "
          + "line. To continue it, put a space before the `\\`.", at: location)
    }
    return Word(pieces: builder.pieces, text: text, location: location)
  }

  /// Reads a quoted piece, from its opening `"`: `""` is a quote, and `${…}`'s own quotes
  /// don't end it. A quote isn't continued onto the next line.
  mutating func lexQuoted(into builder: inout PieceBuilder) {
    let open = cursor.location
    cursor.advance()
    while let character = cursor.current {
      switch character {
      case "\"" where cursor.peek() == "\"":
        builder.append("\"")
        cursor.advance(by: 2)
      case "\"":
        cursor.advance()
        return
      case "$": lexDollar(into: &builder)
      default:
        builder.append(String(character))
        cursor.advance()
      }
    }
    report(
      "unclosed-quote",
      "This quote isn't closed on its line. Close it, or write a quote in a "
        + "quoted word as \"\".", at: open)
    cursor.skipContinuedLines()
  }

  /// Reads a `$`: `$$` is a `$`, `${…}` a value, and anything else an error.
  mutating func lexDollar(into builder: inout PieceBuilder) {
    switch cursor.peek() {
    case "$":
      builder.append("$")
      cursor.advance(by: 2)
    case "{":
      builder.append(scanValue())
    default:
      report(
        "bad-dollar",
        "A `$` here must start `${…}`, which reads a value, or be written `$$` "
          + "for a `$` itself.", at: cursor.location)
      builder.append("$")
      cursor.advance()
    }
  }

  /// Reads a `${…}` from its `$`, to its matching `}`: brackets in it are counted, and
  /// quoted text in it skipped, so its own quotes and braces don't end it.
  mutating func scanValue() -> Expression {
    let open = cursor.location
    cursor.advance(by: 2)
    let location = cursor.location
    var text = ""
    var depth = 1
    var inQuote = false
    while let character = cursor.current {
      cursor.advance()
      if inQuote {
        inQuote = character != "\""
      } else if character == "\"" {
        inQuote = true
      } else if character.isOpeningBracket {
        depth += 1
      } else if character.isClosingBracket {
        depth -= 1
        if depth == 0 { return Expression(text: text, location: location) }
      }
      text.unicodeScalars.append(character)
    }
    report("unclosed-bracket", "This `${` isn't closed by a `}` on its line.", at: open)
    cursor.skipContinuedLines()
    return Expression(text: text, location: location)
  }

  /// Reads an option from its `--`: `--name`, or `--name=<value>`, where a value starting
  /// with `[` or `{` is an expression to its matching bracket.
  mutating func lexOption() -> OptionItem {
    let location = cursor.location
    cursor.advance(by: 2)
    var name = ""
    while let character = cursor.current, !character.isBlank, character != "=" {
      name.unicodeScalars.append(character)
      cursor.advance()
    }
    guard cursor.current == "=" else {
      return OptionItem(name: name, value: nil, location: location)
    }
    cursor.advance()
    let value: OptionValue
    switch cursor.current {
    case "[", "{":
      value = .expression(scanExpression(toMatchingBracket: true).expression)
    case let next? where !next.isBlank:
      value = .word(lexWord())
    default:
      value = .word(Word(pieces: [.text("")], text: "", location: cursor.location))
    }
    return OptionItem(name: name, value: value, location: location)
  }
}
