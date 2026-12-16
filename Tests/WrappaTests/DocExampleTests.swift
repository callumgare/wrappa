import Foundation
import Testing
import WrappaPlanner
import WrappaRosetta
import WrappaSyntax
import WrappaTestSupport
import WrappaWine

@testable import Wrappa

/// The `.wap` files the docs show are read as the parser reads them, so an example can't
/// drift from the language it shows.
///
/// @see docs/documentation-tooling.md § "Keeping it current"
@Suite struct DocExampleTests {
  @Test func everyWapFileExampleParses() throws {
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

  /// A block marked `<!-- lint-clean -->` is a whole `.wap` file, and `wrappa lint` finds
  /// nothing wrong with it.
  @Test func lintCleanExamplesLintClean() async throws {
    let blocks = try DocExamples.all().filter(\.lintClean)
    #expect(!blocks.isEmpty)
    for block in blocks {
      let folder = try temporaryFolder("doc-example")
      defer { try? FileManager.default.removeItem(at: folder) }
      let file = folder.appending(path: "app.wap")
      try block.text.write(to: file, atomically: true, encoding: .utf8)
      var configuration = Configuration(
        coreModules: [Rosetta.self, Wine.self],
        caches: .isolated(at: folder.appending(path: "caches")))
      configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
      let wrappa = try Wrappa(configuration: configuration)
      let report = try await wrappa.lint(BuildRequest(file: file))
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
