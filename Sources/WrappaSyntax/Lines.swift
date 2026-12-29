// One node's own line: docs/wrapp/syntax.md § "Lines".

/// A node's own line, read by its shape: everything but its body.
struct LineHeader {
  var keyword = ""
  var location: SourceLocation
  var items: [Item] = []
  var assignment: Expression?
  var expression: Expression?
  var raw: RawCommand?
  var asName: Word?
  var asKeyword: SourceLocation?
  /// Where the `THEN` ending the line's own words is, the cursor left just past it.
  var thenKeyword: SourceLocation?
  /// Where the `WITH` ending the line is.
  var withKeyword: SourceLocation?
  var comment: String?
  var lineRange: ClosedRange<Int>
}

extension ParseState {
  /// The line's words as written, quotes included, for asking its shape: everything is
  /// read as a word or an option, and nothing is reported.
  func roughWords() -> [String] {
    var copy = self
    var words: [String] = []
    while copy.skipToNextWord() {
      if copy.atOption {
        let option = copy.lexOption()
        switch option.value {
        case nil: words.append("--" + option.name)
        case .word(let word)?: words.append("--\(option.name)=\(word.text)")
        case .expression(let expression)?: words.append("--\(option.name)=\(expression.text)")
        }
      } else {
        words.append(copy.lexWord().text)
      }
    }
    return words
  }

  /// Reads the line at the cursor, by its shape, leaving the cursor on its last line, or
  /// just past its `THEN`. `afterThen`: it's a statement after another's `THEN`, which is
  /// indented as the line it's on is.
  mutating func readLine(shape: LineShape, afterThen: Bool = false) -> LineHeader {
    let firstRow = cursor.row
    comment = nil
    asKeyword = nil
    cursor.skipBlanks()
    if !afterThen { lineIndent = cursor.column }
    var header = LineHeader(location: cursor.location, lineRange: firstRow + 1...firstRow + 1)
    var keyword: [String] = []
    while keyword.count < max(1, shape.keywordWords), skipToNextWord() {
      keyword.append(lexWord().text)
    }
    header.keyword = keyword.joined(separator: " ")
    switch shape.rest {
    case .words:
      readWords(into: &header, shape)
    case .expression:
      readLeadingOptions(into: &header, comments: true)
      var before = 0
      while before < shape.wordsBeforeRest, skipToNextWord() {
        header.items.append(.word(lexWord()))
        before += 1
      }
      if skipToNextWord() {
        let scanned = scanExpressionWithName(takesThen: shape.takesThen)
        header.asName = scanned.asName
        header.thenKeyword = scanned.thenKeyword
        if scanned.thenKeyword == nil || !scanned.expression.text.isEmpty {
          header.expression = scanned.expression
        }
      }
    case .arguments:
      readLeadingOptions(into: &header, comments: true)
      while skipToNextWord() {
        header.items.append(.word(lexWord()))
      }
    case .raw:
      readLeadingOptions(into: &header, comments: false)
      if skipToNextWord(comments: false) {
        (header.raw, header.asName) = scanRaw(
          endsAtAS: header.items.hasOption(shape.asNamesRawWith))
      }
    }
    header.comment = comment
    header.asKeyword = header.asKeyword ?? asKeyword
    header.lineRange = firstRow + 1...cursor.row + 1
    return header
  }

  /// Reads options and words, then an expression after a lone `=`, and an `AS <name>`
  /// ending the line; or, when the line takes one, as far as its `THEN`, or its `WITH`.
  private mutating func readWords(into header: inout LineHeader, _ shape: LineShape) {
    let takesThen = shape.takesThen
    while skipToNextWord() {
      if atOption {
        header.items.append(.option(lexOption()))
        continue
      }
      let word = lexWord()
      if takesThen && word.text.uppercased() == "THEN" {
        header.thenKeyword = word.location
        break
      }
      if word.text == "=" {
        cursor.skipBlanks()
        let scanned = scanExpressionWithName(takesThen: takesThen)
        header.assignment = scanned.expression
        header.asName = scanned.asName
        header.thenKeyword = scanned.thenKeyword
        return
      }
      header.items.append(.word(word))
    }
    // docs/wrapp/syntax.md § "`WITH`: what's attached to a statement" - as RUN's is, only in
    // upper case, so an argument can be `with`; and a quoted one is a word.
    if shape.takesWith, case .word(let last)? = header.items.last, last.text == "WITH" {
      header.withKeyword = last.location
      header.items.removeLast()
    }
    splitName(from: &header)
  }

  /// Takes an `AS <name>` ending the line's words as its name.
  ///
  /// See docs/wrapp/syntax.md § "Names and `AS`": `AS` is read as `AS` only unquoted,
  /// and followed by one name that ends the line.
  private func splitName(from header: inout LineHeader) {
    let items = header.items
    guard items.count >= 2,
      case .word(let asWord) = items[items.count - 2], asWord.text.lowercased() == "as",
      case .word(let name) = items[items.count - 1], isName(name.text)
    else { return }
    header.asName = name
    header.asKeyword = asWord.location
    header.items.removeLast(2)
  }

  /// Reads the options before an expression or a raw command.
  private mutating func readLeadingOptions(into header: inout LineHeader, comments: Bool) {
    while skipToNextWord(comments: comments), atOption {
      header.items.append(.option(lexOption()))
    }
  }
}

extension [Item] {
  /// Whether an option is written with this name; never for no name.
  fileprivate func hasOption(_ name: String?) -> Bool {
    contains { item in
      if case .option(let option) = item { option.name == name } else { false }
    }
  }
}
