/// The named groups of an ICU regex, as a watcher's `MATCHES` finds its data
/// (docs/wrappfile/states-and-signals.md § "A trigger's data").
package enum RegexGroups {
  /// Its named groups, in the order written, each once: `(?<name>…)`, but not a
  /// look-behind (`(?<=`, `(?<!`), an escaped bracket (`\(?<x>`), one in a set
  /// (`[(?<x>]`), or one in quoted text (`\Q…\E`).
  package static func names(in pattern: String) -> [String] {
    let characters = Array(pattern)
    var names: [String] = []
    var index = 0
    var inSet = 0
    var quoted = false
    while index < characters.count {
      let character = characters[index]
      if quoted {
        if character == "\\", index + 1 < characters.count, characters[index + 1] == "E" {
          quoted = false
          index += 1
        }
        index += 1
        continue
      }
      switch character {
      case "\\":
        if index + 1 < characters.count, characters[index + 1] == "Q" { quoted = true }
        index += 2
        continue
      case "[":
        inSet += 1
      case "]" where inSet > 0:
        inSet -= 1
      case "(" where inSet == 0:
        let opening = Array(characters[index..<min(index + 3, characters.count)])
        if opening == ["(", "?", "<"] {
          var end = index + 3
          while end < characters.count, characters[end].isASCII,
            characters[end].isLetter || characters[end].isNumber
          {
            end += 1
          }
          let name = String(characters[(index + 3)..<end])
          if end < characters.count, characters[end] == ">", let first = name.first,
            first.isLetter, !names.contains(name)
          {
            names.append(name)
          }
        }
      default:
        break
      }
      index += 1
    }
    return names
  }
}
