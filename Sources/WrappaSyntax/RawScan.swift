// A raw command: docs/wrapp/syntax.md § "A raw command".

/// A raw command as it's scanned: its characters, with the shell's quotes each was read
/// in, and its values.
struct RawScan {
  enum Element {
    /// A Unicode scalar, whether it's outside every quote and substitution, and whether a `\`
    /// escaped it.
    case character(Unicode.Scalar, outer: Bool, escaped: Bool)
    /// `$$`, a `$` for the shell.
    case dollar
    case value(Expression, quoting: ShellQuoting)
  }

  /// A context the shell reads a character in.
  ///
  /// See docs/wrapp/syntax.md § "A raw command" - the shell contexts a value may
  /// stand in.
  enum Context: Equatable {
    /// Outside quotes, at the top or inside `$(…)` or `$((…))`, with the `(`s still open
    /// in it.
    case unquoted(parentheses: Int)
    case single
    case double
    /// `$'…'`, whose `\` escapes are the shell's.
    case ansiC
    /// `$"…"`, translated by the shell.
    case localized
    /// `` `…` ``, which the shell ends at the next `` ` `` not escaped, whatever's before it.
    case backtick
    /// The shell's own `${…}`, written `$${…}`, whose quotes are matched wherever it is.
    case parameter
    /// A shell comment, to the end of the command, or of its line in a block.
    case comment
    /// A heredoc's lines, in a command written as a block.
    case heredoc

    /// Whether a line can't continue inside it: it's a quote.
    var isQuote: Bool {
      switch self {
      case .single, .double, .ansiC, .localized: true
      default: false
      }
    }
  }

  var elements: [Element] = []
  /// The contexts open, the outermost first: never empty.
  var contexts: [Context] = [.unquoted(parentheses: 0)]
  /// Where the shell's innermost open quote is, inside one.
  var quoteLocation: SourceLocation?
  /// Where the shell's reading of what follows stops being certain, if it does: macOS's
  /// `/bin/sh` finds the end of a `$(…)` by its quotes, even one in a comment or heredoc.
  var unclearFrom: SourceLocation?
  /// Whether the last character was a `\` the shell reads as escaping the next.
  var escaped = false
  /// Where each shell word outside quotes starts, as an index into `elements`, and its
  /// location: for finding a `RUN --detach`'s `AS <name>`.
  var wordStarts: [(index: Int, location: SourceLocation)] = []

  /// The `((`s open, each by how many contexts and `(`s were open before its second `(`.
  private var arithmetic: [(contexts: Int, parentheses: Int)] = []

  /// Whether the last character was the first `)` of a `))` ending one.
  private var closingArithmetic = false

  /// Whether the shell works out what's here as a number, inside `((…))` or `$((…))`, quoted
  /// there or not, and not in a `$(…)` of its own: a `<<` there shifts bits.
  var isInArithmetic: Bool {
    let isUnquoted = { (context: Context) in
      if case .unquoted = context { return true }
      return false
    }
    guard let index = contexts.lastIndex(where: isUnquoted),
      case .unquoted(let parentheses) = contexts[index]
    else { return false }
    return arithmetic.contains { $0.contexts == index + 1 && parentheses > $0.parentheses }
  }

  /// Forgets each `((` closed, and notes one whose second `(` is about to be read.
  private mutating func noteParenthesis(_ parentheses: Int) {
    arithmetic.removeAll {
      $0.contexts > contexts.count
        || ($0.contexts == contexts.count && $0.parentheses >= parentheses)
    }
    if case .character("(", _, escaped: false)? = elements.dropLast().last {
      arithmetic.append((contexts.count, parentheses))
    }
  }

  var context: Context { contexts[contexts.count - 1] }
  /// Whether the scan is outside every quote, substitution and comment.
  var atOuter: Bool { contexts.count == 1 }
  var inQuote: Bool { context.isQuote }

  var atWordBoundary: Bool {
    guard let last = elements.last else { return true }
    if case .character(let character, outer: true, escaped: false) = last {
      return character.isBlank
    }
    return false
  }

  /// Whether a `#` here starts a shell comment: it starts a word, outside quotes.
  var atCommentStart: Bool {
    guard case .unquoted = context, !escaped else { return false }
    // The shell takes out a `\` and the line break after it before it reads a word.
    var before = elements[...]
    while case .character("\n", _, escaped: true)? = before.last { before.removeLast(2) }
    guard let last = before.last else { return true }
    switch last {
    case .character(let character, _, escaped: false):
      return character.isBlank || ";&|()\n".unicodeScalars.contains(character)
    default: return false
    }
  }

  /// Follows the shell's quotes, substitutions and comments past one character, given
  /// the one after it.
  mutating func follow(_ character: Unicode.Scalar, at location: SourceLocation) {
    if closingArithmetic && character != ")" && unclearFrom == nil { unclearFrom = location }
    closingArithmetic = false
    if escaped {
      escaped = false
      return
    }
    switch context {
    case .unquoted(let parentheses): followUnquoted(character, parentheses, at: location)
    case .single: if character == "'" { contexts.removeLast() }
    case .ansiC: follow(character, to: "'")
    case .double, .localized: followDouble(character, at: location)
    case .backtick: follow(character, to: "`")
    case .parameter:
      if character == "}" { contexts.removeLast() } else { followQuotes(character, at: location) }
    case .comment:
      noteUnclear(character, at: location)
      if character == "\n" { contexts.removeLast() }
    case .heredoc: break
    }
  }

  /// Follows a quote only its closing character ends, and a `\` escapes.
  private mutating func follow(_ character: Unicode.Scalar, to closing: Unicode.Scalar) {
    if character == "\\" { escaped = true } else if character == closing { contexts.removeLast() }
  }

  /// Notes a character of a comment or heredoc that would end or open something, inside
  /// anything but the command itself.
  mutating func noteUnclear(_ character: Unicode.Scalar, at location: SourceLocation) {
    guard contexts.count > 2, unclearFrom == nil,
      "'\"`\\(){}".unicodeScalars.contains(character)
    else { return }
    unclearFrom = location
  }

  private mutating func followDouble(_ character: Unicode.Scalar, at location: SourceLocation) {
    switch character {
    case "\\": escaped = true
    case "\"": contexts.removeLast()
    case "`": open(.backtick, at: location)
    default: break
    }
  }

  private mutating func followUnquoted(
    _ character: Unicode.Scalar, _ parentheses: Int, at location: SourceLocation
  ) {
    switch character {
    case "(":
      noteParenthesis(parentheses)
      contexts[contexts.count - 1] = .unquoted(parentheses: parentheses + 1)
    case ")" where parentheses > 0:
      // A `((` closed by one `)` alone was two subshells, or the shell may read it as them.
      if case .unquoted(let open) = context,
        arithmetic.contains(where: { $0 == (contexts.count, open - 1) })
      {
        closingArithmetic = true
      }
      contexts[contexts.count - 1] = .unquoted(parentheses: parentheses - 1)
    case ")" where contexts.count > 1: contexts.removeLast()
    default: followQuotes(character, at: location)
    }
  }

  private mutating func followQuotes(_ character: Unicode.Scalar, at location: SourceLocation) {
    switch character {
    case "\\": escaped = true
    case "'": open(.single, at: location)
    case "\"": open(.double, at: location)
    case "`": open(.backtick, at: location)
    default: break
    }
  }

  /// Whether the last character is a `$` the shell reads with what follows it, not the
  /// second of a `$$`.
  var endsInLiveDollar: Bool {
    let dollars = elements.reversed().prefix { element in
      switch element {
      case .dollar, .character("$", _, escaped: false): true
      default: false
      }
    }
    return !dollars.count.isMultiple(of: 2)
  }

  /// Whether a value here is inside a `$${…}`, not in a `$(…)` of its own.
  var isInParameter: Bool {
    for context in contexts.reversed() {
      if case .unquoted = context { return false }
      if context == .parameter { return true }
    }
    return false
  }

  mutating func open(_ context: Context, at location: SourceLocation) {
    contexts.append(context)
    if context.isQuote || context == .backtick { quoteLocation = location }
  }

  /// Drops the blanks ending the command; a blank a `\` escapes is the shell's.
  mutating func trimBlanks() {
    while case .character(let character, _, escaped: false)? = elements.last,
      character.isBlank
    {
      elements.removeLast()
    }
  }

  /// The plain text of elements, if they're all characters outside quotes.
  func plainText(_ range: Range<Int>) -> String? {
    var text = ""
    for element in elements[range] {
      guard case .character(let character, outer: true, escaped: false) = element else {
        return nil
      }
      text.unicodeScalars.append(character)
    }
    return text
  }

  /// The command's parts, from a run of its elements.
  func parts(_ range: Range<Int>) -> [RawPart] {
    var parts: [RawPart] = []
    var text = ""
    for element in elements[range] {
      switch element {
      case .character(let character, _, _): text.unicodeScalars.append(character)
      case .dollar: text.append("$")
      case .value(let expression, let quoting):
        if !text.isEmpty { parts.append(.text(text)) }
        text = ""
        parts.append(.value(expression, quoting: quoting))
      }
    }
    if !text.isEmpty { parts.append(.text(text)) }
    return parts
  }
}
