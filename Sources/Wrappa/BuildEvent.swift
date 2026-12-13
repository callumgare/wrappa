import Foundation
import WrappaExtensionKit

/// One of the builder's events: a step starting and ending, a trigger, output, signing
/// (docs/wrappfile/states-and-signals.md § "The builder's events").
public struct BuildEvent: Sendable {
  public var kind: Kind
  /// The build's id, the same in every event of one build.
  public var build: String
  public var time: Date
  /// The kind's own fields, as the JSON form has them.
  public var fields: [String: JSONValue]

  /// The step it's about, for a step's events.
  public var step: Step? { fields["step"].flatMap(Step.init(json:)) }

  /// The signal triggered, for a `trigger`: its name as the target's Wrappfile names it.
  public var signal: String? { kind == .trigger ? fields["signal"]?.stringValue : nil }

  /// A trigger's data: an object of its fields.
  public var data: JSONValue? { kind == .trigger ? fields["data"] : nil }

  /// What happened. Extensible, as the list grows.
  public struct Kind: Sendable, Hashable, RawRepresentable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    public static let buildStarted = Kind(rawValue: "build-started")
    public static let buildFinished = Kind(rawValue: "build-finished")
    public static let stageStarted = Kind(rawValue: "stage-started")
    public static let stageFinished = Kind(rawValue: "stage-finished")
    public static let stepStarted = Kind(rawValue: "step-started")
    public static let stepFinished = Kind(rawValue: "step-finished")
    public static let output = Kind(rawValue: "output")
    /// A signal is triggered: its name, its data, and whether it's replayed.
    public static let trigger = Kind(rawValue: "trigger")
    /// Lines were dropped for a reader that fell behind.
    public static let outputDropped = Kind(rawValue: "output-dropped")
    public static let downloadProgress = Kind(rawValue: "download-progress")
    public static let warning = Kind(rawValue: "warning")
    public static let signingStarted = Kind(rawValue: "signing-started")
    public static let signingFinished = Kind(rawValue: "signing-finished")
    public static let installed = Kind(rawValue: "installed")
    /// A lock is taken by another, and the step waits.
    public static let lockWaiting = Kind(rawValue: "lock-waiting")
    /// The lock a step waited for is its.
    public static let lockTaken = Kind(rawValue: "lock-taken")
  }

  /// A step, as events name it: `#5 [game 3/7] RUN ./install.sh`.
  public struct Step: Sendable, Hashable {
    /// Its number among the build's steps, in the run order, from 1.
    public var number: Int
    public var stage: String?
    public var position: Int
    public var of: Int
    public var keyword: String
    public var at: SourceLocation

    var json: JSONValue {
      [
        "number": .number(Double(number)), "stage": stage.map(JSONValue.string) ?? .null,
        "position": .number(Double(position)), "of": .number(Double(of)),
        "keyword": .string(keyword),
        "at": ["file": .string(at.file), "line": .number(Double(at.line))],
      ]
    }

    init(number: Int, stage: String?, position: Int, of: Int, keyword: String, at: SourceLocation) {
      self.number = number
      self.stage = stage
      self.position = position
      self.of = of
      self.keyword = keyword
      self.at = at
    }

    init?(json: JSONValue) {
      guard let number = json["number"]?.intValue, let position = json["position"]?.intValue,
        let of = json["of"]?.intValue, let keyword = json["keyword"]?.stringValue,
        let file = json["at"]?["file"]?.stringValue, let line = json["at"]?["line"]?.intValue
      else { return nil }
      self.init(
        number: number, stage: json["stage"]?.stringValue, position: position, of: of,
        keyword: keyword, at: SourceLocation(file: file, line: line, column: 1))
    }

    /// As the plain form writes it: `#5 [game 3/7] RUN`.
    public var label: String {
      "#\(number) [\(stage.map { "\($0) " } ?? "")\(position)/\(of)] \(keyword)"
    }
  }

  /// The event as one JSON object, as `wrappa build --progress json` prints it.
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
