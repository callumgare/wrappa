import Foundation
import Wrappa

/// What `pretty` shows of a build, as a pure value: the table, drawn from the events applied
/// to it, and the terminal's live rows (docs/cli/build.md § "Reporters"). Each frame says what
/// bytes to write at a time; the reporter that writes them, its clock and the terminal's
/// size are `PrettyReporter`'s, or a cast's.
struct PrettyScreen: Sendable {
  private(set) var table: BuildTable
  private(set) var region = LiveRegion()
  /// How rows are drawn: a column narrower than the terminal (so a character the terminal
  /// counts wider than wrappa does never wraps a row), colour and ASCII.
  private(set) var drawing: TableDrawing
  /// The terminal's size.
  private(set) var width: Int
  private(set) var height: Int
  /// Whether `build-finished`'s problems (a planning failure's) are written yet.
  private var problemsWritten = false

  init(table: BuildTable, width: Int, height: Int, colour: Bool, ascii: Bool) {
    self.table = table
    drawing = TableDrawing(width: Self.rowWidth(width), colour: colour, ascii: ascii)
    self.width = max(width, 1)
    self.height = max(height, 1)
  }

  /// The columns a row is cut to: one fewer than the terminal's.
  static func rowWidth(_ width: Int) -> Int { max(width - 1, 1) }

  /// Whether the last frame drew live rows, whose spinners and times move on, so the
  /// screen is drawn again even with no new event.
  var isLive: Bool { !region.lines.isEmpty }

  mutating func apply(_ event: JSONValue) {
    table.apply(event)
  }

  /// The terminal's new size: the live rows are drawn at it from the next frame, and the
  /// finished rows left as they were (docs/cli/build.md § "The table's layout").
  mutating func resize(width: Int, height: Int) {
    drawing.width = Self.rowWidth(width)
    self.width = max(width, 1)
    self.height = max(height, 1)
  }

  /// The bytes that bring the screen up to `now`, or nil when it shows that already.
  mutating func frame(at now: Date) -> String? {
    let finished = finishedLines(now)
    let live = table.liveRows().map { $0.drawn(drawing, now: now) }
    return region.frame(finished: finished, live: live, width: width, height: height)
  }

  /// The last bytes, once the build has ended (or the reporter is stopped): what's final
  /// written, and the cursor shown again. A build that ended without its last events
  /// (stopped, or the builder threw) leaves its live rows written for good, as they were.
  mutating func end(at now: Date) -> String {
    var finished = finishedLines(now)
    if !table.isFinished { finished += table.liveRows().map { $0.drawn(drawing, now: now) } }
    return region.end(finished: finished, width: width, height: height)
  }

  /// The bytes that clear the live rows and show the cursor again, for the CLI to write a line
  /// of its own where they were, as when a second signal ends it at once.
  mutating func clear() -> String {
    region.end(finished: [], width: width, height: height)
  }

  /// The rows final since the last frame, and once the build has finished, the problems no
  /// table holds (docs/cli/build.md § "Failures in the table").
  private mutating func finishedLines(_ now: Date) -> [String] {
    var lines = table.takeFinishedRows().map { $0.drawn(drawing, now: now) }
    if table.isFinished, !problemsWritten {
      problemsWritten = true
      lines += table.problemLines
    }
    return lines
  }
}
