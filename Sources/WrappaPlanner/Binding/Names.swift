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
  static let reservedInstructionNames: Set<String> = [
    "PARAM", "RETURN", "END", "ELSE", "UNTIL", "WITH",
  ]

  /// A custom instruction's name that's reserved (`reserved-name`), or a keyword of
  /// contexts the custom one can't be used in (`name-of-another-context`, a warning).
  ///
  /// docs/wrapp/blocks-and-scope.md § "Body contexts"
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
      let places = BodyContext.allCases.filter { keyword.contexts.contains($0) }.map(\.rawValue)
      warnings.append(
        Problem(
          check: "name-of-another-context",
          message: "\(upper) is the language's instruction in "
            + places.joined(separator: ", ")
            + ": this one can be used only where that isn't taken",
          location: location))
    }
  }
}

// A custom instruction named like one of wrappa's own, where that one is taken.
extension Binder {
  /// A statement of wrappa's own instruction where a custom one of its name is in scope
  /// (`name-taken-by-wrappa`): never quietly the core one, as a wrappa that adds an
  /// instruction would change what the file does.
  ///
  /// docs/wrapp/syntax.md § "How the syntax changes"
  mutating func checkNameTaken(by keyword: Keyword, at location: SourceLocation) {
    guard keyword.words.count == 1, clashes.contains(keyword.name) else { return }
    let line = custom[keyword.name]?.location.map { " (line \($0.line))" } ?? ""
    report(
      "name-taken-by-wrappa",
      "\(keyword.name) is one of wrappa's own instructions here, and also the name of a "
        + "custom one\(line): rename the custom one", at: location)
  }

  /// Moves what's in scope past a statement's first line, and returns what was: a
  /// `STAGE`'s body has what the stage it's `FROM` had, and what a `USE … DIRECTLY` brings
  /// is in scope from it on.
  mutating func enterClashes(of node: Node, _ meaning: BoundStatement.Meaning) -> Set<String> {
    let outside = clashes
    guard case .keyword(let keyword) = meaning else { return outside }
    let words = node.items.compactMap { item in
      if case .word(let word) = item { word.literal } else { nil }
    }
    if keyword.name == "STAGE", words.count == 3, words[1].uppercased() == "FROM" {
      clashes.formUnion(stageClashes[words[2]] ?? [])
    } else if keyword.name == "USE", words.last?.uppercased() == "DIRECTLY" {
      clashes.formUnion(
        custom.filter { name, instruction in
          instruction.location?.file != node.location.file && Self.isWrappas(name)
        }.keys)
    }
    return outside
  }

  /// What's in scope after a statement and its body: what was before a block with a scope
  /// of its own, and what a `REGISTER INSTRUCTION` or `USE … DIRECTLY` adds.
  mutating func leaveClashes(
    of node: Node, _ meaning: BoundStatement.Meaning, to outside: Set<String>
  ) {
    guard case .keyword(let keyword) = meaning else { return }
    if keyword.name == "STAGE", let name = node.firstPlainWord?.literal {
      stageClashes[name] = clashes
    }
    if ["STAGE", "REGISTER", "SIGNAL", "LAUNCH", "ON"].contains(keyword.words[0]) {
      clashes = outside
    }
    if keyword.name == "REGISTER INSTRUCTION",
      let name = node.firstPlainWord?.literal?.uppercased(), Self.isWrappas(name)
    {
      clashes.insert(name)
    }
  }

  /// Whether a name is one of wrappa's own instructions of one word; `PARAM` and `RETURN`,
  /// which no custom instruction may be named, are reported where it's registered.
  private static func isWrappas(_ name: String) -> Bool {
    !reservedInstructionNames.contains(name)
      && KeywordTable.keyword(startingWith: [name])?.words == [name]
  }
}

extension Node {
  /// The first item that's a word, not an option.
  var firstPlainWord: Word? {
    for case .word(let word) in items { return word }
    return nil
  }
}
