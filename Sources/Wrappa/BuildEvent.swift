import Foundation
import WrappaExtensionKit
import WrappaPlanner

/// One of the builder's events: a statement starting and finishing, a trigger, output,
/// signing
/// (docs/swift-api.md § "The builder's events").
public struct BuildEvent: Sendable {
  /// What happened.
  public var kind: Kind
  /// The build's id, the same in every event of one build.
  public var build: String
  /// When it happened.
  public var time: Date
  /// The kind's own fields, as the JSON form has them.
  public var fields: [String: JSONValue]

  /// The statement it's about, for a statement's events.
  public var statement: Statement? { fields["statement"].flatMap(Statement.init(json:)) }

  /// The signal triggered, for a `trigger`: its name as the target's `.wap` file names it.
  public var signal: String? { kind == .trigger ? fields["signal"]?.stringValue : nil }

  /// A trigger's data: an object of its fields.
  public var data: JSONValue? { kind == .trigger ? fields["data"] : nil }

  /// What happened. Extensible, as the list grows.
  public struct Kind: Sendable, Hashable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    /// The build begins, once it's planned: its target.
    public static let buildStarted = Kind(rawValue: "build-started")
    /// The build ends, with its outcome and how long it took.
    public static let buildFinished = Kind(rawValue: "build-finished")
    /// A stage begins.
    public static let stageStarted = Kind(rawValue: "stage-started")
    /// A stage ends, with its outcome: built, restored, failed or cancelled.
    public static let stageFinished = Kind(rawValue: "stage-finished")
    /// The run order reaches a statement.
    public static let statementStarted = Kind(rawValue: "statement-started")
    /// It's done: run, restored, or worked out while planning.
    public static let statementFinished = Kind(rawValue: "statement-finished")
    /// A line a statement, or a process it started, wrote to its output or error output.
    public static let output = Kind(rawValue: "output")
    /// A signal is triggered: its name, its data, and whether it's replayed.
    public static let trigger = Kind(rawValue: "trigger")
    /// Lines were dropped for a reader that fell behind.
    public static let outputDropped = Kind(rawValue: "output-dropped")
    /// How much of a download has arrived, at most once a second for each.
    public static let downloadProgress = Kind(rawValue: "download-progress")
    /// Something worth knowing that isn't an error: a hint not followed, an input not read.
    public static let warning = Kind(rawValue: "warning")
    /// The built app starts to be signed.
    public static let signingStarted = Kind(rawValue: "signing-started")
    /// The app is signed.
    public static let signingFinished = Kind(rawValue: "signing-finished")
    /// A build given a destination put the app there.
    public static let installed = Kind(rawValue: "installed")
    /// A lock is taken by another, and the step waits.
    public static let lockWaiting = Kind(rawValue: "lock-waiting")
    /// The lock a step waited for is its.
    public static let lockTaken = Kind(rawValue: "lock-taken")
  }

  /// A statement, as events name it: `#5 [game 3/7] RUN ./install.sh`, or for one that
  /// isn't a step `#- [game -/7] APP --name=Game`
  /// (docs/swift-api.md § "The builder's events").
  public struct Statement: Sendable, Hashable {
    /// When it takes effect: worked out while planning, or run by the build.
    public enum When: String, Sendable, Hashable {
      /// Worked out while planning: it runs nothing when the build reaches it.
      case planned
      /// Run by the build, or restored from a layer.
      case built
    }

    /// Its instruction's name, as written: `RUN`, `ADD`, a custom instruction's.
    public var keyword: String
    /// Its line as written, continuation lines joined; a block's first line.
    public var written: String
    /// When it takes effect.
    public var when: When
    /// Its number among the build's steps, in the run order, from 1; nil for a statement
    /// that isn't a step.
    public var number: Int?
    /// Its stage's name; nil at the top level.
    public var stage: String?
    /// Its place among its stage's steps, from 1; nil for a statement that isn't a step.
    public var position: Int?
    /// Its stage's steps; nil for a top level with a target, which has none.
    public var of: Int?
    /// Where it's written: its `.wap` file and line.
    public var at: SourceLocation
    /// The custom instructions it was expanded from, outermost first.
    public var via: [String]
    /// A step's line as planned, its values filled in and its paths in full.
    public var planned: String?

    /// Whether it's a step: one the builder numbers.
    public var isStep: Bool { number != nil }

    /// A statement as events name it, from each of its fields.
    public init(
      keyword: String, written: String, when: When, number: Int?, stage: String?,
      position: Int?, of: Int?, at: SourceLocation, via: [String] = [], planned: String? = nil
    ) {
      self.keyword = keyword
      self.written = written
      self.when = when
      self.number = number
      self.stage = stage
      self.position = position
      self.of = of
      self.at = at
      self.via = via
      self.planned = planned
    }

    var json: JSONValue {
      [
        "keyword": .string(keyword), "written": .string(written), "when": .string(when.rawValue),
        "number": number.map { .number(Double($0)) } ?? .null,
        "stage": stage.map(JSONValue.string) ?? .null,
        "position": position.map { .number(Double($0)) } ?? .null,
        "of": of.map { .number(Double($0)) } ?? .null,
        "at": ["file": .string(at.file), "line": .number(Double(at.line))],
        "via": .array(via.map(JSONValue.string)),
        "planned": planned.map(JSONValue.string) ?? .null,
      ]
    }

    init?(json: JSONValue) {
      guard let keyword = json["keyword"]?.stringValue,
        let when = json["when"]?.stringValue.flatMap(When.init(rawValue:)),
        let file = json["at"]?["file"]?.stringValue, let line = json["at"]?["line"]?.intValue
      else { return nil }
      self.init(
        keyword: keyword, written: json["written"]?.stringValue ?? keyword, when: when,
        number: json["number"]?.intValue, stage: json["stage"]?.stringValue,
        position: json["position"]?.intValue, of: json["of"]?.intValue,
        at: SourceLocation(file: file, line: line, column: 1),
        via: json["via"]?.arrayValue?.compactMap(\.stringValue) ?? [],
        planned: json["planned"]?.stringValue)
    }

    /// As the plain form labels it: `#5 [game 3/7] RUN`, or `#- [game -/7] APP` for a
    /// statement that isn't a step.
    public var label: String {
      let number = self.number.map(String.init) ?? "-"
      let position = self.position.map(String.init) ?? "-"
      let of = self.of.map(String.init) ?? "-"
      return "#\(number) [\(stage.map { "\($0) " } ?? "")\(position)/\(of)] \(keyword)"
    }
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
      Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current))
  }
}

/// A step the builder is running: what its events and failures name it by. Its
/// `statement` is the public form.
/// docs/swift-api.md § "The builder's events"
struct BuildStep: Sendable, Hashable {
  /// Its number among the build's steps, in the run order, from 1.
  var number: Int
  var stage: String?
  var position: Int
  var of: Int
  var keyword: String
  var at: SourceLocation
  var written: String
  var via: [String] = []
  var planned: String?
  /// Whether it's a step; a `MOUNT`, which the builder runs too, isn't, and has no number
  /// or position.
  var isStep = true

  init(
    number: Int, stage: String?, position: Int, of: Int, keyword: String, at: SourceLocation,
    written: String, via: [String] = [], planned: String? = nil
  ) {
    self.number = number
    self.stage = stage
    self.position = position
    self.of = of
    self.keyword = keyword
    self.at = at
    self.written = written
    self.via = via
    self.planned = planned
  }

  /// A planned node's, numbered and positioned as the builder runs it.
  init(_ node: PlannedStatement, number: Int, stage: String?, position: Int, of: Int) {
    self.init(
      number: number, stage: stage, position: position, of: of, keyword: node.keyword,
      at: node.at, written: node.written ?? node.text, via: node.via, planned: node.text)
    isStep = node.isStep
  }

  var statement: BuildEvent.Statement {
    BuildEvent.Statement(
      keyword: keyword, written: written, when: .built, number: isStep ? number : nil,
      stage: stage, position: isStep ? position : nil, of: of, at: at, via: via,
      planned: isStep ? planned : nil)
  }

  var json: JSONValue { statement.json }

  /// Where the statements reached before it are reported: its stage, and its steps.
  var place: StatementPlace { StatementPlace(stage: stage, of: of) }

  /// As the plain form writes it: `#5 [game 3/7] RUN`.
  var label: String { statement.label }
}

/// Where a statement worked out while planning is reported: its stage, and the stage's
/// steps (docs/swift-api.md § "The builder's events").
struct StatementPlace: Sendable, Hashable {
  var stage: String?
  /// Nil for a top level with a target, which has no steps.
  var of: Int?
}

extension BuildEvent {
  /// A `warning` event's fields: its message, the id of the check that found it (`null`
  /// for one the build came across as it ran), and where in a `.wap` file, if anywhere
  /// (docs/swift-api.md § "The builder's events").
  static func warningFields(_ message: String, check: String? = nil, at location: SourceLocation?)
    -> [String: JSONValue]
  {
    [
      "message": .string(message), "check": check.map(JSONValue.string) ?? .null,
      "at": location.map {
        [
          "file": .string($0.file), "line": .number(Double($0.line)),
          "column": .number(Double($0.column)),
        ]
      } ?? .null,
    ]
  }
}
