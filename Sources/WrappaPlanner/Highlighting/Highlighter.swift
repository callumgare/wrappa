import WrappaSyntax

// Wrapp's highlighting, from the parser's tree.
// docs/language-support.md § "What's highlighted"
// The tree gives each statement's parts and where they start; the text is scanned from
// there for where each ends, and for what's inside a word, an expression or a raw command.

/// Highlights Wrapp text.
package struct Highlighter {
  /// The text's physical lines, as characters, without a carriage return ending one.
  let lines: [[Character]]
  var spans: [HighlightSpan] = []

  init(lines: [String]) {
    self.lines = lines.map { line in
      var characters = Array(line)
      if characters.last == "\r" { characters.removeLast() }
      return characters
    }
  }

  /// The spans of a `.wap` file's text, or of one statement's, in order.
  package static func highlight(_ text: String, as mode: HighlightMode) -> [HighlightSpan] {
    let tree = parse(text, file: "", as: mode)
    var highlighter = Highlighter(lines: tree.lines)
    highlighter.commentLines()
    highlighter.nodes(tree.nodes)
    return highlighter.ordered()
  }

  /// The text parsed as `fmt` parses a file: with the signatures of the custom
  /// instructions it registers itself, so one named like an instruction of another
  /// context is read as the custom one (docs/wrapp/blocks-and-scope.md § "Contexts").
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
    guard column < line.count, line[column] == "\\", column > 0, line[column - 1].isBlank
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
      raw: node.raw, lastRow: lastRow, stop: node.asKeyword)
    name(asKeyword: node.asKeyword, asName: node.asName)
    lineEnd(node.location.line - 1...lastRow, comment: node.comment)
    nodes(node.body ?? [])
    for branch in node.branches {
      keyword(branch.keyword, at: branch.location, scope: .control)
      rest(
        items: branch.items, assignment: nil, expression: branch.expression, raw: nil,
        lastRow: branch.lineRange.upperBound - 1, stop: nil)
      lineEnd(branch.location.line - 1...branch.lineRange.upperBound - 1, comment: branch.comment)
      nodes(branch.body)
    }
    if let end = node.endLocation, !node.branches.contains(where: { $0.location == end }) {
      add(.control, at: end, length: 3)
      endComment(row: end.line - 1)
    }
  }

  /// A keyword's words: each a span, a module's namespace apart, and a `RETURN`'s
  /// options as options.
  mutating func keyword(_ keyword: String, at location: SourceLocation, scope: HighlightScope) {
    var row = location.line - 1
    var column = location.column - 1
    for _ in keyword.split(separator: " ") {
      while column < lines[row].count, lines[row][column].isBlank { column += 1 }
      if isContinuation(row: row, column: column), let next = continuedRow(after: row, upTo: .max) {
        row = next
        column = lines[row].firstIndex { !$0.isBlank } ?? 0
      }
      let start = column
      while column < lines[row].count, !lines[row][column].isBlank { column += 1 }
      keywordWord(row: row, start: start, end: column, scope: scope)
    }
  }

  private mutating func keywordWord(row: Int, start: Int, end: Int, scope: HighlightScope) {
    let word = lines[row][start..<end]
    if word.starts(with: ["-", "-"]) {
      let equals = word.firstIndex(of: "=")
      add(.option, row: row, column: start, length: (equals.map { $0 + 1 } ?? end) - start)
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
    if let raw {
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
    add(.option, at: option.location, length: 2 + option.name.count + (hasValue ? 1 : 0))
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
    add(.declaredName, at: asName.location, length: asName.text.count)
  }

  /// A statement's lines' ends: each ` \` that continues one, and the comment ending it.
  mutating func lineEnd(_ rows: ClosedRange<Int>, comment: String?) {
    for row in rows where row < lines.count && !isCommentLine(row) {
      let end = trimmedEnd(row)
      if end > 0, isContinuation(row: row, column: end - 1) {
        add(.lineContinuation, row: row, column: end - 1, length: 1)
      }
    }
    guard let comment, !comment.isEmpty else { return }
    for row in rows.reversed() where row < lines.count {
      let end = trimmedEnd(row)
      if String(lines[row][..<end]).hasSuffix(comment) {
        add(.comment, row: row, column: end - comment.count, length: comment.count)
        return
      }
    }
  }

  /// A comment after an `END`.
  mutating func endComment(row: Int) {
    let line = lines[row]
    guard let start = line.firstIndex(where: { !$0.isBlank }) else { return }
    var column = start + 3
    while column < line.count, line[column].isBlank { column += 1 }
    if column < line.count, line[column] == "#" {
      add(.comment, row: row, column: column, length: trimmedEnd(row) - column)
    }
  }
}

extension Highlighter {
  /// A word, by what's in it: quoted text, `""`, `$$`, and `${…}`, whose expression is
  /// coloured as one (docs/wrapp/syntax.md § "Words and quoting").
  mutating func word(_ word: Word) {
    let row = word.location.line - 1
    let start = word.location.column - 1
    let end = min(start + word.text.count, lines[row].count)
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

extension Character {
  var isOpeningBracket: Bool { self == "[" || self == "{" || self == "(" }
  var isClosingBracket: Bool { self == "]" || self == "}" || self == ")" }
}
