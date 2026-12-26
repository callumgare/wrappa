// The syntax tree: a `.wap` file's lines as generic nodes, before anything is known about
// what they mean. See docs/architecture.md § "The parser and the planner".

/// A place in a `.wap` file: its physical line and the column in it, both from 1.
///
/// A column counts Unicode scalar values (code points): not bytes, UTF-16 code units or
/// grapheme clusters, whose grouping changes with Unicode's version.
///
/// See docs/wrapp/syntax.md § "Places in a file".
public struct SourceLocation: Hashable, Sendable, Codable, CustomStringConvertible {
  public var file: String
  public var line: Int
  public var column: Int

  public init(file: String, line: Int, column: Int) {
    self.file = file
    self.line = line
    self.column = column
  }

  public var description: String { "\(file):\(line):\(column)" }
}

/// A `.wap` file, parsed: its nodes, the problems found reading it, and its lines.
///
/// See docs/wrapp/syntax.md § "Lines".
public struct SyntaxTree: Sendable, Equatable {
  /// The file's name, as given to the parser, which every location carries.
  public var file: String
  /// The top level's nodes, in order; a body's nodes are in its node.
  public var nodes: [Node]
  /// The closing lines (`END`, `ELSE`, `UNTIL`, …) that close nothing, in order: each is
  /// a problem (`unexpected-end`), kept so the line can still be highlighted.
  public var strayClosingLines: [Branch]
  /// What couldn't be read, ordered by where it is. The tree is still whole: the parser
  /// carries on after each problem to find the next.
  public var problems: [SyntaxProblem]
  /// What reads as written but may not be what was meant, ordered by where it is: a line
  /// ending in a `\` that's part of a word (`backslash-ends-word`), a lower-case `as`
  /// ending a raw command (`lowercase-as`). See docs/cli/lint.md § "What it checks".
  public var warnings: [SyntaxProblem]
  /// The source's physical lines, exactly as written, so the tree prints the file back
  /// byte for byte (`lines.joined(separator: "\n")`), comments and spacing included.
  public var lines: [String]
}

/// Something the parser couldn't read, with the check that found it.
public struct SyntaxProblem: Sendable, Equatable, CustomStringConvertible {
  /// The check's id, in kebab-case: `unclosed-quote`, `unclosed-bracket`, `bad-dollar`,
  /// `unclosed-body`, `unexpected-end` or `words-after-end`.
  public var check: String
  /// What's wrong, and how to fix it.
  public var message: String
  public var location: SourceLocation

  public init(check: String, message: String, location: SourceLocation) {
    self.check = check
    self.message = message
    self.location = location
  }

  public var description: String { "\(location): \(message) [\(check)]" }
}

/// One line of a `.wap` file, with its continuations and its body:
/// `keyword item* [= expression] [AS name] [body]`.
///
/// See docs/wrapp/syntax.md § "Lines". What a node is (an instruction, a field, a
/// parameter) is its context's to say; the parser only knows its shape.
public struct Node: Sendable, Equatable {
  /// The keyword as written, its words joined by one space: `run`, `ELSE IF`.
  public var keyword: String
  /// The options and words after the keyword, in order.
  public var items: [Item]
  /// What follows a lone ` = `, kept as text; expressions are parsed later.
  public var assignment: Expression?
  /// The rest of the line, when the signature says it's an expression (an `IF`'s condition).
  public var expression: Expression?
  /// The rest of the line, when the signature says it's raw (a `RUN`'s command).
  public var raw: RawCommand?
  /// The name after `AS`, when the line ends with one.
  public var asName: Word?
  /// Where the `AS` before `asName` is, as written in any case, so `wrappa fmt` can write
  /// it `AS` (docs/cli/fmt.md § "The style").
  public var asKeyword: SourceLocation?
  /// Where the `THEN` that gives the line a body of one statement is, its body being that
  /// statement, on the same line, with no `END`; nil for any other line.
  public var thenKeyword: SourceLocation?
  /// Where the `WITH` ending the line is, its body being what's attached to this use of an
  /// instruction; nil for any other line. (A `RUN`'s or `START`'s `WITH` is on a line of
  /// its own, a branch.)
  public var withKeyword: SourceLocation?
  /// The body's nodes, or nil when the line opens none.
  public var body: [Node]?
  /// The branches after the first, for a body with closing lines other than `END`: an
  /// `IF`'s `ELSE IF` and `ELSE`, a `REPEAT`'s `UNTIL`.
  public var branches: [Branch]
  /// Where the keyword is.
  public var location: SourceLocation
  /// The physical lines (from 1) the node's own line spans, with its continuations; its
  /// body's lines aren't included, but for a statement after a `THEN`, which is on them.
  public var lineRange: ClosedRange<Int>
  /// Where the `END` (or a closing line that ends the body, such as `UNTIL`) is; nil
  /// when the line opens no body, or its body is never closed.
  public var endLocation: SourceLocation?
  /// The `END` line that closes the body, as read: what follows `END` is a problem
  /// (`words-after-end`), but it's kept, with the line's comment, so it can be
  /// highlighted. Nil when another closing line (`UNTIL`) ends it, or nothing does.
  public var endLine: Branch?
  /// A comment ending the line, as written from its `#`.
  public var comment: String?
}

/// A body's further branch, begun by a closing line the signature names: `ELSE IF
/// <condition>`, `ELSE`, or `UNTIL <condition>`, which ends the body and has none.
///
/// See docs/wrapp/syntax.md § "Lines".
public struct Branch: Sendable, Equatable {
  /// The closing line's keyword as written, its words joined by one space.
  public var keyword: String
  /// The options and words after the keyword, when its rest is words.
  public var items: [Item]
  /// The condition, when its rest is an expression.
  public var expression: Expression?
  /// The branch's nodes; empty for a closing line that opens no body (`UNTIL`).
  public var body: [Node]
  /// Where the closing line's keyword is.
  public var location: SourceLocation
  /// The physical lines the closing line spans.
  public var lineRange: ClosedRange<Int>
  /// A comment ending the closing line, as written from its `#`.
  public var comment: String?
}

/// An option or a word, in the order written.
public enum Item: Sendable, Equatable {
  case option(OptionItem)
  case word(Word)
}

/// `--name` or `--name=<value>`. See docs/wrapp/syntax.md § "Options".
public struct OptionItem: Sendable, Equatable {
  /// The name, without its `--`.
  public var name: String
  /// The value after `=`, or nil for `--name` alone.
  public var value: OptionValue?
  /// Where its `--` is.
  public var location: SourceLocation
}

/// An option's value: a word, or an expression when it starts with `[` or `{`.
public enum OptionValue: Sendable, Equatable {
  case word(Word)
  case expression(Expression)
}

/// A word: pieces that touch, with quotes removed and `${…}` kept as values.
///
/// See docs/wrapp/syntax.md § "Words and quoting".
public struct Word: Sendable, Equatable {
  /// The word's text and values, touching text joined into one piece. A word written
  /// `""` is one empty text piece.
  public var pieces: [Piece]
  /// The word exactly as written, quotes included.
  public var text: String
  /// Where its first character is.
  public var location: SourceLocation

  public init(pieces: [Piece], text: String, location: SourceLocation) {
    self.pieces = pieces
    self.text = text
    self.location = location
  }

  /// The word's text, when it reads no value: quotes removed, `""` and `$$` read.
  public var literal: String? {
    var result = ""
    for piece in pieces {
      guard case .text(let text) = piece else { return nil }
      result += text
    }
    return result
  }
}

/// A piece of a word: text, or a value read into it with `${…}`.
public enum Piece: Sendable, Equatable {
  /// Text, with quotes removed, `""` read as `"` and `$$` as `$`.
  case text(String)
  /// A `${…}`'s expression, without the `${` and `}`.
  case value(Expression)
}

/// An expression, kept as written, to be parsed when it's bound.
///
/// See docs/wrapp/syntax.md § "After `=`". An expression continued over several lines
/// keeps its line breaks, and has any comments in it removed.
public struct Expression: Sendable, Equatable {
  public var text: String
  /// Where its first character is.
  public var location: SourceLocation

  public init(text: String, location: SourceLocation) {
    self.text = text
    self.location = location
  }
}

/// A `RUN`'s or `START`'s command, handed to the shell as written once values are read
/// into it. See docs/wrapp/syntax.md § "A raw command".
public struct RawCommand: Sendable, Equatable {
  /// The command's text and values, in order. Continued lines are joined by one space.
  public var parts: [RawPart]
  /// Where its first character is.
  public var location: SourceLocation
  /// Where it's written and its lines, for one written as a block.
  public var block: RawBlock?
}

/// A raw command written as a block, on the lines below its keyword's.
///
/// See docs/wrapp/syntax.md § "A command as a block".
public struct RawBlock: Sendable, Equatable {
  /// The lines from its first command's to its last's, from 1: the comments and blank
  /// lines around them aren't the command's.
  public var rows: ClosedRange<Int>
  /// How many blanks of indentation its lines share, which aren't the command's.
  public var indent: Int
  /// Each line after the first that starts a command outside the shell's quotes,
  /// substitutions and heredocs, as a command of its own.
  public var laterLines: [RawCommand]
}

/// A piece of a raw command.
public enum RawPart: Sendable, Equatable {
  /// Text as written, for the shell, with `$$` read as `$`.
  case text(String)
  /// A `${…}`, and the shell's quotes it's inside, which decide how it's quoted for it.
  case value(Expression, quoting: ShellQuoting)
}

/// The shell quotes a raw command's `${…}` is written inside.
public enum ShellQuoting: String, Sendable, Equatable {
  /// Outside quotes: the value is one single-quoted word.
  case none
  /// Inside `"…"`: the value is escaped for them.
  case double
  /// Inside `'…'`: each `'` in the value is written `'\''`.
  case single
  /// Inside `((…))` or `$((…))`, where the shell runs a `$(…)` in the text however it's
  /// quoted: only a number can be read in.
  case arithmetic
}
