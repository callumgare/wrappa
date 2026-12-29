/// What the rest of a line is, after its keyword's words.
///
/// See docs/wrapp/syntax.md § "What a signature tells the parser".
public enum RestKind: Sendable, Equatable {
  /// Options and words, then an optional ` = <expression>` and `AS <name>`: the usual.
  case words
  /// Leading options, then an expression to the end of the line (an `IF`'s condition, a
  /// `FOR`'s list), which may continue onto the next line while a bracket is open.
  case expression
  /// Leading options, then a command for the shell (`RUN`), handed on as written.
  case raw
  /// Leading options, then a program and its arguments (a one-line `LAUNCH`): from the
  /// first word that isn't an option, every word is a plain word, even one starting with
  /// `--`, `[` or `{`, and there's no ` = ` or `AS`.
  ///
  /// See docs/wrapp/syntax.md § "Options".
  case arguments
}

/// A closing line other than `END` that a body's signature names, and its shape.
///
/// See docs/wrapp/syntax.md § "Lines".
public struct Closing: Sendable, Equatable {
  /// The closing line's keyword's words, compared case-insensitively: `["ELSE", "IF"]`.
  public var words: [String]
  /// What the rest of the closing line is: an expression for `ELSE IF` and `UNTIL`.
  public var rest: RestKind
  /// Whether it opens the next branch (`ELSE`, `ELSE IF`), or ends the body (`UNTIL`).
  public var opensBranch: Bool

  public init(_ words: [String], rest: RestKind = .words, opensBranch: Bool = true) {
    self.words = words
    self.rest = rest
    self.opensBranch = opensBranch
  }
}

/// What a signature tells the parser about one line, and nothing else about it.
///
/// See docs/wrapp/syntax.md § "What a signature tells the parser".
public struct LineShape: Sendable, Equatable {
  /// How many leading words form the keyword: 1 for `RUN`, 2 for `REGISTER INSTRUCTION`.
  public var keywordWords: Int
  /// Whether the line opens a body, which its following lines fill up to an `END` or a
  /// closing line.
  public var opensBody: Bool
  /// What the rest of the line is.
  public var rest: RestKind
  /// The closing lines other than `END` that end this body or one of its branches, each
  /// with its own shape: `ELSE IF` and `ELSE` for `IF`, `UNTIL` for `REPEAT`.
  public var closings: [Closing]
  /// Whether `END` closes the body. A `REPEAT`'s is closed only by `UNTIL`.
  public var closedByEnd: Bool
  /// The leading option that has a raw command end at the line's last unquoted `AS <name>`:
  /// `RUN`'s `--detach`. Without it, or with none, an `AS` is the command's.
  public var asNamesRawWith: String?
  /// For a rest that's an expression, how many words come before it, after the leading
  /// options: a `FOR`'s name and its `IN` (`FOR patch IN input.patches`).
  public var wordsBeforeRest: Int
  /// Whether an unquoted `THEN` ends the line's own words, the rest of the line being the
  /// one statement its body holds, with no `END`: an `ON`'s.
  ///
  /// See docs/wrapp/syntax.md § "`THEN`: a body of one statement".
  public var takesThen: Bool
  /// Whether an unquoted `WITH` ending the line opens a body, holding what's attached to
  /// this use: that of an instruction the language doesn't have itself.
  ///
  /// See docs/wrapp/syntax.md § "`WITH`: what's attached to a statement".
  public var takesWith: Bool
  /// Whether the body is a raw command's text, to its `END`, rather than statements: a
  /// `RUN`'s with no command on its line.
  ///
  /// See docs/wrapp/syntax.md § "A command as a block".
  public var bodyIsRaw: Bool

  public init(
    keywordWords: Int = 1, opensBody: Bool = false, rest: RestKind = .words,
    closings: [Closing] = [], closedByEnd: Bool = true, asNamesRawWith: String? = nil,
    wordsBeforeRest: Int = 0, takesThen: Bool = false, takesWith: Bool = false,
    bodyIsRaw: Bool = false
  ) {
    self.keywordWords = keywordWords
    self.opensBody = opensBody
    self.rest = rest
    self.closings = closings
    self.closedByEnd = closedByEnd
    self.asNamesRawWith = asNamesRawWith
    self.wordsBeforeRest = wordsBeforeRest
    self.takesThen = takesThen
    self.takesWith = takesWith
    self.bodyIsRaw = bodyIsRaw
  }
}

/// Where the parser learns each line's shape: the only thing it knows about any keyword.
///
/// See docs/wrapp/syntax.md § "What a signature tells the parser".
public protocol SignatureLookup: Sendable {
  /// The shape of a line, given its words as written, quotes included, without a
  /// trailing comment, and the context it's in. Keywords are case-insensitive, and
  /// comparing them so is the lookup's job.
  ///
  /// Nil means the keyword is unknown: the parser then reads the line as words, with a
  /// body only when a `WITH` ends it, and reports nothing, as binding reports `unknown-instruction`.
  ///
  /// - Parameter context: the keywords of the nodes whose bodies the line is in,
  ///   outermost first, upper-cased, a keyword's words joined by one space (`["STAGE",
  ///   "SIGNAL"]`); empty at the top level. A closing line's shape comes from its body's
  ///   signature instead (`LineShape.closings`).
  func shape(of words: [String], in context: [String]) -> LineShape?

  /// Whether a line is a closing line of some body (`ELSE`, `UNTIL`), so that one no
  /// open body takes is reported rather than read as a node. By default, whether
  /// `closingLine(_:)` finds one.
  func isClosingLine(_ words: [String]) -> Bool

  /// The keyword's words of the closing line a line is, the longest that fits (`["ELSE",
  /// "IF"]` for `ELSE IF x`, never `["ELSE"]`), or nil when it isn't one. An open body
  /// takes the line only if it names exactly that closing line, so `ELSE IF` never closes
  /// a `TRY`'s body as its `ELSE` (docs/wrapp/blocks-and-scope.md § "Plain blocks").
  /// Nil by default, when any closing line a body names that the line starts with is taken.
  func closingLine(_ words: [String]) -> [String]?
}

extension SignatureLookup {
  public func isClosingLine(_ words: [String]) -> Bool { closingLine(words) != nil }
  public func closingLine(_ words: [String]) -> [String]? { nil }
}
