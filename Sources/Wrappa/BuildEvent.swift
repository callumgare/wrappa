import Foundation
import WrappaExtensionKit
import WrappaPlanner

/// One of the builder's events: the build planned, a run reached and ended, a layer
/// restored or kept, output, a trigger, a download, a lock waited for, signing,
/// installing (docs/swift-api.md § "The builder's events"). Its JSON form is
/// `wrappa-events/1`.
public struct BuildEvent: Sendable {
  /// What happened.
  public var kind: Kind
  /// The build's id, the same in every event of one build.
  public var build: String
  /// When it happened.
  public var time: Date
  /// The kind's own fields, as the JSON form has them.
  public var fields: [String: JSONValue]

  /// An event as a reader reads one back: from a `--reporter json` log, say.
  public init(kind: Kind, build: String, time: Date, fields: [String: JSONValue]) {
    self.kind = kind
    self.build = build
    self.time = time
    self.fields = fields
  }

  /// The run it's about, by its id in the plan's run order, for an event about one: where
  /// a reader looks up its statement and values. Nil for an event about no run, and for a
  /// trigger nothing was running for.
  /// docs/swift-api.md § "The builder's events"
  public var run: Int? { fields["run"]?.intValue }

  /// The signal triggered, for a `signal-triggered`: its name as the target's `.wap` file
  /// names it.
  public var signal: String? { kind == .signalTriggered ? fields["signal"]?.stringValue : nil }

  /// A trigger's data: an object of its fields.
  public var data: JSONValue? { kind == .signalTriggered ? fields["data"] : nil }

  /// What happened. Extensible, as the list grows: a reader ignores a kind it doesn't know.
  public struct Kind: Sendable, Hashable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    /// The build begins, before it's planned: what's built, from what, and where to.
    public static let buildStarted = Kind(rawValue: "build-started")
    /// Planning is done: the plan's JSON, as `wrappa plan --format json` prints it.
    public static let buildPlanned = Kind(rawValue: "build-planned")
    /// The build reaches a run of a statement.
    public static let statementReached = Kind(rawValue: "statement-reached")
    /// A run that runs something, or has runs in its body, is done.
    public static let statementEnded = Kind(rawValue: "statement-ended")
    /// A layer starts being restored.
    public static let layerRestoringStarted = Kind(rawValue: "layer-restoring-started")
    /// It's restored, or the restore failed or was cancelled.
    public static let layerRestoringFinished = Kind(rawValue: "layer-restoring-finished")
    /// A layer starts being kept.
    public static let layerKeepingStarted = Kind(rawValue: "layer-keeping-started")
    /// It's kept, or keeping it failed or was cancelled.
    public static let layerKeepingFinished = Kind(rawValue: "layer-keeping-finished")
    /// A line a run, or a process a `START` began, wrote to its output or error output.
    public static let output = Kind(rawValue: "output")
    /// Lines were dropped for a reader that fell behind.
    public static let outputDropped = Kind(rawValue: "output-dropped")
    /// A process a `START` began ends.
    public static let processEnded = Kind(rawValue: "process-ended")
    /// Something worth knowing that isn't an error, which the build came across.
    public static let warning = Kind(rawValue: "warning")
    /// A signal is triggered: its name, its data, what caused it, whether it's replayed.
    public static let signalTriggered = Kind(rawValue: "signal-triggered")
    /// A step starts a download.
    public static let downloadStarted = Kind(rawValue: "download-started")
    /// How much of a download has arrived, at most once a second for each.
    public static let downloadProgress = Kind(rawValue: "download-progress")
    /// A download ends.
    public static let downloadFinished = Kind(rawValue: "download-finished")
    /// A lock another holds is waited for.
    public static let lockWaiting = Kind(rawValue: "lock-waiting")
    /// The lock waited for is taken.
    public static let lockTaken = Kind(rawValue: "lock-taken")
    /// The wait for a lock ended without it: timed out or cancelled.
    public static let lockGivenUp = Kind(rawValue: "lock-given-up")
    /// The built app starts to be signed.
    public static let signingStarted = Kind(rawValue: "signing-started")
    /// Signing ends.
    public static let signingFinished = Kind(rawValue: "signing-finished")
    /// A build given a destination starts putting the app there.
    public static let installingStarted = Kind(rawValue: "installing-started")
    /// Installing ends.
    public static let installingFinished = Kind(rawValue: "installing-finished")
    /// The build ends, with its outcome, how long it took and its steps.
    public static let buildFinished = Kind(rawValue: "build-finished")
  }

  /// The event as one JSON object, as `wrappa build --reporter json` prints it.
  public var json: JSONValue {
    var object = fields
    object["kind"] = .string(kind.rawValue)
    object["build"] = .string(build)
    object["time"] = .string(Self.timeText(time))
    return .object(object)
  }

  /// An ISO 8601 time with its offset.
  private static func timeText(_ date: Date) -> String {
    date.formatted(
      Date.ISO8601FormatStyle(
        timeZoneSeparator: .colon, includingFractionalSeconds: true, timeZone: .current))
  }
}

/// A step, or another node the builder runs, as the builder runs it: its run, what its
/// failures' summaries call it (`#5 [game 3/7] RUN`), and its temporary folders' names.
struct BuildStep: Sendable, Hashable {
  /// Its number among the build's steps, in the run order, from 1.
  var number: Int
  var stage: String?
  var position: Int
  var of: Int
  var keyword: String
  var at: SourceLocation
  /// Its run's id in the plan's run order, and its statement's id.
  var run: Int?
  var statement: Int?
  /// Whether it's a step; a `MOUNT`, which the builder runs too, isn't, and has no number
  /// or position.
  var isStep = true

  init(
    number: Int, stage: String?, position: Int, of: Int, keyword: String, at: SourceLocation,
    run: Int? = nil, statement: Int? = nil
  ) {
    self.number = number
    self.stage = stage
    self.position = position
    self.of = of
    self.keyword = keyword
    self.at = at
    self.run = run
    self.statement = statement
  }

  /// A planned node's, numbered and positioned as the builder runs it.
  init(_ node: PlannedStatement, plan: Plan, number: Int, stage: String?, position: Int, of: Int) {
    self.init(
      number: number, stage: stage, position: position, of: of, keyword: node.keyword,
      at: node.at, run: node.run, statement: node.run.flatMap { plan.run($0)?.statement })
    isStep = node.isStep
  }

  /// As a failure's summary names it: `#5 [game 3/7] RUN`, or `#- [game -/7] MOUNT` for
  /// one that isn't a step.
  var label: String {
    let number = isStep ? String(self.number) : "-"
    let position = isStep ? String(self.position) : "-"
    return "#\(number) [\(stage.map { "\($0) " } ?? "")\(position)/\(of)] \(keyword)"
  }

  /// Its place, as an error has it (docs/swift-api.md § "An error").
  var place: ErrorPlace { ErrorPlace(run: run, statement: statement, at: at) }
}

extension Plan {
  /// A run, by its id.
  func run(_ id: Int) -> PlanRun? {
    runs.indices.contains(id - 1) && runs[id - 1].run == id
      ? runs[id - 1] : runs.first { $0.run == id }
  }
}

extension BuildEvent {
  /// A `warning` event's fields: its message, the id of the check that found it when one
  /// did, the statement and run it's about when it's about one, and where it's written,
  /// if anywhere (docs/swift-api.md § "Runs reached and ended" - the plan's warnings are
  /// in the plan).
  static func warningFields(
    _ message: String, check: String? = nil, at location: SourceLocation?,
    statement: Int? = nil, run: Int? = nil
  ) -> [String: JSONValue] {
    var fields: [String: JSONValue] = ["message": .string(message)]
    if let check { fields["check"] = .string(check) }
    if let location { fields["at"] = location.eventJSON }
    if let statement { fields["statement"] = .number(Double(statement)) }
    if let run { fields["run"] = .number(Double(run)) }
    return fields
  }

  /// An `output` event's fields: the run, the process when it's a started one's, the
  /// stream and the line.
  static func outputFields(run: Int?, process: String? = nil, stream: String, line: String)
    -> [String: JSONValue]
  {
    var fields: [String: JSONValue] = ["stream": .string(stream), "line": .string(line)]
    fields["run"] = run.map { .number(Double($0)) } ?? .null
    if let process { fields["process"] = .string(process) }
    return fields
  }
}

extension SourceLocation {
  /// `at` as the builder's events have it: `{"file", "line", "column"}`.
  var eventJSON: JSONValue {
    ["file": .string(file), "line": .number(Double(line)), "column": .number(Double(column))]
  }
}

extension Wrappa {
  /// `build-started`'s fields: the format, wrappa's version and revision, the file as
  /// given, the target, the inputs given, the cache policy and the destination
  /// (docs/swift-api.md § "The builder's events").
  static func startedFields(_ request: BuildRequest) -> [String: JSONValue] {
    var inputs: [String: JSONValue] = [:]
    for (name, value) in request.inputs {
      switch value {
      case .text(let text): inputs[name] = .string(text)
      case .value(let value): inputs[name] = value
      case .hostRelativePath(let url): inputs[name] = .string(url.path(percentEncoded: false))
      case .url(let url): inputs[name] = .string(url.absoluteString)
      }
    }
    return [
      "format": "wrappa-events/1",
      "wrappa": ["version": .string(Wrappa.version), "revision": .string(BuilderRevision.value)],
      "file": .string(request.file.path(percentEncoded: false)),
      "target": request.target.map(JSONValue.string) ?? .null,
      "inputs": .object(inputs),
      "cache": request.cache == .all ? "all" : "off",
      "out": request.destination.map {
        .string(Installing.normalized($0.url).path(percentEncoded: false))
      } ?? .null,
    ]
  }
}
