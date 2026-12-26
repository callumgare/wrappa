import WrappaSyntax

extension FormatWriter {
  /// Writes each `AS` ending a placed line in upper case, where it's written.
  ///
  /// docs/wrapp/syntax.md § "Names and `AS`" - `wrappa fmt` writes it `AS`.
  mutating func writeAS(in nodes: [Node], context: [String]) {
    for node in nodes {
      if isPlaced(node), let at = node.asKeyword {
        let (row, column) = (at.line - 1, at.column - 1)
        if column + 2 <= lines[row].count,
          String(scalars: lines[row][column..<column + 2]).lowercased() == "as"
        {
          lines[row].replaceSubrange(column..<column + 2, with: ["A", "S"])
        }
      }
      let inner = context + [node.keyword.uppercased()]
      writeAS(in: node.body ?? [], context: inner)
      for branch in node.branches { writeAS(in: branch.body, context: inner) }
    }
  }
}
