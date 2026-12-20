// Reading a line's rows as the parser does, for fmt: docs/wrapp/syntax.md
// § "Words and quoting" and § "A raw command".

/// Whether a `\` is a lone one ending the line, continuing it: a blank before it, after
/// something, and only blanks after it (docs/wrapp/syntax.md § "Words and quoting").
func continues(_ line: [Unicode.Scalar], at index: Int) -> Bool {
  line[index] == "\\" && index > 0 && line[index - 1].isBlank
    && line[..<index].contains { !$0.isBlank }
    && line[(index + 1)...].allSatisfy(\.isBlank)
}

/// Whether an option starts here: `--` and a name's first character.
func atOption(_ line: [Unicode.Scalar], _ index: Int) -> Bool {
  index + 2 < line.count && line[index] == "-" && line[index + 1] == "-"
    && !line[index + 2].isBlank && line[index + 2] != "="
}

/// Where a word ends: the next blank outside quotes, `${…}` running to its matching `}`.
func wordEnd(_ line: [Unicode.Scalar], from start: Int) -> Int {
  var index = start
  var quoted = false
  while index < line.count {
    let character = line[index]
    if !quoted && character.isBlank { break }
    if character == "\"" {
      quoted.toggle()
    } else if character == "$", index + 1 < line.count, line[index + 1] == "$" {
      index += 2
      continue
    } else if character == "$", index + 1 < line.count, line[index + 1] == "{" {
      index = valueEnd(line, from: index)
      continue
    }
    index += 1
  }
  return index
}

/// Where a `${…}` starting at its `$` ends, just past its matching `}`: brackets in it
/// counted, and quoted text in it skipped.
func valueEnd<C: RandomAccessCollection>(_ line: C, from start: C.Index) -> C.Index
where C.Element == Unicode.Scalar, C.Index == Int {
  var index = start + 2
  var depth = 1
  var inQuote = false
  while index < line.endIndex {
    let character = line[index]
    index += 1
    if inQuote {
      inQuote = character != "\""
    } else if character == "\"" {
      inQuote = true
    } else if "[{(".unicodeScalars.contains(character) {
      depth += 1
    } else if "]})".unicodeScalars.contains(character) {
      depth -= 1
      if depth == 0 { return index }
    }
  }
  return line.endIndex
}

/// Scans an expression on a row from `start`, following its quotes and brackets, to the
/// row's end, a comment, a lone `\` while no bracket is open, or, with `stopAtZero`, the
/// bracket that closes the last one open.
func scanExpression(
  _ line: [Unicode.Scalar], from start: Int, depth: inout Int, stopAtZero: Bool
) -> (Int, ExpressionStop) {
  var index = start
  var inQuote = false
  while index < line.count {
    let character = line[index]
    if inQuote {
      if character == "\"" { inQuote = false }
      index += 1
      continue
    }
    if character == "\"" {
      inQuote = true
    } else if character == "#" && (index == start || line[index - 1].isBlank) {
      return (index, .comment(index))
    } else if depth == 0 && !stopAtZero && continues(line, at: index) {
      return (index, .continuation(index))
    } else if "[{(".unicodeScalars.contains(character) {
      depth += 1
    } else if "]})".unicodeScalars.contains(character) {
      depth = max(0, depth - 1)
      if stopAtZero && depth == 0 { return (index + 1, .closed(index + 1)) }
    }
    index += 1
  }
  return (line.count, .end)
}

/// Where text ends once the blanks ending it are dropped.
func trimmedEndIndex(_ line: [Unicode.Scalar], from start: Int, to end: Int) -> Int {
  var end = end
  while end > start, line[end - 1].isBlank { end -= 1 }
  return end
}

/// Where a raw command's text on a row ends once its blanks at the end are dropped, but
/// for one a `\` escapes, which is the shell's, following its quotes as the parser does.
func rawTrimmedEnd(_ line: [Unicode.Scalar], from start: Int, to end: Int) -> Int {
  var escapedAt: [Bool] = []
  var quoting: Unicode.Scalar?
  var escaped = false
  var index = start
  while index < end {
    let character = line[index]
    if character == "$" {
      escaped = false
      let next = index + 1 < end ? line[index + 1] : nil
      let skip =
        next == "$" ? 2 : next == "{" ? min(valueEnd(line, from: index), end) - index : 1
      escapedAt += Array(repeating: false, count: skip)
      index += skip
      continue
    }
    escapedAt.append(escaped)
    if escaped {
      escaped = false
    } else if character == "\\" && quoting != "'" {
      escaped = true
    } else if quoting == nil && (character == "'" || character == "\"") {
      quoting = character
    } else if character == quoting {
      quoting = nil
    }
    index += 1
  }
  var trimmed = end
  while trimmed > start, line[trimmed - 1].isBlank, !escapedAt[trimmed - 1 - start] {
    trimmed -= 1
  }
  return trimmed
}

/// Whether a word is an instruction's name: a letter, then letters, digits and `-`
/// (docs/wrapp/syntax.md § "Names' rules").
func isInstructionName(_ word: String) -> Bool {
  NameRule.instruction.allows(word)
}

func spaces(_ count: Int) -> String { String(repeating: " ", count: count) }

/// Text without the blanks ending it.
func trimmedEnd<C: BidirectionalCollection>(_ characters: C) -> String
where C.Element == Unicode.Scalar {
  String(scalars: characters.reversed().drop(while: \.isBlank).reversed())
}

extension Unicode.Scalar {
  /// A space or a tab, which split words.
  var isBlank: Bool { self == " " || self == "\t" }
}
