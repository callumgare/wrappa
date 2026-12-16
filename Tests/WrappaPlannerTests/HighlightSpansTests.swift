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
    let json = Self.json(cases)
    if ProcessInfo.processInfo.environment["WRAPPA_UPDATE_SPANS"] == "1" {
      try json.write(to: Self.expected, atomically: true, encoding: .utf8)
      return
    }
    let current = try? String(contentsOf: Self.expected, encoding: .utf8)
    #expect(
      current == json,
      "editors/grammar/tests/expected-spans.json is stale: run Scripts/rebuild-grammar")
  }

  /// A case: its name, its text, and its spans.
  struct Case {
    var name: String
    var text: String
    var spans: [HighlightSpan]
  }

  /// The docs' examples (but the frozen plans'), the core modules, the launcher's apps, the
  /// test core module, and a fixed sample of the fixtures' `.wap` files, those broken on
  /// purpose (`error-*`) left out.
  static func corpus() throws -> [Case] {
    var files: [(String, String)] = try DocExamples.all().map { ($0.place, $0.text) }
    let root = Repo.root.path(percentEncoded: false)
    let all = (FileManager.default.subpaths(atPath: root) ?? []).filter { $0.hasSuffix(".wap") }
    let fixed = all.filter {
      $0.hasPrefix("Modules/") || $0.hasPrefix("Tests/LauncherGUI/")
        || $0.hasPrefix("Tests/CoreModules/")
    }
    let fixtures = all.filter { $0.hasPrefix("Tests/Fixtures/") && !$0.contains("/error-") }
      .sorted()
    let sample = stride(from: 0, to: fixtures.count, by: max(1, fixtures.count / 100)).map {
      fixtures[$0]
    }
    for path in fixed.sorted() + sample {
      files.append((path, try String(contentsOfFile: root + "/" + path, encoding: .utf8)))
    }
    return files.map { Case(name: $0.0, text: $0.1, spans: Highlighter.highlight($0.1, as: .file)) }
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
