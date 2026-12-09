import WrappaSyntax

/// The rules for the names a line defines: docs/wrappfile/syntax.md § "Names' rules".
enum NameRule {
  /// A stage's or a module's: an ASCII letter, then ASCII letters, digits, `-`, `_` and `.`.
  case stage
  /// An instruction's: an ASCII letter, then ASCII letters, digits and `-`.
  case instruction

  func allows(_ name: String) -> Bool {
    guard let first = name.unicodeScalars.first, first.isASCIILetter else { return false }
    let punctuation: Set<Unicode.Scalar> = self == .stage ? ["-", "_", "."] : ["-"]
    return name.unicodeScalars.allSatisfy {
      $0.isASCIILetter || ("0"..."9").contains($0) || punctuation.contains($0)
    }
  }

  var description: String {
    switch self {
    case .stage: "an ASCII letter followed by ASCII letters, digits, -, _ and ."
    case .instruction: "an ASCII letter followed by ASCII letters, digits and -"
    }
  }
}

extension Unicode.Scalar {
  var isASCIILetter: Bool { ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
}

extension Binder {
  /// Reports a name a `STAGE`, `REGISTER INSTRUCTION` or `USE … AS` defines that breaks
  /// its rule (`bad-name`).
  ///
  /// docs/wrappfile/syntax.md § "Names' rules"
  mutating func checkName(of node: Node, keyword: Keyword) {
    let defined: (Word, NameRule)?
    switch keyword.name {
    case "STAGE": defined = node.firstPlainWord.map { ($0, .stage) }
    case "REGISTER INSTRUCTION": defined = node.firstPlainWord.map { ($0, .instruction) }
    case "USE": defined = node.asName.map { ($0, .stage) }
    default: defined = nil
    }
    guard let (word, rule) = defined, let name = word.literal else { return }
    // docs/wrappfile/syntax.md § "Names' rules" - a module's name can't be app.
    if keyword.name == "USE" && name.lowercased() == "app" {
      report("bad-name", "a module can't be named app", at: word.location)
      return
    }
    guard !rule.allows(name) else { return }
    report("bad-name", "`\(name)` isn't a name: a name is \(rule.description)", at: word.location)
  }
}

extension Node {
  /// The first item that's a word, not an option.
  var firstPlainWord: Word? {
    for case .word(let word) in items { return word }
    return nil
  }
}
