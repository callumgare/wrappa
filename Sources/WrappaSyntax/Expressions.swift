// Expressions kept as text: after ` = `, an expression rest, and an option's bracketed
// value. See docs/wrapp/syntax.md § "After `=`".

/// An expression as it's scanned.
struct ExpressionScan {
  var text: [Unicode.Scalar] = []
  /// The open brackets' locations, innermost last.
  var brackets: [SourceLocation] = []
  /// The open quote's location, inside one.
  var quote: SourceLocation?
  /// Where each word outside brackets and quotes starts, as an index into `text`, and
  /// its location: for finding an `AS <name>` ending the line.
  var wordStarts: [(index: Int, location: SourceLocation)] = []
  /// Where the `THEN` that ended it is, when one did.
  var thenKeyword: SourceLocation?

  var atWordBoundary: Bool { text.last.map { $0.isBlank || $0 == "\n" } ?? true }

  mutating func trimBlanks() {
    while text.last?.isBlank == true { text.removeLast() }
  }

  /// The text with blanks and line breaks at its end removed.
  func trimmed(upTo end: Int? = nil) -> String {
    String(scalars: trimmedScalars(upTo: end))
  }

  /// The scalars with blanks and line breaks at their end removed.
  func trimmedScalars(upTo end: Int? = nil) -> ArraySlice<Unicode.Scalar> {
    var slice = text[..<(end ?? text.count)]
    while let last = slice.last, last.isBlank || last == "\n" { slice.removeLast() }
    return slice
  }
}

extension ParseState {
  /// Scans an expression from the cursor: to the line's end (or a comment), continuing
  /// onto the next line while a bracket is open or after a lone `\`; or, when
  /// `toMatchingBracket`, from an opening bracket to its match. Its comments are left
  /// out, and one outside brackets becomes the line's. With `takesThen`, a `THEN` outside
  /// brackets and quotes ends it, the cursor left just past the `THEN`.
  mutating func scanExpression(toMatchingBracket: Bool, takesThen: Bool = false) -> (
    expression: Expression, scan: ExpressionScan
  ) {
    let location = cursor.location
    var scan = ExpressionScan()
    while true {
      guard let character = cursor.current else {
        if continueExpression(&scan) { continue }
        break
      }
      if scan.quote == nil && character == "#" && scan.atWordBoundary {
        if scan.brackets.isEmpty { readComment() } else { cursor.moveToLineEnd() }
        scan.trimBlanks()
        continue
      }
      if scan.quote == nil && scan.brackets.isEmpty && cursor.atContinuation {
        scan.trimBlanks()
        scan.text.append(" ")
        guard cursor.continueLine() else { break }
        cursor.skipBlanks()
        continue
      }
      if takesThen && scan.quote == nil && scan.brackets.isEmpty && scan.atWordBoundary && atThen {
        scan.thenKeyword = cursor.location
        cursor.advance(by: 4)
        break
      }
      scanCharacter(character, into: &scan)
      if toMatchingBracket && scan.brackets.isEmpty { break }
    }
    return (Expression(text: scan.trimmed(), location: location), scan)
  }

  /// Whether the cursor is on the word `THEN`, in any case.
  private var atThen: Bool {
    let word = (0..<4).compactMap { cursor.peek($0) }
    return String(scalars: word).uppercased() == "THEN" && (cursor.peek(4)?.isBlank ?? true)
  }

  /// Adds one scalar to an expression, following its quotes and brackets.
  private mutating func scanCharacter(_ character: Unicode.Scalar, into scan: inout ExpressionScan)
  {
    if scan.quote != nil {
      if character == "\"" { scan.quote = nil }
    } else {
      if !character.isBlank && scan.brackets.isEmpty && scan.atWordBoundary {
        scan.wordStarts.append((scan.text.count, cursor.location))
      }
      if character == "\"" {
        scan.quote = cursor.location
      } else if character.isOpeningBracket {
        scan.brackets.append(cursor.location)
      } else if character.isClosingBracket {
        _ = scan.brackets.popLast()
      }
    }
    scan.text.append(character)
    cursor.advance()
  }

  /// At a line's end in an expression: carries on with the next line if a bracket is
  /// open, and reports what's left open where it can't.
  private mutating func continueExpression(_ scan: inout ExpressionScan) -> Bool {
    if let open = scan.quote {
      report(
        "unclosed-quote",
        "This quote isn't closed on its line. Close it, or write a quote in "
          + "a quoted text as \"\".", at: open)
      scan.quote = nil
    }
    guard let open = scan.brackets.last else { return false }
    if cursor.row + 1 < cursor.lines.count, startsNode(cursor.row + 1) {
      report(
        "unclosed-bracket",
        "This `\(character(at: open))` isn't closed by its matching bracket before line "
          + "\(cursor.row + 2), which starts the next line.", at: open)
      return false
    }
    guard cursor.moveToNextLine() else {
      report(
        "unclosed-bracket",
        "This `\(character(at: open))` is never closed by its matching "
          + "bracket.", at: open)
      return false
    }
    scan.trimBlanks()
    scan.text.append("\n")
    return true
  }

  /// Whether a row, met while a bracket is open, must be a node of its own rather than
  /// the expression's next line: `END`, or a line indented no further than the line the
  /// expression is on that starts with a keyword the lookup knows.
  private func startsNode(_ row: Int) -> Bool {
    let line = cursor.lines[row]
    let indent = line.prefix(while: \.isBlank).count
    let words = line.split(whereSeparator: { $0.isBlank }).map { String(scalars: $0) }
    guard let first = words.first else { return false }
    if first.uppercased() == "END" { return true }
    return indent <= lineIndent && signatures.shape(of: words, in: context) != nil
  }

  /// The scalar written at a location.
  private func character(at location: SourceLocation) -> Unicode.Scalar {
    cursor.lines[location.line - 1][location.column - 1]
  }

  /// Scans an expression to the line's end, or its `THEN` when the line takes one, and
  /// splits off an `AS <name>` ending it.
  mutating func scanExpressionWithName(takesThen: Bool = false) -> (
    expression: Expression, asName: Word?, thenKeyword: SourceLocation?
  ) {
    let (expression, scan) = scanExpression(toMatchingBracket: false, takesThen: takesThen)
    let then = scan.thenKeyword
    let starts = scan.wordStarts
    guard starts.count >= 3 else { return (expression, nil, then) }
    let asStart = starts[starts.count - 2]
    let nameStart = starts[starts.count - 1]
    let asWord = String(scalars: scan.text[asStart.index..<nameStart.index])
      .trimmingBlanks()
    let name = String(scalars: scan.trimmedScalars().dropFirst(nameStart.index))
    guard asWord.lowercased() == "as", isName(String(name)) else {
      return (expression, nil, then)
    }
    let shortened = Expression(
      text: scan.trimmed(upTo: asStart.index), location: expression.location)
    let word = Word(pieces: [.text(String(name))], text: String(name), location: nameStart.location)
    asKeyword = asStart.location
    return (shortened, word, then)
  }
}

extension String {
  /// The string without blanks at either end.
  func trimmingBlanks() -> String {
    String(drop(while: \.isBlank).reversed().drop(while: \.isBlank).reversed())
  }
}
