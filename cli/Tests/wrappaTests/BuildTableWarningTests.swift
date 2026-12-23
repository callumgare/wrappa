import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `wrappa build`'s table: warnings, the plan's and the build's own.
@Suite struct BuildTableWarningTests {
  /// @see docs/cli/build.md § "Progress"
  @Test func aWarningIsUnderItsStatementOrInCompactARowSayingWhereItsWritten() {
    var stream = TableStream()
    stream.statement(1, "CONST", ["CONST arch = \"x86\""], line: 20)
    stream.run(1, 1)
    stream.warnings = [
      [
        "check": "unused-declaration", "message": "nothing reads const.arch",
        "at": ["file": "app.wap", "line": 20, "column": 1], "statement": 1,
      ]
    ]
    stream.target = nil
    stream.start()
    stream.reached(1, ends: false)
    stream.finish()
    #expect(
      stream.drawn().map(TableStream.content).contains(
        "    (Warning: nothing reads const.arch [unused-declaration])"))
    #expect(
      stream.drawn(.plain, .compact).map(TableStream.content)
        .contains("(Warning: app.wap:20: nothing reads const.arch [unused-declaration])"))
    let coloured = stream.drawn(.pretty, .compact, TableDrawing(colour: true))
    #expect(
      coloured.contains { $0.contains("\u{1B}]8;;file:///Users/you/game/app.wap#L20\u{1B}\\") })
    #expect(
      coloured.contains {
        $0.contains("\u{1B}]8;;https://wrappa.cals.cafe/check-ids/#unused-declaration\u{1B}\\")
      })
  }

  /// docs/cli/build.md § "Progress" - a warning the build came across ends with its check id
  /// when a check found it, whether it's about a run or none.
  @Test func aWarningTheBuildCameAcrossEndsWithItsCheckID() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"], line: 4)
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    stream.event("warning", ["run": 1, "check": "a-check", "message": "about a run"])
    stream.ended(1)
    stream.event("warning", ["check": "icon-not-icns", "message": "about none"])
    stream.event("warning", ["message": "found by no check"])
    stream.finish(ran: 1)
    for detail in [BuildTable.Detail.full, .compact] {
      let rows = stream.drawn(.plain, detail)
      for text in [
        "(Warning: about a run [a-check])", "(Warning: about none [icon-not-icns])",
        "(Warning: found by no check)",
      ] {
        #expect(rows.contains { $0.contains(text) }, "\(text) in \(rows)")
      }
    }
  }
}
