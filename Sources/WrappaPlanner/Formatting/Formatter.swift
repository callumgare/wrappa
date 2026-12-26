import WrappaSyntax

/// A `.wap` file in the one style, and what `wrappa fmt` couldn't place.
///
/// See docs/cli/fmt.md § "The style".
public struct FormatResult: Sendable, Equatable {
  /// The file, formatted.
  public var text: String
  /// The lines whose signature fmt couldn't read, which keep the indentation and spacing
  /// they're written with (`signature-unknown`), by where they are.
  public var notes: [Problem]

  public init(text: String, notes: [Problem] = []) {
    self.text = text
    self.notes = notes
  }
}

/// A `.wap` file fmt couldn't read: the parser's problems. A file that doesn't parse isn't
/// formatted, as what its lines are isn't known.
package struct FormatFailed: Error, Sendable {
  package var problems: [Problem]
}

/// `wrappa fmt`: writes a `.wap` file in the one style from its lossless syntax tree,
/// never changing what it means (docs/cli/fmt.md § "The style",
/// docs/architecture.md § "The parser and the planner").
///
/// It lives beside the keyword table rather than in WrappaSyntax because the style reads
/// more than a line's shape: a signature's connecting words (`FROM`, `IN`, `DIRECTLY`,
/// a watcher's), which keywords are steps, and the instructions a file registers.
package enum Formatter {
  package static func format(_ text: String, file: String) throws(FormatFailed) -> FormatResult {
    try format(text, file: file, instructions: [:])
  }

  static func format(
    _ text: String, file: String, instructions: [String: CustomInstruction]
  ) throws(FormatFailed) -> FormatResult {
    var signatures = Signatures()
    var tree = Parser.parse(text, file: file, signatures: signatures)
    // docs/wrapp/blocks-and-scope.md § "Body contexts" - a custom instruction named like a
    // keyword is one line of words where the keyword isn't taken.
    let sharing = Signatures.sharingKeywords(
      Set(instructions.keys).union(CustomInstruction.registered(in: tree.nodes).keys))
    if !sharing.isEmpty {
      signatures = Signatures(custom: sharing)
      tree = Parser.parse(text, file: file, signatures: signatures)
    }
    if !tree.problems.isEmpty {
      throw FormatFailed(problems: tree.problems.map(Problem.init))
    }
    var writer = FormatWriter(tree: tree, signatures: signatures, instructions: instructions)
    return writer.write()
  }

  /// Formats a file at a path, after reading what the request lets it: the modules it
  /// uses and its code instructions' signatures, so their lines are placed by them
  /// (docs/cli/fmt.md § "The style" - a module's instruction keeps its spacing until modules
  /// are read; a code instruction's program is asked for its signature).
  package static func format(_ text: String, file: String, request: PlanningRequest)
    async throws(FormatFailed) -> FormatResult
  {
    let program = await Program.load(request.file, text: text, request: request)
    return try format(text, file: file, instructions: program.files.first?.instructions ?? [:])
  }
}

/// A body's contents in the order written: its nodes, comment lines and blank lines.
enum LayoutElement {
  case node(Node)
  /// A line that's only a comment, by its row (from 0).
  case comment(Int)
  case blank

  var isComment: Bool {
    if case .comment = self { return true }
    return false
  }

  var isBlank: Bool {
    if case .blank = self { return true }
    return false
  }

  /// The node, if it's a `STAGE`.
  var isStage: Bool {
    if case .node(let node) = self { return node.keywordWords == ["STAGE"] }
    return false
  }
}

extension Node {
  /// The keyword's words, upper-cased.
  var keywordWords: [String] {
    keyword.split(separator: " ").map { $0.uppercased() }
  }

  /// The last row (from 0) the node spans, its body and closing line included.
  var lastRow: Int {
    var last = lineRange.upperBound - 1
    if let end = endLocation { last = max(last, end.line - 1) }
    for branch in branches { last = max(last, branch.lineRange.upperBound - 1) }
    return last
  }
}

/// Writes a parsed file back in the style.
struct FormatWriter {
  /// The physical lines, without a carriage return ending one.
  var lines: [[Unicode.Scalar]]
  let tree: SyntaxTree
  let signatures: Signatures
  let custom: [String: CustomInstruction]
  var notes: [Problem] = []
  var output: [String] = []
  /// Whether each node's chunks are kept as `displays`, with its paths' spans from
  /// `pathWords` (docs/formats/plan.md § "Content and spans").
  var recordsDisplays = false
  var pathWords: [SourceLocation: [PathWord]] = [:]
  var displays: [SourceLocation: [DisplayChunk]] = [:]

  init(tree: SyntaxTree, signatures: Signatures, instructions: [String: CustomInstruction] = [:]) {
    self.tree = tree
    self.signatures = signatures
    lines = tree.lines.map { line in
      var characters = Array(line.unicodeScalars)
      if characters.last == "\r" { characters.removeLast() }
      return characters
    }
    custom = CustomInstruction.registered(in: tree.nodes).merging(instructions) { _, read in read }
  }

  mutating func write() -> FormatResult {
    writeAS(in: tree.nodes, context: [])
    var top = elements(rows: 0..<lines.count, nodes: tree.nodes)
    top = spacedTopLevel(movingStages(top))
    render(top, indent: 0, context: [])
    let text = output.isEmpty ? "" : output.joined(separator: "\n") + "\n"
    return FormatResult(text: text, notes: notes)
  }

  // MARK: Layout

  /// A body's elements, from its rows and its nodes.
  func elements(rows: Range<Int>, nodes: [Node]) -> [LayoutElement] {
    var result: [LayoutElement] = []
    var row = rows.lowerBound
    var next = 0
    while row < rows.upperBound {
      if next < nodes.count, nodes[next].lineRange.lowerBound - 1 == row {
        result.append(.node(nodes[next]))
        row = nodes[next].lastRow + 1
        next += 1
        continue
      }
      result.append(lines[row].allSatisfy(\.isBlank) ? .blank : .comment(row))
      row += 1
    }
    return result
  }

  /// Every stage written below the top level's `FROM`, or with none its first step,
  /// moved above it, in the order written, with the comment lines leading into it; the
  /// rest keeps its order.
  ///
  /// docs/cli/fmt.md § "The style" - every stage above the top level's FROM, or, with none,
  /// above the first top-level step.
  func movingStages(_ elements: [LayoutElement]) -> [LayoutElement] {
    guard
      let firstStep = elements.firstIndex(where: { element in
        if case .node(let node) = element {
          return isStep(node) || node.keywordWords == ["FROM"]
        }
        return false
      })
    else { return elements }
    // The step's own leading comments stay with it.
    var insertAt = firstStep
    while insertAt > 0, elements[insertAt - 1].isComment { insertAt -= 1 }
    var moved: [LayoutElement] = []
    var rest: [LayoutElement] = []
    var comments: [LayoutElement] = []
    for element in elements[insertAt...] {
      if element.isComment {
        comments.append(element)
      } else if element.isStage {
        moved += comments + [element]
        comments = []
      } else {
        rest += comments + [element]
        comments = []
      }
    }
    return Array(elements[..<insertAt]) + moved + rest + comments
  }

  /// Whether a top-level node is a step, which stages are moved above: what changes the
  /// tree or runs a process, an instruction fmt can't see into (a custom or module's), or
  /// a block holding one.
  ///
  /// docs/cli/fmt.md § "The style" - a step here is a statement that runs a process or
  /// changes the tree.
  func isStep(_ node: Node) -> Bool {
    let words = node.keywordWords
    switch words.first {
    case "ADD", "RUN", "EDIT", "START", "STOP", "WAIT", "MOUNT", "UNMOUNT": return true
    case "IF", "FOR", "LAYER-HINT":
      return (node.body ?? []).contains(where: isStep)
        || node.branches.contains { $0.body.contains(where: isStep) }
    default: return KeywordTable.keyword(startingWith: words) == nil
    }
  }

  /// The top level's blank lines: one before and after each stage (its leading comments
  /// before it), none at the file's start or end, and never two in a row.
  ///
  /// docs/cli/fmt.md § "The style" - one blank line between stages, before the comments
  /// that lead into a STAGE, and never two blank lines in a row.
  func spacedTopLevel(_ elements: [LayoutElement]) -> [LayoutElement] {
    var spaced: [LayoutElement] = []
    var index = 0
    while index < elements.count {
      var end = index
      while end < elements.count, elements[end].isComment { end += 1 }
      if end < elements.count, elements[end].isStage {
        spaced += [.blank] + elements[index...end] + [.blank]
        index = end + 1
      } else {
        spaced.append(elements[index])
        index += 1
      }
    }
    return collapsedBlanks(spaced)
  }

  /// Blank lines with none at the start or end, and never two in a row.
  func collapsedBlanks(_ elements: [LayoutElement]) -> [LayoutElement] {
    var result: [LayoutElement] = []
    for element in elements {
      if element.isBlank && (result.last?.isBlank ?? true) { continue }
      result.append(element)
    }
    while result.last?.isBlank == true { result.removeLast() }
    return result
  }

  // MARK: Rendering

  mutating func render(_ elements: [LayoutElement], indent: Int, context: [String]) {
    for element in elements {
      switch element {
      case .blank: output.append("")
      case .comment(let row):
        output.append(spaces(indent) + trimmedEnd(lines[row].drop(while: \.isBlank)))
      case .node(let node): render(node, indent: indent, context: context)
      }
    }
  }

  mutating func render(_ node: Node, indent: Int, context: [String]) {
    if node.thenKeyword != nil { return renderThen(node, indent: indent, context: context) }
    guard isPlaced(node) else {
      keepAsWritten(node)
      if recordsDisplays { displays[node.location] = [keptDisplay(node)] }
      return
    }
    let plan = linePlan(of: node, in: context)
    writeLine(rows: node.lineRange, indent: indent, plan: plan, node: node, paths: true)
    guard let body = node.body else { return }
    let inner = context + [node.keyword.uppercased()]
    var start = node.lineRange.upperBound
    var children = body
    for branch in node.branches {
      writeBody(rows: start..<(branch.lineRange.lowerBound - 1), nodes: children, indent, inner)
      let words = branch.keyword.split(separator: " ").map { $0.uppercased() }
      writeLine(
        rows: branch.lineRange, indent: indent,
        plan: LinePlan(keyword: words, rest: branch.expression == nil ? .words : .expression),
        node: node)
      start = branch.lineRange.upperBound
      children = branch.body
    }
    guard let end = node.endLocation, node.branches.last?.location != end else { return }
    if let raw = node.raw, let block = raw.block {
      writeRawBody(block, of: node, rows: start..<(end.line - 1), indent: indent + 2)
    } else {
      writeBody(rows: start..<(end.line - 1), nodes: children, indent, inner)
    }
    writeLine(
      rows: end.line...end.line, indent: indent, plan: LinePlan(keyword: ["END"]), node: node)
  }

  /// A body's lines, two spaces in from the line that opens it, with no blank line at
  /// its start or end.
  ///
  /// docs/cli/fmt.md § "The style" - two spaces of indent for each block's body.
  mutating func writeBody(rows: Range<Int>, nodes: [Node], _ indent: Int, _ context: [String]) {
    var body = collapsedBlanks(elements(rows: rows, nodes: nodes))
    while body.first?.isBlank == true { body.removeFirst() }
    render(body, indent: indent + 2, context: context)
  }

  /// Writes one of a node's chunks, and keeps it as its display when they're recorded.
  mutating func writeLine(
    rows: ClosedRange<Int>, indent: Int, plan: LinePlan, node: Node? = nil, paths: Bool = false
  ) {
    var writer = LineWriter(lines: lines, plan: plan, indent: indent, firstRow: rows.lowerBound - 1)
    for row in rows { writer.write(row: row - 1) }
    writer.finish()
    output += writer.output
    if recordsDisplays, let node {
      let chunk = displayChunk(writer, paths: paths ? pathWords[node.location] ?? [] : [])
      displays[node.location, default: []].append(chunk)
    }
  }

  /// Whether fmt knows the line's signature: a keyword of the language, or an
  /// instruction the file registers with a block. A program's, or a module's, isn't read
  /// yet.
  func isPlaced(_ node: Node) -> Bool {
    var words = node.keywordWords
    if words.first == "RETURN" {
      words = Array(words.dropFirst().drop { $0.hasPrefix("--") })
      if words.isEmpty { return true }
    }
    return KeywordTable.keyword(startingWith: words) != nil
      || custom[words.first ?? ""]?.slots != nil
  }

  /// A line fmt can't place keeps its indentation and spacing, its keyword written in
  /// upper case, and says so.
  ///
  /// docs/cli/fmt.md § "The style" - where a code instruction's program gave none, fmt keeps
  /// the file's indentation for it, and says so.
  mutating func keepAsWritten(_ node: Node, unknown: Node? = nil) {
    let unknown = unknown ?? node
    notes.append(
      Problem(
        check: "signature-unknown",
        message:
          "\(unknown.keyword.uppercased())'s signature isn't known, so its line keeps the "
          + "indentation and spacing it's written with", location: unknown.location))
    for row in node.lineRange {
      let line = lines[row - 1]
      guard row == node.location.line else {
        output.append(String(scalars: line))
        continue
      }
      let start = min(max(node.location.column - 1, 0), line.count)
      let end = line[start...].firstIndex(where: \.isBlank) ?? line.count
      output.append(
        String(scalars: line[..<start]) + String(scalars: line[start..<end]).uppercased()
          + String(scalars: line[end...]))
    }
  }

  /// The shape the parser read a node's line by.
  func shape(of node: Node, in context: [String]) -> LineShape {
    var words = node.keyword.split(separator: " ").map(String.init)
    for item in node.items {
      switch item {
      case .word(let word): words.append(word.text)
      case .option(let option):
        switch option.value {
        case nil: words.append("--" + option.name)
        case .word(let word)?: words.append("--\(option.name)=\(word.text)")
        case .expression(let expression)?: words.append("--\(option.name)=\(expression.text)")
        }
      }
    }
    if node.assignment != nil { words += ["=", "_"] }
    if let raw = node.raw, raw.block == nil { words.append("_") }
    return signatures.shape(of: words, in: context) ?? LineShape()
  }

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
