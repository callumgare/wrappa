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
    /// `` `…` ``, whose quoting rules the shell leaves undefined for what's inside.
    case backtick
    /// A shell comment, to the end of the command.
    case comment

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
  /// Whether the last character was a `\` the shell reads as escaping the next.
  var escaped = false
  /// Where each shell word outside quotes starts, as an index into `elements`, and its
  /// location: for finding a `START`'s `AS <name>`.
  var wordStarts: [(index: Int, location: SourceLocation)] = []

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
    guard let last = elements.last else { return true }
    switch last {
    case .character(let character, _, escaped: false):
      return character.isBlank || ";&|()".unicodeScalars.contains(character)
    default: return false
    }
  }

  /// Follows the shell's quotes, substitutions and comments past one character, given
  /// the one after it.
  mutating func follow(_ character: Unicode.Scalar, at location: SourceLocation) {
    if escaped {
      escaped = false
      return
    }
    switch context {
    case .unquoted(let parentheses): followUnquoted(character, parentheses, at: location)
    case .single: if character == "'" { contexts.removeLast() }
    case .ansiC:
      if character == "\\" { escaped = true } else if character == "'" { contexts.removeLast() }
    case .double, .localized:
      switch character {
      case "\\": escaped = true
      case "\"": contexts.removeLast()
      case "`": contexts.append(.backtick)
      default: break
      }
    case .backtick: followBacktick(character, at: location)
    case .comment: break
    }
  }

  private mutating func followUnquoted(
    _ character: Unicode.Scalar, _ parentheses: Int, at location: SourceLocation
  ) {
    switch character {
    case "\\": escaped = true
    case "'": open(.single, at: location)
    case "\"": open(.double, at: location)
    case "`": contexts.append(.backtick)
    case "(": contexts[contexts.count - 1] = .unquoted(parentheses: parentheses + 1)
    case ")" where parentheses > 0:
      contexts[contexts.count - 1] = .unquoted(parentheses: parentheses - 1)
    case ")" where contexts.count > 1: contexts.removeLast()
    default: break
    }
  }

  private mutating func followBacktick(_ character: Unicode.Scalar, at location: SourceLocation) {
    switch character {
    case "\\": escaped = true
    case "`": contexts.removeLast()
    case "'": open(.single, at: location)
    case "\"": open(.double, at: location)
    default: break
    }
  }

  mutating func open(_ context: Context, at location: SourceLocation) {
    contexts.append(context)
    if context.isQuote { quoteLocation = location }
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

  /// The command's parts, from its elements up to `end`.
  func parts(upTo end: Int) -> [RawPart] {
    var parts: [RawPart] = []
    var text = ""
    for element in elements[..<end] {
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

extension ParseState {
  /// Scans a raw command from the cursor to the end of the logical line. With
  /// `endsAtAS`, the command ends at the line's last unquoted `AS <name>`, which names it.
  mutating func scanRaw(endsAtAS: Bool) -> (command: RawCommand?, asName: Word?) {
    let location = cursor.location
    var scan = RawScan()
    while let character = cursor.current {
      if cursor.atContinuation && !scan.escaped && scan.inQuote {
        reportUnclosedShellQuote(scan)
        cursor.skipContinuedLines()
        break
      }
      if cursor.atContinuation && !scan.escaped {
        scan.trimBlanks()
        scan.elements.append(.character(" ", outer: scan.atOuter, escaped: false))
        guard cursor.continueLine() else { break }
        cursor.skipBlanks()
        continue
      }
      if character == "#" && scan.atCommentStart {
        scan.contexts.append(.comment)
      }
      if scan.atOuter && !character.isBlank && scan.atWordBoundary {
        scan.wordStarts.append((scan.elements.count, cursor.location))
      }
      if character == "$" {
        scanRawDollar(into: &scan)
        continue
      }
      scan.elements.append(
        .character(character, outer: scan.atOuter, escaped: scan.escaped))
      scan.follow(character, at: cursor.location)
      cursor.advance()
    }
    scan.trimBlanks()
    var end = scan.elements.count
    var asName: Word?
    if endsAtAS, let (cut, asWord, name) = nameEnding(scan) {
      end = cut
      asName = name
      asKeyword = asWord.location
      // docs/wrapp/syntax.md § "A raw command" - lint warns about a lower-case `as`
      // ending a raw command, in case quotes were meant.
      if asWord.text != "AS" {
        warn(
          "lowercase-as",
          "This `\(asWord.text)` ends the command, naming the process `\(name.text)`. "
            + "Write it `AS` if that's meant, or quote it (\"\(asWord.text)\") to keep the "
            + "word.", at: asWord.location)
      }
    }
    var shortened = scan
    shortened.elements.removeSubrange(end...)
    shortened.trimBlanks()
    let parts = shortened.parts(upTo: shortened.elements.count)
    return (parts.isEmpty ? nil : RawCommand(parts: parts, location: location), asName)
  }

  /// A `$` in a raw command: `$$` is a `$`, `${…}` a value, and anything else the
  /// shell's, whose `$(`, `$'` and `$"` open contexts of their own.
  private mutating func scanRawDollar(into scan: inout RawScan) {
    let escaped = scan.escaped
    scan.escaped = false
    let next = cursor.peek()
    switch next {
    case "$":
      scan.elements.append(.dollar)
      cursor.advance(by: 2)
    case "{":
      if escaped {
        report(
          "escaped-value",
          "The shell would read this `\\` together with the value's quoting. Quote the "
            + "`\\` instead, as in 'C:\\Games\\'${…}, or use a command runner that reads "
            + "paths its own way.", at: cursor.location)
      }
      let location = cursor.location
      let quoting = valueQuoting(in: scan.context, at: location)
      scan.elements.append(.value(scanValue(), quoting: quoting))
    case "(", "'", "\"":
      scan.elements.append(.character("$", outer: scan.atOuter, escaped: escaped))
      cursor.advance()
      if !escaped { openDollarContext(next, into: &scan) }
    default:
      scan.elements.append(.character("$", outer: scan.atOuter, escaped: escaped))
      cursor.advance()
    }
  }

  /// After a `$`: `$(` (and `$((`) opens an unquoted context of its own, in quotes or
  /// out, and `$'` and `$"` open their quotes, outside quotes.
  private mutating func openDollarContext(_ next: Unicode.Scalar?, into scan: inout RawScan) {
    let location = cursor.location
    switch (scan.context, next) {
    case (.single, _), (.ansiC, _), (.comment, _): return
    case (_, "("):
      scan.elements.append(.character("(", outer: scan.atOuter, escaped: false))
      cursor.advance()
      scan.contexts.append(.unquoted(parentheses: 0))
    case (.unquoted, "'"):
      scan.elements.append(.character("'", outer: scan.atOuter, escaped: false))
      cursor.advance()
      scan.open(.ansiC, at: location)
    case (.unquoted, "\""):
      scan.elements.append(.character("\"", outer: scan.atOuter, escaped: false))
      cursor.advance()
      scan.open(.localized, at: location)
    default: return
    }
  }

  /// How a `${…}` is quoted for the shell where it stands, or a problem where nothing
  /// says how. See docs/wrapp/syntax.md § "A raw command".
  private mutating func valueQuoting(
    in context: RawScan.Context, at location: SourceLocation
  ) -> ShellQuoting {
    switch context {
    case .unquoted: return .none
    case .single: return .single
    case .double: return .double
    case .comment:
      report(
        "value-in-comment",
        "This value is in a shell comment, which a line break in it would end. Move it out "
          + "of the comment, or take it out.", at: location)
    case .ansiC, .localized, .backtick:
      report(
        "value-in-unsupported-quoting",
        "A value can't be read into `$'…'`, `$\"…\"` or `` `…` ``, as nothing says how to "
          + "quote it there. Write it outside them, or use `$(…)` for a command's output.",
        at: location)
    }
    return .none
  }

  /// A lone `\` ending the line inside the shell's quotes, or escaped by a `\`: the
  /// quote can't continue past the line, so it's reported.
  private mutating func reportUnclosedShellQuote(_ scan: RawScan) {
    report(
      "unclosed-quote",
      "This quote isn't closed before the `\\` that continues the line. Close it on its "
        + "line.", at: scan.quoteLocation ?? cursor.location)
  }

  /// Where a raw command's last two words are an unquoted `AS` and a name, the index
  /// the command ends at and the name; a command must come before them.
  private func nameEnding(_ scan: RawScan) -> (Int, Word, Word)? {
    let starts = scan.wordStarts
    guard starts.count >= 3 else { return nil }
    let asStart = starts[starts.count - 2]
    let nameStart = starts[starts.count - 1]
    guard
      let asWord = scan.plainText(asStart.index..<nameStart.index)?.trimmingBlanks(),
      asWord.lowercased() == "as",
      let name = scan.plainText(nameStart.index..<scan.elements.count),
      isName(name)
    else { return nil }
    return (
      asStart.index,
      Word(pieces: [.text(asWord)], text: asWord, location: asStart.location),
      Word(pieces: [.text(name)], text: name, location: nameStart.location)
    )
  }
}
