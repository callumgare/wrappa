import Foundation

/// Citations of the docs, `docs/<file>.md § "<heading>"` (or a DocC article,
/// `Sources/<Target>/<Target>.docc/<Article>.md § "<heading>"`), and whether each resolves.
///
/// See AGENTS.md § "Citing the docs".
public enum Citations {
  /// A citation found in a file.
  public struct Citation: Equatable, Sendable, CustomStringConvertible {
    /// The cited doc, from the repository's root (`docs/cli.md`).
    public var doc: String
    /// The cited heading, verbatim.
    public var heading: String
    /// Where the citation was found.
    public var location: String

    public var description: String { "\(location): \(doc) § \"\(heading)\"" }

    public init(doc: String, heading: String, location: String) {
      self.doc = doc
      self.heading = heading
      self.location = location
    }
  }

  /// A citation that couldn't be read: a `§ "` whose quote isn't closed on its line, or
  /// one naming a doc without its path from the repository's root.
  public struct Malformed: Equatable, Sendable, CustomStringConvertible {
    public var location: String
    public var text: String

    public var description: String { "\(location): \(text)" }
  }

  /// The citations in one line of text, and any malformed ones.
  public static func find(inLine line: String, location: String) -> (
    [Citation], [Malformed]
  ) {
    var carried: String?
    return find(inLine: line, location: location, carried: &carried)
  }

  /// The citations in one line of text. A heading straight after another citation, or a
  /// line that ended with a doc's path, is that doc's (`docs/a.md § "One", § "Two"`):
  /// `carried` is the doc the line before ended with, and is set to the one this line does.
  private static func find(inLine line: String, location: String, carried: inout String?) -> (
    [Citation], [Malformed]
  ) {
    var citations: [Citation] = []
    var malformed: [Malformed] = []
    var rest = Substring(line)
    // What a line is commented out with isn't between a doc and its heading.
    if carried != nil {
      rest = rest.drop { $0 == " " || $0 == "\t" }.drop { "/#*".contains($0) }
    }
    while let marker = rest.range(of: "§ \"") {
      let before = rest[..<marker.lowerBound]
      let afterQuote = rest[marker.upperBound...]
      guard let close = afterQuote.firstIndex(of: "\"") else {
        malformed.append(
          Malformed(location: location, text: "unclosed citation: " + rest[marker.lowerBound...]))
        carried = nil
        return (citations, malformed)
      }
      let heading = String(afterQuote[..<close])
      let docWord = carried.flatMap { isBetweenHeadings(before) ? $0 : nil } ?? lastWord(of: before)
      carried = nil
      // A placeholder such as `docs/<file>.md` describes the form; it cites nothing.
      if docWord.hasSuffix(".md") && !docWord.contains("<") {
        if isDoc(docWord) {
          citations.append(Citation(doc: docWord, heading: heading, location: location))
          carried = docWord
        } else {
          // A doc named without its path from the repository's root (`cli.md § "…"`)
          // can't be found, so it's reported rather than skipped.
          malformed.append(
            Malformed(location: location, text: "\(docWord) § \"\(heading)\": not a docs/ path"))
        }
      }
      rest = afterQuote[afterQuote.index(after: close)...]
    }
    if carried == nil || !isBetweenHeadings(rest) {
      let word = lastWord(of: rest)
      if word == "§", isDoc(lastWord(of: rest.prefix(upTo: rest.lastIndex(of: "§")!))) {
        malformed.append(
          Malformed(location: location, text: "a citation's heading is on its § line: \(rest)"))
      }
      carried = isDoc(word) ? word : nil
    }
    return (citations, malformed)
  }

  /// The last whitespace-free word: the path just before a `§`.
  private static func lastWord(of text: Substring) -> String {
    text.trimmingCharacters(in: .whitespaces)
      .split(whereSeparator: { $0 == " " || $0 == "`" || $0 == "(" || $0 == "[" }).last
      .map(String.init) ?? ""
  }

  /// Whether a word is a doc a citation may name.
  private static func isDoc(_ word: String) -> Bool {
    word.hasSuffix(".md") && !word.contains("<")
      && (word.hasPrefix("docs/") || word == "AGENTS.md" || isDocCArticle(word))
  }

  /// Whether text only joins two headings of one doc: spaces, a comma, "and".
  private static func isBetweenHeadings(_ text: Substring) -> Bool {
    ["", ",", "and", ", and"].contains(text.trimmingCharacters(in: .whitespaces))
  }

  /// Whether a path is an article in a target's DocC catalog
  /// (`Sources/WineHostKit/WineHostKit.docc/HostMode.md`).
  static func isDocCArticle(_ path: String) -> Bool {
    let parts = path.split(separator: "/")
    return parts.count == 4 && parts[0] == "Sources" && parts[2] == "\(parts[1]).docc"
  }

  /// The citations in a file's text.
  public static func find(inText text: String, file: String) -> ([Citation], [Malformed]) {
    var citations: [Citation] = []
    var malformed: [Malformed] = []
    var carried: String?
    for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
    {
      let (found, bad) = find(
        inLine: String(line), location: "\(file):\(index + 1)", carried: &carried)
      citations += found
      malformed += bad
    }
    return (citations, malformed)
  }

  /// The headings of a Markdown file: its `#` to `######` lines, the hashes and the
  /// spaces around them removed. Lines in fenced code blocks aren't headings.
  public static func headings(inMarkdown text: String) -> Set<String> {
    var headings: Set<String> = []
    var inFence = false
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        inFence.toggle()
        continue
      }
      if inFence { continue }
      let hashes = line.prefix(while: { $0 == "#" }).count
      guard (1...6).contains(hashes) else { continue }
      let rest = line.dropFirst(hashes)
      guard rest.first == " " else { continue }
      headings.insert(rest.trimmingCharacters(in: .whitespaces))
    }
    return headings
  }

  /// Why a citation doesn't resolve, or `nil` when it does.
  public static func problem(with citation: Citation, root: URL) -> String? {
    problems(with: [citation], root: root).first
  }

  /// Why each citation that doesn't resolve doesn't, in order. Each cited doc is read and
  /// its headings found once, however many citations name it: thousands cite a few
  /// dozen docs.
  public static func problems(with citations: [Citation], root: URL) -> [String] {
    var docs: [String: Set<String>] = [:]
    var missing: Set<String> = []
    return citations.compactMap { citation in
      if docs[citation.doc] == nil && !missing.contains(citation.doc) {
        if let text = try? String(
          contentsOf: root.appending(path: citation.doc), encoding: .utf8)
        {
          docs[citation.doc] = headings(inMarkdown: text)
        } else {
          missing.insert(citation.doc)
        }
      }
      guard let headings = docs[citation.doc] else { return "\(citation): no such doc" }
      return headings.contains(citation.heading) ? nil : "\(citation): no such heading"
    }
  }
}
