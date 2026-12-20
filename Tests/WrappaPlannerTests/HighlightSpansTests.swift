import Foundation
import Testing
import WrappaTestSupport

@testable import WrappaPlanner

/// wrappa's own colouring of a corpus of Wrapp, which the TextMate grammar is checked
/// against (`Scripts/check-grammar`), so the two agree.
///
/// @see docs/documentation-tooling.md § "Keeping it current"
@Suite struct HighlightSpansTests {
  static let expected = Repo.root.appending(path: "editors/grammar/tests/expected-spans.json")

  @Test func theExpectedSpansAreCurrent() throws {
    let cases = try Self.corpus()
    #expect(cases.count > 200)
    #expect(Set(cases.map(\.name)).count == cases.count, "two cases share a name")
    let json = Self.json(cases)
    if ProcessInfo.processInfo.environment["WRAPPA_UPDATE_SPANS"] == "1" {
      try json.write(to: Self.expected, atomically: true, encoding: .utf8)
      return
    }
    // Case by case, so a failure names what's stale.
    let current = try Self.lines(String(contentsOf: Self.expected, encoding: .utf8))
    let wanted = Self.lines(json)
    let changed = wanted.keys.filter { current[$0] != nil && current[$0] != wanted[$0] }.sorted()
    let added = wanted.keys.filter { current[$0] == nil }.sorted()
    let gone = current.keys.filter { wanted[$0] == nil }.sorted()
    #expect(
      changed.isEmpty && added.isEmpty && gone.isEmpty,
      """
      editors/grammar/tests/expected-spans.json is stale: run Scripts/regenerate grammar
      changed: \(changed)
      new: \(added)
      gone: \(gone)
      """)
  }

  /// The JSON's cases, a line each, by name.
  static func lines(_ json: String) -> [String: String] {
    var byName: [String: String] = [:]
    for line in json.split(separator: "\n") where line.hasPrefix("{") {
      let text = String(line.hasSuffix(",") ? line.dropLast() : line)
      let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
      byName[object?["name"] as? String ?? text] = text
    }
    return byName
  }

  /// A case: its name, its text, and its spans.
  struct Case {
    var name: String
    var text: String
    var spans: [HighlightSpan]
  }

  /// The docs' examples (but the frozen plans'), each by its heading, not its line, so an
  /// edit above it doesn't make the file stale; the core modules, the launcher's apps, the
  /// test core module; and a sample of the fixtures' `.wap` files, those broken on purpose
  /// (`error-*`) left out, each in or out by its path's hash, so adding a fixture never
  /// shifts the others.
  static func corpus() throws -> [Case] {
    var files: [(String, String)] = try DocExamples.all().map { ($0.key, $0.text) }
    let root = Repo.root.path(percentEncoded: false)
    func wapFiles(under folder: String) -> [String] {
      (FileManager.default.subpaths(atPath: root + "/" + folder) ?? [])
        .filter { $0.hasSuffix(".wap") }.map { folder + "/" + $0 }
    }
    let fixed = ["Modules", "Tests/LauncherGUI", "Tests/CoreModules"].flatMap(wapFiles)
    let sample = wapFiles(under: "Tests/Fixtures").filter {
      !$0.contains("/error-") && Self.stableHash($0) % 12 == 0
    }
    for path in fixed.sorted() + sample.sorted() {
      files.append((path, try String(contentsOfFile: root + "/" + path, encoding: .utf8)))
    }
    return files.map { Case(name: $0.0, text: $0.1, spans: Highlighter.highlight($0.1, as: .file)) }
  }

  /// FNV-1a: the same on every run and Mac, unlike `Hasher`.
  static func stableHash(_ text: String) -> UInt64 {
    text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
  }

  /// The cases as JSON, a case a line, so a change shows as the cases it changes.
  static func json(_ cases: [Case]) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let lines = cases.map { item -> String in
      let spans = item.spans.map { span -> [JSONScalar] in
        [.int(span.line), .int(span.column), .int(span.length), .string(span.scope.rawValue)]
      }
      let data = try? encoder.encode(CaseJSON(name: item.name, spans: spans, text: item.text))
      return String(decoding: data ?? Data(), as: UTF8.self)
    }
    return "[\n" + lines.joined(separator: ",\n") + "\n]\n"
  }

  private struct CaseJSON: Encodable {
    var name: String
    var spans: [[JSONScalar]]
    var text: String
  }

  private enum JSONScalar: Encodable {
    case int(Int)
    case string(String)

    func encode(to encoder: any Encoder) throws {
      var container = encoder.singleValueContainer()
      switch self {
      case .int(let value): try container.encode(value)
      case .string(let value): try container.encode(value)
      }
    }
  }
}
