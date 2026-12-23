import Foundation
import Synchronization
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `plain`'s reporter, which writes the table's rows as they become final, writes each
/// golden stream as its golden text (`GoldenText/<scenario>.<level>.plain.txt`).
/// @see docs/cli/build.md § "The table as a log"
@Suite struct PlainReporterTests {
  static var variants: [BuildTableGoldenTests.Variant] {
    get throws { try BuildTableGoldenTests.variants.filter { $0.reporter == .plain } }
  }

  @Test(arguments: try variants)
  func plainWritesTheGoldenText(_ variant: BuildTableGoldenTests.Variant) throws {
    let written = Mutex("")
    let settings = ReporterSettings(
      reporter: .plain, detail: variant.detail, colour: false, ascii: variant.drawing.ascii,
      home: BuildTableGoldenTests.home, directory: BuildTableGoldenTests.directory)
    let reporter = makeBuildReporter(
      settings,
      output: ReporterOutput(
        write: { text in written.withLock { $0 += text } }, size: { nil }, descriptor: nil))
    for event in try GoldenEventsTests.events("\(variant.scenario).events.jsonl") {
      reporter.event(event)
    }
    let golden = try String(
      contentsOf: BuildTableGoldenTests.goldenText.appending(path: "\(variant).txt"),
      encoding: .utf8)
    #expect(written.withLock { $0 } == golden)
  }
}

/// `wrappa replay`: a recorded `--reporter json` log drawn as a reporter would, or written
/// as an asciicast recording of `pretty`'s drawing.
/// @see docs/testing.md § "`wrappa replay`"
@Suite struct ReplayTests {
  static let goldenCasts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appending(path: "GoldenCasts", directoryHint: .isDirectory)
  static let golden = GoldenEventsTests.golden

  static func cast(_ scenario: String, directory: String = BuildTableGoldenTests.directory)
    throws -> String
  {
    let settings = ReporterSettings(
      reporter: .pretty, detail: .compact, colour: true, ascii: false,
      home: BuildTableGoldenTests.home, directory: directory)
    return Cast.record(
      try GoldenEventsTests.events("\(scenario).events.jsonl"), settings: settings, width: 100,
      height: 30)
  }

  /// A cast's output events: their times and bytes.
  static func frames(_ cast: String) throws -> [(time: Double, bytes: String)] {
    try cast.split(separator: "\n").dropFirst().map { line in
      let event = try JSONValue(json: String(line))
      let fields = try #require(event.arrayValue)
      #expect(fields.count == 3 && fields[1] == "o")
      return (try #require(fields[0].numberValue), try #require(fields[2].stringValue))
    }
  }

  /// `WRAPPA_RECORD_GOLDEN=1` writes it afresh, to be played (`asciinema play`) and read
  /// against the spec before it's kept.
  @Test func aCastIsItsGolden() throws {
    let cast = try Self.cast("triggers")
    let file = Self.goldenCasts.appending(path: "triggers.compact.cast")
    if ProcessInfo.processInfo.environment["WRAPPA_RECORD_GOLDEN"] == "1" {
      try FileManager.default.createDirectory(
        at: Self.goldenCasts, withIntermediateDirectories: true)
      try cast.write(to: file, atomically: true, encoding: .utf8)
      return
    }
    #expect(cast == (try String(contentsOf: file, encoding: .utf8)))
  }

  @Test func aCastsHeaderIsAsciicastVersion2() throws {
    let cast = try Self.cast("first-build")
    let header = try JSONValue(json: String(cast.prefix { $0 != "\n" }))
    #expect(header["version"] == 2)
    #expect(header["width"] == 100)
    #expect(header["height"] == 30)
  }

  /// @see docs/cli/build.md § "Reporters" - it redraws at most 20 times a second
  @Test(arguments: ["triggers", "step-fails", "cancelled-during-step"])
  func aCastsFramesAreAtMost20ASecondAndEndWithTheCursorShown(_ scenario: String) throws {
    let frames = try Self.frames(try Self.cast(scenario))
    #expect(frames.count > 10)
    for (earlier, later) in zip(frames, frames.dropFirst()) {
      #expect(later.time - earlier.time >= Cast.frameInterval - 0.000_1)
    }
    #expect(frames.first?.bytes.contains(LiveRegionTests.hide) == true)
    #expect(frames.last?.bytes.hasSuffix(LiveRegionTests.show + LiveRegionTests.end) == true)
    // Coloured, as pretty on a terminal is.
    #expect(frames.contains { $0.bytes.contains("\u{1B}[2m") })
  }

  /// The rows a cast leaves on the screen, each frame played as a terminal would: up over
  /// the rows its `ESC [ <n> F` names, cleared, then its rows written.
  static func screen(_ frames: [(time: Double, bytes: String)]) -> [String] {
    var rows: [String] = []
    for frame in frames {
      var body = frame.bytes
      for code in [LiveRegionTests.begin, LiveRegionTests.end, LiveRegionTests.hide] {
        body = body.replacingOccurrences(of: code, with: "")
      }
      body = body.replacingOccurrences(of: LiveRegionTests.show, with: "")
      if let up = body.firstMatch(of: /^\x{1B}\[(\d+)F\x{1B}\[J/) {
        rows.removeLast(min(Int(up.1) ?? 0, rows.count))
        body.removeSubrange(up.range)
      }
      // A pty's line ends: each row ends with a carriage return and a line feed.
      let lines = body.components(separatedBy: "\n").dropLast()
      #expect(lines.allSatisfy { $0.hasSuffix("\r") })
      rows += lines.map { String($0.dropLast()) }
    }
    return rows
  }

  /// The rows a cast leaves are the table pretty's golden text holds.
  /// @see docs/cli/build.md § "The table's layout" - a finished row never changes
  @Test(arguments: ["icon-changed", "step-fails", "triggers"])
  func aCastLeavesThePrettyTable(_ scenario: String) throws {
    let settings = ReporterSettings(
      reporter: .pretty, detail: .compact, colour: true, ascii: false,
      home: BuildTableGoldenTests.home, directory: BuildTableGoldenTests.directory)
    // Its rows cut at 140 columns, as the golden text is drawn: one fewer than the terminal.
    let cast = Cast.record(
      try GoldenEventsTests.events("\(scenario).events.jsonl"), settings: settings, width: 141,
      height: 200)
    let drawn = Self.screen(try Self.frames(cast)).joined(separator: "\n")
      .replacingOccurrences(of: "\u{1B}", with: "\\e")
    let golden = try String(
      contentsOf: BuildTableGoldenTests.goldenText.appending(
        path: "\(scenario).compact.pretty.txt"),
      encoding: .utf8)
    #expect(drawn + "\n" == golden)
  }
}
