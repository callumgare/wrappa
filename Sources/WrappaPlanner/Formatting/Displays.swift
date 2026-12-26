import WrappaExtensionKit
import WrappaSyntax

// A statement's text as `fmt` lays it out, chunk by chunk, comments removed, and where
// values go in it (docs/formats/plan.md § "Content and spans"). It's written by fmt's
// own line writer, so a display can't drift from what `wrappa fmt` writes.

/// Where a value goes in a chunk's display: offsets in Unicode scalars, `end` exclusive.
package struct DisplaySpan: Sendable, Hashable {
  package enum Kind: String, Sendable, Hashable {
    /// A `${…}`.
    case expression
    /// A path the statement reads or writes, its quotes included.
    case path
  }

  package var start: Int
  package var end: Int
  package var kind: Kind

  package init(start: Int, end: Int, kind: Kind) {
    self.start = start
    self.end = end
    self.kind = kind
  }
}

/// A chunk of a statement as `fmt` lays it out (its first line, an `ELSE IF`, `ELSE` or
/// `UNTIL`, its `END`), comments removed, and its spans in order of `start`, a span before
/// one inside it.
package struct DisplayChunk: Sendable, Hashable {
  package var text: String
  package var spans: [DisplaySpan]

  package init(text: String, spans: [DisplaySpan]) {
    self.text = text
    self.spans = spans
  }
}

/// A word that's a path, as written: its row and column (from 0), and the length of what
/// comes before the path in its token (an option's `--name=`).
struct PathWord: Hashable {
  var row: Int
  var column: Int
  var prefix: Int
}

extension Formatter {
  /// Every node's chunks, by where its keyword is, bodies' nodes included: its first line,
  /// each `ELSE IF`, `ELSE` or `UNTIL`, and its `END`.
  static func displays(
    of text: String, file: String, instructions: [String: CustomInstruction] = [:]
  ) throws(FormatFailed) -> [SourceLocation: [DisplayChunk]] {
    var signatures = Signatures()
    var tree = Parser.parse(text, file: file, signatures: signatures)
    let custom = CustomInstruction.registered(in: tree.nodes).merging(instructions) { _, read in
      read
    }
    let sharing = Signatures.sharingKeywords(Set(custom.keys))
    if !sharing.isEmpty {
      signatures = Signatures(custom: sharing)
      tree = Parser.parse(text, file: file, signatures: signatures)
    }
    if !tree.problems.isEmpty {
      throw FormatFailed(problems: tree.problems.map(Problem.init))
    }
    let bound = Binder.bind(
      tree, instructions: custom,
      unresolvedModules: tree.nodes.anySatisfies { $0.keyword.uppercased() == "USE" })
    return displays(
      tree: tree, bound: bound.nodes, signatures: signatures, instructions: instructions)
  }

  /// Every node's chunks, of a file already parsed and bound: its paths are the words
  /// binding read into a slot whose kind is a path.
  static func displays(
    tree: SyntaxTree, bound: [BoundStatement], signatures: Signatures,
    instructions: [String: CustomInstruction]
  ) -> [SourceLocation: [DisplayChunk]] {
    var writer = FormatWriter(tree: tree, signatures: signatures, instructions: instructions)
    writer.pathWords = pathWords(in: bound)
    writer.recordsDisplays = true
    _ = writer.write()
    return writer.displays
  }

  /// The words of each node that are paths, by where the node's keyword is: an argument or
  /// an option whose slot's kind is a path, and a `USE`'s file.
  static func pathWords(in nodes: [BoundStatement]) -> [SourceLocation: [PathWord]] {
    var found: [SourceLocation: [PathWord]] = [:]
    func walk(_ nodes: [BoundStatement]) {
      for node in nodes {
        var words: [PathWord] = []
        for argument in node.arguments {
          let schema =
            argument.slot.variadic ? (argument.slot.schema.items ?? .any) : argument.slot.schema
          guard Self.isPath(schema) else { continue }
          if case .expression = argument.value { continue }
          words.append(
            PathWord(
              row: argument.location.line - 1, column: argument.location.column - 1, prefix: 0))
        }
        for option in node.options where option.declared {
          guard
            let slot = node.form?.slots.first(where: {
              $0.role == .option && $0.name == option.name
            })
          else { continue }
          let schema = slot.repeats ? (slot.schema.items ?? .any) : slot.schema
          guard Self.isPath(schema), let value = option.value else { continue }
          if case .expression = value { continue }
          words.append(
            PathWord(
              row: option.location.line - 1, column: option.location.column - 1,
              prefix: option.name.unicodeScalars.count + 3))
        }
        // docs/modules/overview.md § "Importing" - a USE's file starts with ./, ../ or /;
        // anything else is a core module's name.
        if node.syntax.keyword.uppercased() == "USE", let word = node.syntax.firstPlainWord,
          Program.isFilePath(word.literal ?? word.text)
        {
          words.append(
            PathWord(row: word.location.line - 1, column: word.location.column - 1, prefix: 0))
        }
        if !words.isEmpty { found[node.syntax.location] = words }
        walk(node.body ?? [])
        for branch in node.branches { walk(branch) }
      }
    }
    walk(nodes)
    return found
  }

  /// Whether a slot's kind is a path's.
  static func isPath(_ schema: Schema) -> Bool {
    [.appRelativePath, .hostRelativePath, .anyPath].contains(schema.meaning)
  }

  /// The literal text of a node's chunks, each from its first character, comments and
  /// continuation lines kept, and where each is written: its first line, as far as its
  /// `THEN` when it has one, each further branch's line, and its `END`.
  static func chunkTexts(of node: Node, lines: [String]) -> [(text: String, at: SourceLocation)] {
    func text(_ rows: ClosedRange<Int>, from location: SourceLocation) -> String {
      rows.map { row -> String in
        guard lines.indices.contains(row - 1) else { return "" }
        var line = lines[row - 1]
        if line.hasSuffix("\r") { line.removeLast() }
        guard row == location.line else { return line }
        let scalars = Array(line.unicodeScalars)
        let start = min(max(location.column - 1, 0), scalars.count)
        return String(scalars: scalars[start...])
      }.joined(separator: "\n")
    }
    let lastRow = node.raw?.block?.rows.upperBound ?? node.lineRange.upperBound
    var first = text(node.location.line...lastRow, from: node.location)
    if let then = node.thenKeyword {
      first = text(node.location.line...then.line, from: node.location)
      let start = then.line == node.location.line ? node.location.column : 1
      let rows = first.split(separator: "\n", omittingEmptySubsequences: false)
      let last = String(
        scalars: (rows.last ?? "").unicodeScalars.prefix(then.column - start + 4))
      first = (rows.dropLast().map(String.init) + [last]).joined(separator: "\n")
    }
    var chunks = [(first, node.location)]
    for branch in node.branches {
      chunks.append(
        (
          text(branch.location.line...branch.lineRange.upperBound, from: branch.location),
          branch.location
        ))
    }
    if let end = node.endLocation, node.branches.last?.location != end {
      chunks.append((text(end.line...end.line, from: end), end))
    }
    return chunks
  }
}

extension FormatWriter {
  /// A chunk's display from the line writer that wrote it: its rows but comment lines,
  /// each without the comment ending it and with the statement's indent taken off; its
  /// spans, each `${…}` in it and each of the node's paths on its rows.
  func displayChunk(_ writer: LineWriter, paths: [PathWord]) -> DisplayChunk {
    var rows: [String] = []
    var spans: [DisplaySpan] = []
    var offset = 0
    for (index, line) in writer.output.enumerated() where !writer.commentRows.contains(index) {
      var text = line
      let source = writer.rowSources[index]
      if let comment = source.comment, text.hasSuffix(comment) {
        text.removeLast(comment.count)
      }
      while text.last == " " || text.last == "\t" { text.removeLast() }
      guard !text.isEmpty else { continue }
      let dropped = min(writer.indent, text.prefix(while: { $0 == " " }).count)
      text.removeFirst(dropped)
      for path in paths where path.row == source.row {
        guard let token = source.tokens.first(where: { $0.start == path.column }) else {
          continue
        }
        let start = offset + source.pad - dropped + token.column
        spans.append(
          DisplaySpan(
            start: start + path.prefix, end: start + token.length, kind: .path))
      }
      rows.append(text)
      offset += text.unicodeScalars.count + 1
    }
    let display = rows.joined(separator: "\n")
    spans += Self.expressionSpans(in: display)
    return DisplayChunk(text: display, spans: Self.ordered(spans))
  }

  /// A node kept as written, which fmt can't place: its rows, comment lines and the
  /// comment ending it removed, its keyword in upper case, the node's indent taken off.
  func keptDisplay(_ node: Node) -> DisplayChunk {
    var rows: [String] = []
    for row in node.lineRange {
      var line = Array(lines[row - 1])
      if row == node.location.line {
        let start = min(max(node.location.column - 1, 0), line.count)
        line = Array(line[start...])
        let end = line.firstIndex(where: \.isBlank) ?? line.count
        line.replaceSubrange(
          0..<end, with: Array(String(scalars: line[0..<end]).uppercased().unicodeScalars))
      } else {
        if line.first(where: { !$0.isBlank }) == "#" { continue }
        var dropped = 0
        while dropped < node.location.column - 1, line.first == " " {
          line.removeFirst()
          dropped += 1
        }
      }
      var text = String(scalars: line)
      if row == node.lineRange.upperBound, let comment = node.comment, text.hasSuffix(comment) {
        text.removeLast(comment.count)
      }
      while text.last == " " || text.last == "\t" { text.removeLast() }
      rows.append(text)
    }
    let display = rows.joined(separator: "\n")
    return DisplayChunk(text: display, spans: Self.ordered(Self.expressionSpans(in: display)))
  }

  /// Each `${…}` in a display, `$$` being a `$` written.
  static func expressionSpans(in display: String) -> [DisplaySpan] {
    let scalars = Array(display.unicodeScalars)
    var spans: [DisplaySpan] = []
    var index = 0
    while index < scalars.count {
      guard scalars[index] == "$", index + 1 < scalars.count else {
        index += 1
        continue
      }
      if scalars[index + 1] == "$" {
        index += 2
      } else if scalars[index + 1] == "{" {
        let end = valueEnd(scalars, from: index)
        spans.append(DisplaySpan(start: index, end: end, kind: .expression))
        index = end
      } else {
        index += 1
      }
    }
    return spans
  }

  /// Spans in order of `start`, one before those inside it.
  static func ordered(_ spans: [DisplaySpan]) -> [DisplaySpan] {
    spans.sorted { first, second in
      if first.start != second.start { return first.start < second.start }
      if first.end != second.end { return first.end > second.end }
      return first.kind == .path && second.kind == .expression
    }
  }
}
