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
      .trimmingCharacters(in: .whitespaces)
    let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
    guard let first = parts.first else { return nil }
    let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
    return Shebang(
      interpreter: String(first), argument: argument?.isEmpty == true ? nil : argument)
  }

  /// The name `env` looks up, for `#!/usr/bin/env python3` (and `env -S python3 -u`):
  /// its first word that's neither an option nor an assignment.
  package var envName: String? {
    guard interpreter == "/usr/bin/env", let argument else { return nil }
    for word in argument.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
      if word.hasPrefix("-") || word.contains("=") { continue }
      return String(word)
    }
    return nil
  }
}
