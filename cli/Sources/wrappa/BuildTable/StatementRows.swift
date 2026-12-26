import Foundation
import Wrappa

/// A statement's rows: its lines as `wrappa fmt` writes them, coloured as wrappa highlights
/// Wrapp, each `${…}`'s value beneath it.
struct StatementRows {
  var depth: Int
  var muted: Bool
  /// Whether something hangs from it, so its continued lines move onto the rule.
  var grouped: Bool
  /// What its first line starts with: compact's `<stage> ›`.
  var prefix: [TableSpan] = []
  var shortening: TableRow.Shortening

  var pad: Int { depth * 2 }

  /// A chunk's rows, the first with `status`; its values beneath its `${…}` when given.
  func rows(_ chunk: TablePlan.Chunk, values: [JSONValue?]?, status: TableRow.Status) -> [TableRow]
  {
    let lines = chunk.display.split(separator: "\n", omittingEmptySubsequences: false).map(
      String.init)
    let colours = muted ? [:] : Self.colours(chunk.display)
    let prefixWidth = DisplayWidth.of(prefix.map(\.text).joined())
    // On the rule, a block keeps its indents; any other's lines line up.
    func onRule(_ leading: Int) -> Int { chunk.isBlock ? leading + 4 : max(leading, 4) }
    var rows: [TableRow] = []
    var lineStart = 0
    for (index, line) in lines.enumerated() {
      let scalars = line.unicodeScalars.count
      let leading = line.prefix { $0 == " " }.count
      let body = String(line.dropFirst(leading))
      var spans: [TableSpan] = []
      let column: Int
      if index == 0 {
        spans = prefix.enumerated().map { offset, span in
          var span = span
          if offset == 0 { span.column = pad }
          return span
        }
        column = pad + prefixWidth
      } else {
        if grouped { spans.append(.glyph("│", column: pad + 2)) }
        column = pad + (grouped ? onRule(leading) : leading)
      }
      var text = Self.styled(
        body, colours: colours[index + 1] ?? [], offset: leading, muted: muted)
      if !text.isEmpty { text[0].column = column }
      spans += text
      rows.append(
        TableRow(status: index == 0 ? status : .none, spans: spans, shortening: shortening))
      if let values {
        let cells = chunk.spans.enumerated().compactMap { offset, span -> (Int, String)? in
          guard span.kind == "expression", span.start >= lineStart,
            span.start < lineStart + scalars,
            offset < values.count, let value = values[offset]
          else { return nil }
          let before = String(
            String.UnicodeScalarView(line.unicodeScalars.prefix(span.start - lineStart)))
          let base =
            index == 0 ? pad + prefixWidth : pad + (grouped ? onRule(leading) - leading : 0)
          return (base + DisplayWidth.of(before), TableText.json(value))
        }
        rows += valueRows(cells)
      }
      lineStart += scalars + 1
    }
    return rows
  }

  /// The rows beneath a line holding its values: as few as fit, the rightmost placed first, a
  /// value that would run into the one to its right on a later row, with `│` under its `$`
  /// on the rows between.
  func valueRows(_ values: [(column: Int, text: String)]) -> [TableRow] {
    var pending = values.sorted { $0.column < $1.column }
    var rows: [TableRow] = []
    let style = TableStyle.added(muted: muted)
    while !pending.isEmpty {
      var cells: [TableSpan] = []
      var deferred: [(column: Int, text: String)] = []
      var limit = Int.max
      for value in pending.reversed() {
        let width = 2 + DisplayWidth.of(value.text)
        if value.column + width < limit {
          cells.append(TableSpan("└", style: style, column: value.column, isGlyph: true))
          cells.append(TableSpan(" " + value.text, style: style))
        } else {
          cells.append(TableSpan("│", style: style, column: value.column, isGlyph: true))
          deferred.insert(value, at: 0)
        }
        limit = value.column
      }
      var spans: [TableSpan] = []
      if grouped, (pending.first?.column ?? 0) > pad + 2 {
        spans.append(.glyph("│", column: pad + 2))
      }
      // Placed left to right: each cell's column, then the text after it.
      var placed: [[TableSpan]] = []
      var index = 0
      while index < cells.count {
        var cell = [cells[index]]
        if index + 1 < cells.count, cells[index + 1].column == nil {
          cell.append(cells[index + 1])
          index += 1
        }
        placed.append(cell)
        index += 1
      }
      spans += placed.reversed().flatMap { $0 }
      rows.append(TableRow(spans: spans, shortening: shortening))
      pending = deferred
    }
    return rows
  }

  /// Each line's colours, by line, from wrappa's highlighter
  /// (docs/language-support.md § "What's highlighted").
  static func colours(_ display: String) -> [Int: [(start: Int, length: Int, code: String)]] {
    var colours: [Int: [(start: Int, length: Int, code: String)]] = [:]
    for span in Wrappa.highlight(display, as: .statement) {
      guard let code = Styled.code(span.scope) else { continue }
      colours[span.line, default: []].append((span.column - 1, span.length, code))
    }
    return colours
  }

  /// Text as spans, coloured by `colours` (scalar offsets in its line, which starts `offset`
  /// scalars before it), or dim when muted.
  static func styled(
    _ text: String, colours: [(start: Int, length: Int, code: String)], offset: Int, muted: Bool
  ) -> [TableSpan] {
    guard !text.isEmpty else { return [] }
    if muted { return [TableSpan(text, style: TableStyle.muted)] }
    let scalars = Array(text.unicodeScalars)
    var spans: [TableSpan] = []
    var position = 0
    func piece(_ range: Range<Int>, _ style: String) {
      guard !range.isEmpty else { return }
      spans.append(TableSpan(String(String.UnicodeScalarView(scalars[range])), style: style))
    }
    for colour in colours.sorted(by: { $0.start < $1.start }) {
      let start = max(colour.start - offset, position)
      let end = min(colour.start - offset + colour.length, scalars.count)
      guard start < end else { continue }
      piece(position..<start, "")
      piece(start..<end, colour.code)
      position = end
    }
    piece(position..<scalars.count, "")
    return spans
  }

  /// compact's one row for a statement: its lines joined, each `${…}` replaced by its value;
  /// of a block's, only its command's first line, `…` standing for any more
  /// (docs/cli/build.md § "Detail levels").
  static func substituted(_ chunk: TablePlan.Chunk, values: [JSONValue?]) -> String {
    var scalars = Array(chunk.display.unicodeScalars)
    let replaced = chunk.spans.enumerated()
      .filter {
        $0.element.kind == "expression" && $0.offset < values.count && values[$0.offset] != nil
      }
      .sorted { $0.element.start > $1.element.start }
    var last = Int.max
    for (offset, span) in replaced where span.end <= last && span.end <= scalars.count {
      let value = values[offset].map(TableText.inline) ?? ""
      scalars.replaceSubrange(span.start..<span.end, with: Array(value.unicodeScalars))
      last = span.start
    }
    let text = String(String.UnicodeScalarView(scalars))
    var lines = text.split(separator: "\n").map { line in
      var line = line.trimmingCharacters(in: .whitespaces)
      if line.hasSuffix("\\") {
        line = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
      }
      return line
    }.filter { !$0.isEmpty }
    if chunk.isBlock { lines = Array(lines.prefix(2)) }
    return lines.joined(separator: " ")
  }
}
