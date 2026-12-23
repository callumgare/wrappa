import Foundation
import Testing

@testable import GenCLIDocs

/// Marks this test bundle, so the built `wrappa` beside it can be found.
private final class BundleMarker {}

/// This folder, where the snapshot is kept.
private let testsFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
/// The repository's `docs/`.
private let docsFolder =
  testsFolder
  .deletingLastPathComponent()  // Tests
  .deletingLastPathComponent()  // cli
  .deletingLastPathComponent()
  .appending(path: "docs")

/// What the built `wrappa --experimental-dump-help` prints, run once for every test.
let dumpedHelp = Task { try await dumpHelp() }

private func dumpHelp() async throws -> Data {
  let binary = Bundle(for: BundleMarker.self).bundleURL
    .deletingLastPathComponent().appending(path: "wrappa")
  guard FileManager.default.isExecutableFile(atPath: binary.path(percentEncoded: false)) else {
    throw DumpHelpFailed(reason: "no built wrappa at \(binary.path(percentEncoded: false))")
  }
  // Output goes to a file rather than a pipe, so a full pipe can never block it, and the
  // wait sleeps between looks rather than holding one of the cooperative pool's threads.
  let output = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-dump-help-\(UUID().uuidString)")
  FileManager.default.createFile(atPath: output.path(percentEncoded: false), contents: nil)
  defer { try? FileManager.default.removeItem(at: output) }
  let process = Process()
  process.executableURL = binary
  process.arguments = ["--experimental-dump-help"]
  process.standardOutput = try FileHandle(forWritingTo: output)
  process.standardInput = FileHandle.nullDevice
  try process.run()
  let deadline = ContinuousClock.now + .seconds(120)
  while process.isRunning && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  if process.isRunning { kill(process.processIdentifier, SIGKILL) }
  guard !process.isRunning, process.terminationStatus == 0 else {
    throw DumpHelpFailed(reason: "it exited \(process.terminationStatus), or never ended")
  }
  return try Data(contentsOf: output)
}

/// Why `wrappa --experimental-dump-help` gave nothing: thrown, not recorded, as it runs
/// once outside any one test.
struct DumpHelpFailed: Error, CustomStringConvertible {
  var reason: String
  var description: String { "wrappa --experimental-dump-help failed: \(reason)" }
}

/// The CLI reference is generated from `--experimental-dump-help`, whose JSON is marked
/// experimental: a snapshot of its shape shows when an ArgumentParser update changes it.
///
/// @see docs/documentation-tooling.md § "CLI documentation"
@Suite struct DumpHelpShapeTests {
  /// The JSON's shape: each object's keys, merged over every object in the same place (each
  /// command, each argument), each with the shape of its values; an array's elements
  /// merged into one; a scalar by its type. Which commands and options there are, and
  /// what they say, isn't part of it.
  static func shape(_ value: Any) -> Any {
    switch value {
    case let object as [String: Any]:
      return object.mapValues(shape)
    case let array as [Any]:
      let shapes = array.map(shape)
      // Scalars by their type; objects merged into one.
      guard shapes.contains(where: { $0 is [String: Any] }) else {
        return Array(shapes.prefix(1))
      }
      return [shapes.reduce(into: [String: Any]()) { merge(&$0, $1) }]
    case let number as NSNumber:
      return CFGetTypeID(number) == CFBooleanGetTypeID() ? "boolean" : "number"
    case is String:
      return "string"
    default:
      return "null"
    }
  }

  /// Merges a shape into an accumulated one: objects key by key, arrays by their element.
  static func merge(_ into: inout [String: Any], _ shape: Any) {
    guard let object = shape as? [String: Any] else {
      into["<scalar>"] = shape
      return
    }
    for (key, value) in object {
      if let existing = into[key] as? [String: Any], let new = value as? [String: Any] {
        var merged = existing
        for (inner, innerValue) in new { merge(&merged, [inner: innerValue]) }
        into[key] = merged
      } else if let existing = into[key] as? [Any], let new = value as? [Any],
        let first = existing.first as? [String: Any]
      {
        var merged = first
        if let element = new.first { merge(&merged, element) }
        into[key] = [merged]
      } else if into[key] == nil || (into[key] as? [Any])?.isEmpty == true {
        into[key] = value
      }
    }
  }

  static func text(_ shape: Any) throws -> String {
    let data = try JSONSerialization.data(
      withJSONObject: shape, options: [.prettyPrinted, .sortedKeys])
    return String(decoding: data, as: UTF8.self) + "\n"
  }

  /// To update the snapshot after a deliberate change, run `Scripts/regenerate cli-snapshot`
  /// (this test with `WRAPPA_UPDATE_SNAPSHOTS=1`), then read the difference before committing it.
  @Test func theShapeIsTheSnapshot() async throws {
    let json = try JSONSerialization.jsonObject(with: try await dumpedHelp.value)
    let shape = try Self.text(Self.shape(json))
    let snapshot = testsFolder.appending(path: "dump-help-shape.json")
    if ProcessInfo.processInfo.environment["WRAPPA_UPDATE_SNAPSHOTS"] == "1" {
      try shape.write(to: snapshot, atomically: true, encoding: .utf8)
    }
    let kept = try String(contentsOf: snapshot, encoding: .utf8)
    #expect(
      shape == kept,
      "the dump-help JSON's shape changed (if deliberately, run Scripts/regenerate cli-snapshot):\n\(shape)"
    )
  }

  @Test func shapesMergeAcrossElements() throws {
    let shape = Self.shape(["a": [["x": 1], ["y": "s", "x": 2]], "b": true])
    #expect(
      try Self.text(shape) == Self.text(["a": [["x": "number", "y": "string"]], "b": "boolean"]))
  }
}

/// gen-cli-docs writes a page per command, so a new flag can't go undocumented.
///
/// @see docs/documentation-tooling.md § "Decision"
@Suite struct PagesTests {
  @Test func everyCommandGetsAPage() async throws {
    let help = try JSONDecoder().decode(DumpHelp.self, from: try await dumpedHelp.value)
    let pages = Pages(help: help, guide: "/cli/").pages()
    let names = pages.map(\.name)
    #expect(Set(names).count == names.count)
    for name in [
      "wrappa.md", "wrappa-lint.md", "wrappa-plan.md", "wrappa-build.md", "wrappa-fmt.md",
      "wrappa-store.md", "wrappa-store-list.md", "wrappa-store-remove.md", "wrappa-clean.md",
      "wrappa-clean-layers.md", "wrappa-hash.md", "wrappa-module.md",
    ] {
      #expect(names.contains(name), "no page \(name)")
    }
    #expect(!names.contains("wrappa-help.md"))
    let build = try #require(pages.first { $0.name == "wrappa-build.md" }).text
    #expect(build.hasPrefix("---\ntitle: \"wrappa build\"\n"))
    for option in ["--out", "--target", "--input", "--force", "--reporter", "--verbose", "--cache"]
    {
      #expect(build.contains("`\(option)"), "wrappa build's page lacks \(option)")
    }
    #expect(!build.contains("--help"))
  }

  @Test func textIsEscapedForMarkdown() throws {
    let json = """
      {"serializationVersion": 0, "command": {"commandName": "wrappa", "subcommands": [
        {"commandName": "lint", "superCommands": ["wrappa"], "abstract": "Checks <it>.",
         "arguments": [
          {"kind": "positional", "valueName": "file", "isOptional": false,
           "isRepeating": false, "abstract": "A file, or * for any."},
          {"kind": "option", "names": [{"kind": "long", "name": "format"}],
           "preferredName": {"kind": "long", "name": "format"}, "valueName": "format",
           "isOptional": true, "isRepeating": true, "allValues": ["plain", "json"],
           "defaultValue": "plain"}]}]}}
      """
    let help = try JSONDecoder().decode(DumpHelp.self, from: Data(json.utf8))
    let pages = Pages(help: help, guide: nil).pages()
    #expect(pages.map(\.name) == ["wrappa.md", "wrappa-lint.md"])
    let lint = pages[1].text
    #expect(lint.contains("description: \"Checks <it>.\""))
    #expect(lint.contains("\nChecks &lt;it&gt;.\n"))
    #expect(lint.contains("wrappa lint <file> [--format <format> …]"))
    #expect(lint.contains("- `<file>`: A file, or \\* for any."))
    #expect(
      lint.contains("- `--format <format>` One of `plain`, `json`. Default: `plain`."))
    #expect(pages[0].text.contains("- [`wrappa lint`](../wrappa-lint/): Checks &lt;it&gt;."))
  }
}

/// docs/cli/, written by hand, and the commands and options the CLI has agree, both
/// ways: each command and option is in its section, and each option a section's synopsis
/// gives is the command's.
///
/// @see docs/documentation-tooling.md § "Keeping it current"
@Suite struct CLIDocAgreementTests {
  struct Section {
    var heading: String
    var text: String
  }

  /// The pages of docs/cli/, each a command's: its title the command, the rest its text.
  static func sections() throws -> [Section] {
    let folder = docsFolder.appending(path: "cli")
    return try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".md") }.sorted()
      .map { name in
        let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
        let title = text.prefix { $0 != "\n" }
        try #require(title.hasPrefix("# wrappa "), "docs/cli/\(name)'s title names no command")
        return Section(heading: String(title.dropFirst(2)), text: String(text[title.endIndex...]))
      }
  }

  /// The section of the longest heading that starts a command's words.
  static func section(for command: DumpHelp.Command, in sections: [Section]) -> Section? {
    let words = command.path
    return sections.filter { section in
      let heading = section.heading.split(separator: " ").map(String.init)
      return heading.count <= words.count && Array(words.prefix(heading.count)) == heading
    }.max { $0.heading.count < $1.heading.count }
  }

  static func longOptions(_ command: DumpHelp.Command) -> [String] {
    // ArgumentParser's `--version`, which it gives every command, is documented once, in
    // § "The version".
    (command.arguments ?? []).filter {
      $0.kind != .positional && !$0.isHelp && !$0.isVersion && $0.shown
    }
    .compactMap { $0.names?.first { $0.kind == .long }?.name }
  }

  @Test func everyCommandAndOptionIsDocumented() async throws {
    let help = try JSONDecoder().decode(DumpHelp.self, from: try await dumpedHelp.value)
    let sections = try Self.sections()
    // A group with no options of its own (`wrappa clean`) is documented by its commands',
    // and a hidden command (`wrappa replay`) isn't in the reference.
    for command in help.commands.dropFirst()
    where command.shown
      && (command.subcommands?.isEmpty ?? true || !Self.longOptions(command).isEmpty)
    {
      let name = command.path.joined(separator: " ")
      guard let section = Self.section(for: command, in: sections) else {
        Issue.record("\(name) has no page in docs/cli/")
        continue
      }
      for option in Self.longOptions(command) {
        #expect(
          section.text.contains("--\(option)"),
          "\(name)'s --\(option) isn't on the page of \(section.heading)")
      }
    }
  }

  @Test func everyDocumentedCommandAndOptionIsTheCLIs() async throws {
    let help = try JSONDecoder().decode(DumpHelp.self, from: try await dumpedHelp.value)
    let commands = Dictionary(
      help.commands.map { ($0.path.joined(separator: " "), $0) },
      uniquingKeysWith: { one, _ in one })
    for section in try Self.sections() {
      #expect(commands[section.heading] != nil, "§ \"\(section.heading)\" names no command")
      // The synopsis: the section's first fenced block, a line for each way to run it.
      let blocks = section.text.components(separatedBy: "```")
      guard blocks.count > 1 else { continue }
      for line in blocks[1].split(separator: "\n") where line.hasPrefix("wrappa ") {
        let words = line.split(separator: " ").map(String.init)
        // The command a line runs: the longest run of its first words that names one.
        guard
          let path = (1...words.count).reversed().map({ words.prefix($0).joined(separator: " ") })
            .first(where: { commands[$0] != nil }), let command = commands[path]
        else { continue }
        // A command that passes what follows it on is parsed by what it runs (a module's
        // tool, for `wrappa module`): its options aren't ArgumentParser's.
        if command.arguments?.contains(where: { $0.kind == .positional && $0.isRepeating })
          == true && Self.longOptions(command).isEmpty
        {
          continue
        }
        let accepted = Set(Self.longOptions(command))
        for match in line.matches(of: /--([a-z][a-z0-9-]*)/) {
          let option = String(match.1)
          #expect(
            accepted.contains(option),
            "§ \"\(section.heading)\" gives \(path) --\(option), which the CLI doesn't take")
        }
      }
    }
  }
}
