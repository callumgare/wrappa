import Foundation
import Synchronization
import Wrappa

/// Writes a build's progress as one of the `--reporter`s does, from the builder's events
/// alone (docs/cli/build.md § "Reporters"): what `wrappa build` and `wrappa replay` print with.
///
/// ```swift
/// let settings = ReporterSettings(reporter, verbosity: verbose)
/// let reporter = makeBuildReporter(settings)
/// _ = try await wrappa.build(request) { event in reporter.event(event.json) }
/// await reporter.finish()  // on success, failure and cancellation alike
/// ```
protocol BuildReporter: Sendable {
  /// Takes one of the builder's events, as `wrappa-events/1` JSON
  /// (docs/formats/events.md § "The builder's events").
  func event(_ event: JSONValue)
  /// Ends the progress: what's final written, the terminal as it was (its cursor shown),
  /// before anything else is printed after it. Called once, however the build ended.
  func finish() async
  /// Clears what it redraws and stops, at once, for a line the CLI writes as it ends without
  /// waiting for the build (docs/cli/build.md § "Stopping a build"). False when it couldn't, and
  /// what it last wrote may not have ended its line.
  func abandon() -> Bool
}

extension BuildReporter {
  /// A reporter that never redraws ends each line it writes: nothing to clear.
  func abandon() -> Bool { true }
}

/// Where a reporter writes, and the terminal's size when it's one.
struct ReporterOutput: Sendable {
  var write: @Sendable (String) -> Void
  /// The terminal's columns and rows, or nil when it isn't one.
  var size: @Sendable () -> (width: Int, height: Int)?
  /// The descriptor written to, for showing the cursor again after a crash; nil for none.
  var descriptor: Int32?

  /// stderr, where `wrappa build` writes its progress (docs/cli/build.md § "Progress").
  static let standardError = ReporterOutput(
    write: writeToStandardError, size: { terminalSize(STDERR_FILENO) },
    descriptor: STDERR_FILENO)

  /// A terminal's size, or nil when the descriptor isn't one.
  static func terminalSize(_ descriptor: Int32) -> (width: Int, height: Int)? {
    var size = winsize()
    guard ioctl(descriptor, TIOCGWINSZ, &size) == 0, size.ws_col > 0 else { return nil }
    return (Int(size.ws_col), Int(size.ws_row > 0 ? size.ws_row : 24))
  }
}

/// What a reporter is asked for: which one, how much of the build, and how it's drawn.
struct ReporterSettings: Sendable {
  /// `pretty`, `plain`, `json` or `none`: never `auto`, resolved already.
  var reporter: Reporter
  var detail: BuildTable.Detail
  /// Whether `pretty` colours (docs/cli/build.md § "Colour in the table").
  var colour: Bool
  /// Whether the table is drawn in ASCII (docs/cli/build.md § "ASCII").
  var ascii: Bool
  var home: String?
  /// The folder the `.wap` file is found from, for links to it.
  var directory: String

  init(
    reporter: Reporter, detail: BuildTable.Detail, colour: Bool, ascii: Bool,
    home: String? = nil, directory: String = FileManager.default.currentDirectoryPath
  ) {
    self.reporter = reporter
    self.detail = detail
    self.colour = colour
    self.ascii = ascii
    self.home = home
    self.directory = directory
  }

  /// The settings `--reporter` and `-v`'s count ask for, in this process's environment:
  /// `auto` resolved by whether stderr is a terminal, colour by `NO_COLOR` and `TERM`, ASCII
  /// by the locale.
  init(
    _ reporter: Reporter, verbosity: Int,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    stderrIsTerminal: Bool = isatty(STDERR_FILENO) != 0
  ) {
    // docs/cli/build.md § "Reporters" - auto is pretty on a terminal, plain anywhere else.
    self.init(
      reporter: reporter.resolved(stderrIsTerminal: stderrIsTerminal, term: environment["TERM"]),
      detail: Self.detail(verbosity: verbosity), colour: Styled.enabled(environment),
      ascii: !Self.localeIsUTF8(environment), home: environment["HOME"] ?? NSHomeDirectory())
  }

  /// `-v`'s count as a detail level: none compact, one full, two or more debug
  /// (docs/cli/build.md § "Detail levels").
  static func detail(verbosity: Int) -> BuildTable.Detail {
    switch verbosity {
    case ...0: .compact
    case 1: .full
    default: .debug
    }
  }

  /// Whether the locale's character set is UTF-8 (docs/cli/build.md § "ASCII"): the locale named
  /// as the C library names it, `LC_ALL`, then `LC_CTYPE`, then `LANG`, the first set (none
  /// is `C`, which is ASCII), and its character set as the C library reads it.
  static func localeIsUTF8(_ environment: [String: String]) -> Bool {
    let name =
      ["LC_ALL", "LC_CTYPE", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty }
      ?? "C"
    if let locale = newlocale(LC_CTYPE_MASK, name, nil) {
      // This thread's locale alone, for as long as it's read.
      let previous = uselocale(locale)
      defer {
        uselocale(previous)
        freelocale(locale)
      }
      if let codeset = nl_langinfo(CODESET) { return isUTF8(String(cString: codeset)) }
    }
    // A name the C library doesn't know: its character set is what follows its `.`, or
    // the whole of it without one (`UTF-8`, as macOS sets `LC_CTYPE`).
    let codeset = name.split(separator: "@").first.map { part in
      part.split(separator: ".", maxSplits: 1).last ?? part
    }
    return codeset.map { isUTF8(String($0)) } ?? false
  }

  private static func isUTF8(_ codeset: String) -> Bool {
    codeset.lowercased().replacing("-", with: "") == "utf8"
  }

  /// The table's options for these settings, for `reporter`'s rows.
  func tableOptions(_ reporter: BuildTable.Reporter) -> BuildTable.Options {
    BuildTable.Options(reporter: reporter, detail: detail, home: home, directory: directory)
  }
}

/// The reporter `settings` ask for, writing to `output`.
func makeBuildReporter(_ settings: ReporterSettings, output: ReporterOutput = .standardError)
  -> any BuildReporter
{
  switch settings.reporter {
  case .auto, .pretty:
    PrettyReporter(settings: settings, output: output)
  case .plain:
    PlainReporter(settings: settings, write: output.write)
  case .json:
    // docs/cli/build.md § "Reporters" - one JSON object a line.
    LinesReporter(write: output.write) { [$0.jsonText] }
  case .none:
    LinesReporter(write: output.write) { _ in [] }
  }
}

/// A reporter that writes lines for each event as it comes: `json`'s and `none`'s.
final class LinesReporter: BuildReporter {
  private let lines: @Sendable (JSONValue) -> [String]
  private let write: @Sendable (String) -> Void
  /// Held while writing, so events' lines never interleave.
  private let writing = Mutex(())

  init(
    write: @escaping @Sendable (String) -> Void,
    lines: @escaping @Sendable (JSONValue) -> [String]
  ) {
    self.write = write
    self.lines = lines
  }

  func event(_ event: JSONValue) {
    let text = lines(event).map { $0 + "\n" }.joined()
    guard !text.isEmpty else { return }
    writing.withLock { _ in write(text) }
  }

  func finish() async {}
}

/// `--reporter plain`: the table's rows, each written once as it becomes final, never
/// redrawn, never cut to a width, never coloured (docs/cli/build.md § "The table as a log").
final class PlainReporter: BuildReporter {
  private struct State {
    var table: BuildTable
    var problemsWritten = false
  }

  private let state: Mutex<State>
  private let drawing: TableDrawing
  private let write: @Sendable (String) -> Void

  init(settings: ReporterSettings, write: @escaping @Sendable (String) -> Void) {
    state = Mutex(State(table: BuildTable(options: settings.tableOptions(.plain))))
    drawing = TableDrawing(width: nil, colour: false, ascii: settings.ascii)
    self.write = write
  }

  func event(_ event: JSONValue) {
    state.withLock { state in
      state.table.apply(event)
      var lines = state.table.takeFinishedRows().map { $0.drawn(drawing) }
      // docs/cli/build.md § "Failures in the table" - planning's errors, as `wrappa lint` prints
      // them, with no table.
      if state.table.isFinished, !state.problemsWritten {
        state.problemsWritten = true
        lines += state.table.problemLines
      }
      if !lines.isEmpty { write(lines.map { $0 + "\n" }.joined()) }
    }
  }

  func finish() async {}
}
