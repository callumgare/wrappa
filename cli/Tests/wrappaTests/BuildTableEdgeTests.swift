import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// `wrappa build`'s table at the edges of what its events say: who holds a lock, waits given up,
/// processes a signal ended, dropped lines, reasons, the cache turned off, deferred layers, and
/// several downloads at once.
@Suite struct BuildTableEdgeTests {
  static let lock: JSONValue = [
    "kind": "store", "key": "k", "shared-by": "app-bundle-id", "stores": ["saves"],
  ]

  /// A build of one `RUN` that mounts a store, reached and waiting for its lock, held as given.
  static func waiting(holder: JSONValue) -> TableStream {
    var stream = TableStream()
    stream.statement(2, "MOUNT", ["MOUNT store --source=saves --target=saves/"])
    stream.statement(3, "RUN", ["RUN\n  make", "WITH", "END"], bodies: [[], [2], nil])
    stream.run(1, 3)
    stream.target = nil
    stream.start()
    stream.reached(1)
    stream.event("lock-waiting", ["run": 1, "lock": lock, "holder": holder])
    return stream
  }

  static func live(_ stream: TableStream, _ detail: BuildTable.Detail = .full) -> [String] {
    stream.table(.pretty, detail).liveRows().map {
      TableStream.content($0.drawn(TableDrawing(), now: stream.time(after: 0)))
    }
  }

  // MARK: Waits

  /// An app holds it: by its `name`, or its `app` id with none, then its pid.
  @Test func anAppHoldingALockIsNamedByItsNameOrElseItsID() {
    let named = Self.waiting(holder: [
      "pid": 3870, "kind": "app", "app": "com.example.sky", "name": "Beneath a Steel Sky",
      "since": "2026-12-19T10:00:00+11:00",
    ])
    #expect(
      Self.live(named).contains(
        "  │ Waiting for Beneath a Steel Sky (pid 3870) to close store saves"))
    let unnamed = Self.waiting(holder: [
      "pid": 3870, "kind": "app", "app": "com.example.sky", "since": "2026-12-19T10:00:00+11:00",
    ])
    #expect(
      Self.live(unnamed).contains("  │ Waiting for com.example.sky (pid 3870) to close store saves")
    )
  }

  /// A wait given up says why in the cap.
  @Test func aWaitThatTimedOutSaysWhyInTheCap() {
    var stream = Self.waiting(holder: [
      "pid": 3870, "kind": "app", "app": "com.example.sky", "name": "Sky", "since": "x",
    ])
    stream.event("lock-given-up", after: 30, ["run": 1, "lock": Self.lock, "reason": "timed-out"])
    let message = "Store saves's lock wasn't free within 30s: Sky (pid 3870) holds it"
    stream.ended(
      1, "failed", duration: 0.1, error: ["code": "lock-timed-out", "message": .string(message)])
    stream.finish("failed")
    let lines = stream.drawn(.pretty, .compact)
    #expect(lines.contains("   failed │  RUN"))
    #expect(lines.contains("          │    ╰─ \(message)"))
    #expect(!lines.contains { $0.contains("Waited") })
  }

  // MARK: Started processes

  /// @see docs/cli/build.md § "Progress" - `failed`, `(Ended by SIGKILL)` when a signal not wrappa's ended it
  @Test func aProcessASignalEndedSaysWhichAndKeepsItsLines() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN --detach ./server.sh AS server"])
    stream.statement(2, "RUN", ["RUN ./fetch.sh"])
    stream.run(1, 1)
    stream.run(2, 2)
    stream.target = nil
    stream.start()
    stream.step(1, duration: 0)
    stream.reached(2)
    stream.output(1, "Listening on port 8123", process: "server")
    stream.event(
      "process-ended",
      [
        "run": 1, "process": "server", "outcome": "failed", "signal": "SIGKILL", "duration": 2,
        "error": ["code": "step-failed", "message": "Ended by SIGKILL"],
      ])
    let lines = stream.drawn(.pretty, .compact)
    #expect(lines.contains("   failed │  server › ./server.sh (Ended by SIGKILL)"))
    #expect(lines.map(TableStream.content).contains("  │ Listening on port 8123"))
  }

  /// @see docs/cli/build.md § "Detail levels" - compact has no row for `RUN --detach`, `STOP`, `WAIT`, `MOUNT` or `UNMOUNT`
  @Test func compactHasNoRowForWhatIsntAStep() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN --detach ./server.sh AS server"])
    stream.statement(2, "STOP", ["STOP server"])
    stream.statement(3, "MOUNT", ["MOUNT store --source=saves --target=saves/ AS saves"])
    stream.statement(4, "UNMOUNT", ["UNMOUNT saves"])
    for id in 1...4 { stream.run(id, id) }
    stream.target = nil
    stream.start()
    stream.step(1, duration: 0)
    stream.reached(2)
    stream.event(
      "process-ended", after: 0.1,
      ["run": 1, "process": "server", "outcome": "stopped", "duration": 1])
    stream.ended(2, duration: 0.1)
    stream.step(3, duration: 0.1)
    stream.step(4, duration: 0.1)
    stream.finish()
    let compact = stream.drawn(.pretty, .compact).map(TableStream.content)
    #expect(compact.contains("server › ./server.sh (Stopped)"))
    #expect(!compact.contains { $0.hasPrefix("RUN --detach") || $0.hasPrefix("STOP") })
    #expect(!compact.contains { $0.hasPrefix("MOUNT") || $0.hasPrefix("UNMOUNT") })
    let full = stream.drawn(.pretty, .full).map(TableStream.content)
    #expect(full.contains("STOP server") && full.contains("UNMOUNT saves"))
  }

  // MARK: Output

  /// @see docs/cli/build.md § "Progress" - lines the builder dropped are one line where they would have been
  @Test func droppedLinesAreOneLineInTheirPlace() {
    var stream = BuildTableOutputTests.running(lines: 1)
    stream.event("output-dropped", after: 0.1, ["run": 1, "count": 3184])
    stream.output(1, "line 3186")
    #expect(
      Self.live(stream).suffix(4) == [
        "  │ line 1", "  │ (3184 lines dropped)", "  │ line 3186", "  ╰─",
      ])
    #expect(stream.drawn().map(TableStream.content).contains("  │ (3184 lines dropped)"))
  }

  // MARK: Why a step ran

  /// @see docs/building/what-builds-keep.md § "Why a step ran"
  @Test func aFolderBuiltFromAndAStepThatAlwaysRunsSaySo() {
    let table = BuildTable(
      options: .init(reporter: .plain, detail: .full, home: "/Users/you"))
    let labels = { (reason: JSONValue) in table.whyLabels(reason).map { $0.map(\.text).joined() } }
    #expect(
      labels(["kind": "from", "folder": "/Users/you/base"]) == [
        "(Built FROM ~/base, which changed)"
      ])
    #expect(
      labels(["kind": "always", "reason": "session-store"]) == [
        "(Runs on every build: it writes a session store)"
      ])
  }

  // MARK: Notes in debug

  static func firstStep(cache: String) -> TableStream {
    var stream = TableStream.stage("RUN make")
    stream.target = "game"
    stream.events = []
    stream.clock = 0
    stream.event(
      "build-started", after: 0,
      [
        "format": "wrappa-events/1", "file": "app.wap", "target": "game", "inputs": [:],
        "out": "/Users/you/Games/Game.app", "cache": .string(cache),
      ])
    stream.event("build-planned", after: 0, ["plan": stream.plan])
    stream.reached(1)
    // A step that runs is handled by something: here, wrappa itself.
    stream.event(
      "statement-reached", after: 0,
      ["run": 2, "ends": true, "unchanged": false, "handled-by": []])
    stream.ended(2)
    stream.ended(1)
    stream.finish(ran: 1)
    return stream
  }

  /// `(Nothing to restore: no earlier build)` when the cache is on.
  @Test func nothingToRestoreIsSaidOnlyWithTheCacheOn() {
    let on = Self.firstStep(cache: "all").drawn(.plain, .debug).map(TableStream.content)
    #expect(TableStream.hasRun(on, ["  RUN make", "      (Nothing to restore: no earlier build)"]))
    let off = Self.firstStep(cache: "off").drawn(.plain, .debug)
    #expect(!off.contains { $0.contains("Nothing to restore") })
  }

  // MARK: Layers

  /// A layer kept once a process has ended hangs from the statement that ended it.
  @Test func aDeferredKeepHangsFromTheStopRow() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN --detach ./server.sh AS server"])
    stream.statement(2, "RUN", ["RUN make"])
    stream.statement(3, "STOP", ["STOP server"])
    for id in 1...3 { stream.run(id, id) }
    stream.target = nil
    stream.start()
    stream.step(1, duration: 0)
    stream.step(2)
    stream.reached(3)
    stream.event(
      "process-ended", after: 0.1,
      ["run": 1, "process": "server", "outcome": "stopped", "duration": 2])
    stream.ended(3, duration: 0.1)
    stream.event("layer-keeping-started", after: 0, ["run": 2, "after": 3])
    #expect(Self.live(stream) == ["STOP server", "    Keeping a layer..."])
    stream.event(
      "layer-keeping-finished", after: 0.9,
      ["run": 2, "after": 3, "outcome": "succeeded", "duration": 0.9, "size": 42_991_616])
    stream.finish()
    #expect(
      TableStream.hasRun(
        stream.drawn(.pretty, .debug).map(TableStream.content),
        ["STOP server", "    (Kept a layer of 43.0 MB in 0.9s)"]))
  }

  // MARK: Downloads

  /// @see docs/cli/build.md § "Progress" - how much of a download has arrived
  @Test func eachDownloadOfAStepHasItsOwnProgress() {
    var stream = TableStream()
    stream.statement(1, "ADD", ["ADD https://x/a.zip https://x/b.zip Resources/"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.reached(1)
    for url in ["https://x/a.zip", "https://x/b.zip"] {
      stream.event("download-started", ["run": 1, "url": .string(url)])
    }
    stream.event(
      "download-progress",
      ["run": 1, "url": "https://x/a.zip", "received": 1_000_000, "total": 2_000_000])
    stream.event(
      "download-progress",
      ["run": 1, "url": "https://x/b.zip", "received": 3_000_000, "total": .null])
    stream.event(
      "download-progress",
      ["run": 1, "url": "https://x/a.zip", "received": 1_500_000, "total": 2_000_000])
    #expect(
      Self.live(stream, .compact) == [
        "ADD https://x/a.zip https://x/b.zip Resources/", "  │ Downloading 1.5 MB of 2.0 MB",
        "  │ Downloading 3.0 MB", "  ╰─",
      ])
    stream.event(
      "download-finished",
      ["run": 1, "url": "https://x/a.zip", "outcome": "succeeded", "size": 2_000_000])
    #expect(
      Self.live(stream, .compact) == [
        "ADD https://x/a.zip https://x/b.zip Resources/", "  │ Downloading 3.0 MB", "  ╰─",
      ])
  }

  // MARK: Nesting

  /// A step written as a block, whose `WITH`'s statements run inside it, is still a step: its
  /// status, spinner and output
  /// @see docs/cli/build.md § "Progress" - what a step writes is shown under it while it runs, its last few lines
  @Test func aStepWithAWithKeepsItsLiveRow() {
    var stream = TableStream()
    stream.statement(1, "SIGNAL", ["SIGNAL copying ON MANUAL TRIGGER"])
    stream.statement(2, "TRIGGER", ["TRIGGER copying"])
    stream.statement(3, "ON", ["ON OUTPUT CONTAINS \"Copying\" THEN"], bodies: [[2]])
    stream.statement(
      4, "RUN", ["RUN\n  ./install.sh\n  ./tidy.sh", "WITH", "END"], bodies: [[], [3], nil])
    stream.run(1, 1)
    stream.run(2, 4)
    stream.run(3, 3, in: 2)
    stream.target = nil
    stream.start()
    stream.reached(1, ends: false)
    stream.reached(2)
    stream.reached(3, ends: false)
    stream.output(2, "Installing")
    let live = stream.table(.pretty, .compact).liveRows().map {
      $0.drawn(TableDrawing(), now: stream.time(after: 0))
    }
    #expect(
      live.map(TableStream.content) == [
        "RUN ./install.sh …", "  │ Installing", "  ╰─",
      ])
    let ascii = stream.table(.pretty, .compact).liveRows().map {
      $0.drawn(TableDrawing(ascii: true), now: stream.time(after: 0))
    }
    #expect(ascii.allSatisfy { $0.allSatisfy(\.isASCII) }, "\(ascii)")
    #expect(!TableStream.status(live[0]).isEmpty)
    // full shows all of it, and nothing twice.
    stream.ended(2)
    stream.finish()
    #expect(
      Array(stream.drawn(.pretty, .full).map(TableStream.content).drop { $0 != "RUN" }.prefix(7))
        == [
          "RUN", "  ./install.sh", "  ./tidy.sh", "WITH",
          "  ON OUTPUT CONTAINS \"Copying\" THEN TRIGGER copying", "END", "",
        ])
  }

  /// @see docs/cli/build.md § "Progress" - escape sequences are removed
  @Test func aCharacterSetEscapeIsRemovedWhole() {
    // `tput sgr0`'s `ESC ( B`, an intermediate then a final byte, before a CSI.
    #expect(TableText.cleaned("\u{1B}(B\u{1B}[mdone") == "done")
    #expect(TableText.cleaned("a\u{1B}(0b") == "ab")
  }

  // MARK: Failures no row holds

  /// A build of one `RUN` that fails, after planning, before its first step.
  static func failingBeforeTheFirstStep(_ error: JSONValue) -> [String] {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    stream.event(
      "build-finished", after: 0.1,
      [
        "outcome": "failed", "duration": 0.1,
        "steps": ["ran": 0, "restored": 0, "failed": 0, "cancelled": 0], "error": error,
      ])
    return stream.drawn(.plain, .compact)
  }

  /// @see docs/cli/build.md § "Failures in the table" - a failure no row holds is a row of its own after the statements
  @Test func aFailureNoRowHoldsIsARowOfItsOwn() {
    let message = "/Users/you/Games/Game.app holds an app with the id com.example.other"
    let drawn = Self.failingBeforeTheFirstStep([
      "code": "destination-taken", "message": .string(message),
    ])
    #expect(
      drawn.suffix(4) == [
        "          │", "   failed │  \(TableText.capitalised(message))", "          │",
        "──────────┴─ Failed after 0.1s (0 steps ran, 0 restored from cache)",
      ], "\(drawn)")
  }

  /// @see docs/cli/build.md § "Failures in the table" - a failure no row holds is a row of its own after the statements
  @Test func aFailureOfProblemsIsARowAProblemWithItsCheck() {
    let drawn = Self.failingBeforeTheFirstStep([
      "code": "problems", "message": "app.wap has 1 problem",
      "problems": [["check": "no-app-id", "severity": "error", "message": "the app has no id"]],
    ])
    #expect(drawn.contains("   failed │  The app has no id [no-app-id]"), "\(drawn)")
    #expect(!drawn.contains { $0.contains("1 problem") }, "\(drawn)")
  }

  /// @see docs/cli/build.md § "Failures in the table" - a failure is said where it happened
  @Test func aFailedStepIsNotSaidAgain() {
    var stream = TableStream()
    stream.statement(1, "RUN", ["RUN make"])
    stream.run(1, 1)
    stream.target = nil
    stream.start()
    let error: JSONValue = ["code": "step-failed", "message": "Exited with status 2", "run": 1]
    stream.reached(1)
    stream.ended(1, "failed", duration: 0.1, error: error)
    stream.event(
      "build-finished", after: 0,
      [
        "outcome": "failed", "duration": 0.1,
        "steps": ["ran": 0, "restored": 0, "failed": 1, "cancelled": 0], "error": error,
      ])
    let drawn = stream.drawn(.plain, .compact)
    #expect(drawn.filter { $0.contains("Exited with status 2") }.count == 1, "\(drawn)")
  }

  /// @see docs/cli/build.md § "Progress" - the first rows name the file
  @Test func theHeaderNamesTheFileGivenInFull() {
    var stream = TableStream()
    stream.target = nil
    stream.start(file: "/Users/you/game/app.wap")
    #expect(stream.drawn().first == "──────────┬─ Building app.wap")
  }
}
