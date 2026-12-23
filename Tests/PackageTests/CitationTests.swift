import Foundation
import Testing
import WrappaTestSupport

/// Every citation of the docs in the code and the fixtures names a real doc and
/// heading, so a renamed heading breaks what cites it rather than leaving it dangling.
///
/// @see AGENTS.md § "Citing the docs"
@Suite struct CitationTests {
  /// Files whose citations are examples, not citations.
  static let examples: Set<String> = [
    "Tests/WrappaTestSupport/Citations.swift",
    "Tests/WrappaTestSupportTests/CitationsTests.swift",
  ]

  @Test func everyCitationResolves() throws {
    var problems: [String] = []
    var citations: [Citations.Citation] = []
    for (relative, text) in try citingFiles() where !Self.examples.contains(relative) {
      let (found, malformed) = Citations.find(inText: text, file: relative)
      problems += malformed.map(\.description)
      citations += found
    }
    problems += Citations.problems(with: citations, root: Repo.root)
    // An idea isn't a reason, and a historical plan is frozen: code cites what's so.
    problems += citations.filter {
      $0.doc == "docs/ideas.md" || $0.doc.hasPrefix("docs/historical-plans/")
    }.map { "\($0.location): cites \($0.doc), which says what isn't decided or what was" }
    #expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
    #expect(!citations.isEmpty)
  }

  /// The Swift files of both packages, the DocC catalogs' articles, the core modules'
  /// sources, the scripts (a script in `Scripts/` has no extension), the website's
  /// configuration and scripts, and every fixture's `case.json`, read as JSON so an
  /// escaped quote is a quote.
  private func citingFiles() throws -> [(String, String)] {
    let manager = FileManager.default
    var files: [(String, String)] = []
    let rootPath = Repo.root.path(percentEncoded: false)
    for top in [
      "Package.swift", "Sources", "Tests", "cli/Package.swift", "cli/Sources", "cli/Tests",
      "cli/Tools", "editors/grammar", "editors/vscode/src", "Modules", "Scripts",
      "website/scripts", "website/astro.config.mjs",
    ] {
      let url = Repo.root.appending(path: top)
      guard manager.fileExists(atPath: url.path(percentEncoded: false)) else { continue }
      let urls =
        url.pathExtension == "swift"
        ? [url]
        : (manager.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
          ?? [])
      for file in urls {
        let relative = String(file.path(percentEncoded: false).dropFirst(rootPath.count))
        let inCatalog = file.deletingLastPathComponent().pathExtension == "docc"
        let isScript = relative.hasPrefix("Scripts/") && file.pathExtension.isEmpty
        if ["swift", "yaml", "wap", "mjs", "ts", "c", "h"].contains(file.pathExtension)
          || (inCatalog && file.pathExtension == "md") || isScript
        {
          files.append((relative, try String(contentsOf: file, encoding: .utf8)))
        } else if file.lastPathComponent == "case.json" {
          let info = try JSONDecoder().decode(FixtureCase.Info.self, from: Data(contentsOf: file))
          files.append((relative, info.cites.joined(separator: "\n")))
        }
      }
    }
    return files
  }
}
