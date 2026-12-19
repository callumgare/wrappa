// What highlighting gives: docs/language-support.md § "What's highlighted".

/// A part of Wrapp text to colour: where it is and what it is.
///
/// A span never covers more than one line, and spans never overlap. Text no span covers
/// isn't coloured.
public struct HighlightSpan: Sendable, Hashable, Codable {
  /// Its line, from 1.
  public var line: Int
  /// The column its first Unicode scalar is in, from 1, counted in Unicode scalars, as a
  /// ``SourceLocation``'s is (docs/wrapp/syntax.md § "Places in a file").
  public var column: Int
  /// How many Unicode scalars it covers.
  public var length: Int
  /// What it is.
  public var scope: HighlightScope

  /// A span of `length` Unicode scalars from `line` and `column`.
  public init(line: Int, column: Int, length: Int, scope: HighlightScope) {
    self.line = line
    self.column = column
    self.length = length
    self.scope = scope
  }
}

/// What a span of Wrapp text is, its raw value its TextMate scope name, which colour themes
/// know (docs/language-support.md § "What's highlighted").
public enum HighlightScope: String, Sendable, Hashable, Codable, CaseIterable {
  /// A statement's keyword: the instruction it uses.
  case instruction = "keyword.other.instruction.wrapp"
  /// `END`, and the closing words `ELSE`, `ELSE IF` and `UNTIL`.
  case control = "keyword.control.wrapp"
  /// A module's namespace before `::`.
  case namespace = "entity.name.namespace.wrapp"
  /// `AS`, ending a statement before the name it gives.
  case asKeyword = "keyword.other.as.wrapp"
  /// The name `AS` gives.
  case declaredName = "entity.name.variable.wrapp"
  /// A lone ` = `, before an expression.
  case assignment = "keyword.operator.assignment.wrapp"
  /// An option: `--name`, and its `=`.
  case option = "variable.parameter.option.wrapp"
  /// A quoted word, or quoted text in an expression.
  case string = "string.quoted.double.wrapp"
  /// `""` in quotes, and `$$`.
  case escape = "constant.character.escape.wrapp"
  /// The `${` that starts a value read into a word.
  case interpolationBegin = "punctuation.section.interpolation.begin.wrapp"
  /// The `}` that ends a value read into a word.
  case interpolationEnd = "punctuation.section.interpolation.end.wrapp"
  /// A `$` that starts no value, outside a raw command.
  case invalid = "invalid.illegal.wrapp"
  /// A number in an expression.
  case number = "constant.numeric.wrapp"
  /// `true`, `false` or `null`, in any case.
  case constant = "constant.language.wrapp"
  /// An expression's operator: `==`, `+`, `AND`, `IN`, ….
  case `operator` = "keyword.operator.wrapp"
  /// A namespace of values, before its `.`: `const`, `state`, `input`, ….
  case valueNamespace = "variable.language.wrapp"
  /// A name read in an expression: `attempt` in `state.attempt`.
  case name = "variable.other.wrapp"
  /// An object's key in an expression.
  case property = "support.type.property-name.wrapp"
  /// A raw command's text, the shell's, between the values read into it.
  case shellCommand = "meta.embedded.shell.wrapp"
  /// A comment.
  case comment = "comment.line.number-sign.wrapp"
  /// A ` \` that continues a line on the next.
  case lineContinuation = "constant.character.escape.line-continuation.wrapp"
}

/// What text is given to highlight.
public enum HighlightMode: Sendable, Hashable {
  /// A whole `.wap` file, each statement read in its context, by its own `REGISTER
  /// INSTRUCTION` blocks' signatures.
  case file
  /// One statement as written, as a build's events give it: a block's first line alone,
  /// with no body or `END`, isn't a problem.
  case statement
}
