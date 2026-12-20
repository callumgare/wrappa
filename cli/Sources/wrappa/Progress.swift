import ArgumentParser
import Foundation
import Synchronization
import Wrappa

/// How `wrappa build` shows its progress, on stderr: its `--reporter`
/// (docs/cli.md § "Reporters").
enum Reporter: String, ExpressibleByArgument, CaseIterable {
  case auto, pretty, plain, json, none

  /// The reporter to print with: `auto` is `pretty` on a terminal whose `TERM` isn't
  /// `dumb`, and `plain` anywhere else (docs/cli.md § "Reporters").
  func resolved(stderrIsTerminal: Bool, term: String?) -> Reporter {
    guard self == .auto else { return self }
    return stderrIsTerminal && term != "dumb" ? .pretty : .plain
  }

  /// Whether the build is asked for its steps' output: only a reporter that shows it.
  var showsOutput: Bool { self != .none }
}

/// Prints a build's events as they come, as one of the `--reporter`s writes them.
protocol ProgressPrinter: Sendable {
  func event(_ event: BuildEvent)
  /// Ends the progress, before anything else (an error) is printed after it.
  func finish() async
}

/// Writes text to stderr.
@Sendable func writeToStandardError(_ text: String) {
  FileHandle.standardError.write(Data(text.utf8))
}

/// The printer for `reporter`, showing `verbosity` (`-v`'s count) of the build.
func makeProgressPrinter(_ reporter: Reporter, verbosity: Int) -> any ProgressPrinter {
  // later: the build table shows more of the build at each `-v`; until then every level
  // prints alike.
  // docs/cli.md § "Detail levels"
  _ = verbosity
  return switch reporter {
  case .auto, .pretty: LegacyProgress(TTYProgress(colour: Styled.enabled()))
  case .plain:
    LegacyProgress(LineProgress { PlainProgress.line($0.kind, $0.fields, labeller: &$1) })
  case .json: LineProgress { event, _ in event.json.jsonText }
  case .none: LineProgress { _, _ in nil }
  }
}

/// A form that prints a line, or nothing, for each event, as it comes.
final class LineProgress: ProgressPrinter {
  private let format: @Sendable (BuildEvent, inout Labeller) -> String?
  /// Its labels' widths so far, which events come in order to.
  private let labeller = Mutex(Labeller())

  init(_ format: @escaping @Sendable (BuildEvent, inout Labeller) -> String?) {
    self.format = format
  }

  func event(_ event: BuildEvent) {
    labeller.withLock { labeller in
      guard let line = format(event, &labeller) else { return }
      writeToStandardError(line + "\n")
    }
  }

  func finish() async {}
}

/// A statement as an event names it, from its `statement` object
/// (docs/swift-api.md § "The builder's events").
struct StatementRef: Equatable {
  var keyword: String
  var written: String
  /// Whether it was worked out while planning.
  var planned: Bool
  /// A step's number and position; nil for a statement that isn't a step.
  var number: Int?
  var position: Int?
  var stage: String?
  /// Its stage's steps; nil for a top level with a target, which has none.
  var of: Int?
  var at: String

  init?(_ json: JSONValue?) {
    guard let json, let keyword = json["keyword"]?.stringValue else { return nil }
    self.keyword = keyword
    written = json["written"]?.stringValue ?? keyword
    planned = json["when"]?.stringValue == "planned"
    number = json["number"]?.intValue
    position = json["position"]?.intValue
    stage = json["stage"]?.stringValue
    of = json["of"]?.intValue
    at = "\(json["at"]?["file"]?.stringValue ?? ""):\(json["at"]?["line"]?.intValue ?? 0)"
  }

  /// What a running statement is known by: a step's number; another's line.
  var key: String { number.map { "#\($0)" } ?? at }
}

/// Labels statements as Docker labels steps: `#5 [game 3/7]`, and one that isn't a step
/// `#- [game -/7]`, each run of dashes as wide as the step before's number (the build's
/// last step) and position (its stage's last step), one dash before any
/// (docs/cli.md § "Progress").
struct Labeller {
  private var numberWidth = 1
  private var positionWidths: [String: Int] = [:]

  /// A statement's label, the step's widths kept for those after it.
  mutating func label(_ statement: StatementRef) -> String {
    let stageKey = statement.stage ?? ""
    let number: String
    let position: String
    if let step = statement.number, let place = statement.position {
      number = String(step)
      position = String(place)
      numberWidth = number.count
      positionWidths[stageKey] = position.count
    } else {
      number = String(repeating: "-", count: numberWidth)
      position = String(repeating: "-", count: positionWidths[stageKey] ?? 1)
    }
    let stage = statement.stage.map { "\($0) " } ?? ""
    return "#\(number) [\(stage)\(position)/\(statement.of.map(String.init) ?? "-")]"
  }

  /// A statement's line: its label, then it as written.
  mutating func title(_ statement: StatementRef) -> String {
    label(statement) + " " + statement.written
  }

  /// A short label for its later lines: `#5`, or `#-`.
  func short(_ statement: StatementRef) -> String {
    "#" + (statement.number.map(String.init) ?? String(repeating: "-", count: numberWidth))
  }
}

/// The events as `--reporter plain` prints them, a line each (docs/cli.md § "Progress").
enum PlainProgress {
  /// An event's line, or nothing. One case an event kind.
  static func line(  // swiftlint:disable:this cyclomatic_complexity
    _ kind: BuildEvent.Kind, _ fields: [String: JSONValue], labeller: inout Labeller
  ) -> String? {
    let statement = StatementRef(fields["statement"])
    switch kind {
    case .buildStarted:
      return "build started" + (fields["target"]?.stringValue.map { ": stage \($0)" } ?? "")
    case .buildFinished:
      let duration = Format.duration(fields["duration"]?.numberValue ?? 0)
      switch fields["outcome"]?.stringValue {
      case "succeeded": return "build succeeded in \(duration)"
      case let outcome?: return "build \(outcome) after \(duration)"
      case nil: return "build finished after \(duration)"
      }
    case .stageStarted:
      return "stage \(stageName(fields)) started"
    case .stageFinished:
      return "stage \(stageName(fields)) \(fields["outcome"]?.stringValue ?? "finished")"
    case .statementStarted:
      // One worked out while planning is one line, when it's finished.
      guard let statement, !statement.planned else { return nil }
      return labeller.title(statement)
    case .statementFinished:
      guard let statement else { return nil }
      if statement.planned {
        return labeller.title(statement) + (settled(fields).map { "  \($0)" } ?? "")
      }
      return "\(labeller.short(statement)) \(outcome(fields))"
    case .output:
      return "\(source(fields, labeller))| \(fields["line"]?.stringValue ?? "")"
    case .outputDropped:
      return "\(source(fields, labeller))dropped \(fields["count"]?.intValue ?? 0) lines"
    case .trigger:
      let data = fields["data"].map { " " + $0.jsonText } ?? ""
      let replayed = fields["replayed"]?.boolValue == true ? " (replayed)" : ""
      return "signal \(fields["signal"]?.stringValue ?? "")\(data)\(replayed)"
    case .lockWaiting:
      return "waiting for " + lockWaiting(fields)
    case .lockTaken:
      return "took the lock on \(stores(fields["lock"]))"
    case .downloadProgress:
      return "downloading " + download(fields)
    case .warning:
      return warning(fields)
    case .signingStarted:
      return "signing (\(fields["identity"]?.stringValue ?? "ad hoc"))"
    case .signingFinished:
      return "signed (\(fields["identity"]?.stringValue ?? "ad hoc"))"
    case .installed:
      let replaced = fields["replaced"]?.boolValue == true ? ", replacing the app there" : ""
      return "installed \(fields["path"]?.stringValue ?? "")\(replaced)"
    default:
      let detail = fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        .joined(separator: " ")
      return "\(kind)\(detail.isEmpty ? "" : " " + detail)"
    }
  }

  /// A warning as `lint` writes one: `app.wap:3:1: warning[unused-input]: …`, without an
  /// id for one no check found (docs/cli.md § "Check ids").
  static func warning(_ fields: [String: JSONValue]) -> String {
    let at = fields["at"]
    return problemLine(
      level: "warning", check: fields["check"]?.stringValue,
      message: fields["message"]?.stringValue ?? "", file: at?["file"]?.stringValue,
      line: at?["line"]?.intValue, column: at?["column"]?.intValue)
  }

  /// A step's outcome, with its time where it ran: `ran 3.2s`, `restored`.
  static func outcome(_ fields: [String: JSONValue]) -> String {
    let outcome = fields["outcome"]?.stringValue ?? "finished"
    guard ["ran", "failed", "cancelled"].contains(outcome),
      let duration = fields["duration"]?.numberValue
    else { return outcome }
    return "\(outcome) \(Format.duration(duration))"
  }

  /// What a download has received: `https://… 1.2 MB of 3.4 MB`.
  static func download(_ fields: [String: JSONValue]) -> String {
    let received = Format.bytes(fields["received"]?.numberValue ?? 0)
    let total = fields["total"]?.numberValue.map { " of " + Format.bytes($0) } ?? ""
    return "\(fields["url"]?.stringValue ?? ""): \(received)\(total)"
  }

  /// A wait for a store's lock: `the lock on cache, held by Game (pid 12)`.
  static func lockWaiting(_ fields: [String: JSONValue]) -> String {
    let holder = fields["holder"].flatMap { holder -> String? in
      guard let pid = holder["pid"]?.intValue else { return nil }
      let app = holder["app"]?.stringValue.map { "\($0) " } ?? ""
      return ", held by \(app)(pid \(pid))"
    }
    return "the lock on \(stores(fields["lock"]))\(holder ?? "")"
  }

  private static func stores(_ lock: JSONValue?) -> String {
    let stores = lock?["stores"]?.arrayValue?.compactMap(\.stringValue) ?? []
    return stores.isEmpty
      ? (lock?["key"]?.stringValue ?? "a store") : stores.joined(separator: ", ")
  }

  private static func stageName(_ fields: [String: JSONValue]) -> String {
    fields["stage"]?.stringValue ?? "(top level)"
  }

  /// What a statement worked out while planning decided or came to: `taken`,
  /// `"standard"`.
  static func settled(_ fields: [String: JSONValue]) -> String? {
    if let decided = fields["decided"]?.stringValue { return decided }
    guard let result = fields["result"], result != .null else { return nil }
    return result.stringValue.map { "\"\($0)\"" } ?? result.jsonText
  }

  /// Where a line of output came from: `#5 `, or a started process's name.
  private static func source(_ fields: [String: JSONValue], _ labeller: Labeller) -> String {
    let source = fields["source"]
    if let statement = StatementRef(source?["statement"]) {
      return labeller.short(statement) + " "
    }
    if let process = source?["process"]?.stringValue { return "\(process) " }
    return ""
  }
}

enum Format {
  /// `3.2s`, or `2m05s` from a minute.
  static func duration(_ seconds: Double) -> String {
    guard seconds >= 60 else { return String(format: "%.1fs", max(seconds, 0)) }
    let whole = Int(seconds)
    return String(format: "%dm%02ds", whole / 60, whole % 60)
  }

  static func bytes(_ count: Double) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
  }
}
