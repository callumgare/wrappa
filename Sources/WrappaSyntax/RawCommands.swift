// A raw command: docs/wrappfile/syntax.md § "A raw command".

/// A raw command as it's scanned: its characters, with the shell's quotes each was read
/// in, and its values.
struct RawScan {
  enum Element {
    case character(Character, quoting: ShellQuoting)
    /// `$$`, a `$` for the shell.
    case dollar
    case value(Expression, quoting: ShellQuoting)
  }

  var elements: [Element] = []
  var quoting = ShellQuoting.none
  /// Whether the last character was a `\` the shell reads as escaping the next.
  var escaped = false
  /// Where each shell word outside quotes starts, as an index into `elements`, and its
  /// location: for finding a `START`'s `AS <name>`.
  var wordStarts: [(index: Int, location: SourceLocation)] = []

  var atWordBoundary: Bool {
    guard let last = elements.last else { return true }
    if case .character(let character, quoting: .none) = last { return character.isBlank }
    return false
  }

  /// Follows the shell's quotes past one character.
  mutating func follow(_ character: Character) {
    if escaped {
      escaped = false
      return
    }
    switch (quoting, character) {
    case (.none, "\\"), (.double, "\\"): escaped = true
    case (.none, "'"): quoting = .single
    case (.none, "\""): quoting = .double
    case (.single, "'"), (.double, "\""): quoting = .none
    default: break
    }
  }

  mutating func trimBlanks() {
    while case .character(let character, _)? = elements.last, character.isBlank {
      elements.removeLast()
    }
  }

  /// The plain text of elements, if they're all characters outside quotes.
  func plainText(_ range: Range<Int>) -> String? {
    var text = ""
    for element in elements[range] {
      guard case .character(let character, quoting: .none) = element else { return nil }
      text.append(character)
    }
    return text
  }

  /// The command's parts, from its elements up to `end`.
  func parts(upTo end: Int) -> [RawPart] {
    var parts: [RawPart] = []
    var text = ""
    for element in elements[..<end] {
      switch element {
      case .character(let character, _): text.append(character)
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
      if scan.quoting == .none && !scan.escaped && cursor.atContinuation {
        scan.trimBlanks()
        scan.elements.append(.character(" ", quoting: .none))
        guard cursor.continueLine() else { break }
        cursor.skipBlanks()
        continue
      }
      if scan.quoting == .none && !character.isBlank && scan.atWordBoundary {
        scan.wordStarts.append((scan.elements.count, cursor.location))
      }
      if character == "$" {
        scanRawDollar(into: &scan)
        continue
      }
      scan.elements.append(.character(character, quoting: scan.quoting))
      scan.follow(character)
      cursor.advance()
    }
    scan.trimBlanks()
    var end = scan.elements.count
    var asName: Word?
    if endsAtAS, let (cut, name) = nameEnding(scan) {
      end = cut
      asName = name
    }
    var shortened = scan
    shortened.elements.removeSubrange(end...)
    shortened.trimBlanks()
    let parts = shortened.parts(upTo: shortened.elements.count)
    return (parts.isEmpty ? nil : RawCommand(parts: parts, location: location), asName)
  }

  /// A `$` in a raw command: `$$` is a `$`, `${…}` a value, and anything else the shell's.
  private mutating func scanRawDollar(into scan: inout RawScan) {
    scan.escaped = false
    switch cursor.peek() {
    case "$":
      scan.elements.append(.dollar)
      cursor.advance(by: 2)
    case "{":
      let quoting = scan.quoting
      scan.elements.append(.value(scanValue(), quoting: quoting))
    default:
      scan.elements.append(.character("$", quoting: scan.quoting))
      cursor.advance()
    }
  }

  /// Where a raw command's last two words are an unquoted `AS` and a name, the index
  /// the command ends at and the name; a command must come before them.
  private func nameEnding(_ scan: RawScan) -> (Int, Word)? {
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
    return (asStart.index, Word(pieces: [.text(name)], text: name, location: nameStart.location))
  }
}
