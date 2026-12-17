/// The `.wap` file parser: text to a lossless syntax tree of generic nodes.
///
/// A hand-written recursive-descent parser, which knows nothing about any instruction but
/// what a signature lookup tells it of each line's shape, and carries on after a problem
/// to report the next. See docs/implementation-notes.md § "The parser and the planner"
/// and docs/wrapp/syntax.md.
public enum Parser {
  /// Parses a `.wap` file's text. It never fails: what can't be read is in the tree's
  /// `problems`, and the rest of the file is still parsed.
  ///
  /// - Parameters:
  ///   - file: the file's name, which every location carries.
  ///   - signatures: where each line's shape is looked up.
  public static func parse(_ text: String, file: String, signatures: any SignatureLookup)
    -> SyntaxTree
  {
    let lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
      .map { String(String.UnicodeScalarView($0)) }
    var state = ParseState(cursor: Cursor(file: file, lines: lines), signatures: signatures)
    state.parseFile()
    return SyntaxTree(
      file: file, nodes: state.topLevel, strayClosingLines: state.strayClosingLines,
      problems: ordered(state.problems), warnings: ordered(state.warnings), lines: lines)
  }

  /// Problems by where they are, those at one place in the order found.
  private static func ordered(_ problems: [SyntaxProblem]) -> [SyntaxProblem] {
    problems.enumerated().sorted { left, right in
      let (one, other) = (left.element.location, right.element.location)
      return (one.line, one.column, left.offset) < (other.line, other.column, right.offset)
    }.map(\.element)
  }
}

/// A body still open, with the node that opened it and its shape.
struct OpenBody {
  var node: Node
  var shape: LineShape

  /// Adds a node to the body, or to its last branch's.
  mutating func append(_ child: Node) {
    if node.branches.isEmpty {
      node.body?.append(child)
    } else {
      node.branches[node.branches.count - 1].body.append(child)
    }
  }

  /// The closing line the line's words start with, if the body takes one; the longest
  /// is matched, so `ELSE IF` isn't read as `ELSE`. Given the line's own closing keyword
  /// (`SignatureLookup.closingLine(_:)`), only a closing line of exactly that keyword is.
  func closing(matching words: [String], exactly keyword: [String]?) -> Closing? {
    shape.closings.sorted { $0.words.count > $1.words.count }.first { closing in
      if let keyword {
        return closing.words.map { $0.uppercased() } == keyword.map { $0.uppercased() }
      }
      return closing.words.count <= words.count
        && zip(closing.words, words).allSatisfy { $0.uppercased() == $1.uppercased() }
    }
  }

  /// How the body is closed, for a message: `END`, or its closing line that ends it.
  var closedBy: String {
    if shape.closedByEnd { return "END" }
    return shape.closings.first { !$0.opensBranch }?.words.joined(separator: " ") ?? "END"
  }
}

/// The parser's state as it reads a file.
struct ParseState {
  var cursor: Cursor
  let signatures: any SignatureLookup
  var problems: [SyntaxProblem] = []
  var warnings: [SyntaxProblem] = []
  /// The comment read on the current line, if any.
  var comment: String?
  /// Where the `AS` before the current line's name is, once one is read.
  var asKeyword: SourceLocation?
  /// The indentation of the line being read: an unclosed bracket's expression stops at
  /// a line indented no further that starts with a keyword.
  var lineIndent = 0
  /// The bodies open, innermost last.
  var open: [OpenBody] = []
  var topLevel: [Node] = []
  /// The closing lines that closed nothing, in order.
  var strayClosingLines: [Branch] = []

  /// The keywords of the open bodies' nodes, outermost first, as the lookup is given them.
  var context: [String] { open.map { $0.node.keyword.uppercased() } }

  mutating func report(_ check: String, _ message: String, at location: SourceLocation) {
    problems.append(SyntaxProblem(check: check, message: message, location: location))
  }

  mutating func warn(_ check: String, _ message: String, at location: SourceLocation) {
    let warning = SyntaxProblem(check: check, message: message, location: location)
    if !warnings.contains(warning) { warnings.append(warning) }
  }

  /// Reads every line, then reports the bodies left open.
  mutating func parseFile() {
    while cursor.row < cursor.lines.count {
      cursor.column = 0
      cursor.skipBlanks()
      if !cursor.atLineEnd && cursor.current != "#" {
        parseLine()
      }
      cursor.row += 1
    }
    while let body = open.popLast() {
      let node = body.node
      report(
        "unclosed-body",
        "`\(node.keyword)` on line \(node.location.line) opens a body that's "
          + "never closed: end it with \(body.closedBy).", at: node.location)
      attach(node)
    }
  }

  /// Reads one line that's a node, or `END`, or a closing line of an open body.
  ///
  /// See docs/wrapp/blocks-and-scope.md § "Ending a block".
  private mutating func parseLine() {
    let words = roughWords()
    let closingKeyword = signatures.closingLine(words)
    if words.first?.uppercased() == "END" {
      parseEnd()
    } else if let index = open.lastIndex(where: {
      $0.closing(matching: words, exactly: closingKeyword) != nil
    }),
      let closing = open[index].closing(matching: words, exactly: closingKeyword)
    {
      parseClosing(closing, of: index)
    } else if signatures.isClosingLine(words) {
      let header = readLine(shape: LineShape(keywordWords: closingKeyword?.count ?? 1))
      report(
        "unexpected-end", "This `\(header.keyword)` closes nothing: no open body takes it.",
        at: header.location)
      strayClosingLines.append(Branch(header: header))
    } else {
      let shape = signatures.shape(of: words, in: context) ?? LineShape()
      let header = readLine(shape: shape)
      let node = Node(header: header, opensBody: shape.opensBody)
      if shape.opensBody {
        open.append(OpenBody(node: node, shape: shape))
      } else {
        attach(node)
      }
    }
  }

  /// `END`: closes the innermost open body.
  private mutating func parseEnd() {
    let header = readLine(shape: LineShape())
    if !header.items.isEmpty || header.assignment != nil || header.asName != nil {
      report("words-after-end", "END takes nothing after it.", at: header.location)
    }
    guard var body = open.popLast() else {
      report("unexpected-end", "This END closes nothing: no body is open.", at: header.location)
      strayClosingLines.append(Branch(header: header))
      return
    }
    if !body.shape.closedByEnd {
      report(
        "missing-until",
        "`\(body.node.keyword)` on line \(body.node.location.line) is closed by "
          + "\(body.closedBy), not END.", at: header.location)
    }
    body.node.endLocation = header.location
    body.node.endLine = Branch(header: header)
    attach(body.node)
  }

  /// A closing line other than `END`, of the open body at `index`: the bodies inside it
  /// are reported as unclosed and closed here. It opens the body's next branch, or, if it
  /// opens none (`UNTIL`), ends the body.
  private mutating func parseClosing(_ closing: Closing, of index: Int) {
    let shape = LineShape(keywordWords: closing.words.count, rest: closing.rest)
    let header = readLine(shape: shape)
    while open.count > index + 1, let inner = open.popLast() {
      report(
        "unclosed-body",
        "`\(inner.node.keyword)` on line \(inner.node.location.line) isn't closed before "
          + "`\(header.keyword)` on line \(header.location.line): end it with "
          + "\(inner.closedBy).", at: inner.node.location)
      attach(inner.node)
    }
    // docs/check-ids.md § "`words-after-closing`".
    let extra = header.assignment != nil || header.asName != nil || header.raw != nil
    if closing.rest == .words && (extra || !header.items.isEmpty) {
      report(
        "words-after-closing", "`\(header.keyword)` takes nothing after it.", at: header.location)
    } else if extra {
      report(
        "words-after-closing", "`\(header.keyword)` takes no ` = `, `AS` or command after it.",
        at: header.location)
    }
    open[index].node.branches.append(Branch(header: header))
    if !closing.opensBranch, var body = open.popLast() {
      body.node.endLocation = header.location
      attach(body.node)
    }
  }

  /// Adds a finished node to the innermost open body, or the top level.
  private mutating func attach(_ node: Node) {
    if open.isEmpty {
      topLevel.append(node)
    } else {
      open[open.count - 1].append(node)
    }
  }
}

extension Node {
  init(header: LineHeader, opensBody: Bool) {
    self.init(
      keyword: header.keyword, items: header.items, assignment: header.assignment,
      expression: header.expression, raw: header.raw, asName: header.asName,
      asKeyword: header.asKeyword, body: opensBody ? [] : nil, branches: [],
      location: header.location,
      lineRange: header.lineRange, endLocation: nil, endLine: nil, comment: header.comment)
  }
}

extension Branch {
  /// A closing line, from its header, with no body yet.
  init(header: LineHeader) {
    self.init(
      keyword: header.keyword, items: header.items, expression: header.expression, body: [],
      location: header.location, lineRange: header.lineRange, comment: header.comment)
  }
}
