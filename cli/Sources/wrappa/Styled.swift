import Foundation
import Wrappa

/// A line of text with colours on parts of it, kept apart until it's drawn, so it's cut to
/// a width by the characters shown, never by its escapes.
struct Styled: Equatable {
  /// A part to colour: from a Unicode scalar, counted from 0, for `length` scalars, the
  /// unit a highlight span's column counts (docs/wrapp/syntax.md § "Places in a file").
  struct Colour: Equatable {
    var start: Int
    var length: Int
    /// The SGR parameters it's drawn with: `34` for blue.
    var code: String
  }

  var text: String
  var colours: [Colour] = []

  init(_ text: String, colours: [Colour] = []) {
    self.text = text
    self.colours = colours
  }

  static func + (left: Styled, right: Styled) -> Styled {
    let offset = left.text.unicodeScalars.count
    return Styled(
      left.text + right.text,
      colours: left.colours
        + right.colours.map { Colour(start: $0.start + offset, length: $0.length, code: $0.code) })
  }

  static func + (left: Styled, right: String) -> Styled { left + Styled(right) }
  static func + (left: String, right: Styled) -> Styled { Styled(left) + right }

  /// A statement as written, coloured as wrappa highlights Wrapp
  /// (docs/language-support.md § "What's highlighted").
  static func statement(_ written: String) -> Styled {
    let colours = Wrappa.highlight(written, as: .statement).compactMap { span -> Colour? in
      guard span.line == 1, let code = code(span.scope) else { return nil }
      return Colour(start: span.column - 1, length: span.length, code: code)
    }
    return Styled(written, colours: colours)
  }

  /// The terminal's colour for a part of Wrapp, from its 16, so it follows the
  /// terminal's theme; nil for one left as it is.
  static func code(_ scope: HighlightScope) -> String? {
    switch scope {
    case .instruction, .control, .asKeyword: "1;34"
    case .namespace, .option, .valueNamespace, .property: "36"
    case .declaredName, .number, .constant, .escape: "33"
    case .string: "32"
    case .assignment, .operator, .interpolationBegin, .interpolationEnd: "35"
    case .comment, .lineContinuation: "90"
    case .invalid: "31"
    case .name, .shellCommand: nil
    }
  }

  /// Cut to fit `columns`, as one character a column, with `…` for what's cut.
  func cut(to columns: Int) -> Styled {
    guard text.count > columns else { return self }
    let kept = String(text.prefix(max(columns - 1, 0)))
    let scalars = kept.unicodeScalars.count
    let colours = self.colours.compactMap { colour -> Colour? in
      guard colour.start < scalars else { return nil }
      return Colour(
        start: colour.start, length: min(colour.length, scalars - colour.start),
        code: colour.code)
    }
    return Styled(kept + "…", colours: colours)
  }

  /// The line as it's drawn: its colours as escapes, or none.
  func drawn(colour: Bool) -> String {
    guard colour, !colours.isEmpty else { return text }
    var result = ""
    var scalars = Array(text.unicodeScalars)[...]
    let count = scalars.count
    var position = 0
    for part in colours.sorted(by: { $0.start < $1.start }) where part.start >= position {
      let end = min(part.start + part.length, count)
      guard end > part.start else { continue }
      result += Self.text(scalars.prefix(part.start - position))
      scalars = scalars.dropFirst(part.start - position)
      result += "\u{1B}[\(part.code)m" + Self.text(scalars.prefix(end - part.start)) + "\u{1B}[0m"
      scalars = scalars.dropFirst(end - part.start)
      position = end
    }
    return result + Self.text(scalars)
  }

  private static func text(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars)
    return String(view)
  }

  /// Whether `pretty` colours: not when `NO_COLOR` is set and not empty, or `TERM` is `dumb`
  /// (docs/cli.md § "Colour in the table").
  static func enabled(_ environment: [String: String] = ProcessInfo.processInfo.environment)
    -> Bool
  {
    (environment["NO_COLOR"] ?? "").isEmpty && environment["TERM"] != "dumb"
  }
}
