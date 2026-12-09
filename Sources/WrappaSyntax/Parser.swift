/// The Wrappfile parser: text to a lossless syntax tree of generic nodes.
///
/// A hand-written recursive-descent parser, which knows nothing about any instruction but
/// what a signature lookup tells it of each line's shape, and carries on after a problem
/// to report the next. See docs/implementation-notes.md § "The parser and the planner"
/// and docs/wrappfile/syntax.md.
public enum Parser {
  /// Parses a Wrappfile's text. It never fails: what can't be read is in the tree's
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
    let problems = state.problems.enumerated().sorted { left, right in
      let (one, other) = (left.element.location, right.element.location)
      return (one.line, one.column, left.offset) < (other.line, other.column, right.offset)
    }
    return SyntaxTree(
      file: file, nodes: state.topLevel, problems: problems.map(\.element), lines: lines)
  }
}

/// A body still open, with the node that opened it.
struct OpenBody {
  var node: Node
  /// The closing lines other than `END` its signature names.
  var closings: [String]

  /// Adds a node to the body, or to its last branch's.
  mutating func append(_ child: Node) {
    if branches.isEmpty {
      node.body?.append(child)
    } else {
      node.branches[branches.count - 1].body.append(child)
    }
  }

  private var branches: [Branch] { node.branches }
}

/// The parser's state as it reads a file.
struct ParseState {
  var cursor: Cursor
  let signatures: any SignatureLookup
  var problems: [SyntaxProblem] = []
  /// The comment read on the current line, if any.
  var comment: String?
  /// The bodies open, innermost last.
  var open: [OpenBody] = []
  var topLevel: [Node] = []

  mutating func report(_ check: String, _ message: String, at location: SourceLocation) {
    problems.append(SyntaxProblem(check: check, message: message, location: location))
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
          + "never closed: end it with END.", at: node.location)
      attach(node)
    }
  }

  /// Reads one line that's a node, or `END`, or a closing line of the innermost body.
  ///
  /// See docs/wrappfile/blocks-and-scope.md § "Ending a block".
  private mutating func parseLine() {
    let words = roughWords()
    if words.first?.uppercased() == "END" {
      parseEnd()
    } else if let body = open.last, let closing = closing(of: body, matching: words) {
      let shape =
        signatures.shape(of: words)
        ?? LineShape(keywordWords: closing.count, opensBody: true)
      parseClosing(shape: shape)
    } else {
      let shape = signatures.shape(of: words) ?? LineShape()
      let header = readLine(shape: shape)
      let node = Node(header: header, opensBody: shape.opensBody)
      if shape.opensBody {
        open.append(OpenBody(node: node, closings: shape.closings))
      } else {
        attach(node)
      }
    }
  }

  /// The words of the innermost body's closing line the line starts with, if it does;
  /// the longest is matched, so `ELSE IF` isn't read as `ELSE`.
  private func closing(of body: OpenBody, matching words: [String]) -> [String]? {
    let candidates = body.closings.map { $0.split(separator: " ").map(String.init) }
      .sorted { $0.count > $1.count }
    return candidates.first { closing in
      closing.count <= words.count
        && zip(closing, words).allSatisfy { $0.uppercased() == $1.uppercased() }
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
      return
    }
    body.node.endLocation = header.location
    attach(body.node)
  }

  /// A closing line other than `END`: opens the next branch of the innermost body, or,
  /// if it opens no body of its own (`UNTIL`), ends it.
  private mutating func parseClosing(shape: LineShape) {
    let header = readLine(shape: shape)
    let branch = Branch(
      keyword: header.keyword, items: header.items, expression: header.expression, body: [],
      location: header.location, lineRange: header.lineRange, comment: header.comment)
    open[open.count - 1].node.branches.append(branch)
    if !shape.opensBody, var body = open.popLast() {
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
      body: opensBody ? [] : nil, branches: [], location: header.location,
      lineRange: header.lineRange, endLocation: nil, comment: header.comment)
  }
}
