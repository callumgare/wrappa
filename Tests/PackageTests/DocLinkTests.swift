import Foundation
import Testing
import WrappaTestSupport

/// The docs' links to one another: each goes to a file and a heading that are there, and one
/// whose text names a page goes to that page. The site's own check follows only the
/// published pages; this reads AGENTS.md, the README and the contributors' pages too.
@Suite struct DocLinkTests {
  /// `[text](path#anchor)`, the text free of `]`.
  nonisolated(unsafe) private static let link = /\[([^\]]*)\]\(([^)\s]+)\)/

  @Test func everyLinkBetweenDocsResolves() throws {
    var problems: [String] = []
    var anchors: [String: Set<String>] = [:]
    var count = 0
    for file in try Self.files() {
      for (line, text, target) in Self.links(in: try Self.read(file)) {
        let parts = target.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard !target.contains("://"), !target.hasPrefix("mailto:"), !target.hasPrefix("/") else {
          continue
        }
        count += 1
        let folder = (file as NSString).deletingLastPathComponent
        let path = String(parts[0]).removingPercentEncoding ?? String(parts[0])
        let to = path.isEmpty ? file : ((folder + "/" + path) as NSString).standardizingRelative
        guard Self.exists(to) else {
          problems.append("\(file):\(line): \(target) isn't there")
          continue
        }
        // Only a text that is a page's name, with or without a heading.
        if let named = text.split(separator: " ").first, named.hasSuffix(".md"),
          to.hasSuffix(".md"), named.split(separator: "/").last != to.split(separator: "/").last
        {
          problems.append("\(file):\(line): the text says \(named), and the link goes to \(to)")
        }
        guard parts.count == 2, to.hasSuffix(".md") else { continue }
        if anchors[to] == nil { anchors[to] = Self.anchors(in: try Self.read(to)) }
        if anchors[to]?.contains(String(parts[1])) != true {
          problems.append("\(file):\(line): \(target): no such heading")
        }
      }
    }
    #expect(count > 0)
    #expect(problems.isEmpty, "\(problems.joined(separator: "\n"))")
  }

  @Test func headingsAreAnchoredAsGitHubDoes() {
    let anchors = Self.anchors(
      in: "# `RUN`'s sandbox\n```\n# not one\n```\n## Errors\n## Errors\n## a_b: `x-y`, & z\n")
    #expect(anchors == ["runs-sandbox", "errors", "errors-1", "a_b-x-y--z"])
  }

  /// Each link in Markdown text, with its line; none in a fenced block or inline code.
  private static func links(in text: String) -> [(Int, String, String)] {
    var found: [(Int, String, String)] = []
    var kept = ""
    var inFence = false
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      let isFence = line.drop { $0 == " " }.hasPrefix("```")
      if isFence { inFence.toggle() }
      // A link's text may go over a line, so the lines are kept, a fence's empty.
      kept += (isFence || inFence ? "" : line) + "\n"
    }
    let prose = kept.replacing(/`[^`\n]*`/) { match in
      // Code in a link's text stays; a whole link in code isn't one.
      match.output.contains("](") ? "" : String(match.output)
    }
    for match in prose.matches(of: link) {
      let line = prose[..<match.range.lowerBound].count { $0 == "\n" } + 1
      let words = match.output.1.split { $0 == " " || $0 == "\n" }.joined(separator: " ")
      found.append((line, words, String(match.output.2)))
    }
    return found
  }

  private static func anchors(in text: String) -> Set<String> {
    var anchors: Set<String> = []
    var seen: [String: Int] = [:]
    var inFence = false
    for line in text.split(separator: "\n") {
      if line.drop(while: { $0 == " " }).hasPrefix("```") {
        inFence.toggle()
        continue
      }
      guard !inFence, let heading = line.wholeMatch(of: /#{1,6} +(.*)/) else { continue }
      let slug = String(
        heading.output.1.lowercased().compactMap { character -> Character? in
          if character == " " { return "-" }
          return character.isLetter || character.isNumber || "-_".contains(character)
            ? character : nil
        })
      let times = seen[slug, default: 0]
      seen[slug] = times + 1
      anchors.insert(times == 0 ? slug : "\(slug)-\(times)")
    }
    return anchors
  }

  /// The Markdown files to read, but the historical plans, which are frozen.
  private static func files() throws -> [String] {
    let docs =
      FileManager.default.enumerator(
        atPath: Repo.docs.path(percentEncoded: false))?.compactMap { $0 as? String } ?? []
    return ["AGENTS.md", "README.md", "Tests/Fixtures/README.md"]
      + docs.filter { $0.hasSuffix(".md") && !$0.hasPrefix("historical-plans/") }.sorted()
      .map { "docs/" + $0 }
  }

  private static func read(_ file: String) throws -> String {
    try String(contentsOf: Repo.root.appending(path: file), encoding: .utf8)
  }

  private static func exists(_ file: String) -> Bool {
    FileManager.default.fileExists(
      atPath: Repo.root.appending(path: file).path(percentEncoded: false))
  }
}

extension NSString {
  /// A relative path with its `.` and `..` taken out by its text alone.
  fileprivate var standardizingRelative: String {
    var parts: [Substring] = []
    for part in (self as String).split(separator: "/") where part != "." {
      if part == "..", let last = parts.last, last != ".." {
        parts.removeLast()
      } else {
        parts.append(part)
      }
    }
    return parts.joined(separator: "/")
  }
}
