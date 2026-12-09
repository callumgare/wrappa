/// What the rest of a line is, after its keyword's words.
///
/// See docs/wrappfile/syntax.md § "What a signature tells the parser".
public enum RestKind: Sendable, Equatable {
  /// Options and words, then an optional ` = <expression>` and `AS <name>`: the usual.
  case words
  /// Leading options, then an expression to the end of the line (an `IF`'s condition, a
  /// `FOR`'s list), which may continue onto the next line while a bracket is open.
  case expression
  /// Leading options, then a command for the shell (`RUN`, `START`), handed on as written.
  case raw
}

/// What a signature tells the parser about one line, and nothing else about it.
///
/// See docs/wrappfile/syntax.md § "What a signature tells the parser".
public struct LineShape: Sendable, Equatable {
  /// How many leading words form the keyword: 1 for `RUN`, 2 for `ELSE IF` and
  /// `REGISTER INSTRUCTION`.
  public var keywordWords: Int
  /// Whether the line opens a body, which its following lines fill up to an `END` or a
  /// closing line.
  public var opensBody: Bool
  /// What the rest of the line is.
  public var rest: RestKind
  /// The closing lines other than `END` that end this body: `["ELSE IF", "ELSE"]` for
  /// `IF`, `["UNTIL"]` for `REPEAT`. Each is looked up as a line of its own, and opens the
  /// next branch if its shape opens a body (`ELSE`), or ends the node if not (`UNTIL`).
  public var closings: [String]
  /// Whether a raw command ends at the line's last unquoted `AS <name>`, as `START`'s does.
  public var rawEndsAtAS: Bool

  public init(
    keywordWords: Int = 1, opensBody: Bool = false, rest: RestKind = .words,
    closings: [String] = [], rawEndsAtAS: Bool = false
  ) {
    self.keywordWords = keywordWords
    self.opensBody = opensBody
    self.rest = rest
    self.closings = closings
    self.rawEndsAtAS = rawEndsAtAS
  }
}

/// Where the parser learns each line's shape: the only thing it knows about any keyword.
///
/// See docs/wrappfile/syntax.md § "What a signature tells the parser".
public protocol SignatureLookup: Sendable {
  /// The shape of a line, given its words as written, quotes included, without a
  /// trailing comment. Keywords are case-insensitive, and comparing them so is the
  /// lookup's job.
  ///
  /// Nil means the keyword is unknown: the parser then reads the line as words, with no
  /// body, and reports nothing, as binding reports `unknown-instruction`.
  func shape(of words: [String]) -> LineShape?
}
