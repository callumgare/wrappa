import WrappaExtensionKit
import WrappaSyntax

// What the plan's JSON holds of the statements and their runs: each statement once, as
// written and as shown, and each run of one in the run order (docs/formats/plan.md
// § "Statements", § "The run order").

/// A statement as the plan lists it: once, as its file holds it, or as a handler answered
/// it (docs/formats/plan.md § "Statements").
public struct PlanStatement: Sendable, Hashable {
  /// Its number in the plan, from 1.
  public var id: Int
  /// Its instruction: wrappa's own, by its keyword in upper case, or a registered one.
  public var instruction: Instruction
  /// Its text, a chunk for its first line, then each `ELSE IF`, `ELSE` or `UNTIL`, then
  /// its `END`.
  public var content: [PlanChunk]
  /// For a block, the ids of the statements in the body after each chunk; nil for a
  /// statement that isn't a block, and an entry nil where no body follows a chunk.
  public var bodies: [[Int]?]?
  /// On a `REGISTER INSTRUCTION`: what it registers.
  public var registers: JSONValue?
  /// On a statement no file holds, one a handler answered with: the use it came from and
  /// the handler's path as registered.
  public var origin: Origin?
  /// Whether it's an execute step of a code instruction's use.
  public var execute = false
  /// Whether it's a `RUN --detach`, whose process runs beside the steps after it.
  public var detached = false

  /// A statement's instruction.
  public enum Instruction: Sendable, Hashable {
    /// wrappa's own, by its keyword.
    case keyword(String)
    /// A registered one: its keyword as the statement's file names it, and the id of the
    /// `REGISTER INSTRUCTION` that registered it.
    case registered(keyword: String, by: Int)

    /// Its keyword.
    public var keyword: String {
      switch self {
      case .keyword(let keyword), .registered(let keyword, _): keyword
      }
    }
  }

  /// Where a statement a handler answered with came from.
  public struct Origin: Sendable, Hashable {
    public var use: Int
    public var handler: String
  }

  var json: JSONValue {
    var json: [String: JSONValue] = [
      "id": .number(Double(id)),
      "content": .array(content.map(\.json)),
    ]
    switch instruction {
    case .keyword(let keyword): json["instruction"] = .string(keyword)
    case .registered(let keyword, let by):
      json["instruction"] = ["keyword": .string(keyword), "registered-by": .number(Double(by))]
    }
    if let bodies {
      json["bodies"] = .array(
        bodies.map { body in body.map { .array($0.map { .number(Double($0)) }) } ?? .null })
    }
    if let registers { json["registers"] = registers }
    if let origin {
      json["origin"] = ["use": .number(Double(origin.use)), "handler": .string(origin.handler)]
    }
    if execute { json["execute"] = true }
    if detached { json["detached"] = true }
    return .object(json)
  }
}

/// A piece of a statement's text: as written, where, as `fmt` lays it out, and where
/// values go in it (docs/formats/plan.md § "Content and spans").
public struct PlanChunk: Sendable, Hashable {
  /// Its text as written, comments and continuation lines kept; nil for an execute step's.
  public var text: String?
  /// Where it's written; nil for a statement a handler answered with.
  public var at: SourceLocation?
  /// `fmt`'s layout of it, comments removed.
  public var display: String
  /// Where values go in `display`, in Unicode scalars.
  public var spans: [Span]

  /// A place a value goes: `start` and `end` offsets in `display`, `end` exclusive.
  public struct Span: Sendable, Hashable {
    public var start: Int
    public var end: Int
    /// `expression` for a `${…}`, `path` for a path the statement reads or writes.
    public var kind: String
  }

  var json: JSONValue {
    var json: [String: JSONValue] = ["display": .string(display)]
    if let text { json["text"] = .string(text) }
    if let at { json["at"] = at.json }
    if !spans.isEmpty {
      json["spans"] = .array(
        spans.map {
          [
            "start": .number(Double($0.start)), "end": .number(Double($0.end)),
            "kind": .string($0.kind),
          ]
        })
    }
    return .object(json)
  }
}

/// A run of a statement: each time the build reaches one, in the run order
/// (docs/formats/plan.md § "The run order").
public struct PlanRun: Sendable, Hashable {
  /// Its id, from 1 in the run order.
  public var run: Int
  /// Its statement's id.
  public var statement: Int
  /// The run of the block it's in; nil at the top level.
  public var parent: Int?
  /// For a run directly in a `FOR`: its round, from 0.
  public var round: Int?
  /// What planning worked out for it there, by its field in the plan's JSON: `stage`,
  /// `from`, `branch-taken`, `rounds`, `values`, `result`, a code instruction's `handler`.
  public var fields: [String: JSONValue] = [:]
  /// A step's own fields (`key`, `programs`, `alive`, …), read back from a plan's JSON;
  /// a plan as planned reads them from its steps.
  package var stepFields: [String: JSONValue] = [:]

  /// The fields planning works out for every run, as against a step's own.
  static let ownFields: Set<String> = [
    "stage", "from", "branch-taken", "rounds", "values", "result", "handler",
  ]

  init(run: Int, statement: Int) {
    self.run = run
    self.statement = statement
  }

  /// Its values, one for each of its statement's spans; empty for one with none.
  public var values: [JSONValue] { fields["values"]?.arrayValue ?? [] }
  /// A `STAGE`'s run: the stage's name.
  public var stage: String? { fields["from"] != nil ? fields["stage"]?.stringValue : nil }

  func json(step: [String: JSONValue]?) -> JSONValue {
    var json = fields.merging(step ?? stepFields) { own, _ in own }
    json["run"] = .number(Double(run))
    json["statement"] = .number(Double(statement))
    if let parent { json["in"] = .number(Double(parent)) }
    if let round { json["round"] = .number(Double(round)) }
    return .object(json)
  }
}

extension PlannedStatement {
  /// What planning found for a step, or a `MOUNT`, on its run, every value known
  /// (docs/formats/plan.md § "A step's run"); nothing for what isn't one.
  var runFields: [String: JSONValue] {
    guard execute != nil || isStep || keyword == "MOUNT" else { return [:] }
    var json: [String: JSONValue] = [:]
    if keyed || execute != nil {
      json["key"] = key.map(JSONValue.string) ?? .null
    } else if keyWorkedOutWhenBuilt {
      json["key"] = .null
    }
    if let programs { json["programs"] = .array(programs.map(\.json)) }
    if let searchPath { json["search-path"] = .array(searchPath.map(JSONValue.string)) }
    if let alive {
      json["alive"] = .array(
        alive.map { entry in
          [
            entry.kind.rawValue: entry.name.map(JSONValue.string) ?? .null,
            "run": entry.run.map { .number(Double($0)) } ?? .null,
          ]
        })
    }
    if let unpacker { json["unpacker"] = .string(unpacker) }
    if let candidates {
      json["unpacker"] = .null
      json["candidates"] = .array(candidates.map { .string($0.by) })
    }
    if !handledBy.isEmpty { json["handled-by"] = .array(handledBy.map(\.json)) }
    if !rewrittenBy.isEmpty {
      json["rewritten-by"] = .array(rewrittenBy.map(JSONValue.string))
      json["command"] = arguments.first ?? .null
    }
    if let execute {
      json["work"] = [
        "input": execute.input, "label": execute.label.map(JSONValue.string) ?? .null,
        "needs": execute.needs, "calls": .array(execute.calls.map(\.json)),
        "process": .bool(execute.process), "ready": .bool(execute.ready),
        "stop": execute.stop ?? .null, "name": .string(execute.name),
        "declared": .array(execute.declared.map(\.json)),
        "events": .object(execute.events),
      ]
    }
    return json
  }
}

extension Plan {
  /// Each step, `MOUNT`, `TRIGGER` or use the stages and the build's end hold, by its run.
  package var stepsByRun: [Int: PlannedStatement] {
    var found: [Int: PlannedStatement] = [:]
    func visit(_ nodes: [PlannedStatement]) {
      for node in nodes {
        if let run = node.run, found[run] == nil { found[run] = node }
        visit(node.body ?? [])
        visit(node.codeSteps ?? [])
      }
    }
    visit(stages.flatMap(\.steps))
    visit(buildEnd)
    return found
  }

  /// The statement written where a place is: the one whose chunk's lines hold it
  /// (docs/formats/plan.md § "Its schema" - a warning's statement).
  package func statementID(at location: SourceLocation) -> Int? {
    var best: (id: Int, line: Int, column: Int)?
    for statement in statements {
      for chunk in statement.content {
        guard let at = chunk.at, at.file == location.file, let text = chunk.text else { continue }
        let last = at.line + text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
        guard (at.line...last).contains(location.line),
          at.line < location.line || at.column <= location.column
        else { continue }
        if best.map({ ($0.line, $0.column) < (at.line, at.column) }) ?? true {
          best = (statement.id, at.line, at.column)
        }
      }
    }
    return best?.id
  }
}

extension Plan {
  /// The plan's JSON form, `wrappa-plan/2` (docs/formats/plan.md § "Its schema").
  public var json: JSONValue {
    let steps = stepsByRun
    let runJSON = { (run: PlanRun) -> JSONValue in
      run.json(step: steps[run.run].map(\.runFields))
    }
    return [
      "format": "wrappa-plan/2",
      "wrappa": .string(wrappa),
      "target": target.map(JSONValue.string) ?? .null,
      "app": app.json,
      "inputs": .object(inputs),
      "stores": .array(stores.map(\.json)),
      "signals": .array(signals.map(\.json)),
      "files": .object(files.mapValues { .array($0.map { .number(Double($0)) }) }),
      "statements": .array(statements.map(\.json)),
      "run-order": .array(runs.filter { !buildEndRunIDs.contains($0.run) }.map(runJSON)),
      "build-end": .array(runs.filter { buildEndRunIDs.contains($0.run) }.map(runJSON)),
      "space": spaceJSON,
      "launch": launch?.json ?? .null,
      "warnings": .array(
        warnings.map { warning in
          warning.json.setting(
            "statement",
            warning.location.flatMap(statementID(at:)).map { .number(Double($0)) }
              ?? .null)
        }),
    ]
  }
}
