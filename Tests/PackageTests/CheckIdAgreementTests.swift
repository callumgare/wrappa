import Foundation
import Testing
import WrappaTestSupport

/// Every check id a page's "Errors" table names has its own section in check-ids.md, so
/// a reader following an id from an instruction finds what it means and how to fix it.
///
/// @see docs/writing-docs.md § "A Reference section's shape" - only ids with a section.
@Suite struct CheckIdAgreementTests {
  @Test func everyErrorsTableIdHasASection() throws {
    let sections = try Self.checkIdSections()
    #expect(!sections.isEmpty)
    var missing: [String] = []
    var tables = 0
    for (relative, text) in try Self.docs() {
      for (line, id) in Self.errorsTableIds(in: text, tables: &tables) where !sections.contains(id)
      {
        missing.append("\(relative):\(line): `\(id)` has no section in docs/check-ids.md")
      }
    }
    #expect(tables > 0)
    #expect(missing.isEmpty, "\(missing.joined(separator: "\n"))")
  }

  /// check-ids.md's "Raised by" lines and the pages' Errors tables name each other, so a
  /// reader finds the instruction from the id and the id from the instruction.
  /// docs/writing-docs.md § "A Reference section's shape"
  @Test func raisedByLinesAgreeWithTheErrorsTables() throws {
    var listed: [String: Set<String>] = [:]
    var tables = 0
    for (relative, text) in try Self.docs() {
      for (_, id) in Self.errorsTableIds(in: text, tables: &tables) {
        listed[id, default: []].insert(String(relative.dropFirst("docs/".count)))
      }
    }
    let raised = try Self.raisedBy()
    #expect(!raised.isEmpty)
    var wrong: [String] = []
    for id in Set(listed.keys).union(raised.keys).sorted() {
      let pages = listed[id] ?? []
      let linked = raised[id] ?? []
      for page in pages.subtracting(linked).sorted() {
        wrong.append("`\(id)`: docs/\(page) lists it, and its \"Raised by\" line doesn't link it")
      }
      for page in linked.subtracting(pages).sorted() {
        wrong.append("`\(id)`: \"Raised by\" links docs/\(page), whose Errors tables don't list it")
      }
    }
    #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
  }

  /// Each id's "Raised by" pages, without their anchors.
  static func raisedBy() throws -> [String: Set<String>] {
    let text = try String(
      contentsOf: Repo.root.appending(path: "docs/check-ids.md"), encoding: .utf8)
    var pages: [String: Set<String>] = [:]
    var id = ""
    for line in text.split(separator: "\n") {
      if line.hasPrefix("### `") {
        id = String(line.dropFirst(5).prefix { $0 != "`" })
      } else if line.hasPrefix("Raised by: ") {
        for part in line.components(separatedBy: "](").dropFirst() {
          pages[id, default: []].insert(String(part.prefix { $0 != ")" && $0 != "#" }))
        }
      }
    }
    return pages
  }

  /// The ids check-ids.md gives a section of their own: a heading that is one id in
  /// backticks, at any level.
  static func checkIdSections() throws -> Set<String> {
    let text = try String(
      contentsOf: Repo.root.appending(path: "docs/check-ids.md"), encoding: .utf8)
    var ids: Set<String> = []
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      guard line.hasPrefix("#") else { continue }
      let heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
      if heading.count > 2, heading.hasPrefix("`"), heading.hasSuffix("`"),
        !heading.dropFirst().dropLast().contains("`")
      {
        ids.insert(String(heading.dropFirst().dropLast()))
      }
    }
    return ids
  }

  /// Every doc under docs/ except the frozen historical plans, with its path.
  static func docs() throws -> [(String, String)] {
    let folder = Repo.root.appending(path: "docs")
    let rootPath = Repo.root.path(percentEncoded: false)
    var files: [(String, String)] = []
    let urls =
      FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
      .compactMap { $0 as? URL } ?? []
    for url in urls where url.pathExtension == "md" {
      let relative = String(url.path(percentEncoded: false).dropFirst(rootPath.count))
      if relative.hasPrefix("docs/historical-plans/") || relative == "docs/check-ids.md" {
        continue
      }
      files.append((relative, try String(contentsOf: url, encoding: .utf8)))
    }
    return files.sorted { $0.0 < $1.0 }
  }

  /// The ids in the first column of each table headed `| Check id | …`, with their line
  /// numbers. An id is the cell's first backticked word, bare or as a link's text
  /// (`` [`no-app-id`](../../check-ids.md#no-app-id) ``).
  static func errorsTableIds(in text: String, tables: inout Int) -> [(Int, String)] {
    var found: [(Int, String)] = []
    var inTable = false
    for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix("|") else {
        inTable = false
        continue
      }
      let cells = trimmed.split(separator: "|", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
      guard cells.count > 1 else { continue }
      let first = cells[1]
      if first == "Check id" {
        inTable = true
        tables += 1
        continue
      }
      let cell = first.hasPrefix("[`") ? first.dropFirst() : Substring(first)
      guard inTable, cell.first == "`" else { continue }
      let id = cell.dropFirst().prefix { $0 != "`" }
      if !id.isEmpty { found.append((index + 1, String(id))) }
    }
    return found
  }
}
