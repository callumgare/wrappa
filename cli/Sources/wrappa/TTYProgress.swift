import Foundation
import Synchronization
import Wrappa

/// What `--reporter pretty` shows: the steps running, each with its time so far and the
/// last lines it wrote, and beneath it a download's progress or a wait for a lock. A
/// step that ends, and a warning, leaves the view as a line printed above it, for good
/// (docs/cli.md § "Progress"). Pure, so it's tested without a terminal.
struct TTYView {
  struct Running {
    /// What it's known by: a step's number, or another's line.
    var key: String
    /// Its label, then it as written, coloured.
    var title: Styled
    var started: Date
    var tail: [String] = []
    var status: String?
  }

  /// The last lines of a running step's output shown, as Docker shows.
  static let tailLength = 6

  var started: Date?
  var running: [Running] = []
  var signing: (identity: String, started: Date)?
  var status: String?
  var installed: String?
  var finished = false
  var labeller = Labeller()
  /// Whether statements are coloured as written (docs/cli.md § "Progress").
  var colour = false

  /// Takes in an event; returns the lines to print above the view, for good. One case an
  /// event kind.
  mutating func apply(  // swiftlint:disable:this cyclomatic_complexity
    _ kind: BuildEvent.Kind, _ fields: [String: JSONValue], at time: Date
  ) -> [String] {
    switch kind {
    case .buildStarted:
      started = time
    case .statementStarted:
      // One worked out while planning goes above the view, when it's finished.
      guard let statement = StatementRef(fields["statement"]), !statement.planned else { break }
      running.append(Running(key: statement.key, title: title(statement), started: time))
    case .statementFinished:
      guard let statement = StatementRef(fields["statement"]) else { break }
      if statement.planned {
        let settled = PlainProgress.settled(fields).map { "  \($0)" } ?? ""
        return [("=> " + title(statement) + settled).drawn(colour: colour)]
      }
      guard let index = running.firstIndex(where: { $0.key == statement.key }) else { break }
      let ended = running.remove(at: index)
      return [("=> " + ended.title + "  " + PlainProgress.outcome(fields)).drawn(colour: colour)]
    case .output:
      let source = fields["source"]
      let line = Self.cleaned(fields["line"]?.stringValue ?? "")
      if let statement = StatementRef(source?["statement"]),
        let index = running.firstIndex(where: { $0.key == statement.key })
      {
        append(line, to: index)
      } else if !running.isEmpty {
        // A started process's line, shown with the step running now.
        let name = source?["process"]?.stringValue.map { "[\($0)] " } ?? ""
        append(name + line, to: running.count - 1)
      }
    case .downloadProgress:
      setStatus("downloading " + PlainProgress.download(fields))
    case .lockWaiting:
      setStatus("waiting for " + PlainProgress.lockWaiting(fields))
    case .lockTaken:
      setStatus(nil)
    case .warning:
      return [PlainProgress.warning(fields)]
    case .signingStarted:
      signing = (fields["identity"]?.stringValue ?? "ad hoc", time)
    case .signingFinished:
      let took = signing.map { " " + Format.duration(time.timeIntervalSince($0.started)) } ?? ""
      signing = nil
      return ["=> signed (\(fields["identity"]?.stringValue ?? "ad hoc"))\(took)"]
    case .installed:
      installed = fields["path"]?.stringValue
    case .buildFinished:
      finished = true
      running = []
      signing = nil
      status = nil
      let duration = Format.duration(fields["duration"]?.numberValue ?? 0)
      switch fields["outcome"]?.stringValue {
      case "succeeded":
        return ["Built \(installed.map { "\($0) " } ?? "")in \(duration)"]
      case let outcome?:
        return ["Build \(outcome) after \(duration)"]
      case nil:
        return ["Build finished after \(duration)"]
      }
    default:
      break
    }
    return []
  }

  /// A statement's line: its label, then it as written, which alone is coloured.
  private mutating func title(_ statement: StatementRef) -> Styled {
    Styled(Self.cleaned(labeller.label(statement)) + " ")
      + Styled.statement(Self.cleaned(statement.written))
  }

  /// The view's lines at a time, for a terminal `width` columns wide and `height` rows
  /// high: each cut to fit a row, and the lines cut from the top (after the header) to
  /// fit the rows, so a redraw can always reach the view's first line.
  func lines(at now: Date, width: Int, height: Int) -> [String] {
    guard !finished else { return [] }
    let columns = max(width - 1, 10)
    var lines = [Styled("[+] Building \(Format.duration(now.timeIntervalSince(started ?? now)))")]
    for step in running {
      lines.append(
        Self.withTime("=> " + step.title, now.timeIntervalSince(step.started), columns: columns))
      lines += step.tail.map { Styled("=> => # " + $0) }
      if let status = step.status { lines.append(Styled("=> => " + status)) }
    }
    if let signing {
      lines.append(
        Self.withTime(
          Styled("=> signing (\(signing.identity))"), now.timeIntervalSince(signing.started),
          columns: columns))
    }
    if let status { lines.append(Styled("=> " + status)) }
    lines = lines.map { $0.cut(to: columns) }
    let rows = max(height - 1, 2)
    if lines.count > rows {
      lines = [lines[0]] + lines.suffix(rows - 1)
    }
    return lines.map { $0.drawn(colour: colour) }
  }

  private mutating func append(_ line: String, to index: Int) {
    running[index].tail.append(line)
    if running[index].tail.count > Self.tailLength {
      running[index].tail.removeFirst(running[index].tail.count - Self.tailLength)
    }
  }

  /// A download's progress or a wait, beneath the step running now, or the view's own.
  private mutating func setStatus(_ text: String?) {
    if running.isEmpty { status = text } else { running[running.count - 1].status = text }
  }

  /// A line with a time at the row's right: `=> #5 [game 3/7] RUN ./x.sh     3.2s`.
  static func withTime(_ text: Styled, _ seconds: Double, columns: Int) -> Styled {
    let time = Format.duration(seconds)
    let room = columns - time.count - 1
    let shown = text.cut(to: max(room, 1))
    return shown + String(repeating: " ", count: max(columns - shown.text.count - time.count, 1))
      + time
  }

  /// A line of output as it can be drawn: no terminal escapes, no control characters, a
  /// tab as spaces.
  static func cleaned(_ line: String) -> String {
    let unescaped = line.replacing(/\x{1B}\[[0-9;?]*[ -\/]*[@-~]/, with: "")
      .replacing(/\x{1B}\][^\x{07}\x{1B}]*(\x{07}|\x{1B}\\)?/, with: "")
    return String(
      String.UnicodeScalarView(
        unescaped.unicodeScalars.flatMap { scalar -> [Unicode.Scalar] in
          if scalar == "\t" { return [" ", " "] }
          return scalar.value < 0x20 || scalar.value == 0x7F ? [] : [scalar]
        }))
  }
}

/// `--reporter pretty`: the view, redrawn in place on stderr a few times a second, the
/// lines that leave it printed above it (docs/cli.md § "Progress").
final class TTYProgress: ProgressPrinter {
  private struct State {
    var view = TTYView()
    var pending: [String] = []
    /// The rows the view took when last drawn, which the next draw goes back up over.
    var drawn = 0
    var done = false
  }

  private let state = Mutex(State())
  private let ticker = Mutex<Task<Void, Never>?>(nil)
  private let write: @Sendable (String) -> Void
  private let size: @Sendable () -> (width: Int, height: Int)
  /// How often the view is redrawn; nil for only when asked (tests).
  private let tick: Duration?

  init(
    write: @escaping @Sendable (String) -> Void = writeToStandardError,
    size: @escaping @Sendable () -> (width: Int, height: Int) = TTYProgress.terminalSize,
    tick: Duration? = .milliseconds(100), colour: Bool = false
  ) {
    state.withLock { $0.view.colour = colour }
    self.write = write
    self.size = size
    self.tick = tick
  }

  func event(_ event: BuildEvent) {
    apply(event.kind, event.fields, at: event.time)
  }

  func apply(_ kind: BuildEvent.Kind, _ fields: [String: JSONValue], at time: Date) {
    state.withLock { state in
      state.pending += state.view.apply(kind, fields, at: time)
    }
    startTicking()
  }

  func finish() async {
    let task = ticker.withLock { task in
      defer { task = nil }
      return task
    }
    task?.cancel()
    await task?.value
    state.withLock { $0.done = true }
    draw(final: true)
  }

  /// Draws the view: back up over the rows it took, clear them, print what's left the
  /// view, then the view. One write, so a frame is never seen half drawn.
  func draw(final: Bool = false) {
    let (width, height) = size()
    state.withLock { state in
      guard !state.done || final else { return }
      let lines = final ? [] : state.view.lines(at: Date(), width: width, height: height)
      var frame = state.drawn > 0 ? "\u{1B}[\(state.drawn)A\r\u{1B}[J" : ""
      for line in state.pending + lines { frame += line + "\n" }
      state.pending = []
      state.drawn = lines.count
      if !frame.isEmpty { write(frame) }
    }
  }

  private func startTicking() {
    guard let tick else { return }
    ticker.withLock { task in
      guard task == nil, !state.withLock({ $0.done }) else { return }
      task = Task { [weak self] in
        while !Task.isCancelled {
          self?.draw()
          try? await Task.sleep(for: tick)
        }
      }
    }
  }

  /// The terminal's size, from stderr; 80 by 24 when it can't be read.
  @Sendable static func terminalSize() -> (width: Int, height: Int) {
    var size = winsize()
    guard ioctl(STDERR_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 else { return (80, 24) }
    return (Int(size.ws_col), Int(size.ws_row))
  }
}
