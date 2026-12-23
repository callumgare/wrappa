import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// Each golden event stream drawn as `wrappa build`'s table, compared with its golden text
/// (`GoldenText/<scenario>.<variant>.txt`): as `plain` writes it, and as `pretty`'s finished
/// rows end up, coloured (its escapes shown as `\e`), at each detail level; narrow and ASCII
/// for a few. `WRAPPA_RECORD_GOLDEN=1` writes them afresh, to be read against the spec before
/// they're kept.
/// @see docs/cli/build.md § "Progress"
@Suite struct BuildTableGoldenTests {
  static let goldenText = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appending(path: "GoldenText", directoryHint: .isDirectory)

  static let home = "/Users/you"
  static let directory = "/Users/you/beneath-a-steel-sky"

  /// A variant of the table: its reporter, detail level and how it's drawn.
  struct Variant: CustomStringConvertible, Sendable {
    var scenario: String
    var name: String
    var reporter: BuildTable.Reporter
    var detail: BuildTable.Detail
    var drawing: TableDrawing
    var description: String { "\(scenario).\(name)" }
  }

  static var variants: [Variant] {
    get throws {
      let scenarios = try GoldenEventsTests.streams.map {
        String($0.dropLast(".events.jsonl".count))
      }
      var variants: [Variant] = []
      for scenario in scenarios {
        for detail in [BuildTable.Detail.compact, .full, .debug] {
          let level = "\(detail)"
          variants.append(
            Variant(
              scenario: scenario, name: "\(level).plain", reporter: .plain, detail: detail,
              drawing: TableDrawing()))
          variants.append(
            Variant(
              scenario: scenario, name: "\(level).pretty", reporter: .pretty, detail: detail,
              drawing: TableDrawing(width: 140, colour: true)))
        }
      }
      for scenario in ["icon-changed", "version-changed", "step-fails", "triggers"] {
        variants.append(
          Variant(
            scenario: scenario, name: "full.narrow", reporter: .pretty, detail: .full,
            drawing: TableDrawing(width: 60)))
        variants.append(
          Variant(
            scenario: scenario, name: "compact.narrow", reporter: .pretty, detail: .compact,
            drawing: TableDrawing(width: 60)))
      }
      for scenario in ["step-fails", "triggers", "wait"] {
        variants.append(
          Variant(
            scenario: scenario, name: "compact.ascii", reporter: .pretty, detail: .compact,
            drawing: TableDrawing(width: 80, ascii: true)))
        variants.append(
          Variant(
            scenario: scenario, name: "full.ascii", reporter: .plain, detail: .full,
            drawing: TableDrawing(ascii: true)))
      }
      return variants
    }
  }

  /// The table a stream draws: every row as written, in order, as `plain` writes it, or as
  /// `pretty`'s table holds it at the end.
  static func drawn(_ variant: Variant) throws -> String {
    drawn(
      try GoldenEventsTests.events("\(variant.scenario).events.jsonl"), variant.reporter,
      variant.detail, variant.drawing)
  }

  /// The table `events` draw, as `drawn(_:)` gives it.
  static func drawn(
    _ events: [JSONValue], _ reporter: BuildTable.Reporter, _ detail: BuildTable.Detail,
    _ drawing: TableDrawing
  ) -> String {
    var table = BuildTable(
      options: .init(reporter: reporter, detail: detail, home: home, directory: directory))
    var lines: [String] = []
    for event in events {
      table.apply(event)
      lines += table.takeFinishedRows().map { $0.drawn(drawing) }
    }
    lines += table.problemLines
    return lines.joined(separator: "\n").replacingOccurrences(of: "\u{1B}", with: "\\e") + "\n"
  }

  /// docs/cli/build.md § "Failures in the table" - a failure is said where it happened, and nothing is printed after the footer
  @Test(arguments: try GoldenEventsTests.streams)
  func everyFailureIsSaid(_ stream: String) throws {
    FailuresShownCheck.expectSaid(try GoldenEventsTests.events(stream), stream)
  }

  @Test(arguments: try variants)
  func theTableIsItsGolden(_ variant: Variant) throws {
    let drawn = try Self.drawn(variant)
    let file = Self.goldenText.appending(path: "\(variant).txt")
    if ProcessInfo.processInfo.environment["WRAPPA_RECORD_GOLDEN"] == "1" {
      try FileManager.default.createDirectory(
        at: Self.goldenText, withIntermediateDirectories: true)
      try drawn.write(to: file, atomically: true, encoding: .utf8)
      return
    }
    let golden = try String(contentsOf: file, encoding: .utf8)
    #expect(
      drawn == golden, "\(variant): rerun with WRAPPA_RECORD_GOLDEN=1 and read the difference")
  }
}
