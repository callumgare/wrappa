import Testing
import WrappaSyntax

/// A few keywords' shapes, enough to exercise every rule of the parser.
struct TestSignatures: SignatureLookup {
  func shape(of words: [String], in context: [String]) -> LineShape? {
    let upper = words.map { $0.uppercased() }
    let plain = upper.filter { !$0.hasPrefix("--") }
    switch upper.first {
    case "LAUNCH":
      return LineShape(opensBody: words.count == 1, rest: words.count == 1 ? .words : .arguments)
    // `ON` opens a body in a stage, and none as a `SIGNAL`'s watcher, which has no `THEN`.
    case "ON" where upper.dropFirst().first == "CONDITION":
      return LineShape(keywordWords: 2, opensBody: true, rest: .expression, takesThen: true)
    case "ON":
      let watches = context.last == "SIGNAL"
      return LineShape(opensBody: !watches, takesThen: !watches)
    // docs/wrapp/syntax.md § "A command as a block"
    case "RUN" where plain.count == 1, "START" where plain.count == 1,
      "START" where plain.count == 3 && plain[1] == "AS":
      return LineShape(opensBody: true, bodyIsRaw: true)
    case let keyword?: return Self.shapes[keyword]
    case nil: return nil
    }
  }

  func isClosingLine(_ words: [String]) -> Bool {
    ["ELSE", "UNTIL"].contains(words.first?.uppercased() ?? "")
  }

  func closingLine(_ words: [String]) -> [String]? {
    let upper = words.map { $0.uppercased() }
    if upper.starts(with: ["ELSE", "IF"]) { return ["ELSE", "IF"] }
    return ["ELSE", "UNTIL"].contains(upper.first ?? "") ? [upper[0]] : nil
  }

  static let shapes: [String: LineShape] = [
    "RUN": LineShape(rest: .raw),
    "START": LineShape(rest: .raw, rawEndsAtAS: true),
    "IF": LineShape(
      opensBody: true, rest: .expression,
      closings: [Closing(["ELSE", "IF"], rest: .expression), Closing(["ELSE"])]),
    "REPEAT": LineShape(
      opensBody: true, closings: [Closing(["UNTIL"], rest: .expression, opensBranch: false)],
      closedByEnd: false),
    "TRY": LineShape(opensBody: true, closings: [Closing(["ELSE"])]),
    "FOR": LineShape(opensBody: true, rest: .expression, wordsBeforeRest: 2),
    "STAGE": LineShape(opensBody: true),
    "SIGNAL": LineShape(opensBody: true),
    "REGISTER": LineShape(keywordWords: 2),
    "ADD": LineShape(),
    "CONST": LineShape(),
  ]
}

func parse(_ text: String) -> SyntaxTree {
  Parser.parse(text, file: "app.wap", signatures: TestSignatures())
}

/// The only node of a one-line file, which must parse without problems. Required, not
/// indexed: a parser that gives no node fails the test, not the whole test process.
func node(_ text: String) throws -> Node {
  let tree = parse(text)
  #expect(tree.problems == [])
  #expect(tree.nodes.count == 1)
  return try #require(tree.nodes.first)
}

extension Array {
  /// The element at `index`, or nil past the end: for `try #require`, so a parser that
  /// gives too few nodes fails the test rather than trapping.
  subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// The problems' checks, in order.
func checks(_ text: String) -> [String] { parse(text).problems.map(\.check) }

/// The node's words, as their literal text (or as written, if they read a value).
func words(_ node: Node) -> [String] {
  node.items.compactMap { item in
    guard case .word(let word) = item else { return nil }
    return word.literal ?? word.text
  }
}

/// The node's options, by name.
func options(_ node: Node) -> [OptionItem] {
  node.items.compactMap { item in
    guard case .option(let option) = item else { return nil }
    return option
  }
}

/// The node's raw command, with each value written `{text|quoting}`.
func rawText(_ node: Node) -> String? {
  node.raw?.parts.map { part in
    switch part {
    case .text(let text): text
    case .value(let expression, let quoting): "{\(expression.text)|\(quoting.rawValue)}"
    }
  }.joined()
}

func location(_ line: Int, _ column: Int) -> WrappaSyntax.SourceLocation {
  WrappaSyntax.SourceLocation(file: "app.wap", line: line, column: column)
}
