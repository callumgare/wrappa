import ArgumentParser
import Foundation
import Synchronization
import Wrappa

/// What `wrappa build` prints as it builds, on stderr, as `docker build --progress`
/// names it (docs/cli.md § "Progress").
enum ProgressMode: String, ExpressibleByArgument, CaseIterable {
  case auto, plain, tty, quiet, none, json

  /// The mode to print in: `auto` is `tty` on a terminal whose `TERM` isn't `dumb`, and
  /// `plain` anywhere else (docs/cli.md § "Progress").
  func resolved(stderrIsTerminal: Bool, term: String?) -> ProgressMode {
    guard self == .auto else { return self }
    return stderrIsTerminal && term != "dumb" ? .tty : .plain
  }

  /// Whether the build is asked for its steps' output: only a form that shows it.
  var showsOutput: Bool { ![.quiet, .none].contains(self) }
}

/// Prints a build's events as they come, in one of the `--progress` forms.
protocol ProgressPrinter: Sendable {
  func event(_ event: BuildEvent)
  /// Ends the progress, before anything else (an error) is printed after it.
  func finish() async
}

/// Writes text to stderr.
@Sendable func writeToStandardError(_ text: String) {
  FileHandle.standardError.write(Data(text.utf8))
}

func makeProgressPrinter(_ mode: ProgressMode) -> any ProgressPrinter {
  switch mode {
  case .auto, .tty: TTYProgress()
  case .plain: LineProgress { PlainProgress.line($0.kind, $0.fields) }
  case .json: LineProgress { $0.json.jsonText }
  case .quiet: LineProgress { $0.kind == .warning ? PlainProgress.warning($0.fields) : nil }
  case .none: LineProgress { _ in nil }
  }
}

/// A form that prints a line, or nothing, for each event, as it comes.
final class LineProgress: ProgressPrinter {
  private let format: @Sendable (BuildEvent) -> String?
  private let writing = Mutex(())

  init(_ format: @escaping @Sendable (BuildEvent) -> String?) { self.format = format }

  func event(_ event: BuildEvent) {
    guard let line = format(event) else { return }
    writing.withLock { _ in writeToStandardError(line + "\n") }
  }

  func finish() async {}
}

/// A step as an event names it, from its `step` object.
struct StepRef: Equatable {
  var number: Int
  var label: String

  init?(_ json: JSONValue?) {
    guard let json, let number = json["number"]?.intValue else { return nil }
    let stage = json["stage"]?.stringValue.map { "\($0) " } ?? ""
    let position = json["position"]?.intValue ?? 0
    let of = json["of"]?.intValue ?? 0
    let keyword = json["keyword"]?.stringValue ?? ""
    self.number = number
    // As Docker names a step, and as BuildEvent.Step.label writes it.
    self.label = "#\(number) [\(stage)\(position)/\(of)] \(keyword)"
  }

  /// A `step-started` event's step with its text: `#5 [game 3/7] RUN ./install.sh`.
  static func title(_ fields: [String: JSONValue]) -> String? {
    guard let step = StepRef(fields["step"]) else { return nil }
    let keyword = fields["step"]?["keyword"]?.stringValue ?? ""
    guard let text = fields["text"]?.stringValue, text.hasPrefix(keyword) else {
      return step.label
    }
    return step.label + text.dropFirst(keyword.count)
  }
}

/// The events as `--progress plain` prints them, a line each (docs/cli.md § "Progress").
enum PlainProgress {
  /// An event's line, or nothing. One case an event kind.
  static func line(  // swiftlint:disable:this cyclomatic_complexity
    _ kind: BuildEvent.Kind, _ fields: [String: JSONValue]
  ) -> String? {
    let step = StepRef(fields["step"])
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
    case .stepStarted:
      return StepRef.title(fields)
    case .stepFinished:
      return "#\(step?.number ?? 0) \(outcome(fields))"
    case .output:
      return "\(source(fields))| \(fields["line"]?.stringValue ?? "")"
    case .outputDropped:
      return "\(source(fields))dropped \(fields["count"]?.intValue ?? 0) lines"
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

  /// A warning as `lint` writes one: `Wrappfile:3: warning: …`.
  static func warning(_ fields: [String: JSONValue]) -> String {
    let at = fields["at"]
    let place =
      at?["file"]?.stringValue.map { file in
        "\(file)\(at?["line"]?.intValue.map { ":\($0)" } ?? ""): "
      } ?? ""
    return "\(place)warning: \(fields["message"]?.stringValue ?? "")"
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

  /// Where a line of output came from: `#5 `, or a started process's name.
  private static func source(_ fields: [String: JSONValue]) -> String {
    let source = fields["source"]
    if let step = StepRef(source?["step"]) { return "#\(step.number) " }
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
