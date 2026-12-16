import Foundation

/// The fenced `dockerfile` blocks of the docs, which are `.wap` files or parts of one.
public enum DocExamples {
  public struct Block: Sendable {
    /// The doc, under `docs/`.
    public var file: String
    /// The block's first line in the doc.
    public var line: Int
    public var text: String
    /// Whether `<!-- lint-clean -->` comes before it: it must lint clean too.
    public var lintClean: Bool
    public var place: String { "docs/\(file):\(line)" }
  }

  /// Every block in `docs/`, but for the frozen historical plans.
  public static func all() throws -> [Block] {
    let root = Repo.docs.path(percentEncoded: false)
    let files = (FileManager.default.subpaths(atPath: root) ?? [])
      .filter { $0.hasSuffix(".md") && !$0.hasPrefix("historical-plans/") }.sorted()
    return try files.flatMap { file in
      blocks(
        in: try String(contentsOfFile: root + "/" + file, encoding: .utf8), file: file)
    }
  }

  public static func blocks(in text: String, file: String) -> [Block] {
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
