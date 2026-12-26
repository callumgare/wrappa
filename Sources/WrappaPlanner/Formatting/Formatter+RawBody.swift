import WrappaSyntax

// A command written as a block (docs/wrapp/syntax.md § "A command as a block").
extension FormatWriter {
  /// Writes a block's command between its line and its `END`: moved to the body's indent
  /// together, each line otherwise as written but for its values' expressions, and the
  /// comments around it laid out as any body's are.
  ///
  /// docs/cli/fmt.md § "The style" - a command's own lines keep their indentation within it.
  mutating func writeRawBody(_ block: RawBlock, of node: Node, rows: Range<Int>, indent: Int) {
    let (first, last) = (block.rows.lowerBound - 1, block.rows.upperBound - 1)
    var before = collapsedBlanks(elements(rows: rows.lowerBound..<first, nodes: []))
    let blankBefore = !before.isEmpty && lines[first - 1].allSatisfy(\.isBlank)
    if blankBefore { before.append(.blank) }
    render(before, indent: indent, context: [])
    let command = (first...last).map { row -> String in
      let line = lines[row]
      guard !line.allSatisfy(\.isBlank) else { return "" }
      return normalizedRaw(line[block.indent...])
    }
    let pad = spaces(indent)
    output += command.map { $0.isEmpty ? "" : pad + $0 }
    let after = collapsedBlanks(elements(rows: last + 1..<rows.upperBound, nodes: []))
    if !after.isEmpty {
      if lines[last + 1].allSatisfy(\.isBlank) { output.append("") }
      render(after, indent: indent, context: [])
    }
    guard recordsDisplays, let chunk = displays[node.location]?.popLast() else { return }
    let text = ([chunk.text] + command.map { $0.isEmpty ? "" : spaces(2) + $0 })
      .joined(separator: "\n")
    let spans = chunk.spans.filter { $0.kind == .path } + Self.expressionSpans(in: text)
    displays[node.location]?.append(DisplayChunk(text: text, spans: Self.ordered(spans)))
  }
}
