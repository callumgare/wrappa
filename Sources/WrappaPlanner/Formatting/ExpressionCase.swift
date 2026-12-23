// Case in expressions, as fmt writes it: docs/wrapp/syntax.md § "Case".

/// The operators, written in upper case.
let operatorWords: Set<String> = ["and", "or", "not", "in", "has"]
/// The values written as JSON writes them.
let literalWords: Set<String> = ["true", "false", "null"]

/// A word as written, but with each `${…}`'s expression's case in the style.
func normalizedWord(_ word: ArraySlice<Unicode.Scalar>) -> String {
  var result = ""
  var index = word.startIndex
  while index < word.endIndex {
    let character = word[index]
    if character == "$", index + 1 < word.endIndex, word[index + 1] == "$" {
      result += "$$"
      index += 2
    } else if character == "$", index + 1 < word.endIndex, word[index + 1] == "{" {
      let end = valueEnd(word, from: index)
      let closed = end <= word.endIndex && word[end - 1] == "}" && end - index >= 3
      let inner = word[(index + 2)..<(closed ? end - 1 : end)]
      result += "${" + normalizedExpression(inner, collapsingBlanks: false) + (closed ? "}" : "")
      index = end
    } else {
      result.unicodeScalars.append(character)
      index += 1
    }
  }
  return result
}

/// A raw command's text as written, but with each `${…}`'s expression's case in the
/// style. `$$` is the `.wap` file's whatever the shell's quotes.
func normalizedRaw(_ text: ArraySlice<Unicode.Scalar>) -> String {
  normalizedWord(text)
}

/// An expression with its operators in upper case and `true`, `false` and `null` in lower
/// case, outside quoted text and a key (`{in: 1}`); and, collapsing blanks, one space
/// where it had several.
///
/// docs/wrapp/syntax.md § "Case" - operators upper case by convention, and fmt writes
/// true, false and null in lower case.
func normalizedExpression(_ text: ArraySlice<Unicode.Scalar>, collapsingBlanks: Bool) -> String {
  var result = ""
  var index = text.startIndex
  var inQuote = false
  var pendingSpace = false
  while index < text.endIndex {
    let character = text[index]
    if inQuote {
      result.unicodeScalars.append(character)
      if character == "\"" { inQuote = false }
      index += 1
      continue
    }
    if collapsingBlanks && character.isBlank {
      pendingSpace = !result.isEmpty
      index += 1
      continue
    }
    if pendingSpace {
      result += " "
      pendingSpace = false
    }
    if character == "\"" {
      inQuote = true
      result.unicodeScalars.append(character)
      index += 1
      continue
    }
    // A `${…}`'s spacing is kept as written, its case written in the style
    // (docs/cli/fmt.md § "The style").
    if character == "$", index + 1 < text.endIndex, text[index + 1] == "{" {
      let end = valueEnd(text, from: index)
      result += normalizedWord(text[index..<end])
      index = end
      continue
    }
    guard isNameCharacter(character) else {
      result.unicodeScalars.append(character)
      index += 1
      continue
    }
    var end = index
    while end < text.endIndex {
      if isNameCharacter(text[end]) {
        end += 1
      } else if text[end] == ":", end + 1 < text.endIndex, text[end + 1] == ":" {
        end += 2
      } else {
        break
      }
    }
    let token = String(scalars: text[index..<end])
    let lower = token.lowercased()
    if isKey(text, after: end) {
      result += token
    } else if operatorWords.contains(lower) {
      result += token.uppercased()
    } else if literalWords.contains(lower) {
      result += lower
    } else {
      result += token
    }
    index = end
  }
  return result
}

func isNameCharacter(_ character: Unicode.Scalar) -> Bool {
  character.isLetter || character.isNumber || character.isMark || character == "-"
    || character == "_"
    || character == "."
}

/// Whether a name is an object's key: a `:` follows it, not a `::`.
func isKey(_ text: ArraySlice<Unicode.Scalar>, after end: Int) -> Bool {
  var index = end
  while index < text.endIndex, text[index].isBlank { index += 1 }
  guard index < text.endIndex, text[index] == ":" else { return false }
  return !(index + 1 < text.endIndex && text[index + 1] == ":")
}
