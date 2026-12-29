import WrappaSyntax

// The case of a line's plain words: docs/cli/fmt.md § "The style".
extension LineWriter {
  /// A plain word after the keyword, its case written in the style if it's one of the
  /// signature's connecting words, or the name a `REGISTER INSTRUCTION` defines.
  ///
  /// docs/cli/fmt.md § "The style" - a signature's connecting words with them, and a
  /// custom one's name in lower case where REGISTER INSTRUCTION defines it.
  func connecting(_ word: String) -> String {
    let index = plainWords.count
    let lower = word.lowercased()
    // A one-line `SIGNAL`'s `ON CONDITION` watcher is an expression, written in words.
    if plan.name == "SIGNAL", index > 2, plainWords[1].uppercased() == "ON",
      plainWords[2].uppercased() == "CONDITION"
    {
      return normalizedExpression(ArraySlice(Array(word.unicodeScalars)), collapsingBlanks: false)
    }
    guard
      word.unicodeScalars.allSatisfy({
        $0.isLetter || $0.isNumber || "-_:.".unicodeScalars.contains($0)
      })
    else {
      return word
    }
    switch plan.name {
    case "STAGE" where index == 1 && lower == "from": return "FROM"
    case "FOR" where index == 1 && lower == "in": return "IN"
    case "USE" where index == 1 && lower == "directly": return "DIRECTLY"
    case "REGISTER INSTRUCTION" where index == 0 && isInstructionName(word): return lower
    case "SIGNAL" where index == 1 && lower == "on": return "ON"
    case "SIGNAL" where plainWords.count > 1 && plainWords[1].uppercased() == "ON":
      return watcherWord(word, at: index - 2)
    case "ON": return watcherWord(word, at: index)
    default: return word
    }
  }

  /// A word of a watcher written in place: its watchable's keyword, and the connecting
  /// words of wrappa's own (`VAR CHANGE`, `MANUAL TRIGGER`, a `LOG`'s and an
  /// `OUTPUT`'s `MATCHES` and `CONTAINS`).
  ///
  /// docs/extensions/extension-points.md § "REGISTER WATCHABLE" - wrappa's own
  /// watchables, and a watchable's keyword written in upper case by convention.
  func watcherWord(_ word: String, at index: Int) -> String {
    guard index >= 0 else { return word }
    let lower = word.lowercased()
    let keyword = index > 0 ? plainWords[plainWords.count - index].uppercased() : ""
    switch index {
    case 0: return word.uppercased()
    case 1
    where (keyword == "VAR" && lower == "change") || (keyword == "MANUAL" && lower == "trigger"):
      return word.uppercased()
    case 1 where keyword == "OUTPUT" && (lower == "matches" || lower == "contains"):
      return word.uppercased()
    case 2 where keyword == "LOG" && (lower == "matches" || lower == "contains"):
      return word.uppercased()
    default: return word
    }
  }
}
