import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `wrappa build`'s table: a step's output, display width, triggers and started processes.
@Suite struct BuildTableOutputTests {
  // MARK: A step's output

  static func running(lines count: Int) -> TableStream {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    for line in 1...count { stream.output(1, "line \(line)") }
    return stream
  }

  /// @see docs/cli/build.md § "A step's output" - while a step runs, its last 6 lines, headed `… <n> earlier lines`
  @Test func aRunningStepShowsItsLastSixLines() {
    let stream = Self.running(lines: 8)
    let live = stream.table(.pretty).liveRows().map {
      $0.drawn(TableDrawing(), now: stream.time(after: 0.2))
    }
    #expect(
      live.map(TableStream.content) == [
        "RUN make", "  │ … 2 earlier lines", "  │ line 3", "  │ line 4", "  │ line 5", "  │ line 6",
        "  │ line 7",
        "  │ line 8", "  ╰─",
      ])
    #expect(TableStream.status(live[0]).hasSuffix("1.0s"))
  }

  /// @see docs/cli/build.md § "A step's output" - when it succeeds, its output is removed; debug keeps it
  @Test func aStepThatSucceedsLosesItsOutputButInDebug() {
    var stream = Self.running(lines: 2)
    stream.ended(1, "ran", duration: 1.4)
    stream.finish()
    #expect(stream.drawn(.pretty).map(TableStream.content).contains("RUN make"))
    #expect(!stream.drawn(.pretty).map(TableStream.content).contains("  │ line 1"))
    #expect(
      TableStream.hasRun(
        stream.drawn(.pretty, .debug).map(TableStream.content),
        ["RUN make", "  │ line 1", "  │ line 2", "  ╰─"]))
  }

  /// @see docs/cli/build.md § "A step's output" - when it fails, its last 200 lines stay, in the default colour
  @Test func aFailedStepKeepsItsLastTwoHundredLines() {
    var stream = Self.running(lines: 250)
    stream.ended(1, "failed", error: ["code": "step-failed", "message": "Exited with status 1"])
    let lines = stream.drawn(.pretty).map(TableStream.content)
    #expect(TableStream.hasRun(lines, ["RUN make", "  │ … 50 earlier lines", "  │ line 51"]))
    #expect(TableStream.hasRun(lines, ["  │ line 250", "  ╰─ Exited with status 1"]))
    #expect(lines.count { $0.hasPrefix("  │ line") } == 200)
    // In the default colour, the step's own output.
    let coloured = stream.drawn(.pretty, .full, TableDrawing(colour: true))
    #expect(coloured.contains { $0.hasSuffix("\u{1B}[2m│\u{1B}[0m line 51") })
    #expect(
      coloured.contains {
        $0.hasSuffix("\u{1B}[2m╰─\u{1B}[0m \u{1B}[31mExited with status 1\u{1B}[0m")
      })
  }

  /// @see docs/cli/build.md § "The table as a log" - a step's output is written as it arrives, its time on its cap
  @Test func plainWritesAStepsOutputAsItArrives() {
    var stream = Self.running(lines: 1)
    #expect(stream.drawn().suffix(2) == ["          │  RUN make", "          │    │ line 1"])
    stream.ended(1, "ran", duration: 1.4)
    stream.finish()
    #expect(stream.drawn().contains("     1.4s │    ╰─"))
  }

  /// @see docs/cli/build.md § "A step's output" - a step's output is cleaned before it's drawn
  @Test func aStepsOutputIsCleaned() {
    #expect(
      TableText.cleaned(
        "\u{1B}[1;31mred\u{1B}[0m and \u{1B}]8;;http://x\u{7}link\u{1B}]8;;\u{1B}\\")
        == "red and link")
    #expect(TableText.cleaned("10%\r50%\r100%") == "100%")
    #expect(TableText.cleaned("done\r") == "done")
    #expect(TableText.cleaned("a\tb") == "a       b")
    #expect(TableText.cleaned("日本\tx") == "日本    x")
    #expect(TableText.cleaned(bytes: [0x61, 0xFF, 0x62]) == "a\u{FFFD}b")
    #expect(TableText.cleaned("bell\u{7}") == "bell")
    var stream = Self.running(lines: 0 + 1)
    stream.output(1, "\u{1B}[32mok\u{1B}[0m\r\tdone")
    #expect(stream.drawn().last == "          │    │         done")
  }

  // MARK: Display width

  /// @see docs/cli/build.md § "The table's layout" - a row wider than the terminal is cut with `…`
  @Test func aRowIsCutByTheColumnsItTakes() {
    #expect(DisplayWidth.of("日本語") == 6)
    #expect(DisplayWidth.of("🎮") == 2)
    #expect(DisplayWidth.of("e\u{301}") == 1)
    #expect(DisplayWidth.of("❤️") == 2)
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN echo 日本語 🎮 game ${a.x}"], spans: [[(19, 25, "expression")]])
    stream.run(1, 1, values: ["v"])
    stream.target = nil
    stream.start()
    stream.step(1)
    stream.finish()
    let lines = stream.drawn(.pretty, .full, TableDrawing(width: 13 + 20)).map(TableStream.content)
    #expect(lines.contains("RUN echo 日本語 🎮 …"))
    // The value is under its `$`, by the columns before it.
    let full = stream.drawn().map(TableStream.content)
    #expect(full.contains("RUN echo 日本語 🎮 game ${a.x}"))
    #expect(full.contains("                       └ \"v\""))
  }

  // MARK: Triggers

  static func triggering() -> TableStream {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN --monitor-process=copying ./install.sh"])
    stream.statement(2, "TRIGGER", ["TRIGGER done"])
    stream.run(1, 1)
    stream.run(2, 2)
    stream.target = nil
    stream.signals = [
      [
        "name": "copying", "schema": ["type": "object", "required": ["total", "done"]],
        "triggers": .null,
      ]
    ]
    stream.start()
    stream.reached(1)
    stream.output(1, "Installing")
    for done in 1...3 { stream.trigger(1, "copying", ["done": .number(Double(done)), "total": 9]) }
    stream.output(1, "Verifying")
    stream.trigger(1, "copying", ["done": 9, "total": 9])
    return stream
  }

  /// @see docs/cli/build.md § "Triggers in the table" - one signal's triggers with no output between are one line, counted
  @Test func triggersOfOneSignalAreOneLineCountedAmongTheOutput() {
    let stream = Self.triggering()
    let live = stream.table(.pretty).liveRows().map {
      TableStream.content($0.drawn(TableDrawing()))
    }
    #expect(
      live == [
        "RUN --monitor-process=copying ./install.sh", "  │ Installing",
        "  ├ copying signal triggered ×3 (total = 9, done = 3)", "  │ Verifying",
        "  ├ copying signal triggered (total = 9, done = 9)", "  ╰─",
      ])
  }

  /// @see docs/cli/build.md § "The table as a log" - only a run of one signal's triggers is held back, written once it ends
  @Test func plainHoldsARunOfTriggersBackUntilItEnds() {
    var stream = Self.triggering()
    #expect(
      stream.drawn().map(TableStream.content).suffix(4) == [
        "RUN --monitor-process=copying ./install.sh", "  │ Installing",
        "  ├ copying signal triggered ×3 (total = 9, done = 3)", "  │ Verifying",
      ])
    stream.ended(1)
    stream.finish()
    #expect(
      stream.drawn().map(TableStream.content).contains(
        "  ├ copying signal triggered (total = 9, done = 9)"))
  }

  /// @see docs/cli/build.md § "Triggers in the table" - they go with the output when the step succeeds; debug keeps them, muted
  @Test func triggersGoWithTheOutputButInDebugMuted() {
    var stream = Self.triggering()
    stream.ended(1)
    stream.finish()
    #expect(!stream.drawn(.pretty).contains { $0.contains("signal triggered") })
    let debug = stream.drawn(.pretty, .debug, TableDrawing(colour: true))
    #expect(
      debug.joined(separator: "\n").contains(
        "\u{1B}[1;2;3mcopying\u{1B}[0m\u{1B}[3;2m signal triggered"))
  }

  /// @see docs/cli/build.md § "Triggers in the table" - a TRIGGER statement's trigger is a group of its own, and stays; an ON's is drawn as any other
  @Test func aTriggerStatementsTriggerIsAGroupOfItsOwn() {
    var stream = Self.triggering()
    stream.ended(1)
    stream.reached(2, ends: false)
    stream.trigger(2, "done")
    stream.event(
      "signal-triggered", after: 0,
      [
        "run": 2, "signal": "heard", "data": ["n": 1], "by": ["on": 3, "trigger": 4],
        "replayed": false,
      ])
    stream.finish()
    #expect(
      TableStream.hasRun(
        stream.drawn(.pretty).map(TableStream.content),
        ["TRIGGER done", "  ├ done signal triggered", "  ├ heard signal triggered (n = 1)", "  ╰─"])
    )
    #expect(
      !stream.drawn(.pretty, .compact).contains {
        $0.contains("TRIGGER") || $0.contains("done signal")
      })
    let coloured = stream.drawn(.pretty, .full, TableDrawing(colour: true)).joined(separator: "\n")
    #expect(coloured.contains("\u{1B}[1;3;2;36mdone\u{1B}[0m\u{1B}[3;2;36m signal triggered"))
  }

  /// @see docs/cli/build.md § "Triggers in the table" - a trigger replayed, or with no statement running, is shown in debug only
  @Test func aReplayedTriggerOrOneWithNoRunIsShownInDebugOnly() {
    var stream = TableStream()
    stream.statement(1, "TRIGGER", ["TRIGGER done"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1, ends: false, unchanged: true)
    stream.trigger(1, "done", replayed: true)
    stream.trigger(nil, "idle")
    stream.finish()
    #expect(!stream.drawn(.pretty).contains { $0.contains("signal triggered") })
    let debug = stream.drawn(.pretty, .debug).map(TableStream.content)
    #expect(debug.contains("  ├ done signal triggered"))
    #expect(debug.contains("  ├ idle signal triggered"))
  }

  // MARK: Started processes

  static func serving() -> TableStream {
    var stream = TableStream()
    stream.statement(1, "START", ["START ./server.sh AS server"])
    stream.statement(2, "RUN", ["RUN ./fetch.sh"])
    stream.statement(3, "STOP", ["STOP server"])
    stream.run(1, 1)
    stream.run(2, 2)
    stream.run(3, 3)
    stream.target = nil
    stream.start()
    stream.step(1, duration: 0.1)
    stream.output(1, "Listening on port 8123", process: "server")
    stream.reached(2)
    stream.output(2, "fetching")
    stream.output(1, "GET /x 200", process: "server")
    return stream
  }

  /// @see docs/cli/build.md § "A started process's output" - a live group of its own above the running step
  @Test func aStartedProcessHasALiveGroupAboveTheRunningStep() {
    let stream = Self.serving()
    let live = stream.table(.pretty).liveRows().map {
      TableStream.content($0.drawn(TableDrawing()))
    }
    #expect(
      live == [
        "server › ./server.sh", "  │ Listening on port 8123", "  │ GET /x 200", "  ╰─",
        "RUN ./fetch.sh",
        "  │ fetching", "  ╰─",
      ])
  }

  /// @see docs/cli/build.md § "A started process's output" - when it ends, a finished row; its lines go when it ended as it should
  @Test func aStoppedProcessIsAFinishedRowItsLinesGone() {
    var stream = Self.serving()
    stream.ended(2)
    stream.reached(3)
    stream.event(
      "process-ended", after: 0.1,
      ["run": 1, "process": "server", "outcome": "stopped", "duration": 4.2])
    stream.ended(3, duration: 0.1)
    stream.finish()
    let lines = stream.drawn(.pretty)
    #expect(lines.contains("     4.2s │  server › ./server.sh (Stopped)"))
    #expect(!lines.contains { $0.contains("GET /x") })
    #expect(stream.drawn().contains("          │  server │ GET /x 200"))
  }

  /// @see docs/cli/build.md § "A started process's output" - its lines stay when it didn't end as it should
  @Test func aFailedProcessKeepsItsLines() {
    var stream = Self.serving()
    stream.event(
      "process-ended",
      ["run": 1, "process": "server", "outcome": "failed", "exit-code": 1, "duration": 2])
    let lines = stream.drawn(.pretty).map(TableStream.content)
    #expect(
      stream.drawn(.pretty).contains("   failed │  server › ./server.sh (Exited with status 1)"))
    #expect(lines.contains("  │ GET /x 200"))
  }
}
