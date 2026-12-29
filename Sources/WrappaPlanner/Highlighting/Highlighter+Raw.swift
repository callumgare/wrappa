import WrappaSyntax

extension Highlighter {
  /// A raw command, the shell's text, with Wrapp's `${…}` and `$$` in it
  /// (docs/wrapp/syntax.md § "A raw command"), to the statement's last line, or to the
  /// `AS` that ends a `RUN --detach`'s.
  mutating func raw(from location: SourceLocation, lastRow: Int, stop: SourceLocation? = nil) {
    var row = location.line - 1
    var column = location.column - 1
    var runStart = column
    while row < lines.count {
      let end = stopColumn(row: row, stop: stop) ?? lines[row].count
      if column >= end || isContinuation(row: row, column: column) {
        shellRun(row: row, from: runStart, to: column)
        guard column < end, let next = continuedRow(after: row, upTo: lastRow) else { return }
        row = next
        column = 0
        runStart = 0
        continue
      }
      guard lines[row][column] == "$", column + 1 < end,
        lines[row][column + 1] == "$" || lines[row][column + 1] == "{"
      else {
        column += 1
        continue
      }
      shellRun(row: row, from: runStart, to: column)
      if lines[row][column + 1] == "$" {
        add(.escape, row: row, column: column, length: 2)
        column += 2
      } else {
        column = interpolation(row: row, at: column, end: end)
      }
      runStart = column
    }
  }

  /// The lines of a command written as a block, whose `\`s are the shell's.
  /// docs/wrapp/syntax.md § "A command as a block"
  mutating func rawBlock(_ block: RawBlock) {
    for row in block.rows.lowerBound - 1..<block.rows.upperBound where !isCommentLine(row) {
      let end = lines[row].count
      var (column, runStart) = (0, 0)
      while column < end {
        guard lines[row][column] == "$", column + 1 < end,
          lines[row][column + 1] == "$" || lines[row][column + 1] == "{"
        else {
          column += 1
          continue
        }
        shellRun(row: row, from: runStart, to: column)
        if lines[row][column + 1] == "$" {
          add(.escape, row: row, column: column, length: 2)
          column += 2
        } else {
          column = interpolation(row: row, at: column, end: end)
        }
        runStart = column
      }
      shellRun(row: row, from: runStart, to: end)
    }
  }

  /// The column a raw command stops at on a row: its `AS`'s, on its row.
  func stopColumn(row: Int, stop: SourceLocation?) -> Int? {
    guard let stop, stop.line - 1 == row else { return nil }
    return stop.column - 1
  }

  /// The shell's text between two columns, its blanks at either end left out.
  mutating func shellRun(row: Int, from start: Int, to end: Int) {
    var (start, end) = (start, min(end, lines[row].count))
    while start < end, lines[row][start].isBlank { start += 1 }
    while end > start, lines[row][end - 1].isBlank { end -= 1 }
    add(.shellCommand, row: row, column: start, length: end - start)
  }
}
