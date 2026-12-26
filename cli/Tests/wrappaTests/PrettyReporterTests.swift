import Foundation
import Synchronization
import Testing
import WrappaExtensionKit

@testable import WrappaCLI

/// What `pretty` writes to the terminal: its live rows redrawn in place, beneath the rows
/// already final.
/// @see docs/cli/build.md § "Progress" - only the rows of what's running are redrawn
@Suite struct LiveRegionTests {
  static let begin = "\u{1B}[?2026h"
  static let end = "\u{1B}[?2026l"
  static let hide = "\u{1B}[?25l"
  static let show = "\u{1B}[?25h"

  /// The cursor is hidden while it draws, each redraw
  /// inside synchronized output.
  @Test func theFirstFrameHidesTheCursorAndWritesItsRows() {
    var region = LiveRegion()
    let bytes = region.frame(finished: ["done"], live: ["a", "b"], width: 80, height: 24)
    #expect(bytes == Self.begin + Self.hide + "done\na\nb\n" + Self.end)
  }

  @Test func aFrameGoesBackOverTheLiveRowsAndAppendsWhatFinished() {
    var region = LiveRegion()
    _ = region.frame(finished: [], live: ["a", "b"], width: 80, height: 24)
    // Growth: up over the two rows drawn, then the finished row and three live ones.
    let grown = region.frame(finished: ["x"], live: ["a", "b", "c"], width: 80, height: 24)
    #expect(grown == Self.begin + "\u{1B}[2F\u{1B}[J" + "x\na\nb\nc\n" + Self.end)
    // Shrink: up over the three, the one left.
    let shrunk = region.frame(finished: [], live: ["c"], width: 80, height: 24)
    #expect(shrunk == Self.begin + "\u{1B}[3F\u{1B}[J" + "c\n" + Self.end)
    // None left: up over the one, nothing drawn.
    let gone = region.frame(finished: ["y"], live: [], width: 80, height: 24)
    #expect(gone == Self.begin + "\u{1B}[1F\u{1B}[J" + "y\n" + Self.end)
  }

  @Test func anUnchangedScreenWritesNothing() {
    var region = LiveRegion()
    #expect(region.frame(finished: [], live: [], width: 80, height: 24) == nil)
    _ = region.frame(finished: [], live: ["a"], width: 80, height: 24)
    #expect(region.frame(finished: [], live: ["a"], width: 80, height: 24) == nil)
  }

  /// Running rows taller than the terminal are cut to its
  /// height, keeping the bottom ones.
  @Test func liveRowsTallerThanTheTerminalAreClippedToItsHeight() {
    var region = LiveRegion()
    let bytes = region.frame(
      finished: [], live: ["1", "2", "3", "4", "5"], width: 80, height: 3)
    // Two rows above the cursor's: the last two, the running step's end.
    #expect(bytes == Self.begin + Self.hide + "4\n5\n" + Self.end)
    let next = region.frame(finished: [], live: ["1", "2", "3", "4", "6"], width: 80, height: 3)
    #expect(next == Self.begin + "\u{1B}[2F\u{1B}[J" + "4\n6\n" + Self.end)
  }

  /// When the terminal is resized, the running rows are
  /// redrawn at its new width.
  @Test func aNarrowedTerminalsReflowedRowsAreGoneBackOver() {
    var region = LiveRegion()
    let row = String(repeating: "x", count: 10)
    _ = region.frame(finished: [], live: [row, row], width: 10, height: 24)
    // At 5 columns each row the terminal reflowed takes two, and the rows are drawn again
    // though they're the same.
    let bytes = region.frame(finished: [], live: ["short"], width: 5, height: 24)
    #expect(bytes == Self.begin + "\u{1B}[4F\u{1B}[J" + "short\n" + Self.end)
  }

  @Test func endClearsTheLiveRowsAndShowsTheCursor() {
    var region = LiveRegion()
    _ = region.frame(finished: [], live: ["a", "b"], width: 80, height: 24)
    let bytes = region.end(finished: ["footer"], width: 80, height: 24)
    #expect(bytes == Self.begin + "\u{1B}[2F\u{1B}[J" + "footer\n" + Self.show + Self.end)
    #expect(!region.cursorHidden)
  }

  @Test func aRowsEscapesTakeNoColumns() {
    let row = "\u{1B}[2m│\u{1B}[0m \u{1B}]8;;file:///a\u{1B}\\link\u{1B}]8;;\u{1B}\\"
    #expect(LiveRegion.visibleWidth(row) == 6)
    #expect(LiveRegion.rows(row, width: 3) == 2)
    // A colon in SGR's parameters (an underline's style), an OSC ended by BEL, and an
    // escape that isn't a CSI or OSC.
    #expect(LiveRegion.withoutEscapes("\u{1B}[4:3mab\u{1B}[0m") == "ab")
    #expect(LiveRegion.withoutEscapes("\u{1B}]0;title\u{07}ab") == "ab")
    #expect(LiveRegion.withoutEscapes("\u{1B}(Bab\u{1B}7") == "ab")
  }

  @Test func aRowAsWideAsTheTerminalTakesOneRow() {
    #expect(LiveRegion.rows(String(repeating: "x", count: 10), width: 10) == 1)
    #expect(LiveRegion.rows(String(repeating: "x", count: 11), width: 10) == 2)
    #expect(LiveRegion.rows("", width: 10) == 1)
  }

  /// A wide character that doesn't fit at the end of a row starts the next, as a terminal
  /// places it.
  @Test func wideCharactersArePlacedAsATerminalPlacesThem() {
    // Nine columns, then a two-column character: it goes to the second row.
    #expect(LiveRegion.rows(String(repeating: "x", count: 9) + "界", width: 10) == 2)
    // Five two-column characters fill ten columns exactly.
    #expect(LiveRegion.rows("界界界界界", width: 10) == 1)
    // Three, at five columns: two a row, the third on a second row.
    #expect(LiveRegion.rows("界界界", width: 5) == 2)
  }
}

/// `pretty`'s writing: a frame a tick, the terminal's size, and the cursor shown again
/// however it ends.
/// @see docs/cli/build.md § "Reporters"
@Suite struct PrettyReporterTests {
  /// What a reporter wrote, each write apart, and the size it's told the terminal is.
  final class Terminal: Sendable {
    let writes = Mutex<[String]>([])
    let size = Mutex((width: 80, height: 24))

    var output: ReporterOutput {
      ReporterOutput(
        write: { text in self.writes.withLock { $0.append(text) } },
        size: { self.size.withLock { $0 } }, descriptor: nil)
    }
    var written: String { writes.withLock { $0.joined() } }
  }

  static let settings = ReporterSettings(
    reporter: .pretty, detail: .compact, colour: false, ascii: false, home: "/Users/you",
    directory: "/Users/you/game")

  static func reporter(_ terminal: Terminal, at time: Date) -> PrettyReporter {
    PrettyReporter(settings: settings, output: terminal.output, clock: { time }, tick: nil)
  }

  /// A step that writes three lines and goes on running.
  static func running() -> TableStream {
    var stream = TableStream.stage("RUN ./install.sh")
    stream.start()
    stream.reached(1)
    stream.reached(2)
    stream.output(2, "one")
    stream.output(2, "two")
    stream.output(2, "three")
    return stream
  }

  /// It redraws at most 20 times a second, so a burst of
  /// output is drawn once.
  @Test func aBurstOfEventsIsDrawnOnceAFrame() {
    let terminal = Terminal()
    let stream = Self.running()
    let reporter = Self.reporter(terminal, at: stream.time(after: 0))
    for event in stream.events { reporter.event(event) }
    #expect(terminal.writes.withLock { $0.isEmpty })
    reporter.draw()
    reporter.draw()
    #expect(terminal.writes.withLock { $0.count } == 1)
    #expect(terminal.written.contains("RUN ./install.sh"))
    #expect(terminal.written.contains("three"))
  }

  /// @see docs/cli/build.md § "Progress"
  @Test func theSpinnerTurnsWithTheClock() {
    let terminal = Terminal()
    let stream = Self.running()
    let now = Mutex(stream.time(after: 0))
    let reporter = PrettyReporter(
      settings: Self.settings, output: terminal.output, clock: { now.withLock { $0 } },
      tick: nil)
    for event in stream.events { reporter.event(event) }
    reporter.draw()
    now.withLock { $0 += 0.1 }
    reporter.draw()
    #expect(terminal.writes.withLock { $0.count } == 2)
  }

  /// When the terminal is resized, the running rows are
  /// redrawn at its new width; the rows already written are left as they were.
  @Test func aResizeRedrawsTheLiveRowsAtTheNewWidth() {
    let terminal = Terminal()
    var stream = Self.running()
    stream.output(2, String(repeating: "x", count: 70))
    let reporter = Self.reporter(terminal, at: stream.time(after: 0))
    for event in stream.events { reporter.event(event) }
    reporter.draw()
    terminal.size.withLock { $0 = (width: 40, height: 24) }
    reporter.resized()
    let frames = terminal.writes.withLock { $0 }
    #expect(frames.count == 2)
    let lines = LiveRegion.withoutEscapes(frames.last ?? "").split(separator: "\n")
    #expect(lines.allSatisfy { DisplayWidth.of($0) <= 40 })
    #expect(lines.contains { $0.hasSuffix("…") })
    // The header, final already, isn't written again.
    #expect(!(frames.last ?? "").contains("Building"))
  }

  /// The cursor, hidden while the rows are drawn, is shown again at the end: after a build
  /// that succeeded, one that failed, and one stopped partway (cancelled, its events cut
  /// short), whose running rows are left written.
  /// @see docs/cli/build.md § "Reporters" - pretty leaves the terminal as it found it, its cursor shown,
  /// however wrappa ends
  @Test(arguments: ["succeeded", "failed", "cancelled"])
  func theCursorIsShownAgainHoweverItEnds(_ ending: String) async {
    let terminal = Terminal()
    var stream = Self.running()
    switch ending {
    case "succeeded":
      stream.ended(2)
      stream.ended(1)
      stream.finish()
    case "failed":
      stream.ended(2, "failed", error: ["message": "Exited with status 1"])
      stream.ended(1, "failed")
      stream.finish("failed")
    default: break
    }
    let reporter = Self.reporter(terminal, at: stream.time(after: 0))
    for event in stream.events.prefix(stream.events.count - (ending == "cancelled" ? 0 : 3)) {
      reporter.event(event)
    }
    reporter.draw()
    for event in stream.events.suffix(ending == "cancelled" ? 0 : 3) { reporter.event(event) }
    await reporter.finish()
    let written = terminal.written
    #expect(written.contains(LiveRegionTests.hide))
    #expect(written.hasSuffix(LiveRegionTests.show + LiveRegionTests.end))
    if ending == "cancelled" {
      let last = terminal.writes.withLock { $0.last ?? "" }
      #expect(last.contains("RUN ./install.sh") && last.contains("three"))
    }
    // Nothing more once it's ended.
    reporter.event(stream.events[0])
    reporter.draw()
    #expect(terminal.written == written)
  }

  /// The real ticker draws a frame each tick while a step runs, and stops once `finish`
  /// is called, or once nothing moves.
  @Test func theTickerDrawsUntilFinished() async throws {
    let terminal = Terminal()
    let stream = Self.running()
    // The build's time, moving on from its last event as the test runs.
    let base = stream.time(after: 0)
    let began = Date()
    let reporter = PrettyReporter(
      settings: Self.settings, output: terminal.output,
      clock: { base.addingTimeInterval(Date().timeIntervalSince(began)) },
      tick: .milliseconds(5))
    for event in stream.events { reporter.event(event) }
    let clock = ContinuousClock()
    let started = clock.now
    while terminal.writes.withLock({ $0.count }) < 3, clock.now - started < .seconds(10) {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(terminal.writes.withLock { $0.count } >= 3)
    await reporter.finish()
    let count = terminal.writes.withLock { $0.count }
    // A late event starts nothing.
    reporter.event(stream.events[0])
    try await Task.sleep(for: .milliseconds(50))
    #expect(terminal.writes.withLock { $0.count } == count)
  }

  @Test func theTickerStopsWhenNothingMoves() async throws {
    let terminal = Terminal()
    var stream = Self.running()
    stream.ended(2)
    stream.ended(1)
    stream.finish()
    let reporter = PrettyReporter(
      settings: Self.settings, output: terminal.output, clock: { Date() },
      tick: .milliseconds(5))
    for event in stream.events { reporter.event(event) }
    // On a busy Mac a tick may come while the events are still being given, and draw them so
    // far: what's tested is that the drawing stops, which a ticker still going never does.
    var count = -1
    let clock = ContinuousClock()
    let started = clock.now
    while clock.now - started < .seconds(10) {
      let now = terminal.writes.withLock { $0.count }
      if now > 0, now == count { break }
      count = now
      try await Task.sleep(for: .milliseconds(200))
    }
    #expect(count > 0)
    #expect(terminal.writes.withLock { $0.count } == count)
    await reporter.finish()
  }
}

/// The table's drawn in ASCII when the locale's character set isn't UTF-8.
/// @see docs/cli/build.md § "Reporters"
@Suite struct LocaleTests {
  @Test func theLocalesCharacterSetIsRead() {
    #expect(ReporterSettings.localeIsUTF8(["LANG": "en_US.UTF-8"]))
    // As macOS's Terminal sets it, with no language.
    #expect(ReporterSettings.localeIsUTF8(["LC_CTYPE": "UTF-8"]))
    #expect(ReporterSettings.localeIsUTF8(["LC_ALL": "", "LC_CTYPE": "UTF-8", "LANG": "C"]))
    #expect(!ReporterSettings.localeIsUTF8(["LC_ALL": "C", "LANG": "en_US.UTF-8"]))
    #expect(!ReporterSettings.localeIsUTF8(["LANG": "en_US.ISO8859-1"]))
    #expect(!ReporterSettings.localeIsUTF8([:]))
  }
}
