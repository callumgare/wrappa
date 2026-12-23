import Foundation
import Wrappa

/// `wrappa build`'s table, drawn from the builder's events alone: events in, rows out
/// (docs/cli/build.md § "Progress"). A pure value: it does no I/O and reads no clock, so a live build
/// and a recorded `--reporter json` log draw the same table.
///
/// A reporter applies each event as it comes (`apply`), then writes the rows that are final
/// (`takeFinishedRows`), each once, and `pretty` redraws the rows of what's still going on
/// (`liveRows`) each frame:
///
/// ```swift
/// var table = BuildTable(options: .init(reporter: .pretty, detail: .compact, home: home))
/// table.apply(event.json)
/// let drawing = TableDrawing(width: columns, colour: true, ascii: false)
/// for row in table.takeFinishedRows() { write(row.drawn(drawing, now: now)) }
/// redraw(table.liveRows().map { $0.drawn(drawing, now: now) })
/// ```
///
/// `plain` reads only `takeFinishedRows`, which for it hold a step's output and triggers as
/// they arrive (docs/cli/build.md § "The table as a log").
struct BuildTable {
  /// Which reporter the rows are for: `pretty` redraws what's running, `plain` never redraws.
  enum Reporter: Sendable { case pretty, plain }

  /// How much of the build the table shows (docs/cli/build.md § "Detail levels").
  enum Detail: Int, Sendable, Comparable {
    case compact, full, debug
    static func < (left: Detail, right: Detail) -> Bool { left.rawValue < right.rawValue }
  }

  struct Options: Sendable {
    var reporter: Reporter
    var detail: Detail
    /// The person's home folder, which a path under starts `~/`.
    var home: String?
    /// The folder the `.wap` file `build-started` names is found from, for links to it.
    var directory: String

    init(
      reporter: Reporter, detail: Detail, home: String? = nil,
      directory: String = FileManager.default.currentDirectoryPath
    ) {
      self.reporter = reporter
      self.detail = detail
      self.home = home
      self.directory = directory
    }
  }

  /// What the table knows of a run it's reached.
  struct RunState {
    var reachedAt: Date
    var ends: Bool
    var muted: Bool
    var depth: Int
    /// Whether it's drawn at this detail level.
    var visible: Bool
    var block: Bool
    var outcome: String?
    var duration: Double = 0
    var error: JSONValue?
    /// Whether its first rows are written already: `plain`'s, at its first line of output,
    /// or a step's, when a stage it needs is built in it.
    var headed = false
    var headedForChild = false
    /// The table's row count at its first row, for its `END` (docs/cli/build.md § "Blocks in the table").
    var firstRow = 0
    /// A `FOR`'s round last headed.
    var round: Int?
    var log: OutputLog
    /// Labels said from when it's reached: why it ran, the plan's warnings.
    var startLabels: [[TableSpan]] = []
    /// Labels said once known: a wait, a download, a layer kept, a warning.
    var endLabels: [[TableSpan]] = []
    /// compact's warnings, each a row of its own.
    var warningRows: [[TableSpan]] = []
    var waiting: String?
    var waitingSince: Date?
    /// Its downloads going on, by URL, each its progress, in the order they started.
    var downloading: [(url: String, text: String)] = []
    var keepingSince: Date?
    /// A cap said once it's ended: a layer's keeping cancelled.
    var cap: [TableSpan]?
    /// Whether all its rows are written.
    var written = false
    /// Whether it's left out of compact only as it isn't a step (a `START`, a `MOUNT`), so
    /// drawn after all should it fail.
    var hiddenInCompact = false
  }

  /// A process a `START` began, while it lives (docs/cli/build.md § "A started process's output").
  struct ProcessState {
    var run: Int
    var name: String
    var command: String
    var since: Date
    var depth: Int
    var log: OutputLog
  }

  /// Signing or installing, while it runs.
  struct Phase {
    var text: String
    var since: Date
  }

  let options: Options
  var plan: TablePlan?
  var file = ""
  var target: String?
  var inputs: [String: JSONValue] = [:]
  /// Whether the build restores and keeps layers (`build-started`'s `cache`).
  var cacheOn = true
  var runs: [Int: RunState] = [:]
  /// Runs ended (or reached, with nothing to run) whose rows aren't written yet, as a layer
  /// may still be kept after one, in the run order.
  var pending: [Int] = []
  /// Steps running, innermost last.
  var running: [Int] = []
  /// compact's restored steps of one stage, not yet written.
  var cached: (stage: String?, count: Int)?
  var processes: [Int: ProcessState] = [:]
  var restoring: (run: Int, since: Date)?
  /// debug's notes of layers restored before their stage's row is drawn, by its run.
  var restoredLater: [Int: String] = [:]
  /// Layers kept after a step whose rows are written already.
  var keeping: [Int: Date] = [:]
  var phase: Phase?
  var finished: [TableRow] = []
  /// How many rows pretty's table has, for an `END`'s distance from its block's first row.
  var rowCount = 0
  /// Each step that ran and how long it took, for debug's `Slowest steps`.
  var stepTimes: [(run: Int, duration: Double)] = []
  var signedOrInstalled = false
  /// Whether a started process's row, signing's or installing's has shown a failure.
  var failureShown = false
  /// The runs whose failure a row has drawn, in its cap.
  var failuresDrawn = Set<Int>()
  /// Where the app is installed, as `installing-started` says.
  var installPath: String?
  /// The identity signing uses, as `signing-started` says: `nil` is ad hoc.
  var signingIdentity: String?
  /// A failure no table holds, printed as `wrappa lint` prints problems.
  var problemLines: [String] = []
  var isFinished = false
  /// The plan's warnings shown, by their index in it.
  var planWarningsShown = Set<Int>()
  /// The stages with a step restored, by their runs, and those with a step reached.
  var stagesRestored = Set<Int>()
  var stagesStepped = Set<Int>()
  /// Each run's statement rows, highlighted once, as `pretty` redraws them each frame.
  let rowCache = RowCache()

  init(options: Options) {
    self.options = options
  }

  var isFull: Bool { options.detail >= .full }
  var isDebug: Bool { options.detail == .debug }
  var isPlain: Bool { options.reporter == .plain }
  /// How many lines a run keeps: every one, for debug's pretty table, which shows them all
  /// once it ends; otherwise as many as a failure shows. plain writes them as they come.
  var lineLimit: Int? { isDebug && !isPlain ? nil : Self.failureLines }
  var shortening: TableRow.Shortening {
    switch options.detail {
    case .compact: .always
    case .full: .whenTooWide
    case .debug: .never
    }
  }

  /// The rows that are final since the last call, in order, each given once.
  mutating func takeFinishedRows() -> [TableRow] {
    defer { finished = [] }
    return finished
  }

  /// Applies one of the builder's events, as `wrappa-events/1` JSON
  /// (docs/formats/events.md § "The builder's events"). A kind it doesn't know is ignored.
  mutating func apply(_ event: JSONValue) {
    guard let kind = event["kind"]?.stringValue, !isFinished else { return }
    let time =
      Self.timed.contains(kind)
      ? Self.date(event["time"]?.stringValue) ?? Date(timeIntervalSince1970: 0)
      : Date(timeIntervalSince1970: 0)
    switch kind {
    case "build-started": started(event)
    case "build-planned": planned(event)
    case "statement-reached": reached(event, at: time)
    case "statement-ended": ended(event)
    case "output": output(event)
    case "output-dropped": dropped(event)
    case "signal-triggered": triggered(event)
    case "process-ended": processEnded(event)
    case "warning": warned(event)
    case "build-finished": buildFinished(event)
    default: applyNote(kind, event, at: time)
    }
  }

  /// The kinds whose time the table reads: when something it times started.
  static let timed: Set<String> = [
    "statement-reached", "layer-restoring-started", "layer-keeping-started", "lock-waiting",
    "lock-taken", "signing-started", "installing-started",
  ]

  /// What happens around a step, and after the last: layers, downloads, waits, signing and
  /// installing.
  private mutating func applyNote(_ kind: String, _ event: JSONValue, at time: Date) {
    switch kind {
    case "layer-restoring-started", "layer-restoring-finished",
      "layer-keeping-started", "layer-keeping-finished":
      layer(kind, event, at: time)
    case "download-started", "download-progress", "download-finished": download(kind, event)
    case "lock-waiting", "lock-taken", "lock-given-up": lock(kind, event, at: time)
    case "signing-started", "signing-finished", "installing-started", "installing-finished":
      signingOrInstalling(kind, event, at: time)
    default: break
    }
  }

  static func date(_ text: String?) -> Date? {
    guard let text else { return nil }
    return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
      ?? (try? Date(text, strategy: Date.ISO8601FormatStyle()))
  }

  // MARK: Writing rows

  /// Rows made final, after compact's restored steps waiting before them.
  mutating func append(_ rows: [TableRow], counted: Int? = nil) {
    flushCached()
    finished += rows
    rowCount += counted ?? rows.count
  }

  mutating func flushCached() {
    guard let group = cached else { return }
    cached = nil
    finished.append(cachedRow(group))
    rowCount += 1
  }

  /// Writes the rows of every run waiting for its rows to be final.
  mutating func flushPending() {
    let waiting = pending
    pending = []
    for id in waiting { writeFinal(id) }
  }

  mutating func writeFinal(_ id: Int) {
    guard var state = runs[id], !state.written else { return }
    let rows = finalRows(id, state)
    if state.headed {
      append(tailRows(id, state), counted: state.headedForChild ? nil : rows.count)
    } else {
      append(rows)
    }
    if !isFull { append(state.warningRows.map { row($0) }) }
    if state.outcome == "failed" { failuresDrawn.insert(id) }
    state.written = true
    // Its lines are drawn: none is read again.
    state.log = OutputLog(limit: 0)
    runs[id] = state
  }

  func row(_ spans: [TableSpan], status: TableRow.Status = .none) -> TableRow {
    TableRow(status: status, spans: spans, shortening: shortening)
  }

  var blankRow: TableRow { TableRow() }
}

/// Rows worked out once and drawn again: a run's statement rows, by run and how they're drawn.
/// A reference, so the table's value semantics hold what it holds whatever copy fills it.
final class RowCache: @unchecked Sendable {
  private var rows: [String: [TableRow]] = [:]
  private let lock = NSLock()

  func rows(_ key: String, _ make: () -> [TableRow]) -> [TableRow] {
    lock.lock()
    defer { lock.unlock() }
    if let found = rows[key] { return found }
    let made = make()
    rows[key] = made
    return made
  }
}
