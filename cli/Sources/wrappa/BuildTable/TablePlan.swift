import Foundation
import Wrappa

/// What the table reads of the plan `build-planned` carries: its statements, as written and
/// shown, and its runs, by id (docs/formats/plan.md § "Its schema").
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

  /// A piece of a statement's text (docs/formats/plan.md § "Content and spans").
  struct Chunk {
    var display: String
    var at: Place?
    var spans: [Span]
    /// Whether its lines after the first are a block's: a `RUN`'s command
    /// written as one, and its `WITH`.
    var isBlock = false

    /// Whether a block's command has lines after its first, which compact leaves out.
    var hasMoreLines: Bool {
      let lines = display.split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) }
      return isBlock && lines.count > 2
    }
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

    /// Whether it's a `RUN --detach`, whose process runs beside the steps after it, and
    /// which isn't one itself.
    var isDetachedRun = false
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

  /// One of the plan's warnings (docs/formats/plan.md § "Its schema").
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
        handler: statement["registers"]?["handler"]?.stringValue,
        isDetachedRun: statement["detached"]?.boolValue == true)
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

  /// Whether it's a `RUN` written as a block: a step all the same, whose command
  /// and `WITH` are its own text rather than statements the build reaches in it.
  func isBlockStep(_ statement: Statement) -> Bool {
    statement.bodies != nil && statement.keyword == "RUN"
  }

  /// A step's text and its values: for one written as a block, all of it, its command, its
  /// `WITH` and its `END`s, as `wrappa fmt` lays them out, each value from the run of the
  /// statement it's in.
  func text(of statement: Statement, _ run: Run) -> (chunk: Chunk, values: [JSONValue?]) {
    guard isBlockStep(statement) else {
      let chunk = statement.content.first ?? Chunk(display: "", at: nil, spans: [])
      return (chunk, values(of: run, chunk: 0))
    }
    var layout = Layout()
    lay(out: statement, run, indent: 0, in: &layout)
    return (
      Chunk(
        display: layout.text, at: statement.content.first?.at, spans: layout.spans, isBlock: true),
      layout.values
    )
  }

  /// A statement's id, and those of the statements in its bodies.
  func withInner(_ statement: Statement) -> [Int] {
    let inner = (statement.bodies ?? []).flatMap { $0 ?? [] }.filter { $0 < statement.id }
    return [statement.id] + inner.compactMap { statements[$0] }.flatMap(withInner)
  }

  /// The one statement of an `ON … THEN`'s body, which is on its line and has no `END`.
  func then(of statement: Statement) -> Statement? {
    guard statement.content.count == 1, let id = statement.bodies?.first??.first,
      id < statement.id
    else { return nil }
    return statements[id]
  }

  /// A statement with its bodies, each a step further in.
  func display(of statement: Statement) -> String {
    var layout = Layout()
    lay(out: statement, nil, indent: 0, in: &layout)
    return layout.text
  }

  /// Statements written one under another, with each `${…}` and its value placed.
  private struct Layout {
    var text = ""
    var spans: [Span] = []
    var values: [JSONValue?] = []

    /// Adds a chunk on a line of its own, or after what's there (an `ON … THEN`'s body).
    mutating func add(_ chunk: Chunk, _ given: [JSONValue?], indent: Int, sameLine: Bool) {
      let margin = String(repeating: " ", count: indent)
      if sameLine {
        text += " "
      } else {
        text += (text.isEmpty ? "" : "\n") + margin
      }
      let base = text.unicodeScalars.count
      let scalars = Array(chunk.display.unicodeScalars)
      text += chunk.display.replacing("\n", with: "\n" + margin)
      for (index, span) in chunk.spans.enumerated() {
        let moved = base + scalars[..<span.start].count { $0 == "\n" } * indent
        spans.append(Span(start: span.start + moved, end: span.end + moved, kind: span.kind))
        values.append(index < given.count ? given[index] : nil)
      }
    }
  }

  private func lay(
    out statement: Statement, _ run: Run?, indent: Int, in layout: inout Layout,
    sameLine: Bool = false
  ) {
    func inner(_ id: Int, indent: Int, sameLine: Bool = false) {
      guard let found = statements[id] else { return }
      let reached = run.flatMap { run in
        runs.values.first { $0.parent == run.id && $0.statement == id }
      }
      lay(out: found, reached, indent: indent, in: &layout, sameLine: sameLine)
    }
    let then = then(of: statement)
    for (index, chunk) in statement.content.enumerated() {
      layout.add(
        chunk, run.map { values(of: $0, chunk: index) } ?? [], indent: indent,
        sameLine: sameLine && index == 0)
      if let then {
        inner(then.id, indent: indent, sameLine: true)
        continue
      }
      guard let bodies = statement.bodies, index < bodies.count else { continue }
      // A statement's body holds only those before it, so a replayed plan can't loop.
      for id in bodies[index] ?? [] where id < statement.id { inner(id, indent: indent + 2) }
    }
  }

  /// Whether a statement is a block, whose body is shown under it: one with bodies, a custom
  /// or code instruction's use, or a `USE`.
  func isBlock(_ statement: Statement) -> Bool {
    if isBlockStep(statement) { return false }
    return statement.bodies != nil || statement.registeredBy != nil || statement.keyword == "USE"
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
