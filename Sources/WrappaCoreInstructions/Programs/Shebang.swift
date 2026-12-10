import Foundation

/// A script's first line, `#!<interpreter> [argument]`, which names the program the kernel
/// runs it with (docs/isolation.md § "How one is resolved").
package struct Shebang: Sendable, Hashable {
  /// The interpreter's path, as written.
  package var interpreter: String
  /// What follows it on the line, trimmed; nil for nothing.
  package var argument: String?

  /// A file's shebang; nil when it has none, as a Mach-O hasn't.
  package static func read(_ url: URL) -> Shebang? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 512), head.starts(with: [0x23, 0x21]) else {
      return nil
    }
    let line = String(decoding: head.dropFirst(2).prefix { $0 != 0x0a }, as: UTF8.self)
    return parse(line)
  }

  /// A shebang from its line, after `#!`, as ``line`` writes it; nil for an empty one.
  package static func parse(_ text: String) -> Shebang? {
    let line = text.trimmingCharacters(in: .whitespaces)
    let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
    guard let first = parts.first else { return nil }
    let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
    return Shebang(
      interpreter: String(first), argument: argument?.isEmpty == true ? nil : argument)
  }

  /// The line after `#!`: its interpreter and argument.
  package var line: String { interpreter + (argument.map { " " + $0 } ?? "") }

  /// The name `env` looks up, for `#!/usr/bin/env python3` (and `env -S python3 -u`):
  /// its first word that's neither an option, an option's argument, nor an assignment.
  /// `-u`, `-P`, `-C`, `-L` and `-U` take an argument, joined (`-uNAME`) or the next word;
  /// `-S`'s string is split into words read as these are; `--` ends the options.
  package var envName: String? { envCall?.name }

  /// What `env` runs, for a `#!/usr/bin/env …` line: the name it runs (`envName`), and
  /// where it looks for it, as its options and assignments change that.
  package var envCall: EnvCall? {
    guard interpreter == "/usr/bin/env", let argument else { return nil }
    var words = argument.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    var optionsEnded = false
    var call = EnvCall(name: "")
    while !words.isEmpty {
      let word = words.removeFirst()
      if !optionsEnded && word == "--" {
        optionsEnded = true
        continue
      }
      if !optionsEnded && word == "-" {
        call.path = .unset
        continue
      }
      if !optionsEnded && word.hasPrefix("-") {
        var flags = word.dropFirst()
        while let flag = flags.popFirst() {
          if flag == "i" { call.path = .unset }
          if "uPCLU".contains(flag) {
            // Its argument: the rest of this word, or the next.
            let value = flags.isEmpty ? (words.isEmpty ? nil : words.removeFirst()) : String(flags)
            if flag == "P", let value { call.alternativePath = value }
            if flag == "u", value == "PATH" { call.path = .unset }
            break
          }
          if flag == "S" {
            // The rest of this word starts the string, whose words are read in turn.
            if !flags.isEmpty { words.insert(String(flags), at: 0) }
            break
          }
        }
        continue
      }
      if let equals = word.firstIndex(of: "=") {
        if word[..<equals] == "PATH" {
          call.path = .given(String(word[word.index(after: equals)...]))
        }
        continue
      }
      call.name = word
      return call
    }
    return nil
  }
}

/// What a `#!/usr/bin/env …` line has `env` run: a name, looked for as `execvp` does
/// (one with a `/` used as it is), on `-P`'s folders if it's given, or else on the `PATH`
/// it runs with.
package struct EnvCall: Sendable, Hashable {
  /// Where `PATH` comes from for the lookup.
  package enum SearchPath: Sendable, Hashable {
    /// The `PATH` the script was run with.
    case inherited
    /// None (`-i`, `-u PATH`): `execvp` then looks on `/usr/bin:/bin`.
    case unset
    /// A `PATH=…` assignment's.
    case given(String)
  }

  /// The program's name, or path.
  package var name: String
  /// `PATH`, as it stands when `env` runs the program.
  package var path = SearchPath.inherited
  /// `-P`'s folders, which `env` looks on in place of `PATH`'s.
  package var alternativePath: String?
}
