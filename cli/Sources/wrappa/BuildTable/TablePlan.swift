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
      statements[id] = Statement(
        id: id,
        keyword: instruction?.stringValue ?? instruction?["keyword"]?.stringValue ?? "",
        registeredBy: instruction?["registered-by"]?.intValue,
        content: (statement["content"]?.arrayValue ?? []).map(Self.chunk),
        bodies: statement["bodies"]?.arrayValue?.map { $0.arrayValue?.compactMap(\.intValue) },
        handler: statement["registers"]?["handler"]?.stringValue)
    }
    for run in (plan["run-order"]?.arrayValue ?? []) + (plan["build-end"]?.arrayValue ?? []) {
      guard let id = run["run"]?.intValue, let statement = run["statement"]?.intValue else {
        continue
      }
      runs[id] = Run(
        id: id, statement: statement, parent: run["in"]?.intValue, round: run["round"]?.intValue,
        stage: run["stage"]?.stringValue, branchTaken: run["branch-taken"]?.intValue,
        rounds: run["rounds"]?.arrayValue, values: run["values"]?.arrayValue ?? [])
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

  private static func chunk(_ json: JSONValue) -> Chunk {
    Chunk(
      display: json["display"]?.stringValue ?? json["text"]?.stringValue ?? "",
      at: place(json["at"]),
      spans: (json["spans"]?.arrayValue ?? []).compactMap { span in
        guard let start = span["start"]?.intValue, let end = span["end"]?.intValue else {
          return nil
        }
        return Span(start: start, end: end, kind: span["kind"]?.stringValue ?? "")
      })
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
