// The planner reads a `.wap` file's text as Unicode scalars, as the parser does, so a
// column counts the same unit everywhere (docs/wrapp/syntax.md § "Places in a file").

extension Unicode.Scalar {
  /// A letter, in any script.
  var isLetter: Bool { properties.isAlphabetic }

  /// A digit or other number, in any script.
  var isNumber: Bool { properties.numericType != nil }

  /// A combining mark, which belongs with the scalar before it.
  var isMark: Bool {
    switch properties.generalCategory {
    case .nonspacingMark, .spacingMark, .enclosingMark: true
    default: false
    }
  }

  /// White space, a line break included.
  var isWhitespace: Bool { properties.isWhitespace }
}
