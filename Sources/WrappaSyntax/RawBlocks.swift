// A raw command written as a block: docs/wrapp/syntax.md § "A command as a block".

/// A heredoc a line of a block starts, its text on the lines after.
private struct Heredoc {
  var delimiter: String
  /// `<<-`, which drops the tabs before each of its lines.
  var dropsTabs: Bool
  /// Whether any of its delimiter is quoted, so a `\` in its text is only a `\`.
  var isQuoted: Bool
  var location: SourceLocation
}

/// What's followed through a block's lines beside the shell's quotes.
private struct BlockScan {
  var scan = RawScan()
  /// The heredocs still to be read, in order.
  var heredocs: [Heredoc] = []
  /// A heredoc's line so far, which a `\` ending it joins to the next.
  var heredocLine = ""
  /// Where each line that starts a command starts, among the elements.
  var starts: [(index: Int, location: SourceLocation)] = []

  /// Whether the last character is one, not escaped.
  func follows(_ character: Unicode.Scalar) -> Bool {
    if case .character(character, _, escaped: false)? = scan.elements.last { return true }
    return false
  }

  /// Whether the last line ended in a `\` that's part of a word, which the shell joins to
  /// the next.
  var lineBreakIsEscaped: Bool {
    if case .character("\n", _, escaped: true)? = scan.elements.last { return true }
    return false
  }

  /// At a line's end, whether a lone `\` continues it on the next: joined by one space, as
  /// a one-line command's are.
  mutating func joinNextLine() -> Bool {
    guard scan.escaped, isUnquoted, scan.elements.count > 1,
      case .character(let before, _, escaped: false) = scan.elements[scan.elements.count - 2],
      before.isBlank
    else { return false }
    scan.escaped = false
    scan.elements.removeLast()
    scan.trimBlanks()
    scan.elements.append(.character(" ", outer: scan.atOuter, escaped: false))
    return true
  }

  /// At a line's end, whether a `\` joins the next line to what only its characters
  /// together say how to read: `$` and `(`, `<` and `<`, a heredoc's delimiter.
  mutating func noteJoinedWord(at location: SourceLocation) {
    guard scan.escaped, scan.unclearFrom == nil,
      case .character("\\", _, _)? = scan.elements.last
    else { return }
    let joined =
      switch scan.elements.dropLast().last {
      case .dollar, .character("$", _, _), .character("<", _, _), .character("(", _, _): true
      default: !heredocs.isEmpty
      }
    if joined { scan.unclearFrom = location }
  }

  /// At a line's end, whether nothing open runs past it.
  var endsWithItsLine: Bool {
    let open = scan.contexts.filter { $0 != .comment }.count
    return open == 1 && heredocs.isEmpty && !scan.escaped
  }

  /// Whether a heredoc's lines are to be read where the scan is.
  var isUnquoted: Bool {
    if case .unquoted = scan.context { return true }
    return false
  }
}

extension ParseState {
  /// Reads a block's lines as one command, each ending in a line break: without the
  /// indentation they share, or the comments and blank lines before the first command and
  /// after the last. Nil when there's no command.
  mutating func scanBlock(_ rows: Range<Int>) -> RawCommand? {
    guard let written = commandRows(rows) else { return nil }
    // Whether a last line that looks like a comment is one depends on the quotes before it.
    var trial = self
    var trialBlock = BlockScan()
    let end = trial.scanBlockLines(written.rows, last: written.last, indent: 0, into: &trialBlock)
    let rows = written.rows.lowerBound...end
    let indent = sharedIndent(rows)
    var block = BlockScan()
    scanBlockLines(rows, last: end, indent: indent, into: &block)
    reportUnclosed(block)
    let start = SourceLocation(file: cursor.file, line: rows.lowerBound + 1, column: indent + 1)
    return RawCommand(
      parts: block.scan.parts(0..<block.scan.elements.count), location: start,
      block: RawBlock(
        rows: rows.lowerBound + 1...rows.upperBound + 1, indent: indent,
        laterLines: laterLines(block)))
  }

  /// Scans a command's rows, to the last that isn't a comment or blank, or as far past it as
  /// a quote or heredoc runs; the last row of it.
  @discardableResult
  private mutating func scanBlockLines(
    _ rows: ClosedRange<Int>, last: Int, indent: Int, into block: inout BlockScan
  ) -> Int {
    var joins = false
    for row in rows {
      (cursor.row, cursor.column) = (row, isBlankLine(row) ? cursor.lines[row].count : indent)
      if joins { cursor.skipBlanks() }
      if block.scan.context == .heredoc {
        scanHeredocLine(into: &block)
      } else {
        scanBlockLine(into: &block, joins: joins)
      }
      if row == rows.upperBound || (row >= last && block.endsWithItsLine) { return row }
      joins = block.joinNextLine()
      if joins { continue }
      block.noteJoinedWord(at: cursor.location)
      block.scan.elements.append(
        .character("\n", outer: block.scan.atOuter, escaped: block.scan.escaped))
      block.scan.follow("\n", at: cursor.location)
      if !block.heredocs.isEmpty && block.isUnquoted { block.scan.contexts.append(.heredoc) }
    }
    return rows.upperBound
  }

  /// The rows from a block's first command to its last that isn't blank, and the last that
  /// isn't a comment either.
  private func commandRows(_ rows: Range<Int>) -> (rows: ClosedRange<Int>, last: Int)? {
    let isCommand = { (row: Int) in !self.isBlankLine(row) && !cursor.isCommentLine(row) }
    guard let first = rows.first(where: isCommand), let last = rows.last(where: isCommand),
      let end = rows.last(where: { !isBlankLine($0) })
    else { return nil }
    return (first...end, last)
  }

  private func isBlankLine(_ row: Int) -> Bool { cursor.lines[row].allSatisfy(\.isBlank) }

  /// How many of the same blanks every line starts with, blank lines aside.
  private func sharedIndent(_ rows: ClosedRange<Int>) -> Int {
    var shared = cursor.lines[rows.lowerBound].prefix(while: \.isBlank)
    for row in rows where !isBlankLine(row) {
      let line = cursor.lines[row]
      shared = shared.prefix(zip(shared, line).prefix { $0 == $1 }.count)
    }
    return shared.count
  }

  /// `joins`: it continues the line before.
  private mutating func scanBlockLine(into block: inout BlockScan, joins: Bool) {
    let row = cursor.row
    var starts = block.scan.atOuter && !block.lineBreakIsEscaped && !joins
    while let character = cursor.current {
      if starts && !character.isBlank {
        block.starts.append((block.scan.elements.count, cursor.location))
        starts = false
      }
      if character == "#" && block.scan.atCommentStart { block.scan.contexts.append(.comment) }
      if character == "$" {
        scanRawDollar(into: &block.scan)
        // An unclosed value skips the lines it would continue onto: here they're the
        // command's.
        if cursor.row != row {
          cursor.row = row
          cursor.moveToLineEnd()
        }
        continue
      }
      if character == "<", let heredoc = heredocStart(&block) { block.heredocs.append(heredoc) }
      block.scan.elements.append(
        .character(character, outer: block.scan.atOuter, escaped: block.scan.escaped))
      block.scan.follow(character, at: cursor.location)
      cursor.advance()
    }
  }

  /// The heredoc a `<` starts, if it does: `<<EOF`, `<<-'EOF'`, not `<<<` or a shift.
  private func heredocStart(_ block: inout BlockScan) -> Heredoc? {
    guard block.isUnquoted, !block.scan.escaped, !block.follows("<"), cursor.peek() == "<",
      cursor.peek(2) != "<", !block.scan.isInArithmetic
    else { return nil }
    var offset = 2
    let dropsTabs = cursor.peek(offset) == "-"
    if dropsTabs { offset += 1 }
    while cursor.peek(offset)?.isBlank == true { offset += 1 }
    var delimiter = ""
    var quote: Unicode.Scalar?
    var isQuoted = false
    while let character = cursor.peek(offset) {
      offset += 1
      if let open = quote {
        if character == open { quote = nil } else { delimiter.unicodeScalars.append(character) }
      } else if character == "'" || character == "\"" {
        quote = character
        isQuoted = true
      } else if character == "\\" {
        isQuoted = true
        if let next = cursor.peek(offset) { delimiter.unicodeScalars.append(next) }
        offset += 1
      } else if character.isBlank || ";&|<>()".unicodeScalars.contains(character) {
        break
      } else {
        delimiter.unicodeScalars.append(character)
      }
    }
    guard !delimiter.isEmpty else { return nil }
    return Heredoc(
      delimiter: delimiter, dropsTabs: dropsTabs, isQuoted: isQuoted, location: cursor.location)
  }

  /// A line of a heredoc's text, the shell's but for `$$` and a `${…}`, or the line
  /// ending it.
  private mutating func scanHeredocLine(into block: inout BlockScan) {
    guard let heredoc = block.heredocs.first else { return }
    let row = cursor.row
    let text = cursor.restOfLine
    block.heredocLine += text
    if !heredoc.isQuoted,
      !block.heredocLine.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2)
    {
      block.heredocLine.removeLast()
    } else {
      let whole = block.heredocLine
      block.heredocLine = ""
      if (heredoc.dropsTabs ? String(whole.drop { $0 == "\t" }) : whole) == heredoc.delimiter {
        endHeredoc(text, in: &block)
        return
      }
    }
    while let character = cursor.current {
      if character == "$" {
        scanRawDollar(into: &block.scan)
        if cursor.row != row {
          cursor.row = row
          cursor.moveToLineEnd()
        }
        continue
      }
      block.scan.noteUnclear(character, at: cursor.location)
      block.scan.elements.append(.character(character, outer: false, escaped: false))
      cursor.advance()
    }
  }

  /// Ends the first heredoc open at its delimiter's line.
  private mutating func endHeredoc(_ text: String, in block: inout BlockScan) {
    block.heredocs.removeFirst()
    block.scan.elements += text.unicodeScalars.map { .character($0, outer: false, escaped: false) }
    cursor.moveToLineEnd()
    if block.heredocs.isEmpty { block.scan.contexts.removeLast() }
  }

  /// A quote or heredoc the block's `END` comes before the end of.
  private mutating func reportUnclosed(_ block: BlockScan) {
    if let heredoc = block.heredocs.first {
      report(
        "unclosed-quote",
        "This heredoc isn't ended before the command is: no line below it is only "
          + "`\(heredoc.delimiter)`.", at: heredoc.location)
    } else if block.scan.inQuote || block.scan.context == .backtick {
      report(
        "unclosed-quote", "This quote isn't closed before the command ends.",
        at: block.scan.quoteLocation ?? cursor.location)
    }
  }

  /// Each line but the first that starts a command, to where the next does.
  private func laterLines(_ block: BlockScan) -> [RawCommand] {
    let ends = block.starts.dropFirst().map(\.index) + [block.scan.elements.count]
    return zip(block.starts, ends).dropFirst().compactMap { start, end in
      var line = block.scan
      line.elements = Array(line.elements[start.index..<end])
      while case .character(let last, _, escaped: false)? = line.elements.last,
        last.isBlank || last == "\n"
      {
        line.elements.removeLast()
      }
      if case .character("#", _, _)? = line.elements.first { return nil }
      let parts = line.parts(0..<line.elements.count)
      return parts.isEmpty ? nil : RawCommand(parts: parts, location: start.location)
    }
  }
}
