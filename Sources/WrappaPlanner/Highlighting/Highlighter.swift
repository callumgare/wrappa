import WrappaSyntax

// Wrapp's highlighting, from the parser's tree.
// docs/language-support.md § "What's highlighted"
// The tree gives each statement's parts and where they start; the text is scanned from
// there for where each ends, and for what's inside a word, an expression or a raw command.

/// Highlights Wrapp text.
package struct Highlighter {
  /// The text's physical lines, as Unicode scalars (the unit a column counts), without a
  /// carriage return ending one.
  let lines: [[Unicode.Scalar]]
  var spans: [HighlightSpan] = []
  /// The rows whose lone ` \` doesn't continue them: an unclosed quote or `${` on the row
  /// leaves its rest unread, and the parser skips the lines it would continue onto.
  var unreadContinuations: Set<Int> = []

  init(lines: [String]) {
    self.lines = lines.map { line in
      var characters = Array(line.unicodeScalars)
      if characters.last == "\r" { characters.removeLast() }
      return characters
    }
  }

  /// The spans of a `.wap` file's text, or of one statement's, in order.
  package static func highlight(_ text: String, as mode: HighlightMode) -> [HighlightSpan] {
    let tree = parse(text, file: "", as: mode)
    var highlighter = Highlighter(lines: tree.lines)
    highlighter.unreadContinuations = highlighter.rowsLeftUnread(by: tree.problems)
    highlighter.commentLines()
    highlighter.nodes(tree.nodes)
    for line in tree.strayClosingLines { highlighter.closingLine(line) }
    return highlighter.ordered()
  }

  /// The rows an unclosed quote, or an unclosed `${`, leaves unread to their end, so a
  /// lone ` \` ending one continues nothing (docs/wrapp/syntax.md § "Words and quoting").
  func rowsLeftUnread(by problems: [SyntaxProblem]) -> Set<Int> {
    Set(
      problems.compactMap { problem in
        let row = problem.location.line - 1
        let column = problem.location.column - 1
        guard row < lines.count, column < lines[row].count else { return nil }
        switch problem.check {
        case "unclosed-quote": return row
        // An expression's own bracket continues it onto the next line; only a `${`'s
        // doesn't.
        case "unclosed-bracket" where lines[row][column] == "$": return row
        default: return nil
        }
      })
  }

  /// The text parsed as `fmt` parses a file: with the signatures of the custom
  /// instructions it registers itself, so one named like an instruction of another
  /// context is read as the custom one (docs/wrapp/blocks-and-scope.md § "Body contexts").
  /// Nothing else is read: no module, and no handler asked.
  static func parse(_ text: String, file: String, as mode: HighlightMode) -> SyntaxTree {
    let tree = Parser.parse(text, file: file, signatures: Signatures())
    guard mode == .file else { return tree }
    let sharing = Signatures.sharingKeywords(CustomInstruction.registered(in: tree.nodes).keys)
    guard !sharing.isEmpty else { return tree }
    return Parser.parse(text, file: file, signatures: Signatures(custom: sharing))
  }

  /// The spans by where they are, any that overlaps one before it dropped.
  func ordered() -> [HighlightSpan] {
    var result: [HighlightSpan] = []
    for span in spans.sorted(by: { ($0.line, $0.column) < ($1.line, $1.column) }) {
      if let last = result.last, last.line == span.line,
        span.column < last.column + last.length
      {
        continue
      }
      result.append(span)
    }
    return result
  }

  /// Adds a span, from a row and column counted from 0.
  mutating func add(_ scope: HighlightScope, row: Int, column: Int, length: Int) {
    guard length > 0 else { return }
    spans.append(HighlightSpan(line: row + 1, column: column + 1, length: length, scope: scope))
  }

  mutating func add(_ scope: HighlightScope, at location: SourceLocation, length: Int) {
    add(scope, row: location.line - 1, column: location.column - 1, length: length)
  }

  /// Whether a row is only a comment, which a continued line skips.
  func isCommentLine(_ row: Int) -> Bool {
    lines[row].first(where: { !$0.isBlank }) == "#"
  }

  /// Every line that's only a comment.
  mutating func commentLines() {
    for row in lines.indices {
      guard let start = lines[row].firstIndex(where: { !$0.isBlank }), lines[row][start] == "#"
      else { continue }
      add(.comment, row: row, column: start, length: trimmedEnd(row) - start)
    }
  }

  /// The column after a row's last character that isn't blank.
  func trimmedEnd(_ row: Int) -> Int {
    (lines[row].lastIndex(where: { !$0.isBlank }) ?? -1) + 1
  }

  /// Whether a column holds a lone `\` ending its row, which continues it on the next
  /// (docs/wrapp/syntax.md § "Words and quoting").
  func isContinuation(row: Int, column: Int) -> Bool {
    let line = lines[row]
    guard !unreadContinuations.contains(row), column < line.count, line[column] == "\\",
      column > 0, line[column - 1].isBlank
    else { return false }
    return line[..<column].contains { !$0.isBlank } && line[(column + 1)...].allSatisfy(\.isBlank)
  }

  /// The row a continued line goes on to after `row`, skipping lines that are only
  /// comments, or nil when there's none up to `last`.
  func continuedRow(after row: Int, upTo last: Int) -> Int? {
    var next = row + 1
    while next <= last, next < lines.count, isCommentLine(next) { next += 1 }
    return next <= last && next < lines.count ? next : nil
  }
}

extension Highlighter {
  /// A body's nodes, their own bodies and branches included.
  mutating func nodes(_ nodes: [Node]) {
    for node in nodes { self.node(node) }
  }

  mutating func node(_ node: Node) {
    let lastRow = node.lineRange.upperBound - 1
    keyword(node.keyword, at: node.location, scope: .instruction)
    rest(
      items: node.items, assignment: node.assignment, expression: node.expression,
      raw: node.raw, lastRow: lastRow, stop: node.asKeyword ?? node.thenKeyword ?? node.withKeyword)
    name(asKeyword: node.asKeyword, asName: node.asName)
    if let word = node.thenKeyword ?? node.withKeyword { add(.control, at: word, length: 4) }
    lineEnd(node.location.line - 1...lastRow, comment: node.comment)
    nodes(node.body ?? [])
    for branch in node.branches {
      closingLine(branch)
      nodes(branch.body)
    }
    if let end = node.endLine { closingLine(end) }
  }

  /// A closing line: `END`, `ELSE`, `ELSE IF` or `UNTIL`, with what follows it, even what
  /// it takes none of (`END foo`), and its comment.
  mutating func closingLine(_ line: Branch) {
    let lastRow = line.lineRange.upperBound - 1
    keyword(line.keyword, at: line.location, scope: .control)
    rest(
      items: line.items, assignment: nil, expression: line.expression, raw: nil,
      lastRow: lastRow, stop: nil)
    lineEnd(line.location.line - 1...lastRow, comment: line.comment)
  }

  /// A keyword's words: each a span, a module's namespace apart, and a `RETURN`'s
  /// options as options. Its words are found as the parser reads them, so a quoted
  /// option value with a blank in it is one (`RETURN --kind="a b" SIGNAL x`).
  mutating func keyword(_ keyword: String, at location: SourceLocation, scope: HighlightScope) {
    var row = location.line - 1
    var column = location.column - 1
    // The keyword's scalars still to find, its words joined by one blank.
    var left = keyword.unicodeScalars.count
    while left > 0 {
      while column < lines[row].count, lines[row][column].isBlank { column += 1 }
      if isContinuation(row: row, column: column), let next = continuedRow(after: row, upTo: .max) {
        row = next
        column = lines[row].firstIndex { !$0.isBlank } ?? 0
      }
      let start = column
      column = wordEnd(row: row, from: start)
      guard column > start else { return }
      keywordWord(row: row, start: start, end: column, scope: scope)
      left -= column - start + 1
    }
  }

  /// The column after a word that starts at `start`, as the parser lexes one: quoted
  /// text and a `${…}` are part of it, blanks in them included.
  func wordEnd(row: Int, from start: Int) -> Int {
    let line = lines[row]
    var column = start
    while column < line.count, !line[column].isBlank {
      if line[column] == "\"" {
        column += 1
        while column < line.count {
          if line[column] == "\"" && column + 1 < line.count && line[column + 1] == "\"" {
            column += 2
          } else if line[column] == "\"" {
            column += 1
            break
          } else {
            column += 1
          }
        }
      } else if line[column] == "$", column + 1 < line.count, line[column + 1] == "{" {
        column = (matchingBrace(row: row, from: column + 2, end: line.count) ?? line.count - 1) + 1
      } else {
        column += 1
      }
    }
    return column
  }

  private mutating func keywordWord(row: Int, start: Int, end: Int, scope: HighlightScope) {
    let word = lines[row][start..<end]
    if word.starts(with: ["-", "-"]) {
      let equals = word.firstIndex(of: "=")
      add(.option, row: row, column: start, length: (equals.map { $0 + 1 } ?? end) - start)
      if let equals { wordParts(row: row, start: equals + 1, end: end) }
      return
    }
    // docs/modules/overview.md § "Its namespace" - `WINE::PREFIX`.
    var separator: Int?
    var index = start
    while index + 1 < end {
      if word[index] == ":" && word[index + 1] == ":" { separator = index }
      index += 1
    }
    if let separator {
      add(.namespace, row: row, column: start, length: separator - start)
      add(scope, row: row, column: separator + 2, length: end - separator - 2)
    } else {
      add(scope, row: row, column: start, length: end - start)
    }
  }

  /// What follows a keyword: its options and words, and an expression after ` = `, an
  /// expression rest or a raw command.
  mutating func rest(
    items: [Item], assignment: Expression?, expression: Expression?, raw: RawCommand?,
    lastRow: Int, stop: SourceLocation?
  ) {
    for item in items {
      switch item {
      case .word(let word): self.word(word)
      case .option(let option): self.option(option, lastRow: lastRow)
      }
    }
    if let assignment {
      equals(before: assignment.location)
      self.expression(from: assignment.location, lastRow: lastRow, stop: stop)
    }
    if let expression {
      self.expression(from: expression.location, lastRow: lastRow, stop: stop)
    }
    if let raw, let block = raw.block {
      rawBlock(block)
    } else if let raw {
      self.raw(from: raw.location, lastRow: lastRow, stop: stop)
    }
  }

  /// A lone ` = `, found before its expression.
  mutating func equals(before location: SourceLocation) {
    let row = location.line - 1
    var column = min(location.column - 1, lines[row].count) - 1
    while column >= 0, lines[row][column].isBlank { column -= 1 }
    if column >= 0, lines[row][column] == "=" {
      add(.assignment, row: row, column: column, length: 1)
    }
  }

  mutating func option(_ option: OptionItem, lastRow: Int) {
    let hasValue = option.value != nil
    add(
      .option, at: option.location,
      length: 2 + option.name.unicodeScalars.count + (hasValue ? 1 : 0))
    switch option.value {
    case .word(let word)?: self.word(word)
    case .expression(let expression)?:
      self.expression(from: expression.location, lastRow: lastRow, toMatchingBracket: true)
    case nil: break
    }
  }

  /// `AS <name>` ending a statement.
  mutating func name(asKeyword: SourceLocation?, asName: Word?) {
    guard let asKeyword, let asName else { return }
    add(.asKeyword, at: asKeyword, length: 2)
    add(.declaredName, at: asName.location, length: asName.text.unicodeScalars.count)
  }

  /// A statement's lines' ends: each ` \` that continues one, and the comment ending it.
  /// The lines after one whose rest is unread aren't the statement's: the parser skips
  /// them.
  mutating func lineEnd(_ rows: ClosedRange<Int>, comment: String?) {
    for row in rows where row < lines.count && !isCommentLine(row) {
      if unreadContinuations.contains(row) { break }
      let end = trimmedEnd(row)
      if end > 0, isContinuation(row: row, column: end - 1) {
        add(.lineContinuation, row: row, column: end - 1, length: 1)
      }
    }
    guard let comment, !comment.isEmpty else { return }
    for row in rows.reversed() where row < lines.count {
      let end = trimmedEnd(row)
      let written = lines[row][..<end]
      let scalars = Array(comment.unicodeScalars)
      if written.count >= scalars.count, written.suffix(scalars.count).elementsEqual(scalars) {
        add(.comment, row: row, column: end - scalars.count, length: scalars.count)
        return
      }
    }
  }
}
