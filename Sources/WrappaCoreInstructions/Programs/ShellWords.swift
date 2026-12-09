/// The program a shell command starts, as far as wrappa reads it: its first word, and
/// only that (docs/isolation.md § "Which programs").
package enum ShellWords {
  /// The shell's built-ins and keywords, which name no program: POSIX's special built-ins,
  /// its reserved words, and the built-ins a shell runs itself though macOS has a program
  /// of the name (`cd`, `read`, `wait`, …), whose program it never runs.
  static let notPrograms: Set<String> = [
    // Special built-ins.
    "break", ":", "continue", ".", "eval", "exec", "exit", "export", "readonly", "return",
    "set", "shift", "times", "trap", "unset",
    // Reserved words.
    "!", "{", "}", "case", "do", "done", "elif", "else", "esac", "fi", "for", "if", "in",
    "then", "until", "while",
    // Built-ins run by the shell itself.
    "alias", "bg", "cd", "command", "fc", "fg", "getopts", "hash", "jobs", "local", "read",
    "source", "type", "ulimit", "umask", "unalias", "wait",
  ]

  /// The command's first word, when it names a program: a path or a bare name. Nil when it
  /// names none (an assignment, a built-in or keyword, a subshell's `(`, a redirection),
  /// or when it's worked out by the shell (`$CC`, `` `which cc` ``, a glob).
  package static func firstProgram(_ command: String) -> String? {
    var scanner = WordScanner(Substring(command).drop { " \t\n".contains($0) })
    // A `#` starting a word starts a comment.
    guard let first = scanner.rest.first, !"();&|<>#".contains(first) else { return nil }
    scanner.scan()
    let word = scanner.word
    // A word of digits that a redirection follows (`2>x`) is a descriptor.
    if let next = scanner.rest.first, "<>".contains(next), word.allSatisfy(\.isNumber) {
      return nil
    }
    if word.isEmpty || scanner.computed || scanner.assignment { return nil }
    if !scanner.quoted && notPrograms.contains(word) { return nil }
    return word
  }

  /// Whether text is a shell variable's name, which `=` after it makes an assignment.
  static func isName(_ text: String) -> Bool {
    guard let first = text.unicodeScalars.first, first == "_" || first.isASCIILetter else {
      return false
    }
    return text.unicodeScalars.allSatisfy {
      $0 == "_" || $0.isASCIILetter || ("0"..."9").contains($0)
    }
  }
}

extension Unicode.Scalar {
  fileprivate var isASCIILetter: Bool { ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
}

/// Reads a shell word as the shell would, its quotes taken off, noting what about it
/// wrappa can't know.
private struct WordScanner {
  var rest: Substring
  var word = ""
  /// Whether any of it was quoted or escaped.
  var quoted = false
  /// Whether the shell works it out: a `$`, a backquote, a glob, a `~`.
  var computed = false
  /// Whether it's `name=…`.
  var assignment = false

  init(_ text: Substring) {
    rest = text
  }

  mutating func scan() {
    while let character = rest.first, !" \t\n;&|<>()".contains(character) {
      rest.removeFirst()
      switch character {
      case "'":
        quoted = true
        word += rest.prefix { $0 != "'" }
        rest = rest.drop { $0 != "'" }.dropFirst()
      case "\"":
        quoted = true
        scanDoubleQuoted()
      case "\\":
        quoted = true
        // A backslash and a newline join two lines; any other character is taken as it is.
        if let next = rest.popFirst(), next != "\n" { word.append(next) }
      case "$", "`", "*", "?", "[", "~":
        computed = true
        word.append(character)
      case "=" where !quoted && ShellWords.isName(word):
        assignment = true
        word.append(character)
      case "+" where !quoted && rest.first == "=" && ShellWords.isName(word):
        // `name+=…` appends, an assignment too.
        assignment = true
        word.append(character)
      default:
        word.append(character)
      }
    }
  }

  /// Inside `"…"`: a `\` escapes only `$`, a backquote, `"`, `\` and a newline (which it
  /// joins to the next line), and is kept before anything else; a `$` or backquote is
  /// worked out.
  private mutating func scanDoubleQuoted() {
    while let character = rest.popFirst(), character != "\"" {
      if character == "\\", let next = rest.first {
        if "$`\"\\\n".contains(next) {
          rest.removeFirst()
          if next != "\n" { word.append(next) }
        } else {
          word.append(character)
        }
        continue
      }
      if character == "$" || character == "`" { computed = true }
      word.append(character)
    }
  }
}
