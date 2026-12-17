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
    /// The file it quotes whole, from the repository's root, when
    /// `<!-- example: <path> -->` comes before it: it must equal that file.
    public var example: String?
    /// The check id it must fail with, when `<!-- expect: <check-id> -->` comes before it:
    /// it's a whole `.wap` file that `wrappa lint` reports that problem or warning in.
    public var expect: String?
    public var place: String { "docs/\(file):\(line)" }
    /// The slug of the heading it's under (`#the-plan-as-json`), empty before any.
    public var heading = ""
    /// Its place among the blocks under that heading, from 1.
    public var index = 1
    /// A name for it that an edit elsewhere in the doc doesn't change, unlike its line:
    /// `docs/<file>#<heading>`, then `-2`, `-3` for a later block under the same heading.
    public var key: String { "docs/\(file)#\(heading)" + (index > 1 ? "-\(index)" : "") }
  }

  /// A heading's slug, as GitHub and the website make it: lower case, spaces as `-`, and
  /// only letters, digits, `-` and `_` kept.
  public static func slug(_ heading: String) -> String {
    String(
      heading.lowercased().map { $0 == " " ? "-" : $0 }
        .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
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
    var example: String?
    var expect: String?
    var heading = ""
    var underHeading = 0
    var otherFence = false
    var index = 0
    while index < lines.count {
      let line = lines[index]
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      // Another language's block: a `#` line in it isn't a heading.
      if otherFence {
        if trimmed == "```" { otherFence = false }
        index += 1
        continue
      }
      if trimmed.hasPrefix("```"), trimmed != "```dockerfile" {
        otherFence = true
      } else if line.hasPrefix("#"), let space = line.firstIndex(of: " "),
        line[..<space].allSatisfy({ $0 == "#" })
      {
        heading = slug(String(line[line.index(after: space)...]))
        underHeading = 0
      }
      if otherFence {
        // A marker is for the block right after it, never one past another block.
        lintClean = false
        example = nil
        expect = nil
        index += 1
        continue
      }
      if trimmed == "<!-- lint-clean -->" {
        lintClean = true
      } else if trimmed.hasPrefix("<!-- example: "), trimmed.hasSuffix(" -->") {
        example = String(trimmed.dropFirst("<!-- example: ".count).dropLast(" -->".count))
      } else if trimmed.hasPrefix("<!-- expect: "), trimmed.hasSuffix(" -->") {
        expect = String(trimmed.dropFirst("<!-- expect: ".count).dropLast(" -->".count))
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
        underHeading += 1
        blocks.append(
          Block(
            file: file, line: first, text: body.joined(separator: "\n"), lintClean: lintClean,
            example: example, expect: expect, heading: heading, index: underHeading))
        lintClean = false
        example = nil
        expect = nil
      } else if !trimmed.isEmpty {
        lintClean = false
        example = nil
        expect = nil
      }
      index += 1
    }
    return blocks
  }

  /// An app in the examples gallery, `examples/<name>/`: its `.wap` file, and the
  /// `wrappa build` command its README gives.
  public struct GalleryApp: Sendable {
    public var name: String
    public var folder: URL
    public var file: URL { folder.appending(path: "app.wap") }
    /// The README's `wrappa build` command, as written.
    public var buildCommand: String
    /// The `--target` that command gives, if any.
    public var target: String?
    /// The `--allow-path`s it gives, as paths in the app's folder.
    public var allowedPaths: [URL]
  }

  public struct GalleryError: Error, CustomStringConvertible {
    public var description: String
  }

  /// Every app in `examples/` (each folder in it), with its README's `wrappa build`
  /// command read. A README without one is an error.
  public static func gallery() throws -> [GalleryApp] {
    let examples = Repo.root.appending(path: "examples", directoryHint: .isDirectory)
    let entries = try FileManager.default.contentsOfDirectory(
      at: examples, includingPropertiesForKeys: [.isDirectoryKey])
    let folders = try entries.filter {
      try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        && !$0.lastPathComponent.hasPrefix(".")
    }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    return try folders.map { folder in
      let name = folder.lastPathComponent
      let readme = try String(contentsOf: folder.appending(path: "README.md"), encoding: .utf8)
      guard
        let command = readme.components(separatedBy: "\n").first(where: {
          $0.hasPrefix("wrappa build ")
        })
      else {
        throw GalleryError(
          description: "examples/\(name)/README.md gives no `wrappa build` command")
      }
      let words = shellWords(command)
      var target: String?
      var allowed: [URL] = []
      var index = 0
      while index < words.count {
        let word = words[index]
        func value(of option: String) -> String? {
          if word.hasPrefix(option + "=") { return String(word.dropFirst(option.count + 1)) }
          if word == option, index + 1 < words.count {
            index += 1
            return words[index]
          }
          return nil
        }
        if let given = value(of: "--target") {
          target = given
        } else if let given = value(of: "--allow-path") {
          allowed.append(folder.appending(path: given))
        }
        index += 1
      }
      return GalleryApp(
        name: name, folder: folder, buildCommand: command, target: target, allowedPaths: allowed)
    }
  }

  /// A command's words, split on spaces, double quotes making one word of what's between them.
  public static func shellWords(_ command: String) -> [String] {
    var words: [String] = []
    var word = ""
    var inQuotes = false
    var started = false
    for character in command {
      if character == "\"" {
        inQuotes.toggle()
        started = true
      } else if character == " " && !inQuotes {
        if started { words.append(word) }
        word = ""
        started = false
      } else {
        word.append(character)
        started = true
      }
    }
    if started { words.append(word) }
    return words
  }
}
