import WrappaSyntax

/// The rules for the names a line defines: docs/wrapp/syntax.md § "Names' rules".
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
  /// docs/wrapp/syntax.md § "Names' rules"
  mutating func checkName(of node: Node, keyword: Keyword) {
    let defined: (Word, NameRule)?
    switch keyword.name {
    case "STAGE": defined = node.firstPlainWord.map { ($0, .stage) }
    case "REGISTER INSTRUCTION": defined = node.firstPlainWord.map { ($0, .instruction) }
    case "USE": defined = node.asName.map { ($0, .stage) }
    default: defined = nil
    }
    guard let (word, rule) = defined, let name = word.literal else { return }
    if keyword.name == "REGISTER INSTRUCTION" { checkInstructionName(name, at: word.location) }
    // docs/wrapp/syntax.md § "Names' rules" - a module's name can't be app.
    if keyword.name == "USE" && name.lowercased() == "app" {
      report("bad-name", "a module can't be named app", at: word.location)
      return
    }
    guard !rule.allows(name) else { return }
    report("bad-name", "`\(name)` isn't a name: a name is \(rule.description)", at: word.location)
  }
}

extension Binder {
  /// The instructions no custom instruction may be named: a signature's `PARAM`, a body's
  /// `RETURN`, and the closing words (docs/wrapp/instructions/register.md § "REGISTER INSTRUCTION").
  static let reservedInstructionNames: Set<String> = ["PARAM", "RETURN", "END", "ELSE", "UNTIL"]

  /// A custom instruction's name that's reserved (`reserved-name`), or a keyword of
  /// contexts where the language's is used instead (`name-of-another-context`, a warning).
  ///
  /// docs/wrapp/blocks-and-scope.md § "Contexts"
  mutating func checkInstructionName(_ name: String, at location: SourceLocation) {
    let upper = name.uppercased()
    if Self.reservedInstructionNames.contains(upper) {
      report(
        "reserved-name",
        "no custom instruction can be named \(upper): "
          + (upper == "PARAM"
            ? "a signature's PARAM always is one"
            : upper == "RETURN" ? "a body's RETURN always is one" : "it closes a block"),
        at: location)
    } else if let keyword = KeywordTable.keyword(startingWith: [upper]), keyword.words == [upper] {
      let places = ContextKind.allCases.filter { keyword.contexts.contains($0) }.map(\.rawValue)
      warnings.append(
        Problem(
          check: "name-of-another-context",
          message: "\(upper) is the language's instruction in "
            + places.joined(separator: ", ")
            + ": there it's used, and this one only where it isn't taken",
          location: location))
    }
  }
}

extension Node {
  /// The first item that's a word, not an option.
  var firstPlainWord: Word? {
    for case .word(let word) in items { return word }
    return nil
  }
}
