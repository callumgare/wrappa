// A raw command: docs/wrapp/syntax.md § "A raw command".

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
    let parts = shortened.parts(0..<shortened.elements.count)
    return (parts.isEmpty ? nil : RawCommand(parts: parts, location: location), asName)
  }

  /// A `$` in a raw command: `$$` is a `$`, `${…}` a value, and anything else the
  /// shell's, whose `$(`, `$'` and `$"` open contexts of their own.
  mutating func scanRawDollar(into scan: inout RawScan) {
    let escaped = scan.escaped
    scan.escaped = false
    let next = cursor.peek()
    switch next {
    case "$":
      // An escaped one is only text, and what follows isn't read with it.
      scan.elements.append(
        escaped ? .character("$", outer: scan.atOuter, escaped: true) : .dollar)
      cursor.advance(by: 2)
      if scan.endsInLiveDollar, cursor.current != "$" {
        openDollarContext(cursor.current, into: &scan)
      }
    case "{":
      if escaped {
        report(
          "escaped-value",
          "The shell would read this `\\` together with the value's quoting. Quote the "
            + "`\\` instead, as in 'C:\\Games\\'${…}, or use a command runner that reads "
            + "paths its own way.", at: cursor.location)
      }
      let location = cursor.location
      let quoting = valueQuoting(in: scan, at: location)
      scan.elements.append(.value(scanValue(), quoting: quoting))
    case "(", "'", "\"":
      let location = cursor.location
      scan.elements.append(.character("$", outer: scan.atOuter, escaped: escaped))
      cursor.advance()
      if scan.endsInLiveDollar {
        openDollarContext(next, into: &scan)
      } else if !escaped, scan.unclearFrom == nil {
        // After a `$$`, the shell's process id, which it reads apart in some places only.
        scan.unclearFrom = location
      }
    default:
      scan.elements.append(.character("$", outer: scan.atOuter, escaped: escaped))
      cursor.advance()
    }
  }

  /// After a `$`: `$(` (and `$((`) opens an unquoted context of its own, in quotes or
  /// out, the shell's `${` its own, and `$'` and `$"` their quotes, outside quotes.
  private mutating func openDollarContext(_ next: Unicode.Scalar?, into scan: inout RawScan) {
    let location = cursor.location
    switch (scan.context, next) {
    case (.single, _), (.ansiC, _), (.comment, _), (.heredoc, _), (.backtick, _): return
    case (_, "{"):
      scan.elements.append(.character("{", outer: false, escaped: false))
      cursor.advance()
      scan.contexts.append(.parameter)
    case (_, "("):
      scan.elements.append(.character("(", outer: scan.atOuter, escaped: false))
      cursor.advance()
      scan.contexts.append(.unquoted(parentheses: 0))
    case (.unquoted, "'"), (.parameter, "'"):
      scan.elements.append(.character("'", outer: scan.atOuter, escaped: false))
      cursor.advance()
      scan.open(.ansiC, at: location)
    case (.unquoted, "\""), (.parameter, "\""):
      scan.elements.append(.character("\"", outer: scan.atOuter, escaped: false))
      cursor.advance()
      scan.open(.localized, at: location)
    default: return
    }
  }

  /// How a `${…}` is quoted for the shell where it stands, or a problem where nothing
  /// says how. See docs/wrapp/syntax.md § "A raw command".
  private mutating func valueQuoting(
    in scan: RawScan, at location: SourceLocation
  ) -> ShellQuoting {
    if scan.context != .single, scan.context != .comment, scan.context != .heredoc,
      scan.endsInLiveDollar
    {
      report(
        "value-in-unsupported-quoting",
        "The shell would read the `$` before this value together with it. Write `\\$$` for a `$` "
          + "that's only text.", at: location)
      return .none
    }
    if let unclear = scan.unclearFrom, scan.context != .comment, scan.context != .heredoc {
      report(
        "value-in-unsupported-quoting",
        "The shell may read the quotes before this value in more than one way, from line "
          + "\(unclear.line), so nothing says how to quote it. Set a shell variable to it "
          + "above that line, and read that here.", at: location)
      return .none
    }
    if scan.isInParameter {
      report(
        "value-in-unsupported-quoting",
        "A value can't be read into the shell's own `$${…}`, as nothing says how to quote it "
          + "there. Set a shell variable to it before, and read that.", at: location)
      return .none
    }
    if scan.isInArithmetic { return .arithmetic }
    switch scan.context {
    case .unquoted: return .none
    case .single: return .single
    case .double: return .double
    case .comment:
      report(
        "value-in-comment",
        "This value is in a shell comment, which a line break in it would end. Move it out "
          + "of the comment, or take it out.", at: location)
    case .heredoc:
      report(
        "value-in-unsupported-quoting",
        "A value can't be read into a heredoc, whose lines the shell doesn't unquote. Set a "
          + "shell variable to it above, and read that in the heredoc, or write the text "
          + "with printf.", at: location)
    case .ansiC, .localized, .backtick:
      report(
        "value-in-unsupported-quoting",
        "A value can't be read into `$'…'`, `$\"…\"` or `` `…` ``, as nothing says how to "
          + "quote it there. Write it outside them, or use `$(…)` for a command's output.",
        at: location)
    case .parameter: break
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
