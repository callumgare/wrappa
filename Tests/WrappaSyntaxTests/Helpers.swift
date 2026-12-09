import Testing
import WrappaSyntax

/// A few keywords' shapes, enough to exercise every rule of the parser.
struct TestSignatures: SignatureLookup {
  func shape(of words: [String]) -> LineShape? {
    let upper = words.map { $0.uppercased() }
    switch upper.first {
    case "ELSE" where upper.count > 1 && upper[1] == "IF":
      return LineShape(keywordWords: 2, opensBody: true, rest: .expression)
    case "LAUNCH": return LineShape(opensBody: words.count == 1)
    case let keyword?: return Self.shapes[keyword]
    case nil: return nil
    }
  }

  static let shapes: [String: LineShape] = [
    "RUN": LineShape(rest: .raw),
    "START": LineShape(rest: .raw, rawEndsAtAS: true),
    "IF": LineShape(opensBody: true, rest: .expression, closings: ["ELSE IF", "ELSE"]),
    "ELSE": LineShape(opensBody: true),
    "REPEAT": LineShape(opensBody: true, closings: ["UNTIL"]),
    "UNTIL": LineShape(rest: .expression),
    "STAGE": LineShape(opensBody: true),
    "REGISTER": LineShape(keywordWords: 2),
  ]
}

func parse(_ text: String) -> SyntaxTree {
  Parser.parse(text, file: "Wrappfile", signatures: TestSignatures())
}

/// The only node of a one-line file, which must parse without problems.
func node(_ text: String) -> Node {
  let tree = parse(text)
  #expect(tree.problems == [])
  #expect(tree.nodes.count == 1)
  return tree.nodes[0]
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
  WrappaSyntax.SourceLocation(file: "Wrappfile", line: line, column: column)
}
