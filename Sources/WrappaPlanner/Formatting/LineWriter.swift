import WrappaSyntax

// One node's own line, with its continuations, written in the style:
// docs/cli/fmt.md § "The style". It reads the line as the parser does
// (docs/wrapp/syntax.md § "Words and quoting"), but keeps what it reads as written,
// changing only case and spacing.

/// What a line is, as fmt writes it.
struct LinePlan {
  /// The keyword's words, upper-cased (`ELSE IF`, `REGISTER INSTRUCTION`).
  var keyword: [String]
  var rest: RestKind = .words
  /// Words before an expression rest: a `FOR`'s name and `IN`.
  var wordsBeforeRest = 0
  /// Where the line's `THEN` is, and the statement after it, for one that has one.
  var then: SourceLocation?
  var statement: [LinePlan] = []

  /// The keyword's words joined by a space.
  var name: String { keyword.joined(separator: " ") }
}

/// How a row of a line was reached.
enum Reach {
  case first
  /// After a lone `\`.
  case backslash
  /// While a bracket is open.
  case bracket
}

/// Where scanning an expression on a row stopped.
enum ExpressionStop {
  /// At the row's end.
  case end
  /// At a comment's `#`.
  case comment(Int)
  /// At a lone `\` continuing the line.
  case continuation(Int)
  /// Just past the bracket that closed what was open.
  case closed(Int)
}

/// Writes one line's rows.
struct LineWriter {
  enum Mode {
    case keyword, words, leadingOptions, beforeRest, expression, raw, arguments
  }

  let lines: [[Unicode.Scalar]]
  /// What's being written: the line, then, from its `THEN` on, the statement after it.
  var plan: LinePlan
  let indent: Int
  let firstRow: Int
  var output: [String] = []
  /// Which of the output's rows are comment lines between continued lines.
  var commentRows: Set<Int> = []
  /// What each row of the output was written from, for a chunk's display and its spans
  /// (docs/formats/plan.md § "Content and spans").
  var rowSources: [RowSource] = []

  var mode = Mode.keyword
  var keywordLeft: Int
  var beforeRestLeft: Int
  /// The plain words after the keyword so far, as written.
  var plainWords: [String] = []
  /// How deep in brackets an expression rest is.
  var depth = 0
  /// How deep in brackets an option's value is, while it's open across rows.
  var optionDepth = 0
  var reach = Reach.first
  /// The row being written, from 0.
  var row = 0

  init(lines: [[Unicode.Scalar]], plan: LinePlan, indent: Int, firstRow: Int) {
    self.lines = lines
    self.plan = plan
    self.indent = indent
    self.firstRow = firstRow
    keywordLeft = plan.keyword.count
    beforeRestLeft = plan.wordsBeforeRest
  }

  /// The row's indent: the line's own, four more for a continued line, and, while a
  /// bracket is open, what it had past the line's first row.
  ///
  /// docs/cli/fmt.md § "The style" - a line continued with `\` indented four spaces past
  /// its instruction.
  func indent(of row: Int) -> Int {
    switch reach {
    case .first: return indent
    case .backslash: return indent + 4
    case .bracket: return indent + max(0, width(row) - width(firstRow))
    }
  }

  /// A row's indentation's width, a tab counting as two spaces.
  func width(_ row: Int) -> Int {
    lines[row].prefix(while: \.isBlank).reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
  }

  /// The mode after the keyword's words.
  var afterKeyword: Mode {
    plan.rest == .words ? .words : .leadingOptions
  }

  /// The mode after the leading options.
  var afterOptions: Mode {
    switch plan.rest {
    case .raw: return .raw
    case .arguments: return .arguments
    case .expression: return plan.wordsBeforeRest > 0 ? .beforeRest : .expression
    case .words: return .words
    }
  }

  /// Ends the line: a `\` continuing it onto blank lines, which end it, is dropped with
  /// them, so no blank line is left inside it, and the comment lines after the `\` are
  /// indented as the line is, as they now follow it.
  mutating func finish() {
    guard output.last == "" else { return }
    while output.last == "" { output.removeLast() }
    guard let last = output.indices.last(where: { !commentRows.contains($0) }),
      output[last].hasSuffix(" \\")
    else { return }
    output[last].removeLast(2)
    for row in output.indices where row > last {
      output[row] = spaces(indent) + output[row].drop(while: { $0 == " " })
    }
  }

  mutating func write(row: Int) {
    let rowIndex = row
    self.row = row
    let line = lines[row]
    guard let start = line.firstIndex(where: { !$0.isBlank }) else {
      rowSources.append(RowSource(row: row, pad: 0))
      output.append("")
      return
    }
    let pad = spaces(indent(of: row))
    if row != firstRow && line[start] == "#" {
      commentRows.insert(output.count)
      rowSources.append(RowSource(row: row, pad: pad.count))
      output.append(pad + trimmedEnd(line[start...]))
      return
    }
    var row = RowState(line: line, index: start)
    if optionDepth > 0 {
      continueOption(&row)
    }
    while !row.done {
      step(&row)
    }
    var text = pad + row.tokens.filter { !$0.isEmpty }.joined(separator: " ")
    if row.continues { text += " \\" }
    var source = RowSource(row: rowIndex, pad: pad.count)
    source.comment = row.comment
    var column = 0
    for (token, start) in zip(row.tokens, row.starts) where !token.isEmpty {
      source.tokens.append((start, column, token.unicodeScalars.count))
      column += token.unicodeScalars.count + 1
    }
    rowSources.append(source)
    if let comment = row.comment { text += comment }
    output.append(text)
    reach = row.bracketOpen ? .bracket : .backslash
  }

  /// The column of the line's `THEN`, when it's on the row being written.
  var thenColumn: Int? {
    plan.then.flatMap { $0.line - 1 == row ? $0.column - 1 : nil }
  }

  /// Reads the next token of a row.
  mutating func step(_ row: inout RowState) {
    let line = row.line
    while row.index < line.count, line[row.index].isBlank { row.index += 1 }
    guard row.index < line.count else {
      row.done = true
      return
    }
    if row.index == thenColumn, let statement = plan.statement.first {
      row.add("THEN", end: row.index + 4)
      plan = statement
      (mode, keywordLeft, beforeRestLeft) = (.keyword, plan.keyword.count, plan.wordsBeforeRest)
      (plainWords, depth) = ([], 0)
      return
    }
    switch mode {
    case .expression: return expression(&row)
    case .raw: return raw(&row)
    default: break
    }
    if continues(line, at: row.index) {
      row.continues = true
      row.done = true
      return
    }
    // A raw command's leading options are followed by the command, which may start with
    // a `#` (docs/wrapp/syntax.md § "A raw command").
    let takesComments = !(mode == .leadingOptions && plan.rest == .raw)
    if takesComments && line[row.index] == "#" {
      row.takeComment(at: row.index)
      return
    }
    switch mode {
    case .keyword: keywordWord(&row)
    case .words, .leadingOptions: wordOrOption(&row)
    case .beforeRest:
      plainWord(&row)
      beforeRestLeft -= 1
      if beforeRestLeft <= 0 { mode = .expression }
    case .arguments:
      let end = wordEnd(line, from: row.index)
      row.add(normalizedWord(line[row.index..<end]), end: end)
    case .expression, .raw:
      break
    }
  }

  /// One of the keyword's words, in upper case; a `RETURN`'s options keep theirs.
  mutating func keywordWord(_ row: inout RowState) {
    let end = wordEnd(row.line, from: row.index)
    let word = normalizedWord(row.line[row.index..<end])
    row.add(word.hasPrefix("--") ? word : word.uppercased(), end: end)
    keywordLeft -= 1
    if keywordLeft <= 0 { mode = afterKeyword }
  }

  /// An option, the end of the leading options, a lone `=` starting an expression, or a
  /// plain word.
  mutating func wordOrOption(_ row: inout RowState) {
    if atOption(row.line, row.index) {
      option(&row)
    } else if mode == .leadingOptions {
      mode = afterOptions
    } else if wordEnd(row.line, from: row.index) == row.index + 1, row.line[row.index] == "=" {
      row.add("=", end: row.index + 1)
      mode = .expression
    } else {
      plainWord(&row)
    }
  }

  /// A word after the keyword that isn't an option, its case written in the style if
  /// it's a connecting word.
  mutating func plainWord(_ row: inout RowState) {
    let end = wordEnd(row.line, from: row.index)
    let written = String(scalars: row.line[row.index..<end])
    row.add(connecting(normalizedWord(row.line[row.index..<end])), end: end)
    plainWords.append(written)
  }

  /// An expression to the row's end, a comment or a `\`, its spacing made one space and
  /// its operators' and literals' case written in the style.
  mutating func expression(_ row: inout RowState) {
    let start = row.index
    let then = thenColumn.flatMap { $0 > start ? $0 : nil }
    let (stopIndex, stop) = scanExpression(
      then.map { Array(row.line[..<$0]) } ?? row.line, from: start, depth: &depth,
      stopAtZero: false)
    let end = trimmedEndIndex(row.line, from: start, to: stopIndex)
    row.add(normalizedExpression(row.line[start..<end], collapsingBlanks: true), end: end)
    switch stop {
    case .comment(let at): row.takeComment(at: at)
    case .continuation: row.continues = true
    // The statement after the expression's `THEN` is still to be written.
    case .end where then != nil: return
    case .end, .closed: break
    }
    row.bracketOpen = depth > 0
    row.done = true
  }

  /// A raw command's text on the row, as written but for its values' expressions; its
  /// blanks at the end dropped, as the parser drops them, but for one a `\` escapes.
  mutating func raw(_ row: inout RowState) {
    let line = row.line
    let start = row.index
    var end = line.count
    if let last = line.lastIndex(where: { !$0.isBlank }), last >= start,
      continues(line, at: last)
    {
      end = last
      row.continues = true
    }
    end = rawTrimmedEnd(line, from: start, to: end)
    row.add(normalizedRaw(line[start..<end]), end: end)
    row.done = true
  }

  /// `--name`, `--name=<word>` or `--name=` and a bracketed expression, which may run on
  /// to the next rows.
  mutating func option(_ row: inout RowState) {
    let line = row.line
    let start = row.index
    var index = start + 2
    while index < line.count, !line[index].isBlank, line[index] != "=" { index += 1 }
    guard index < line.count, line[index] == "=" else {
      row.add(String(scalars: line[start..<index]), end: index)
      return
    }
    index += 1
    let head = String(scalars: line[start..<index])
    guard index < line.count, !line[index].isBlank else {
      row.add(head, end: index)
      return
    }
    guard line[index] == "[" || line[index] == "{" else {
      let end = wordEnd(line, from: index)
      row.add(head + normalizedWord(line[index..<end]), end: end)
      return
    }
    optionDepth = 0
    row.index = index
    row.pending = head
    continueOption(&row)
  }

  /// An option's bracketed value, from where the row is, to its closing bracket or the
  /// row's end.
  mutating func continueOption(_ row: inout RowState) {
    let line = row.line
    let start = row.index
    let (stopIndex, stop) = scanExpression(line, from: start, depth: &optionDepth, stopAtZero: true)
    let end = trimmedEndIndex(line, from: start, to: stopIndex)
    let text = row.pending + normalizedExpression(line[start..<end], collapsingBlanks: false)
    row.pending = ""
    row.add(text, end: end)
    switch stop {
    case .closed:
      optionDepth = 0
    case .comment(let at):
      row.takeComment(at: at)
      row.bracketOpen = true
    case .end, .continuation:
      row.bracketOpen = true
      row.done = true
    }
  }

  /// A plain word after the keyword, its case written in the style if it's one of the
  /// signature's connecting words, or the name a `REGISTER INSTRUCTION` defines.
  ///
  /// docs/cli/fmt.md § "The style" - a signature's connecting words with them, and a
  /// custom one's name in lower case where REGISTER INSTRUCTION defines it.
  func connecting(_ word: String) -> String {
    let index = plainWords.count
    let lower = word.lowercased()
    // A one-line `SIGNAL`'s `ON CONDITION` watcher is an expression, written in words.
    if plan.name == "SIGNAL", index > 2, plainWords[1].uppercased() == "ON",
      plainWords[2].uppercased() == "CONDITION"
    {
      return normalizedExpression(ArraySlice(Array(word.unicodeScalars)), collapsingBlanks: false)
    }
    guard
      word.unicodeScalars.allSatisfy({
        $0.isLetter || $0.isNumber || "-_:.".unicodeScalars.contains($0)
      })
    else {
      return word
    }
    switch plan.name {
    case "STAGE" where index == 1 && lower == "from": return "FROM"
    case "FOR" where index == 1 && lower == "in": return "IN"
    case "USE" where index == 1 && lower == "directly": return "DIRECTLY"
    case "REGISTER INSTRUCTION" where index == 0 && isInstructionName(word): return lower
    case "SIGNAL" where index == 1 && lower == "on": return "ON"
    case "SIGNAL" where plainWords.count > 1 && plainWords[1].uppercased() == "ON":
      return watcherWord(word, at: index - 2)
    case "ON": return watcherWord(word, at: index)
    default: return word
    }
  }

  /// A word of a watcher written in place: its watchable's keyword, and the connecting
  /// words of wrappa's own (`STATE CHANGE`, `MANUAL TRIGGER`, a `LOG`'s and an
  /// `OUTPUT`'s `MATCHES` and `CONTAINS`).
  ///
  /// docs/extensions/extension-points.md § "REGISTER WATCHABLE" - wrappa's own
  /// watchables, and a watchable's keyword written in upper case by convention.
  func watcherWord(_ word: String, at index: Int) -> String {
    guard index >= 0 else { return word }
    let lower = word.lowercased()
    let keyword = index > 0 ? plainWords[plainWords.count - index].uppercased() : ""
    switch index {
    case 0: return word.uppercased()
    case 1
    where (keyword == "STATE" && lower == "change") || (keyword == "MANUAL" && lower == "trigger"):
      return word.uppercased()
    case 1 where keyword == "OUTPUT" && (lower == "matches" || lower == "contains"):
      return word.uppercased()
    case 2 where keyword == "LOG" && (lower == "matches" || lower == "contains"):
      return word.uppercased()
    default: return word
    }
  }
}
