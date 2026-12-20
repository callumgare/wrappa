import Foundation
import Wrappa

/// What the table reads of the plan `build-planned` carries: its statements, as written and
/// shown, and its runs, by id (docs/building/planning.md § "Its schema").
struct TablePlan {
  /// A where: a file, as the plan names it, and a line.
  struct Place: Equatable {
    var file: String
    var line: Int
  }

  /// Where a value goes in a chunk's `display`, in Unicode scalars.
  struct Span: Equatable {
    var start: Int
    var end: Int
    var kind: String
  }

  /// A piece of a statement's text (docs/building/planning.md § "Content and spans").
  struct Chunk {
    var display: String
    var at: Place?
    var spans: [Span]
  }

  struct Statement {
    var id: Int
    /// Its instruction's keyword: wrappa's own, or a registered one's.
    var keyword: String
    /// The `REGISTER INSTRUCTION` that registered its instruction, for a custom or code
    /// instruction's use.
    var registeredBy: Int?
    var content: [Chunk]
    var bodies: [[Int]?]?
    /// A code instruction's handler, on its `REGISTER`.
    var handler: String?
  }

  struct Run {
    var id: Int
    var statement: Int
    /// The run of the block it's in.
    var parent: Int?
    var round: Int?
    /// A `STAGE`'s run's name for its stage.
    var stage: String?
    /// A `STAGE`'s run's stage it's built `FROM`, when that's a stage.
    var fromStage: String?
    /// An `IF`'s run: the chunk whose body ran, or nil for none.
    var branchTaken: Int?
    /// A `FOR`'s run: its name's value in each round.
    var rounds: [JSONValue]?
    var values: [JSONValue]
  }

  /// One of the plan's warnings (docs/building/planning.md § "Its schema").
  struct Warning {
    var check: String?
    var message: String
    var at: Place?
    var statement: Int?
  }

  var statements: [Int: Statement] = [:]
  var runs: [Int: Run] = [:]
  var warnings: [Warning] = []
  /// Each signal's fields, in the order its schema requires them.
  var signalFields: [String: [String]] = [:]

  init(json plan: JSONValue) {
    for statement in plan["statements"]?.arrayValue ?? [] {
      guard let id = statement["id"]?.intValue else { continue }
      let instruction = statement["instruction"]
      let keyword = instruction?.stringValue ?? instruction?["keyword"]?.stringValue ?? ""
      // A plan from a file replayed may be anything: a statement has a chunk at least.
      var content = (statement["content"]?.arrayValue ?? []).map(Self.chunk)
      if content.isEmpty { content = [Chunk(display: keyword, at: nil, spans: [])] }
      statements[id] = Statement(
        id: id, keyword: keyword,
        registeredBy: instruction?["registered-by"]?.intValue,
        content: content,
        bodies: statement["bodies"]?.arrayValue?.map { $0.arrayValue?.compactMap(\.intValue) },
        handler: statement["registers"]?["handler"]?.stringValue)
    }
    for run in (plan["run-order"]?.arrayValue ?? []) + (plan["build-end"]?.arrayValue ?? []) {
      guard let id = run["run"]?.intValue, let statement = run["statement"]?.intValue else {
        continue
      }
      runs[id] = Run(
        id: id, statement: statement, parent: run["in"]?.intValue, round: run["round"]?.intValue,
        stage: run["stage"]?.stringValue, fromStage: run["from"]?["stage"]?.stringValue,
        branchTaken: run["branch-taken"]?.intValue,
        rounds: run["rounds"]?.arrayValue, values: run["values"]?.arrayValue ?? [])
    }
    // An `IF`'s branch taken is one of its chunks.
    for (id, run) in runs {
      if let taken = run.branchTaken,
        !(0..<(statements[run.statement]?.content.count ?? 0)).contains(taken)
      {
        runs[id]?.branchTaken = nil
      }
    }
    warnings = (plan["warnings"]?.arrayValue ?? []).map { warning in
      Warning(
        check: warning["check"]?.stringValue, message: warning["message"]?.stringValue ?? "",
        at: Self.place(warning["at"]), statement: warning["statement"]?.intValue)
    }
    for signal in plan["signals"]?.arrayValue ?? [] {
      guard let name = signal["name"]?.stringValue else { continue }
      signalFields[name] =
        signal["schema"]?["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }
  }

  static func place(_ json: JSONValue?) -> Place? {
    guard let file = json?["file"]?.stringValue, let line = json?["line"]?.intValue else {
      return nil
    }
    return Place(file: file, line: line)
  }

  /// A chunk. A span that isn't inside its text, from a plan replayed from a file, is kept
  /// empty and of no kind, so the values after it still match theirs.
  private static func chunk(_ json: JSONValue) -> Chunk {
    let display = json["display"]?.stringValue ?? json["text"]?.stringValue ?? ""
    let length = display.unicodeScalars.count
    let spans = (json["spans"]?.arrayValue ?? []).map { span in
      guard let start = span["start"]?.intValue, let end = span["end"]?.intValue,
        start >= 0, start <= end, end <= length
      else { return Span(start: 0, end: 0, kind: "") }
      return Span(start: start, end: end, kind: span["kind"]?.stringValue ?? "")
    }
    return Chunk(display: display, at: place(json["at"]), spans: spans)
  }

  func statement(of run: Int) -> Statement? {
    runs[run].flatMap { statements[$0.statement] }
  }

  /// The values of a chunk's spans, from the run's: one for each span of every chunk, in order.
  func values(of run: Run, chunk index: Int) -> [JSONValue?] {
    guard let statement = statements[run.statement], index < statement.content.count else {
      return []
    }
    let offset = statement.content[..<index].reduce(0) { $0 + $1.spans.count }
    return statement.content[index].spans.indices.map { span in
      offset + span < run.values.count ? run.values[offset + span] : nil
    }
  }

  /// Whether a statement is a block, whose body is shown under it: one with bodies, a custom
  /// or code instruction's use, or a `USE` (docs/cli.md § "Blocks in the table").
  func isBlock(_ statement: Statement) -> Bool {
    statement.bodies != nil || statement.registeredBy != nil || statement.keyword == "USE"
  }

  /// Whether it's a definition, whose body the build doesn't run but the table draws.
  func isDefinition(_ statement: Statement) -> Bool {
    statement.bodies != nil && ["LAUNCH", "SIGNAL", "REGISTER", "ON"].contains(statement.keyword)
  }

  /// The stage a run is in, as the run order names it, or nil for the default build's.
  func stage(of run: Int) -> String? {
    var current = runs[run]
    while let found = current {
      if let stage = found.stage { return stage }
      current = found.parent.flatMap { runs[$0] }
    }
    return nil
  }

  /// The run of the `STAGE` a run is in.
  func stageRun(of run: Int) -> Int? {
    var current = runs[run]
    while let found = current {
      if found.stage != nil { return found.id }
      current = found.parent.flatMap { runs[$0] }
    }
    return nil
  }

  /// A stage's chain: its run, then those of the stages it's built `FROM`.
  func chain(ofStage stage: Int) -> [Int] {
    var found: [Int] = []
    var current: Int? = stage
    while let id = current, !found.contains(id), let run = runs[id] {
      found.append(id)
      current = run.fromStage.flatMap { name in runs.values.first { $0.stage == name }?.id }
    }
    return found
  }

  /// A `FOR`'s name: its first line's second word.
  func forName(_ statement: Statement) -> String {
    let words = (statement.content.first?.display ?? "").split(separator: " ")
    return words.count > 1 ? String(words[1]) : ""
  }

  /// The `REGISTER INSTRUCTION` behind a custom or code instruction's use.
  func register(of statement: Statement) -> Statement? {
    statement.registeredBy.flatMap { statements[$0] }
  }
}
