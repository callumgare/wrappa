import Foundation
import Testing
import WrappaPlanner
import WrappaRosetta
import WrappaSyntax
import WrappaTestSupport
import WrappaWine

@testable import Wrappa

/// The Wrappfiles the docs show are read as the parser reads them, so an example can't
/// drift from the language it shows.
///
/// @see docs/documentation-tooling.md § "Keeping it current"
@Suite struct DocExampleTests {
  @Test func everyWrappfileExampleParses() throws {
    let blocks = try DocExamples.all()
    #expect(blocks.count > 100)
    for block in blocks {
      let tree = Parser.parse(block.text, file: block.place, signatures: Signatures())
      #expect(
        tree.problems.isEmpty,
        "\(block.place) doesn't parse: \(tree.problems.map(\.description).joined(separator: "; "))"
      )
    }
  }

  /// A block marked `<!-- lint-clean -->` is a whole Wrappfile, and `wrappa lint` finds
  /// nothing wrong with it.
  @Test func lintCleanExamplesLintClean() async throws {
    let blocks = try DocExamples.all().filter(\.lintClean)
    #expect(!blocks.isEmpty)
    for block in blocks {
      let folder = try temporaryFolder("doc-example")
      defer { try? FileManager.default.removeItem(at: folder) }
      let file = folder.appending(path: "Wrappfile")
      try block.text.write(to: file, atomically: true, encoding: .utf8)
      var configuration = Configuration(
        coreModules: [Rosetta.self, Wine.self],
        caches: .isolated(at: folder.appending(path: "caches")))
      configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
      let wrappa = try Wrappa(configuration: configuration)
      let report = try await wrappa.lint(BuildRequest(wrappfile: file))
      await wrappa.endHandlers()
      #expect(
        report.problems.isEmpty,
        "\(block.place) doesn't lint clean: \(report.problems.map(\.message))")
    }
  }

  /// A marker applies to the block right after it, blank lines between allowed.
  @Test func aMarkerAppliesToTheNextBlockOnly() {
    let text = """
      <!-- lint-clean -->

      ```dockerfile
      RUN true
      ```

      ```dockerfile
      RUN false
      ```

      - An item:

        ```dockerfile
        LAUNCH MacOS/tool
        ```
      """
    let blocks = DocExamples.blocks(in: text, file: "x.md")
    #expect(blocks.map(\.lintClean) == [true, false, false])
    #expect(blocks.map(\.text) == ["RUN true", "RUN false", "LAUNCH MacOS/tool"])
    #expect(blocks.map(\.line) == [4, 8, 14])
  }
}

/// The fenced `dockerfile` blocks of the docs, which are Wrappfiles or parts of one.
enum DocExamples {
  struct Block {
    /// The doc, under `docs/`.
    var file: String
    /// The block's first line in the doc.
    var line: Int
    var text: String
    /// Whether `<!-- lint-clean -->` comes before it: it must lint clean too.
    var lintClean: Bool
    var place: String { "docs/\(file):\(line)" }
  }

  /// Every block in `docs/`, but for the frozen historical plans.
  static func all() throws -> [Block] {
    let root = Repo.docs.path(percentEncoded: false)
    let files = (FileManager.default.subpaths(atPath: root) ?? [])
      .filter { $0.hasSuffix(".md") && !$0.hasPrefix("historical-plans/") }.sorted()
    return try files.flatMap { file in
      blocks(
        in: try String(contentsOfFile: root + "/" + file, encoding: .utf8), file: file)
    }
  }

  static func blocks(in text: String, file: String) -> [Block] {
    let lines = text.components(separatedBy: "\n")
    var blocks: [Block] = []
    var lintClean = false
    var index = 0
    while index < lines.count {
      let line = lines[index]
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed == "<!-- lint-clean -->" {
        lintClean = true
      } else if trimmed == "```dockerfile" {
        // A block in a list item is indented as the item is.
        let indent = line.prefix { $0 == " " }.count
        let first = index + 2
        var body: [String] = []
        index += 1
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces) != "```" {
          let spaces = lines[index].prefix { $0 == " " }.count
          body.append(String(lines[index].dropFirst(min(indent, spaces))))
          index += 1
        }
        blocks.append(
          Block(file: file, line: first, text: body.joined(separator: "\n"), lintClean: lintClean))
        lintClean = false
      } else if !trimmed.isEmpty {
        lintClean = false
      }
      index += 1
    }
    return blocks
  }
}
