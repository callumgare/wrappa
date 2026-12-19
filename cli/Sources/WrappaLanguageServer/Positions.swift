import Wrappa

/// A document's lines, for turning wrappa's places (lines and columns from 1, counted in
/// Unicode scalars: docs/wrapp/syntax.md § "Places in a file") into LSP's (from 0,
/// counted in UTF-16 code units).
struct DocumentLines {
  let lines: [[Unicode.Scalar]]

  init(_ text: String) {
    // Split on scalars, as the parser does: "\r\n" is one Character, so splitting on
    // Characters would read a CRLF document as one line.
    lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map {
      var scalars = Array($0)
      if scalars.last == "\r" { scalars.removeLast() }
      return scalars
    }
  }

  /// The UTF-16 offset of a scalar column (from 0) on a line (from 0): a scalar past the
  /// Basic Multilingual Plane, such as an emoji, is two code units.
  func utf16(line: Int, column: Int) -> Int {
    guard lines.indices.contains(line) else { return 0 }
    return lines[line].prefix(max(column, 0)).reduce(0) { $0 + $1.utf16.count }
  }

  func position(line: Int, column: Int) -> JSONValue {
    [
      "line": .number(Double(line)),
      "character": .number(Double(utf16(line: line, column: column))),
    ]
  }

  /// The whole document's range.
  var whole: JSONValue {
    let last = max(lines.count - 1, 0)
    return [
      "start": position(line: 0, column: 0),
      "end": position(line: last, column: lines.last?.count ?? 0),
    ]
  }

  /// A problem's range: from where it's reported to the end of the word there, or to the
  /// line's end where no word starts (docs/language-support.md § "The language server").
  func range(of location: SourceLocation?) -> JSONValue {
    guard let location, lines.indices.contains(location.line - 1) else {
      return ["start": position(line: 0, column: 0), "end": position(line: 0, column: 0)]
    }
    let line = location.line - 1
    let scalars = lines[line]
    let start = min(max(location.column - 1, 0), scalars.count)
    var end = start
    if end < scalars.count, !scalars[end].isBlank {
      while end < scalars.count, !scalars[end].isBlank { end += 1 }
    } else {
      end = scalars.count
    }
    return ["start": position(line: line, column: start), "end": position(line: line, column: end)]
  }

  /// Spans as LSP's semantic tokens: five numbers a token, each placed from the one
  /// before (its line's change, then its start's, its length, its type and modifiers),
  /// in UTF-16 code units. A span with no token type is left out.
  func semanticTokens(_ spans: [HighlightSpan]) -> [Int] {
    var data: [Int] = []
    var (previousLine, previousStart) = (0, 0)
    for span in spans {
      guard let token = SemanticToken(span.scope) else { continue }
      let line = span.line - 1
      let start = utf16(line: line, column: span.column - 1)
      let end = utf16(line: line, column: span.column - 1 + span.length)
      let deltaStart = line == previousLine ? start - previousStart : start
      data += [line - previousLine, deltaStart, end - start, token.type, token.modifiers]
      (previousLine, previousStart) = (line, start)
    }
    return data
  }
}

/// LSP's standard token types and modifiers, each part of Wrapp sent as one
/// (docs/language-support.md § "What's highlighted").
struct SemanticToken {
  static let types = [
    "keyword", "namespace", "variable", "parameter", "string", "number", "operator", "comment",
    "property",
  ]
  static let modifiers = ["declaration", "defaultLibrary"]

  var type: Int
  var modifiers: Int

  /// The token a part is sent as; nil for one sent as none (a raw command's text, which
  /// the grammar colours, and a `$` that starts no value, a problem instead).
  init?(_ scope: HighlightScope) {
    let declaration = 1
    let defaultLibrary = 2
    let (name, modifiers): (String, Int)
    switch scope {
    case .instruction, .control, .asKeyword, .constant: (name, modifiers) = ("keyword", 0)
    case .namespace: (name, modifiers) = ("namespace", 0)
    case .declaredName: (name, modifiers) = ("variable", declaration)
    case .valueNamespace: (name, modifiers) = ("variable", defaultLibrary)
    case .name: (name, modifiers) = ("variable", 0)
    case .option: (name, modifiers) = ("parameter", 0)
    case .string, .escape: (name, modifiers) = ("string", 0)
    case .number: (name, modifiers) = ("number", 0)
    case .assignment, .operator, .interpolationBegin, .interpolationEnd, .lineContinuation:
      (name, modifiers) = ("operator", 0)
    case .comment: (name, modifiers) = ("comment", 0)
    case .property: (name, modifiers) = ("property", 0)
    case .invalid, .shellCommand: return nil
    }
    guard let type = Self.types.firstIndex(of: name) else { return nil }
    self.type = type
    self.modifiers = modifiers
  }
}

extension Unicode.Scalar {
  var isBlank: Bool { self == " " || self == "\t" }
}
