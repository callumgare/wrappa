import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaPlanner

/// The instructions and options the parser accepts are the ones the spec documents, both
/// ways: each keyword's options are in its section, and each option its section's synopsis
/// gives is one the keyword takes. Which instructions there are is
/// `KeywordTableTests.everyInstructionIsInTheTable` and `everyInstructionHeadingIsAKeyword`.
///
/// @see docs/documentation-tooling.md § "Keeping it current"
@Suite struct SpecAgreementTests {
  /// The options a kind brings beside `--kind`, documented once, in types.md.
  static let kindCompanions: Set<String> = ["of", "one-of", "pattern", "min", "max"]

  /// Each keyword, with the section documenting it: its own, in extension-points.md or
  /// instructions.md, or its first word's (`ON SIGNAL` is in `ON`'s).
  static func documented() throws -> [(keyword: Keyword, section: DocSections.Section)] {
    let points = try DocSections(file: "extensions/extension-points.md")
    let instructions = try DocSections(folder: "wrapp/instructions")
    return try KeywordTable.all.map { keyword in
      let first = keyword.words[0]
      let section = try #require(
        points.section(named: keyword.name) ?? instructions.section(named: keyword.name)
          ?? instructions.section(named: first),
        "\(keyword.name) has no section")
      return (keyword, section)
    }
  }

  static func options(_ keyword: Keyword) -> Set<String> {
    Set(keyword.forms.flatMap(\.slots).filter { $0.role == .option && $0.isWritten }.map(\.name))
  }

  /// Whether one of wrappa's own mount types has the setting: a `MOUNT`'s options are its
  /// type's settings, so the keyword has none of its own.
  static func isMountSetting(_ name: String) -> Bool {
    let mounts: [[String: WrappaExtensionKit.JSONValue]] = [
      ["type": "bind", "source": "a", "target": "b"],
      ["type": "store", "source": "a", "target": "b"],
      [
        "type": "fetch", "url": "https://example.com/a", "target": "b",
        "sha256": .string(String(repeating: "0", count: 64)),
      ],
    ]
    return mounts.contains { mount in
      let given = mount.merging([name: "true"]) { written, _ in written }
      return (try? MountSpec.parse(.object(given))) != nil
    }
  }

  @Test func aMountsSettingIsOneOfItsTypes() {
    #expect(Self.isMountSetting("snapshot"))
    #expect(Self.isMountSetting("mirror"))
    #expect(!Self.isMountSetting("snapshots"))
  }

  /// Whether `text` writes `--<option>` as a whole option: `--key` isn't `--key-file`.
  static func mentions(_ text: String, _ option: String) -> Bool {
    var rest = text[...]
    while let found = rest.range(of: "--\(option)") {
      let next = rest[found.upperBound...].first
      if !(next.map { $0.isLetter || $0.isNumber || $0 == "-" } ?? false) { return true }
      rest = rest[found.upperBound...]
    }
    return false
  }

  @Test func mentionsAWholeOptionOnly() {
    #expect(Self.mentions("RUN --key-file=a", "key") == false)
    #expect(Self.mentions("RUN --key-file=a --key=b", "key"))
    #expect(Self.mentions("`--key`", "key"))
  }

  @Test func everyOptionTheParserTakesIsDocumented() throws {
    let types = try String(
      contentsOf: Repo.docs.appending(path: "wrapp/types.md"), encoding: .utf8)
    for (keyword, section) in try Self.documented() {
      for option in Self.options(keyword).sorted() {
        let documented =
          Self.kindCompanions.contains(option)
          ? Self.mentions(types, option) : Self.mentions(section.text, option)
        #expect(documented, "\(keyword.name)'s --\(option) isn't in § \"\(section.heading)\"")
      }
    }
  }

  @Test func everyOptionASynopsisGivesIsTheParsers() throws {
    let documented = try Self.documented()
    let bySection = Dictionary(grouping: documented) { $0.section.place }
    for entries in bySection.values {
      let section = entries[0].section
      let accepted = entries.reduce(into: Set<String>()) { $0.formUnion(Self.options($1.keyword)) }
      let firstWords = Set(entries.map { $0.keyword.words[0] })
      for option in section.synopsisOptions(onLinesStartingWith: firstWords).sorted() {
        #expect(
          accepted.contains(option)
            || (section.heading == "MOUNT" && Self.isMountSetting(option)),
          "§ \"\(section.heading)\" gives --\(option), which the parser doesn't take")
      }
    }
  }

  @Test func everyInstructionHeadingIsAKeyword() throws {
    let instructions = try DocSections(folder: "wrapp/instructions")
    let headings = instructions.sections.filter {
      $0.level == 1 && $0.heading.allSatisfy { $0.isUppercase || $0 == "-" || $0 == " " }
    }
    #expect(headings.count >= 30)
    for section in headings {
      // `REGISTER` is the start of a keyword per extension point.
      let words = section.heading.split(separator: " ").map(String.init)
      let named =
        KeywordTable.keyword(startingWith: words) != nil
        || KeywordTable.all.contains { $0.name.hasPrefix(section.heading + " ") }
      #expect(named, "§ \"\(section.heading)\" names no keyword")
    }
  }
}

/// A doc's sections, each running from its heading to the next heading as high as it.
struct DocSections {
  struct Section {
    var file: String
    /// Its heading's text, backticks removed.
    var heading: String
    var level: Int
    /// The heading and what's under it.
    var text: String
    var place: String { "\(file)#\(heading)" }

    /// The options written in its first fenced block, the synopsis, on the lines that
    /// start with one of `words` (not a `PARAM` in a block's body, say).
    func synopsisOptions(onLinesStartingWith words: Set<String>) -> Set<String> {
      guard let start = text.range(of: "```") else { return [] }
      let after = text[start.upperBound...]
      guard let end = after.range(of: "\n```") else { return [] }
      var found: Set<String> = []
      for line in after[..<end.lowerBound].split(separator: "\n").dropFirst() {
        let first = line.split(separator: " ").first.map(String.init) ?? ""
        guard words.contains(first) else { continue }
        for match in line.matches(of: /--([a-z][a-z0-9-]*)/) { found.insert(String(match.1)) }
      }
      return found
    }
  }

  var sections: [Section] = []

  init(file: String) throws {
    let text = try String(contentsOf: Repo.docs.appending(path: file), encoding: .utf8)
    let lines = text.components(separatedBy: "\n")
    var inFence = false
    var headings: [(line: Int, level: Int, title: String)] = []
    for (index, line) in lines.enumerated() {
      if line.hasPrefix("```") { inFence.toggle() }
      guard !inFence, line.hasPrefix("#") else { continue }
      let level = line.prefix { $0 == "#" }.count
      let title = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: "`", with: "")
      headings.append((index, level, title))
    }
    for (index, heading) in headings.enumerated() {
      let end = headings[(index + 1)...].first { $0.level <= heading.level }?.line ?? lines.count
      sections.append(
        Section(
          file: file, heading: heading.title, level: heading.level,
          text: lines[heading.line..<end].joined(separator: "\n")))
    }
  }

  /// Every page of a folder of docs, a page to an instruction, read as one.
  init(folder: String) throws {
    let names = try FileManager.default.contentsOfDirectory(
      atPath: Repo.docs.appending(path: folder).path(percentEncoded: false)
    ).filter { $0.hasSuffix(".md") }.sorted()
    #expect(!names.isEmpty, "docs/\(folder) has no pages")
    sections = try names.flatMap { try DocSections(file: "\(folder)/\($0)").sections }
  }

  func section(named name: String) -> Section? {
    sections.first { $0.heading == name }
  }
}
