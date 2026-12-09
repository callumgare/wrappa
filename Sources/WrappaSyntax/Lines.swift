// One node's own line: docs/wrappfile/syntax.md § "Lines".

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

  /// Reads the line at the cursor, by its shape, leaving the cursor on its last line.
  mutating func readLine(shape: LineShape) -> LineHeader {
    let firstRow = cursor.row
    comment = nil
    asKeyword = nil
    cursor.skipBlanks()
    lineIndent = cursor.column
    var header = LineHeader(location: cursor.location, lineRange: firstRow + 1...firstRow + 1)
    var keyword: [String] = []
    while keyword.count < max(1, shape.keywordWords), skipToNextWord() {
      keyword.append(lexWord().text)
    }
    header.keyword = keyword.joined(separator: " ")
    switch shape.rest {
    case .words:
      readWords(into: &header)
    case .expression:
      readLeadingOptions(into: &header, comments: true)
      var before = 0
      while before < shape.wordsBeforeRest, skipToNextWord() {
        header.items.append(.word(lexWord()))
        before += 1
      }
      if skipToNextWord() {
        (header.expression, header.asName) = scanExpressionWithName()
      }
    case .arguments:
      readLeadingOptions(into: &header, comments: true)
      while skipToNextWord() {
        header.items.append(.word(lexWord()))
      }
    case .raw:
      readLeadingOptions(into: &header, comments: false)
      if skipToNextWord(comments: false) {
        (header.raw, header.asName) = scanRaw(endsAtAS: shape.rawEndsAtAS)
      }
    }
    header.comment = comment
    header.asKeyword = header.asKeyword ?? asKeyword
    header.lineRange = firstRow + 1...cursor.row + 1
    return header
  }

  /// Reads options and words, then an expression after a lone `=`, and an `AS <name>`
  /// ending the line.
  private mutating func readWords(into header: inout LineHeader) {
    while skipToNextWord() {
      if atOption {
        header.items.append(.option(lexOption()))
        continue
      }
      let word = lexWord()
      if word.text == "=" {
        cursor.skipBlanks()
        (header.assignment, header.asName) = scanExpressionWithName()
        return
      }
      header.items.append(.word(word))
    }
    splitName(from: &header)
  }

  /// Takes an `AS <name>` ending the line's words as its name.
  ///
  /// See docs/wrappfile/syntax.md § "Names and `AS`": `AS` is read as `AS` only unquoted,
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
