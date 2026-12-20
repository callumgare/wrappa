import Foundation
import Synchronization
import Wrappa

// The kinds the plain and pretty reporters were written against, which `LegacyEvents`
// makes from wrappa-events/1's until `wrappa build` draws with the build table.
extension BuildEvent.Kind {
  static let statementStarted = Self(rawValue: "statement-started")
  static let statementFinished = Self(rawValue: "statement-finished")
  static let stageStarted = Self(rawValue: "stage-started")
  static let stageFinished = Self(rawValue: "stage-finished")
  static let trigger = Self(rawValue: "trigger")
  static let installed = Self(rawValue: "installed")
}

/// The plain and pretty reporters' view of a build's events: each run looked up in the
/// plan `build-planned` carries, and told to them as the statement it is, a step numbered
/// and positioned in its stage (docs/swift-api.md § "The builder's events" - a reader
/// looks the run and its statement up in the plan).
struct LegacyEvents {
  /// A run as the reporters name it.
  private struct Run {
    var keyword: String
    var written: String
    var at: JSONValue
    var stage: String?
    var isStage: Bool
    var isStep: Bool
    var hasBody: Bool
    var result: JSONValue?
  }

  private var runs: [Int: Run] = [:]
  private var stepsIn: [String: Int] = [:]
  private var number = 0
  private var positions: [String: Int] = [:]
  private var numbered: [Int: (number: Int, position: Int)] = [:]
  private var installing: [String: JSONValue] = [:]

  /// An event as the reporters' events: none, one, or the event as it is.
  mutating func translate(_ event: BuildEvent) -> [(BuildEvent.Kind, [String: JSONValue])] {
    let fields = event.fields
    switch event.kind {
    case .buildPlanned:
      read(fields["plan"])
      // The plan's warnings are in the plan, which the reporters printed as warnings.
      guard case .array(let warnings)? = fields["plan"]?["warnings"] else { return [] }
      return warnings.compactMap { warning in
        guard case .object(let warning) = warning else { return nil }
        return (.warning, warning)
      }
    case .statementReached:
      return reached(event)
    case .statementEnded:
      return ended(event)
    case .output, .outputDropped:
      var changed = fields
      if let process = fields["process"] {
        changed["source"] = ["process": process]
      } else if let id = event.run, let run = runs[id] {
        changed["source"] = ["statement": statement(id, run, planned: false)]
      }
      return [(event.kind, changed)]
    case .signalTriggered:
      return [(.trigger, fields)]
    case .installingStarted:
      installing = fields
      return []
    case .installingFinished:
      guard fields["outcome"] == "succeeded" else { return [] }
      return [
        (
          .installed,
          ["path": installing["path"] ?? .null, "replaced": installing["replaced"] ?? false]
        )
      ]
    default:
      return [(event.kind, fields)]
    }
  }

  /// A run reached: a stage started, a statement worked out while planning finished, or a
  /// statement started, a step numbered and positioned in its stage.
  private mutating func reached(_ event: BuildEvent) -> [(BuildEvent.Kind, [String: JSONValue])] {
    let fields = event.fields
    guard let id = event.run, let run = runs[id] else { return [] }
    if run.isStage { return [(.stageStarted, ["stage": stageJSON(run.stage)])] }
    if fields["ends"] == .bool(false) {
      return [
        (
          .statementFinished,
          [
            "statement": statement(id, run, planned: true),
            "result": run.result ?? .null, "outcome": "planned",
          ]
        )
      ]
    }
    guard !run.hasBody else { return [] }
    if run.isStep {
      number += 1
      let key = run.stage ?? ""
      positions[key, default: 0] += 1
      numbered[id] = (number, positions[key]!)
    }
    return [(.statementStarted, ["statement": statement(id, run, planned: false)])]
  }

  /// A run ended: a stage or a statement finished.
  private func ended(_ event: BuildEvent) -> [(BuildEvent.Kind, [String: JSONValue])] {
    let fields = event.fields
    guard let id = event.run, let run = runs[id] else { return [] }
    let outcome = fields["outcome"]?.stringValue ?? "ran"
    if run.isStage {
      let shown = outcome == "ran" ? "built" : outcome
      return [(.stageFinished, ["stage": stageJSON(run.stage), "outcome": .string(shown)])]
    }
    guard !run.hasBody else { return [] }
    var ended = fields
    ended["statement"] = statement(id, run, planned: false)
    return [(.statementFinished, ended)]
  }

  private func stageJSON(_ stage: String?) -> JSONValue {
    stage.map(JSONValue.string) ?? .null
  }

  /// A run as the reporters' `statement` object.
  private func statement(_ id: Int, _ run: Run, planned: Bool) -> JSONValue {
    var json: [String: JSONValue] = [
      "keyword": .string(run.keyword), "written": .string(run.written), "at": run.at,
      "stage": stageJSON(run.stage),
    ]
    if planned { json["when"] = "planned" }
    if let (number, position) = numbered[id] {
      json["number"] = .number(Double(number))
      json["position"] = .number(Double(position))
    }
    if let of = stepsIn[run.stage ?? ""] { json["of"] = .number(Double(of)) }
    return .object(json)
  }

  /// The plan's runs, each with its statement, its stage, and whether it's a step.
  private mutating func read(_ plan: JSONValue?) {
    guard let plan, case .array(let statements)? = plan["statements"],
      case .array(let order)? = plan["run-order"]
    else { return }
    var byID: [Int: JSONValue] = [:]
    for statement in statements {
      if let id = statement["id"]?.intValue { byID[id] = statement }
    }
    var parents: Set<Int> = []
    var parent: [Int: Int] = [:]
    var fieldsOf: [Int: JSONValue] = [:]
    for run in order {
      guard let id = run["run"]?.intValue else { continue }
      fieldsOf[id] = run
      if let up = run["in"]?.intValue {
        parents.insert(up)
        parent[id] = up
      }
    }
    func stage(of id: Int) -> String? {
      var current: Int? = id
      while let at = current {
        if let run = fieldsOf[at], case .string(let name)? = run["stage"] { return name }
        current = parent[at]
      }
      return nil
    }
    for run in order {
      guard let id = run["run"]?.intValue, let statementID = run["statement"]?.intValue,
        let statement = byID[statementID]
      else { continue }
      let keyword =
        statement["instruction"]?.stringValue ?? statement["instruction"]?["keyword"]?.stringValue
        ?? ""
      let chunk = statement["content"]?.arrayValue?.first
      let isStage = keyword == "STAGE"
      let isStep = run["key"] != nil && keyword != "MOUNT"
      let found = Run(
        keyword: keyword,
        written: (chunk?["text"]?.stringValue ?? keyword).components(separatedBy: "\n")[0],
        at: chunk?["at"] ?? .null, stage: isStage ? run["stage"]?.stringValue : stage(of: id),
        isStage: isStage, isStep: isStep, hasBody: parents.contains(id) && !isStage,
        result: run["result"])
      runs[id] = found
      if isStep { stepsIn[found.stage ?? "", default: 0] += 1 }
    }
  }
}

/// A reporter written against the old kinds, told each event as `LegacyEvents` makes it.
final class LegacyProgress: ProgressPrinter {
  private let printer: any ProgressPrinter
  private let legacy = Mutex(LegacyEvents())

  init(_ printer: any ProgressPrinter) {
    self.printer = printer
  }

  func event(_ event: BuildEvent) {
    let translated = legacy.withLock { $0.translate(event) }
    for (kind, fields) in translated {
      printer.event(BuildEvent(kind: kind, build: event.build, time: event.time, fields: fields))
    }
  }

  func finish() async { await printer.finish() }
}
