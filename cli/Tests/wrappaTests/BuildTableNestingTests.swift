import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `wrappa build`'s table: why a step ran, warnings, waits, nesting and the live rows.
@Suite struct BuildTableNestingTests {
  // MARK: Why a step ran

  /// @see docs/cli/build.md § "Why a step ran"
  @Test func whyAStepRanIsALabelUnderIt() {
    let table = BuildTable(options: .init(reporter: .plain, detail: .full))
    let labels = { (reason: JSONValue) in table.whyLabels(reason).map { $0.map(\.text).joined() } }
    #expect(
      labels(["kind": "changed", "differs": [["input": "source", "name": "icon.icns"]]]) == [
        "(Changed: icon.icns)"
      ])
    #expect(
      labels([
        "kind": "changed",
        "differs": [
          ["input": "text", "name": "const.v", "before": "2026.4.0", "after": "2026.5.0"]
        ],
      ])
        == ["(Changed: const.v, \"2026.4.0\" → \"2026.5.0\")"])
    #expect(
      labels([
        "kind": "changed",
        "differs": [["input": "text", "name": "--checksum", "before": "a", "after": "b"]],
      ])
        == ["(Changed: its --checksum, \"a\" → \"b\")"])
    #expect(labels(["kind": "new"]) == ["(New: no earlier build had a step here)"])
    #expect(labels(["kind": "pruned"]) == ["(Unchanged, but its layer was pruned)"])
    #expect(
      labels(["kind": "from", "stage": "scummvm"]) == ["(Built FROM scummvm, which changed)"])
    #expect(
      labels(["kind": "always", "reason": "session-store"]) == [
        "(Runs on every build: it writes a session store)"
      ])
    #expect(
      labels(["kind": "always", "reason": "known-when-built"])
        == ["(Runs on every build: what it downloads is only known when built)"])
  }

  /// @see docs/cli/build.md § "Why a step ran" - from when it starts, in full and debug
  @Test func whyIsSaidWhileItRunsInFullButNotCompact() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1, reason: ["kind": "new"])
    let full = stream.table(.pretty, .full).liveRows().map {
      TableStream.content($0.drawn(TableDrawing()))
    }
    #expect(full == ["RUN make", "    (New: no earlier build had a step here)"])
    #expect(
      stream.table(.pretty, .compact).liveRows().map {
        TableStream.content($0.drawn(TableDrawing()))
      } == [
        "RUN make"
      ])
  }

  // MARK: Warnings

  /// @see docs/cli/build.md § "Warnings in the table"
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

  // MARK: Waits

  /// @see docs/cli/build.md § "The table as a log" - a wait is written when it starts and when it ends, compact too
  @Test func plainWritesAWaitAtEveryDetailLevel() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN --mount=store:saves make"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    let lock: JSONValue = ["kind": "store", "key": "k", "shared-by": "key", "stores": ["saves"]]
    stream.event(
      "lock-waiting",
      [
        "run": 1, "lock": lock,
        "holder": ["pid": 3870, "kind": "app", "app": "com.x", "name": "Sky", "since": "x"],
      ])
    stream.event("lock-taken", after: 2.5, ["run": 1, "lock": lock])
    #expect(
      stream.drawn(.plain, .compact).map(TableStream.content).suffix(3) == [
        "RUN --mount=store:saves make", "  │ Waiting for Sky (pid 3870) to close store saves",
        "  │ (Waited 2.5s for store saves)",
      ])
  }

  // MARK: Nesting

  /// Two identical statements in one `FOR` body, each round's runs its own
  /// @see docs/cli/build.md § "Blocks in the table"
  @Test func twoIdenticalStatementsInOneForBody() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.statement(2, "RUN", ["RUN make"])
    stream.statement(
      3, "FOR", ["FOR x IN ${input.xs}", "END"], spans: [[(9, 20, "expression")]],
      bodies: [[1, 2], nil])
    stream.run(1, 3, values: [[1, 2]], extra: ["rounds": [1, 2]])
    stream.run(2, 1, in: 1, round: 0)
    stream.run(3, 2, in: 1, round: 0)
    stream.run(4, 1, in: 1, round: 1)
    stream.run(5, 2, in: 1, round: 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    stream.step(2, duration: 1)
    stream.step(3, duration: 2)
    stream.step(4, duration: 3)
    stream.step(5, duration: 4)
    stream.ended(1, duration: 10)
    stream.finish()
    #expect(
      TableStream.hasRun(
        stream.drawn(),
        [
          "          │    (Loop 1/2, x = 1)", "     1.0s │    RUN make", "     2.0s │    RUN make",
          "          │    (Loop 2/2, x = 2)", "     3.0s │    RUN make", "     4.0s │    RUN make",
          "    10.0s │  END",
        ]))
  }

  /// A nested `FOR`, and an `IF` inside a `FOR`, and debug's short form naming each `FOR`'s value
  /// @see docs/cli/build.md § "Detail levels" - a step's short form
  @Test func aNestedForAndAnIfInsideAFor() {
    var stream = TableStream()
    stream.statement(
      1, "RUN", ["RUN patch ${const.a}${const.b}"],
      spans: [[(10, 20, "expression"), (20, 30, "expression")]])
    stream.statement(
      2, "IF", ["IF ${const.b} == 1", "END"], spans: [[(3, 13, "expression")]], bodies: [[1], nil])
    stream.statement(3, "FOR", ["FOR b IN [1]", "END"], bodies: [[2], nil])
    stream.statement(4, "FOR", ["FOR a IN [\"x\"]", "END"], bodies: [[3], nil])
    stream.run(1, 4, extra: ["rounds": ["x"]])
    stream.run(2, 3, in: 1, round: 0, extra: ["rounds": [1]])
    stream.run(3, 2, in: 2, round: 0, values: [1], extra: ["branch-taken": 0])
    stream.run(4, 1, in: 3, values: ["x", 1])
    stream.target = nil
    stream.start()
    stream.reached(1)
    stream.reached(2)
    stream.reached(3)
    stream.step(4)
    stream.ended(3)
    stream.ended(2)
    stream.ended(1)
    stream.finish(ran: 1)
    let lines = stream.drawn(.plain, .debug)
    #expect(
      TableStream.hasRun(
        lines.map(TableStream.content),
        [
          "FOR a IN [\"x\"]", "  (Loop 1/1, a = \"x\")", "  FOR b IN [1]", "    (Loop 1/1, b = 1)",
          "    IF ${const.b} == 1",
          "       └ 1", "      RUN patch ${const.a}${const.b}", "                └ \"x\"     └ 1",
          "    END", "  END",
          "END (of FOR a)",
        ]))
    #expect(
      TableStream.hasRun(
        lines.map(TableStream.content), ["Slowest steps", "  RUN patch (a = \"x\", b = 1)"]))
  }

  /// A custom instruction used twice in a round: each use's statements under it, headed by where it's registered
  /// @see docs/cli/build.md § "Custom instructions and modules in the table"
  @Test func aCustomInstructionUsedTwiceInARound() {
    var stream = TableStream()
    stream.statement(
      1, "RUN", ["RUN fc-cache ${param.dir}"], spans: [[(13, 25, "expression")]],
      file: "modules/fonts.wap")
    stream.statement(
      2, "REGISTER", ["REGISTER INSTRUCTION fonts", "END"], bodies: [[1], nil], line: 3,
      file: "modules/fonts.wap")
    stream.statement(3, "FONTS", ["FONTS a"], registeredBy: 2)
    stream.statement(4, "FONTS", ["FONTS b"], registeredBy: 2)
    stream.statement(5, "FOR", ["FOR x IN [1]", "END"], bodies: [[3, 4], nil])
    stream.run(1, 5, extra: ["rounds": [1]])
    stream.run(2, 3, in: 1, round: 0)
    stream.run(3, 1, in: 2, values: ["a"])
    stream.run(4, 4, in: 1, round: 0)
    stream.run(5, 1, in: 4, values: ["b"])
    stream.target = nil
    stream.start()
    stream.reached(1)
    stream.reached(2)
    stream.step(3)
    stream.ended(2)
    stream.reached(4)
    stream.step(5)
    stream.ended(4)
    stream.ended(1)
    let lines = stream.drawn().map(TableStream.content)
    #expect(
      lines.suffix(10) == [
        "  (Loop 1/1, x = 1)", "  FONTS a", "    (From modules/fonts.wap:3)",
        "    RUN fc-cache ${param.dir}",
        "                 └ \"a\"", "  FONTS b", "    (From modules/fonts.wap:3)",
        "    RUN fc-cache ${param.dir}",
        "                 └ \"b\"", "END (of FOR x)",
      ])
    let coloured = stream.drawn(.pretty, .full, TableDrawing(colour: true))
    #expect(
      coloured.contains {
        $0.contains("\u{1B}]8;;file:///Users/you/game/modules/fonts.wap#L3\u{1B}\\")
      })
  }

  /// A code instruction's statements, headed by its program, unlinked
  /// @see docs/cli/build.md § "Custom instructions and modules in the table"
  @Test func aCodeInstructionsStatements() {
    var stream = TableStream()
    stream.statement(
      1, "REGISTER", ["REGISTER INSTRUCTION verify handlers/verify"],
      registers: ["keyword": "VERIFY", "handler": "handlers/verify"])
    stream.statement(2, "VERIFY", ["VERIFY Resources/"], registeredBy: 1)
    stream.statement(3, "RUN", ["verify: check the files"])
    stream.run(1, 1)
    stream.run(2, 2)
    stream.run(3, 3, in: 2)
    stream.target = nil
    stream.start()
    stream.reached(1, ends: false)
    stream.reached(2)
    stream.step(3)
    stream.ended(2)
    #expect(
      stream.drawn().map(TableStream.content).suffix(3) == [
        "VERIFY Resources/", "  (From handlers/verify)", "  verify: check the files",
      ])
    #expect(
      !stream.drawn(.pretty, .full, TableDrawing(colour: true)).contains {
        $0.contains("handlers/verify)\u{1B}]8")
      })
  }

  /// A stage needed partway through another, built in the step that needs it
  /// @see docs/formats/plan.md § "The run order" - a stage another needs partway through runs in the step that needs it
  @Test func aStageNeededPartwayThroughAnother() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.statement(2, "STAGE", ["STAGE builder", "END"], bodies: [[1], nil])
    stream.statement(3, "ADD", ["ADD stage://builder/out Resources/"])
    stream.statement(4, "STAGE", ["STAGE game", "END"], bodies: [[3], nil])
    stream.run(1, 4, extra: ["stage": "game", "from": .null])
    stream.run(2, 3, in: 1)
    stream.run(3, 2, in: 2, extra: ["stage": "builder", "from": .null])
    stream.run(4, 1, in: 3)
    stream.start()
    stream.reached(1)
    stream.reached(2)
    stream.reached(3)
    stream.step(4, duration: 2)
    stream.ended(3, duration: 2)
    stream.ended(2, duration: 3)
    stream.ended(1, duration: 3)
    stream.finish()
    #expect(
      stream.drawn(.pretty).suffix(9).prefix(7) == [
        "          │  STAGE game", "          │    ADD stage://builder/out Resources/",
        "          │      STAGE builder",
        "     2.0s │        RUN make", "     2.0s │      END", "     3.0s │      ╰─",
        "     3.0s │  END",
      ])
    #expect(stream.drawn(.plain, .compact).map(TableStream.content).contains("builder › RUN make"))
  }

  // MARK: Live rows

  /// @see docs/cli/build.md § "The status column" - a spinner and the time so far, yellow
  @Test func aRunningStepHasASpinnerAndItsTimeSoFar() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    let row = stream.table(.pretty).liveRows()[0]
    #expect(row.drawn(TableDrawing(), now: stream.time(after: 12.34)) == "  ⠸ 12.3s │  RUN make")
    #expect(
      row.drawn(TableDrawing(ascii: true), now: stream.time(after: 0.12)) == "   / 0.1s |  RUN make"
    )
    #expect(
      row.drawn(TableDrawing(colour: true), now: stream.time(after: 0)).hasPrefix(
        "   \u{1B}[33m⠋ 0.0s\u{1B}[0m"))
  }

  /// @see docs/cli/build.md § "The status column" - times
  @Test func timesHaveOneDecimalThenMinutesThenHours() {
    #expect(TableText.time(0.061) == "0.1s")
    #expect(TableText.time(59.94) == "59.9s")
    #expect(TableText.time(62) == "1m 2s")
    #expect(TableText.time(3725) == "1h 2m")
  }

  /// @see docs/cli/build.md § "Waits and downloads" - while a step downloads, its progress hangs from it
  @Test func aDownloadsProgressHangsFromItsStep() {
    var stream = TableStream()
    stream.statement(1, "ADD", ["ADD https://x/y.zip Resources/"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    stream.event("download-started", ["run": 1, "url": "https://x/y.zip"])
    stream.event("download-progress", ["run": 1, "received": 25_900_000, "total": 41_600_000])
    #expect(
      stream.table(.pretty, .compact).liveRows().map {
        TableStream.content($0.drawn(TableDrawing()))
      } == [
        "ADD https://x/y.zip Resources/", "  │ Downloading 25.9 MB of 41.6 MB", "  ╰─",
      ])
    #expect(stream.drawn().allSatisfy { !$0.contains("Downloading") })
  }

  /// @see docs/cli/build.md § "Layers in the table" - a note while a layer's kept, kept by debug
  @Test func keepingALayerIsANoteThenDebugsLabel() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.step(1)
    stream.event("layer-keeping-started", after: 0, ["run": 1])
    #expect(
      stream.table(.pretty).liveRows().map { TableStream.content($0.drawn(TableDrawing())) } == [
        "RUN make", "  │ Keeping a layer...", "  ╰─",
      ])
    stream.event(
      "layer-keeping-finished", after: 9,
      ["run": 1, "outcome": "succeeded", "duration": 9, "size": 1_200_000_000])
    stream.finish()
    #expect(
      stream.drawn(.pretty, .debug).map(TableStream.content).contains(
        "    (Kept a layer of 1.2 GB in 9.0s)"))
    #expect(!stream.drawn(.pretty).contains { $0.contains("layer") })
  }

  /// @see docs/cli/build.md § "The header and the footer" - the header and footer
  @Test func theHeaderAndFooter() {
    var stream = TableStream()
    stream.inputs = ["edition": "cd"]
    stream.start()
    stream.event(
      "build-finished",
      [
        "outcome": "cancelled", "duration": 2.4,
        "steps": ["ran": 0, "restored": 2, "failed": 0, "cancelled": 1],
      ])
    #expect(
      stream.drawn() == [
        "──────────┬─ Building app.wap", "          │  Target game",
        "          │  Input  edition = \"cd\"", "          │",
        "          │",
        "──────────┴─ Cancelled after 2.4s (0 steps ran, 2 restored from cache, 1 cancelled)",
      ])
  }
}
