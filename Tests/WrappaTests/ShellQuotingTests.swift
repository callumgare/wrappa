import Foundation
import Testing
import WrappaExtensionKit
import WrappaSyntax
import WrappaTestSupport

/// A `${…}`'s value never runs as shell code, wherever the parser lets one stand: random
/// commands, those it accepts run by the real `/bin/sh` with values that would leave a file
/// behind if any of one were read as shell code. That's a redirection, which nothing a
/// command prints can be.
///
/// docs/wrapp/syntax.md § "A raw command" - a value reaches the shell as exactly its value
@Suite struct ShellQuotingTests {
  static let values = [
    "$(>pwned)", "`>pwned`", "';>pwned;'", "\";>pwned;\"",
    "\n>pwned\n", "E\n>pwned\n", "'\u{301};>pwned;'\u{301}",
    "\"\u{301};>pwned;\"\u{301}", "\\';>pwned;'", "}\";>pwned;\"",
    "a[$(>pwned)]", "(>pwned)", "))\n>pwned\n((",
  ]

  /// Those a script can't run itself, by working out a number from what it was given.
  static let quotedValues = values.filter { !$0.hasPrefix("a[") }

  /// Each found by hand once: the parser's idea of the quotes has to be the shell's.
  @Test(arguments: [
    "x=`cat <<E\nit's\nE\n`\necho ${v}\n# don't\necho b",
    "x=`echo a # it's\n`\necho ${v}\n# don't\necho b",
    "cat <<E\npath=C:\\Games\\\nE\necho ${v}\nE\necho b",
    "echo a;\\\n# it's\necho ${v}\n# don't\necho b",
    "y=$${x%% #*}'\n'\necho ${v}\n# it's\necho b",
    "((i=1))\n( ( cat <<E\nit's\nE\n) )\necho ${v}\n# don't",
    "echo \"$$(echo \"${v}\")\"", "echo \"$$${v}\"", "echo $$${v}", "echo $((1 + ${v}))",
    "echo $(( \"${v}\" ))", "echo \"$${x:-'${v}'}\"", "echo $${PATH:${v}}",
    "echo '${v}' \"${v}\" ${v}", "echo \"$(echo ${v} '${v}' \"${v}\")\"",
  ])
  func aValueNeverRunsHere(command: String) async throws {
    try await expectNothingRuns(Self.values.map { (command, $0) })
  }

  @Test func aValueNeverRunsInARandomCommand() async throws {
    let given = ProcessInfo.processInfo.environment["WRAPPA_TEST_RANDOM_COMMANDS"]
    let count = given.flatMap(Int.init) ?? 300
    let seed = given == nil ? 1 : UInt64.random(in: 1...(.max))
    var random = Seeded(state: seed)
    var cases: [(String, String)] = []
    while cases.count < count {
      let command = RandomCommand.make(&random)
      if command.contains("${v}"), Self.shellText(command, "x") != nil {
        cases.append((command, Self.quotedValues.randomElement(using: &random) ?? ""))
      }
    }
    try await expectNothingRuns(cases)
  }

  /// Runs each command accepted in a folder of its own, all by one shell.
  private func expectNothingRuns(_ cases: [(command: String, value: String)]) async throws {
    let folder = testTemporaryDirectory.appending(
      path: "quoting-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let texts = cases.map { Self.shellText($0.command, $0.value) }
    for (index, text) in texts.enumerated() {
      let own = folder.appending(path: "\(index)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
      try Data((text ?? "").utf8).write(to: own.appending(path: "command"))
    }
    let each = """
      ls | xargs -P 4 -n 50 /bin/sh -c 'for folder; do
        (cd "$folder" && /bin/sh -c "$(cat command)" </dev/null >/dev/null 2>&1)
      done' sh
      """
    _ = try await runProgram("/bin/sh", ["-c", each], currentDirectory: folder)
    for (index, text) in texts.enumerated() {
      let ran = FileManager.default.fileExists(
        atPath: folder.appending(path: "\(index)/pwned").path(percentEncoded: false))
      let (command, value) = cases[index]
      #expect(!ran, "\(value.debugDescription) ran in:\n\(command)\nas:\n\(text ?? "")")
    }
  }

  /// A block's command with its values quoted, or nil when the parser or the kit refuses it.
  static func shellText(_ command: String, _ value: String) -> String? {
    let tree = Parser.parse("RUN\n\(command)\nEND\n", file: "app.wap", signatures: Signatures())
    guard tree.problems.isEmpty, tree.nodes.count == 1, let raw = tree.nodes[0].raw else {
      return nil
    }
    let parts = raw.parts.map { part -> WrappaExtensionKit.RawCommand.Part in
      switch part {
      case .text(let text): return .text(text)
      case .value(_, let quoting):
        return .value(.string(value), quoting: .init(rawValue: quoting.rawValue)!)
      }
    }
    return try? WrappaExtensionKit.RawCommand(parts: parts, isBlock: true).shellText()
  }

  struct Signatures: SignatureLookup {
    func shape(of words: [String], in context: [String]) -> LineShape? {
      words.first == "RUN" ? LineShape(opensBody: true, bodyIsRaw: true) : nil
    }
    func isClosingLine(_ words: [String]) -> Bool { false }
    func closingLine(_ words: [String]) -> [String]? { nil }
  }
}

/// The same numbers each run for the same start.
private struct Seeded: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var mixed = state
    mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
    mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
    return mixed ^ (mixed >> 31)
  }
}

/// Shell commands of quotes, substitutions, comments and heredocs inside one another, with a
/// stray piece here and there.
private enum RandomCommand {
  static let strays = [
    "'", "\"", "`", "\\", "#", " #", "(", ")", "((", "))", "{", "}", "$", "$$", "\\\n", "\n",
    " \\\n", "<<E", "E", "it's", "$$(", "$${x", "<<", "${v}",
  ]

  static func make(_ random: inout Seeded) -> String {
    var lines = (0..<Int.random(in: 1...4, using: &random)).map { _ in line(&random, 3) }
    if Bool.random(using: &random) {
      let index = Int.random(in: 0..<lines.count, using: &random)
      var text = Array(lines[index])
      text.insert(
        contentsOf: strays.randomElement(using: &random) ?? "",
        at: Int.random(in: 0...text.count, using: &random))
      lines[index] = String(text)
    }
    return lines.joined(separator: "\n") + "\necho ${v} '${v}' \"${v}\"\n# it's a \" `"
  }

  static func line(_ random: inout Seeded, _ depth: Int) -> String {
    switch Int.random(in: 0..<9, using: &random) {
    case 0: "cat <<E\n\(text(&random))\nE"
    case 1: "cat <<'E'\n\(text(&random))\nE"
    case 2: "cat <<-E | cat\n\t\(text(&random))\n\tE"
    case 3: "x=\(word(&random, depth)) # \(text(&random))"
    case 4: "((i = \(word(&random, depth))))"
    case 5: "( echo \(word(&random, depth)) ); echo a;\\\n\(word(&random, depth))"
    default: "echo \(word(&random, depth)) \(word(&random, depth))"
    }
  }

  static func text(_ random: inout Seeded) -> String {
    ["it's", "a \" b", "c\\", "`", "# d", "$x e", "f"].randomElement(using: &random) ?? ""
  }

  static func word(_ random: inout Seeded, _ depth: Int) -> String {
    guard depth > 0 else { return ["a", "${v}", "$x", "\\'"].randomElement(using: &random) ?? "" }
    let inner = word(&random, depth - 1)
    return switch Int.random(in: 0..<13, using: &random) {
    case 0: "'\(inner)'"
    case 1: "\"\(inner)\""
    case 2: "`echo \(inner)`"
    case 3: "$(\(line(&random, depth - 1)))"
    case 4: "\"$$(echo \(inner))\""
    case 5: "$((1 + \(inner)))"
    case 6: "$${x:-\(inner)}"
    case 7: "\"$${x%% #\(inner)}\""
    case 8: "$'\(inner)'"
    case 9: "$$\(inner)"
    case 10: "$(\(line(&random, depth - 1))\n)"
    case 11: "\(inner)#\(inner)"
    default: "${v}"
    }
  }
}
