import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `wrappa build`'s table, a requirement a test, each from a small stream of events built here
/// (`TableStream`); the golden streams' tables are `BuildTableGoldenTests`'. These: what's muted,
/// blocks, values, checksums and paths.
@Suite struct BuildTableTests {
  // MARK: Muting

  /// @see docs/cli/build.md § "What's muted"
  @Test func whatAnEarlierBuildReachedTheSameIsMutedItsEndTooAndItsTimeNever() {
    var stream = TableStream.stage(
      "RUN make ${const.x}", spans: [(9, 19, "expression")], values: ["a"])
    stream.start()
    stream.reached(1, unchanged: true)
    stream.reached(2, unchanged: true)
    stream.ended(2, "restored", duration: 0)
    stream.ended(1, "restored", duration: 0.4)
    let lines = stream.drawn(.pretty, .full, TableDrawing(colour: true))
    #expect(lines.contains("          \u{1B}[2m│\u{1B}[0m  \u{1B}[2mSTAGE game\u{1B}[0m"))
    #expect(
      lines.contains(
        "   \u{1B}[2mcached\u{1B}[0m \u{1B}[2m│\u{1B}[0m    \u{1B}[2mRUN make ${const.x}\u{1B}[0m"))
    // A value keeps its italics, muted.
    #expect(lines.contains("          \u{1B}[2m│\u{1B}[0m             \u{1B}[3;2m└ \"a\"\u{1B}[0m"))
    #expect(
      lines.contains("   \u{1B}[2mcached\u{1B}[0m \u{1B}[2m│\u{1B}[0m  \u{1B}[2mEND\u{1B}[0m"))
  }

  /// @see docs/cli/build.md § "What's muted" - a status's time is never muted
  @Test func aStatementThatChangedIsntMutedAndATimeNeverIs() {
    var stream = TableStream.stage("RUN make")
    stream.start()
    stream.reached(1, unchanged: true)
    stream.reached(2, unchanged: false)
    stream.ended(2, "ran", duration: 1.4)
    stream.ended(1, "ran", duration: 1.5)
    stream.finish()
    let lines = stream.drawn(.pretty, .full, TableDrawing(colour: true))
    #expect(lines.contains("     1.4s \u{1B}[2m│\u{1B}[0m    \u{1B}[1;34mRUN\u{1B}[0m make"))
    #expect(lines.contains("     1.5s \u{1B}[2m│\u{1B}[0m  \u{1B}[2mEND\u{1B}[0m"))
  }

  // MARK: Blocks

  /// A `FOR` with `count` rounds of one step, each round two rows (its loop's label and the step).
  static func loop(rounds count: Int) -> TableStream {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.statement(
      2, "FOR", ["FOR x IN ${input.xs}", "END"], spans: [[(9, 20, "expression")]],
      bodies: [[1], nil])
    let rounds = (0..<count).map { JSONValue.number(Double($0)) }
    stream.run(1, 2, values: [.array(rounds)], extra: ["rounds": .array(rounds)])
    for round in 0..<count { stream.run(round + 2, 1, in: 1, round: round) }
    stream.target = nil
    stream.start()
    stream.reached(1)
    for round in 0..<count { stream.step(round + 2) }
    stream.ended(1)
    return stream
  }

  /// @see docs/cli/build.md § "Blocks in the table" - an END names its block when it's 10 or more rows below its first row
  @Test func anEndNamesItsBlockFromTenRowsBelowItsFirst() {
    // The FOR's row and its value's: 2 rows, then 2 a round.
    let nine = Self.loop(rounds: 4).drawn().map(TableStream.content)  // END 10 rows below
    #expect(nine.contains("END (of FOR x)"))
    let eight = Self.loop(rounds: 3).drawn().map(TableStream.content)  // END 8 rows below
    #expect(eight.contains("END"))
    #expect(!eight.contains { $0.contains("(of") })
  }

  /// @see docs/cli/build.md § "Blocks in the table" - a FOR's rounds are each headed
  @Test func aForsRoundsAreHeadedAndItsValueIsBeneathIt() {
    let lines = Self.loop(rounds: 2).drawn().map(TableStream.content)
    #expect(
      lines.suffix(6) == [
        "FOR x IN ${input.xs}", "         └ [0, 1]", "  (Loop 1/2, x = 0)", "  RUN make",
        "  (Loop 2/2, x = 1)",
        "  RUN make",
      ] || lines.contains("  (Loop 2/2, x = 1)"))
    #expect(lines.contains("         └ [0, 1]"))
  }

  /// @see docs/cli/build.md § "Blocks in the table" - a branch not taken keeps its row, its body `(Not taken)`
  @Test func aBranchNotTakenIsNotTakenAndAnElseIfAfterTheTakenOneHasNoValues() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN a"])
    stream.statement(2, "RUN", ["RUN b"])
    stream.statement(3, "RUN", ["RUN c"])
    stream.statement(
      4, "IF",
      [
        "IF ${input.e} == \"x\"", "ELSE IF ${input.e} == \"y\"", "ELSE IF ${input.e} == \"z\"",
        "END",
      ],
      spans: [[(3, 13, "expression")], [(8, 18, "expression")], [(8, 18, "expression")]],
      bodies: [[1], [2], [3], nil])
    stream.run(1, 4, values: ["y", "y", .null], extra: ["branch-taken": 1])
    stream.run(2, 2, in: 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    stream.step(2)
    stream.ended(1)
    #expect(
      stream.drawn().map(TableStream.content).suffix(9) == [
        "IF ${input.e} == \"x\"", "   └ \"y\"", "  (Not taken)", "ELSE IF ${input.e} == \"y\"",
        "        └ \"y\"",
        "  RUN b", "ELSE IF ${input.e} == \"z\"", "  (Not taken)", "END",
      ])
  }

  /// @see docs/cli/build.md § "Blocks in the table" - a block whose step failed or was cancelled has no END row
  @Test func aBlockWhoseStepFailedHasNoEnd() {
    var stream = TableStream.stage("RUN make")
    stream.start()
    stream.reached(1)
    stream.reached(2)
    stream.ended(2, "failed", error: ["code": "step-failed", "message": "Exited with status 2"])
    stream.ended(1, "failed")
    stream.finish("failed")
    let lines = stream.drawn().map(TableStream.content)
    #expect(!lines.contains("END"))
    #expect(lines.contains("    ╰─ Exited with status 2"))
  }

  /// @see docs/cli/build.md § "Blocks in the table" - a definition's body is drawn, with no status and no values
  @Test func aDefinitionsBodyIsDrawnUnderIt() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN ./game ${store.saves}"], spans: [[(11, 25, "expression")]])
    stream.statement(2, "LAUNCH", ["LAUNCH", "END"], bodies: [[1], nil])
    stream.run(1, 2)
    stream.target = nil
    stream.start()
    stream.reached(1, ends: false)
    stream.finish()
    #expect(
      stream.drawn().map(TableStream.content).suffix(5).prefix(3) == [
        "LAUNCH", "  RUN ./game ${store.saves}", "END",
      ])
  }

  // MARK: Values

  /// @see docs/cli/build.md § "Values and labels" - a row's values take as few rows as fit, the rightmost placed first
  @Test func valuesArePlacedRightmostFirstAJoinedValueOnALaterRow() {
    var stream = TableStream()
    // `$` at 8 and 18: "aaaaaaaaaaaaaa" (16 wide with its └) runs into the second.
    stream.statement(
      1, "RUN", ["RUN echo ${a.x} ${b.y}"],
      spans: [[(9, 15, "expression"), (16, 22, "expression")]])
    stream.run(1, 1, values: ["aaaaaaaaaaaa", "b"])
    stream.target = nil
    stream.start()
    stream.step(1)
    stream.finish()
    #expect(
      TableStream.hasRun(
        stream.drawn().map(TableStream.content),
        ["RUN echo ${a.x} ${b.y}", "         │      └ \"b\"", "         └ \"aaaaaaaaaaaa\""]))
  }

  /// @see docs/cli/build.md § "Values and labels" - values that fit share a row
  @Test func valuesThatFitShareARow() {
    var stream = TableStream()
    stream.statement(
      1, "RUN", ["RUN echo ${a.x}        ${b.y}"],
      spans: [[(9, 15, "expression"), (23, 29, "expression")]])
    stream.run(1, 1, values: ["a", "b"])
    stream.target = nil
    stream.start()
    stream.step(1)
    stream.finish()
    #expect(stream.drawn().map(TableStream.content).contains("         └ \"a\"         └ \"b\""))
  }

  /// @see docs/cli/build.md § "Detail levels" - compact's statement is on one row, each `${…}` replaced by its value
  @Test func compactPutsEachValueInPlaceOnOneRow() {
    var stream = TableStream.stage(
      "RUN patch -p1 \\\n    -i ../${const.patch}.diff ${const.n}",
      spans: [(26, 40, "expression"), (46, 56, "expression")], values: ["subtitles", 3])
    stream.start()
    stream.reached(1)
    stream.step(2)
    stream.ended(1)
    #expect(
      stream.drawn(.plain, .compact).map(TableStream.content).contains(
        "game › RUN patch -p1 -i ../subtitles.diff 3"))
  }

  // MARK: Checksums

  static let checksum = "sha256:5614527fa57ffce14773c69923b96eeb7b1b135bcd96bfe74640ca341cad4598"

  static func checksumStream() -> TableStream {
    var stream = TableStream()
    stream.statement(1, "ADD", ["ADD --checksum=\(checksum) x.zip Resources/"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.step(1)
    stream.finish()
    return stream
  }

  /// @see docs/cli/build.md § "Checksums in the table" - compact, always
  @Test func compactAlwaysShortensAChecksum() {
    let lines = Self.checksumStream().drawn(.plain, .compact).map(TableStream.content)
    #expect(lines.contains("ADD --checksum=sha256:5614527f…4598 x.zip Resources/"))
  }

  /// @see docs/cli/build.md § "Checksums in the table" - full, only on a row that wouldn't otherwise fit
  @Test func fullShortensAChecksumOnlyWhereItWouldntFit() {
    let wide = Self.checksumStream().drawn(.pretty, .full, TableDrawing(width: 140)).map(
      TableStream.content)
    #expect(wide.contains("ADD --checksum=\(Self.checksum) x.zip Resources/"))
    let narrow = Self.checksumStream().drawn(.pretty, .full, TableDrawing(width: 70)).map(
      TableStream.content)
    #expect(narrow.contains("ADD --checksum=sha256:5614527f…4598 x.zip Resources/"))
  }

  /// @see docs/cli/build.md § "Checksums in the table" - debug, never: a row too wide is cut
  @Test func debugNeverShortensAChecksum() {
    let narrow = Self.checksumStream().drawn(.pretty, .debug, TableDrawing(width: 50)).map(
      TableStream.content)
    #expect(narrow.contains("ADD --checksum=sha256:5614527fa57ffc…"))
  }

  /// @see docs/cli/build.md § "Checksums in the table" - in a failure's cap, never
  /// @see docs/cli/build.md § "Failures in the table" - never shortened
  @Test func aFailuresCapIsNeverShortened() {
    var stream = TableStream()
    stream.statement(1, "ADD", ["ADD x.zip Resources/"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    let message = "its checksum is \(Self.checksum), not the one given"
    stream.ended(
      1, "failed",
      error: ["code": "download-failed", "message": .string(message), "check": "checksum-mismatch"])
    let lines = stream.drawn(.pretty, .compact, TableDrawing(width: 60)).map(TableStream.content)
    #expect(
      lines.contains("  ╰─ Its checksum is \(Self.checksum), not the one given [checksum-mismatch]")
    )
  }

  /// @see docs/cli/build.md § "Checksums in the table" - a checksum is 32 or more hexadecimal digits with no letter or digit either side
  @Test func aChecksumIsThirtyTwoDigitsOrMoreWithNothingBesideIt() {
    #expect(
      TableText.shortened("sha1:" + String(repeating: "a", count: 32)) == "sha1:aaaaaaaa…aaaa")
    #expect(
      TableText.shortened("sha1:" + String(repeating: "a", count: 31)) == "sha1:"
        + String(repeating: "a", count: 31))
    #expect(TableText.shortened("x" + Self.checksum + "z") == "x" + Self.checksum + "z")
    #expect(TableText.shortened("1" + Self.checksum) == "1" + Self.checksum)
    #expect(TableText.shortened("\"\(Self.checksum)\"") == "\"sha256:5614527f…4598\"")
  }

  // MARK: Paths

  /// @see docs/cli/build.md § "The header and the footer" - a path under the home folder starts `~/`, quoted after it
  @Test func aPathUnderTheHomeFolderStartsTildeAndIsQuotedAfterIt() {
    #expect(
      TableText.path("/Users/you/Games/Beneath a Steel Sky.app", home: "/Users/you")
        == "~/\"Games/Beneath a Steel Sky.app\"")
    #expect(TableText.path("/Users/you/Games/Sky.app", home: "/Users/you") == "~/Games/Sky.app")
    #expect(
      TableText.path("/Volumes/Games/A B.app", home: "/Users/you") == "\"/Volumes/Games/A B.app\"")
    #expect(TableText.path("/Users/younger/x", home: "/Users/you") == "/Users/younger/x")
    #expect(TableText.path("/Users/you/\"$x\"", home: "/Users/you") == "~/\"\\\"\\$x\\\"\"")
  }

  /// @see docs/cli/build.md § "The header and the footer" - installing
  @Test func movedToSaysItsPathAndCopyingAcrossVolumesIsSaidWhileItRuns() {
    var stream = TableStream()
    stream.target = nil
    stream.start()
    stream.event("installing-started", ["path": "/Users/you/Games/A Game.app", "copies": true])
    let table = stream.table(.pretty)
    let live = table.liveRows().map { $0.drawn(TableDrawing(), now: stream.time(after: 1.2)) }
    #expect(
      live == ["   ⠹ 1.2s │  Moving to ~/\"Games/A Game.app\" (copying to another volume)..."])
    stream.event(
      "installing-finished", after: 3,
      ["path": "/Users/you/Games/A Game.app", "outcome": "succeeded", "duration": 3])
    #expect(stream.drawn().contains("     3.0s │  Moved to ~/\"Games/A Game.app\""))
  }
}
