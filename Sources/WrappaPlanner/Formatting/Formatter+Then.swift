import WrappaSyntax

// A line with a `THEN`, and the statement after it
// (docs/wrapp/syntax.md § "`THEN`: a body of one statement").
extension FormatWriter {
  /// How a node's line is written, the statement after its `THEN` included.
  func linePlan(of node: Node, in context: [String]) -> LinePlan {
    let shape = self.shape(of: node, in: context)
    var plan = LinePlan(
      keyword: node.keywordWords, rest: shape.rest, wordsBeforeRest: shape.wordsBeforeRest)
    if let then = node.thenKeyword, let statement = node.body?.first {
      plan.then = then
      plan.statement = [linePlan(of: statement, in: context + [node.keyword.uppercased()])]
    }
    return plan
  }

  /// A line with a `THEN`: one line, written as one. Each statement on it has a display of
  /// its own: the outer's ends with its `THEN`, and the one after is its body's
  /// (docs/formats/plan.md § "Content and spans").
  mutating func renderThen(_ node: Node, indent: Int, context: [String]) {
    var statements = [(node, context)]
    while let (last, context) = statements.last, last.thenKeyword != nil,
      let inner = last.body?.first
    {
      statements.append((inner, context + [last.keyword.uppercased()]))
    }
    if let unknown = statements.map(\.0).first(where: { !isPlaced($0) }) {
      keepAsWritten(node, unknown: unknown)
    } else {
      writeLine(rows: node.lineRange, indent: indent, plan: linePlan(of: node, in: context))
    }
    guard recordsDisplays else { return }
    let whole = lines
    for (statement, context) in statements {
      // Only the statement's own words are left on its rows, where they're written.
      let start = statement.location
      lines[start.line - 1].replaceSubrange(
        0..<start.column - 1, with: Array(repeating: " ", count: start.column - 1))
      var rows = start.line...statement.lineRange.upperBound
      if let then = statement.thenKeyword {
        lines[then.line - 1].removeSubrange((then.column + 3)...)
        rows = start.line...then.line
      }
      if isPlaced(statement) {
        var plan = linePlan(of: statement, in: context)
        if plan.then != nil { plan.statement = [LinePlan(keyword: [])] }
        var writer = LineWriter(lines: lines, plan: plan, indent: 0, firstRow: rows.lowerBound - 1)
        for row in rows { writer.write(row: row - 1) }
        writer.finish()
        displays[start] = [displayChunk(writer, paths: pathWords[start] ?? [])]
      } else {
        displays[start] = [keptDisplay(statement)]
      }
      lines = whole
    }
  }
}
