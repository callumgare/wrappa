import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// Each statement the build reads, numbered once, and each run of one as planning reaches
/// it (docs/building/planning.md § "Statements", § "The run order").
struct RunRecorder {
  /// The statements, by id from 1.
  var statements: [PlanStatement] = []
  /// Each file's top-level statements' ids, by the file as `at` names it.
  var files: [String: [Int]] = [:]
  /// Each file's statement's id, by where its keyword is.
  var ids: [SourceLocation: Int] = [:]
  /// What a statement's path spans hold, in order: where each is written and what gives it.
  var pathSources: [Int: [PathSource]] = [:]
  /// The file each statement of a file is in.
  var fileOf: [Int: Int] = [:]
  /// Whether the statements have been numbered.
  var numbered = false
  /// The runs, by id from 1: the run order's, then the build's end's.
  var runs: [PlanRun] = []
  /// The runs of the build's end.
  var endRuns: Set<Int> = []
  /// The runs open, innermost last.
  var stack: [Int] = []
  /// Each `FOR`'s run's round being planned.
  var rounds: [Int: Int] = [:]
  /// While above 0, nothing reached is a run: a handler's block or answer, part of a step,
  /// and a call an execute step declares.
  var suspended = 0
  /// While the build's end is planned: the stage whose `ON BUILD END` is being planned.
  var endStage: String??
  /// The values a use's paths were planned to, by where each is written, for its run.
  var plannedPaths: [SourceLocation: JSONValue] = [:]
  /// Each run's values worked out where it's reached, by its spans; nil for one not.
  var values: [Int: [JSONValue?]] = [:]
  /// The run of each step, by its count among the steps started (a trigger's `after-step`).
  var stepRuns: [Int: Int] = [:]
  /// The code instructions' uses being planned, innermost last.
  var codeUses: [CodeUse] = []
  /// The statements a handler answered with, by their use and text (an execute step's by
  /// its display), each text's in the order they were first listed.
  var answered: [AnswerKey: [Int]] = [:]
  /// Where each registered instruction's `REGISTER` is, while statements are numbered.
  var registerLocations: [SourceLocation] = []

  /// The runs of the nodes being planned, innermost last: nil for one with no run.
  var reached: [Int?] = []

  /// The run being planned.
  var current: Int? { stack.last }
  /// The run of the node being planned, nil where it has none: what planning works out
  /// for it goes there, never on the run around it.
  var reachedRun: Int? { reached.last.flatMap { $0 } }

  /// A run's field set.
  mutating func set(_ field: String, _ value: JSONValue, on run: Int?) {
    guard let run, runs.indices.contains(run - 1) else { return }
    runs[run - 1].fields[field] = value
  }
}

/// A code instruction's use being planned: the use's statement, its handler's path as
/// registered, and the answered statements this run of it has listed so far.
struct CodeUse {
  var use: Int
  var handler: String
  var listed: Set<Int> = []
}

/// What finds a handler's answered statement again: its use, whether it's an execute step,
/// and its text.
struct AnswerKey: Hashable {
  var use: Int
  var execute: Bool
  var text: String
}

/// What a path span holds: the word or option that gives it, read by its slot's kind.
struct PathSource {
  var location: SourceLocation
  var value: BoundValue?
  var meaning: Schema.Meaning?
  /// A `USE`'s file.
  var isUse = false
}

extension Planning {
  /// Whether what's reached now is a run: not in a launch, nor a handler's block.
  var recordsRuns: Bool { !flow.inLaunch && recorder.suspended == 0 }

  /// A run of a statement begun where planning reaches it, `in` the run open; its values
  /// worked out here unless `values` is false (an `IF`'s, worked out as it's decided).
  @discardableResult
  mutating func beginRun(_ statement: Int, values: Bool = true) -> Int? {
    guard recordsRuns else { return nil }
    numberStatements()
    let id = recorder.runs.count + 1
    var run = PlanRun(run: id, statement: statement)
    if let parent = recorder.stack.last {
      run.parent = parent
      run.round = recorder.rounds[parent]
    } else if let stage = recorder.endStage {
      // docs/building/planning.md § "Its schema" - an end step's run has its stage.
      run.fields["stage"] = stage.map(JSONValue.string) ?? .null
    }
    if recorder.endStage != nil { recorder.endRuns.insert(id) }
    recorder.runs.append(run)
    recorder.stack.append(id)
    if values { workOutValues(of: id, chunks: nil) }
    return id
  }

  /// Ends a run: its values, the paths its use was planned to in place of those worked out
  /// where it was reached.
  mutating func endRun(_ id: Int?) {
    guard let id, recorder.stack.last == id else { return }
    recorder.stack.removeLast()
    let run = recorder.runs[id - 1]
    let statement = recorder.statements[run.statement - 1]
    var values = recorder.values.removeValue(forKey: id) ?? []
    let spans = statement.content.flatMap(\.spans)
    guard !spans.isEmpty else { return }
    if values.count < spans.count {
      values += Array(repeating: nil, count: spans.count - values.count)
    }
    // A path's value as its use was planned, where it was.
    // A core module's file's paths stay as written (docs/building/planning.md § "Values").
    let core = isCoreModuleFile(run.statement)
    var sources = recorder.pathSources[run.statement] ?? []
    for (index, span) in spans.enumerated() where span.kind == "path" && !sources.isEmpty {
      let source = sources.removeFirst()
      if index < statement.content[0].spans.count,
        let planned = recorder.plannedPaths.removeValue(forKey: source.location), !core
      {
        values[index] = planned
      }
    }
    recorder.runs[id - 1].fields["values"] = .array(values.map { $0 ?? .null })
  }

  /// A run that has nothing in it, begun and ended.
  @discardableResult
  mutating func recordRun(_ statement: Int, fields: [String: JSONValue] = [:]) -> Int? {
    guard let id = beginRun(statement) else { return nil }
    for (field, value) in fields { recorder.set(field, value, on: id) }
    endRun(id)
    return id
  }

  /// A node's run, begun where planning reaches it: nil for one with no run, a step
  /// skipped where there's no tree, a `STAGE` (run where it's needed), a `PARAM` (run where
  /// it's given its value), the top level's `FROM` (run after its stage).
  mutating func beginRun(of node: BoundStatement) -> Int? {
    guard recordsRuns else { return nil }
    numberStatements()
    let statement: Int?
    if let written = node.written {
      statement = originStatement(node, written: written)
    } else {
      statement = recorder.ids[node.syntax.location]
    }
    guard let statement else { return nil }
    switch node.meaning {
    case .keyword(let keyword):
      if keyword.instruction != nil && !hasTree && Self.treeKeywords.contains(keyword.name) {
        return nil
      }
      if ["STAGE", "PARAM", "FROM"].contains(keyword.name) { return nil }
      return beginRun(statement, values: keyword.name != "IF")
    case .custom(let name):
      if atTopLevel && topFrom.skipped
        && checked.rootFromPassedOn.contains(NameKey.instruction(name))
      {
        return nil
      }
      return beginRun(statement)
    case .unchecked(let name):
      return definition(named: name) == nil ? nil : beginRun(statement)
    case .unknown:
      return nil
    }
  }

  /// A file's statement's id, by where its keyword is.
  mutating func statementID(at location: SourceLocation) -> Int? {
    numberStatements()
    return recorder.ids[location]
  }

  /// The run of a statement by where it's written, for a statement planning reaches apart
  /// from its node (a `PARAM` given its value, a `SIGNAL`'s `PARAM` where it's armed).
  @discardableResult
  mutating func recordRun(at location: SourceLocation, result: JSONValue?) -> Int? {
    guard recordsRuns else { return nil }
    numberStatements()
    guard let statement = recorder.ids[location] else { return nil }
    return recordRun(statement, fields: ["result": result ?? .null])
  }
}

extension Planning {
  /// The plan's files, statements and runs, as recorded (docs/building/planning.md
  /// § "Statements", § "The run order").
  mutating func addRuns(to plan: inout Plan) {
    numberStatements()
    plan.files = recorder.files
    plan.statements = recorder.statements
    plan.runs = recorder.runs
    plan.buildEndRunIDs = recorder.endRuns
    // docs/building/planning.md § "Its schema" - a trigger's after-step is the run of the
    // last step started before it.
    for index in plan.signals.indices {
      plan.signals[index].triggers = plan.signals[index].triggers?.map { trigger in
        var trigger = trigger
        trigger.afterStepRun = recorder.stepRuns[trigger.afterStep]
        return trigger
      }
    }
  }
}

extension Planning {
  /// A `STAGE`'s run, begun as the stage is planned, its name in the run order and what it
  /// starts from on it (docs/building/planning.md § "The run order" - a stage's runs follow
  /// its STAGE's run, in it).
  mutating func beginStageRun(_ info: StageInfo, from: PlannedStage.From?) -> Int? {
    let run = statementID(at: info.node.syntax.location).flatMap { beginRun($0) }
    recorder.set("stage", .string(info.display), on: run)
    recorder.set("from", from?.runJSON ?? .null, on: run)
    return run
  }
}

extension Planning {
  /// A code instruction's use's run, the one open: its handler on it, and its statements'
  /// runs in it (docs/building/planning.md § "A step's run").
  mutating func beginCodeUseRun(handler: PlannedHandler) -> Int? {
    guard recordsRuns, let useRun = recorder.current else { return nil }
    recorder.set("handler", handler.json, on: useRun)
    recorder.codeUses.append(
      CodeUse(use: recorder.runs[useRun - 1].statement, handler: registeredHandler(useRun)))
    return useRun
  }

  mutating func endCodeUseRun(_ useRun: Int?) {
    if useRun != nil { recorder.codeUses.removeLast() }
  }

  /// An execute step planned in a build: a statement of its own, its run in the use's
  /// (docs/building/planning.md § "Statements").
  mutating func addExecuteStep(_ planned: inout PlannedStatement) {
    let run = executeStatement(name: planned.execute!.name, label: planned.execute!.label)
      .flatMap { beginRun($0) }
    planned.run = run
    countStep(&planned)
    track(&planned, asName: nil)
    steps.append(planned)
    endRun(run)
  }
}
