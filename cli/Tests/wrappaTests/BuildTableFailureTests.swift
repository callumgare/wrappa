import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `wrappa build`'s table where a build ends without a step's row to say why: cancelled while
/// it's planned, and a failure on a block rather than a step.
@Suite struct BuildTableFailureTests {
  /// @see docs/cli/build.md § "Stopping a build" - stopped while it's planned, before the table starts, error: cancelled alone
  @Test(arguments: [BuildTable.Reporter.plain, .pretty])
  func cancelledWhilePlannedSaysSo(_ reporter: BuildTable.Reporter) {
    var stream = TableStream()
    stream.event(
      "build-started", after: 0,
      ["format": "wrappa-events/1", "file": "app.wap", "target": .null, "inputs": [:]])
    stream.event(
      "build-finished",
      [
        "outcome": "cancelled", "duration": 1,
        "steps": ["ran": 0, "restored": 0, "failed": 0, "cancelled": 0],
      ])
    let table = stream.table(reporter, .compact)
    #expect(table.problemLines == ["error: cancelled"])
    #expect(stream.drawn(reporter, .compact).isEmpty)
  }

  /// A `LAYER-HINT` whose first step makes a link out of the app, the check after that step failing
  /// the hint itself, its step having run.
  static func blockFails(_ reporter: BuildTable.Reporter, _ detail: BuildTable.Detail)
    -> [String]
  {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN ln -s /bin/sh MacOS/sh"], line: 2)
    stream.statement(2, "LAYER-HINT", ["LAYER-HINT", "END"], bodies: [[1], nil], line: 1)
    stream.run(1, 2)
    stream.run(2, 1, in: 1)
    stream.target = nil
    stream.start()
    let error: JSONValue = [
      "code": "link-out-of-app", "run": 1, "statement": 2,
      "message": "the link MacOS/sh leads out of the app, to /bin/sh",
    ]
    stream.reached(1)
    stream.reached(2)
    stream.ended(2, duration: 0.1)
    stream.ended(1, "failed", duration: 0.1, error: error)
    stream.event(
      "build-finished", after: 0,
      [
        "outcome": "failed", "duration": 0.2,
        "steps": ["ran": 1, "restored": 0, "failed": 0, "cancelled": 0], "error": error,
      ])
    return stream.drawn(reporter, detail)
  }

  /// @see docs/cli/build.md § "Failures in the table" - a failure no row holds is a row of its own after the statements
  @Test(arguments: [BuildTable.Detail.compact, .full, .debug])
  func aBlocksOwnFailureIsARowOfItsOwn(_ detail: BuildTable.Detail) {
    let drawn = Self.blockFails(.plain, detail)
    #expect(
      TableStream.hasRun(
        drawn, ["          │", "   failed │  The link MacOS/sh leads out of the app, to /bin/sh"]),
      "\(drawn)")
    #expect(drawn.last == "──────────┴─ Failed after 0.2s (1 step ran, 0 restored from cache)")
  }
}
