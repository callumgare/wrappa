import Foundation
import WrappaExtensionKit
import WrappaSyntax

// The plan as `wrappa plan` prints it: each statement the run order reaches as its chunks'
// `display`, each value in place where it's known (docs/cli/plan.md § "wrappa plan",
// docs/formats/plan.md § "Content and spans").
extension Plan {
  /// The plan as text: each run's statement as `fmt` lays it out, its values in place, a
  /// block's runs indented under it, a branch not taken `(Not taken)`, a custom or code
  /// instruction's statements under its use; with a target, the top level's under
  /// `TOP LEVEL`; the build's end's under `BUILD END`; and the space it needs, last.
  public var text: String {
    let writer = PlanTextWriter(plan: self)
    return writer.text()
  }

  /// A run's statement as the plan's text shows it: each chunk's `display`, its run's
  /// values in place, a line each (docs/internals/building.md § "A run key" - its planned form).
  package func plannedText(of run: PlanRun) -> String? {
    guard statements.indices.contains(run.statement - 1) else { return nil }
    let statement = statements[run.statement - 1]
    guard statement.id == run.statement else { return nil }
    return PlanTextWriter.shownChunks(statement, run: run).joined(separator: "\n")
  }

  /// A run's statement as written, each chunk's `display` with no values in place, a line
  /// each.
  package func displayText(of run: PlanRun) -> String? {
    guard statements.indices.contains(run.statement - 1) else { return nil }
    let statement = statements[run.statement - 1]
    guard statement.id == run.statement else { return nil }
    return statement.content.map(\.display).joined(separator: "\n")
  }

  /// A run's `${…}`s, each its expression as written and its value there, in order.
  package func expressions(of run: PlanRun) -> [(expression: String, value: JSONValue)] {
    guard statements.indices.contains(run.statement - 1) else { return [] }
    let statement = statements[run.statement - 1]
    guard statement.id == run.statement else { return [] }
    var found: [(expression: String, value: JSONValue)] = []
    var next = 0
    let values = run.values
    for chunk in statement.content {
      let scalars = Array(chunk.display.unicodeScalars)
      for span in chunk.spans {
        defer { next += 1 }
        guard span.kind == "expression", next < values.count, span.start <= span.end,
          span.end <= scalars.count
        else { continue }
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars[span.start..<span.end])
        found.append((String(text), values[next]))
      }
    }
    return found
  }
}

/// Writes a plan's text from its statements and runs.
private struct PlanTextWriter {
  let plan: Plan
  let statements: [Int: PlanStatement]
  let steps: [Int: PlannedStatement]
  let children: [Int: [PlanRun]]
  /// The last `LAUNCH` the run order reaches, which is the one the target records.
  let lastLaunchRun: Int?

  init(plan: Plan) {
    self.plan = plan
    statements = Dictionary(
      plan.statements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    steps = plan.stepsByRun
    var children: [Int: [PlanRun]] = [:]
    for run in plan.runs {
      if let parent = run.parent { children[parent, default: []].append(run) }
    }
    self.children = children
    let launches = Set(
      plan.statements.filter { $0.instruction.keyword == "LAUNCH" }.map(\.id))
    lastLaunchRun =
      plan.runs.last { run in
        !plan.buildEndRunIDs.contains(run.run) && launches.contains(run.statement)
      }?.run
  }

  func text() -> String {
    var lines: [String] = []
    let top = plan.runs.filter { $0.parent == nil && !plan.buildEndRunIDs.contains($0.run) }
    if plan.target != nil {
      let level = top.filter { $0.stage == nil }
      if !level.isEmpty {
        lines.append("TOP LEVEL")
        for run in level { lines += self.lines(run, indent: "  ") }
      }
      for run in top where run.stage != nil { lines += self.lines(run, indent: "") }
    } else {
      for run in top { lines += self.lines(run, indent: "") }
    }
    let ends = plan.runs.filter { $0.parent == nil && plan.buildEndRunIDs.contains($0.run) }
    if !ends.isEmpty {
      lines.append("BUILD END")
      for run in ends { lines += self.lines(run, indent: "  ") }
    }
    lines.append(plan.spaceText)
    return lines.joined(separator: "\n") + "\n"
  }

  /// A run's lines: its chunks, the runs in it under the chunk whose body they're in.
  func lines(_ run: PlanRun, indent: String) -> [String] {
    guard let statement = statements[run.statement] else { return [] }
    let keyword = statement.instruction.keyword
    // A PARAM is its use's, or its module's, to show: its value is in what reads it.
    if keyword == "PARAM" { return [] }
    let shown = Self.shownChunks(statement, run: run)
    let inner = indent + "  "
    var lines = Self.indented(shown.first ?? "", indent)
    if let step = steps[run.run] {
      lines += step.stepNotes(indent: inner)
    } else {
      lines += Self.decodedNotes(run, indent: inner)
    }
    // An input's value as it was read: given, or its default (docs/cli/plan.md § "wrappa plan").
    if keyword == "INPUT", let result = run.fields["result"] {
      lines.append(inner + "# is " + result.jsonText)
    }
    let runs = children[run.run] ?? []
    guard let bodies = statement.bodies else {
      // A use, a USE: the runs in it, under it.
      for child in runs { lines += self.lines(child, indent: inner) }
      return lines
    }
    // The LAUNCH the target reached: its steps as planned for the launch, the handlers that
    // take part in each under it (docs/formats/plan.md § "The plan as JSON" - what the
    // plan records is in it, in text as in JSON).
    if run.run == lastLaunchRun, let launch = plan.launch, case .steps(let nodes, _) = launch.form {
      for node in nodes { lines += node.unplacedLines(indent: inner) }
      if shown.count > 1, let end = shown.last { lines += Self.indented(end, indent) }
      return lines
    }
    if runs.isEmpty && !["IF", "FOR", "STAGE", "LAYER-HINT"].contains(keyword) {
      // A definition reached: its body as written, none of it run here.
      for (index, body) in bodies.enumerated() {
        if index > 0 { lines += Self.indented(shown[index], indent) }
        Self.add((body ?? []).flatMap { written($0, indent: inner) }, to: &lines)
      }
      return lines
    }
    return lines + bodyLines(bodies, shown: shown, run: run, runs: runs, indent: indent)
  }

  /// Each chunk's display, values in place; a stage shown by its name in the run order, a
  /// module's through the module's name.
  static func shownChunks(_ statement: PlanStatement, run: PlanRun) -> [String] {
    var shown = displays(statement, values: run.values)
    let keyword = statement.instruction.keyword
    guard ["STAGE", "FROM"].contains(keyword), let first = shown.first else { return shown }
    var words = first.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    if keyword == "STAGE", let name = run.fields["stage"]?.stringValue, words.count >= 2 {
      words[1] = name
    }
    // A folder FROM names, in full, as every path in a plan is (docs/formats/plan.md
    // § "Its schema" - the top level's FROM).
    if let folder = run.fields["from"]?["folder"]?.stringValue,
      let from = words.firstIndex(where: { $0.uppercased() == "FROM" }), from + 1 < words.count
    {
      words.replaceSubrange(
        (from + 1)..., with: [PlannedStatement.wordText(.string(folder))])
    }
    shown[0] = words.joined(separator: " ")
    return shown
  }

  /// A block's chunks after its first and the runs in it: an IF's under the branch taken,
  /// `(Not taken)` under each other; a `WITH`'s under it.
  func bodyLines(
    _ bodies: [[Int]?], shown: [String], run: PlanRun, runs: [PlanRun], indent: String
  ) -> [String] {
    let inner = indent + "  "
    let isIf = statements[run.statement]?.instruction.keyword == "IF"
    let taken = run.fields["branch-taken"]
    var lines: [String] = []
    for (index, body) in bodies.enumerated() {
      if index > 0 { lines += Self.indented(shown[index], indent) }
      guard body != nil else { continue }
      if isIf, taken?.intValue != index {
        lines.append(inner + "(Not taken)")
      } else if isIf {
        for child in runs { lines += self.lines(child, indent: inner) }
      } else {
        // What a handler answered with is in no body: it's under the first.
        let later = bodies.enumerated().filter { $0.offset > 0 }.compactMap(\.element)
        for child in runs {
          let home = later.firstIndex { $0.contains(child.statement) }.map { $0 + 1 } ?? 0
          if home == index { lines += self.lines(child, indent: inner) }
        }
      }
    }
    return lines
  }

  /// A statement as written, with no values: a definition's body.
  func written(_ id: Int, indent: String) -> [String] {
    guard let statement = statements[id] else { return [] }
    var lines: [String] = []
    for (index, chunk) in statement.content.enumerated() {
      lines += Self.indented(chunk.display, indent)
      let body = statement.bodies?[index] ?? []
      Self.add(body.flatMap { written($0, indent: indent + "  ") }, to: &lines)
    }
    return lines
  }

  /// Adds a body's lines under its statement's: a `THEN`'s one line on the `THEN`'s own
  /// (docs/wrapp/instructions/on.md § "ON").
  static func add(_ body: [String], to lines: inout [String]) {
    guard let head = lines.last, head.hasSuffix(" THEN"), body.count == 1 else {
      lines += body
      return
    }
    lines[lines.count - 1] = head + " " + body[0].trimmingCharacters(in: .whitespaces)
  }

  /// Each chunk's display with its values in place: a value known put where its span is,
  /// one not known left as written.
  static func displays(_ statement: PlanStatement, values: [JSONValue]) -> [String] {
    var next = 0
    let keyword = statement.instruction.keyword
    return statement.content.map { chunk in
      let spans = chunk.spans
      let mine = Array(values.dropFirst(next).prefix(spans.count))
      next += spans.count
      var scalars = Array(chunk.display.unicodeScalars)
      // Replaced from the end, an outer span over the spans inside it.
      var covered: [(start: Int, end: Int)] = []
      var replacements: [(start: Int, end: Int, text: String)] = []
      for (index, span) in spans.enumerated() {
        guard index < mine.count, mine[index] != .null else { continue }
        if covered.contains(where: { $0.start <= span.start && span.end <= $0.end }) { continue }
        covered.append((span.start, span.end))
        let text = Self.valueText(
          mine[index], span: span, keyword: keyword, chunk: chunk.display, scalars: scalars)
        replacements.append((span.start, span.end, text))
      }
      for replacement in replacements.sorted(by: { $0.start > $1.start })
      where replacement.end <= scalars.count {
        scalars.replaceSubrange(
          replacement.start..<replacement.end, with: Array(replacement.text.unicodeScalars))
      }
      var text = String.UnicodeScalarView()
      text.append(contentsOf: scalars)
      return String(text)
    }
  }

  /// A value as text where its span is: JSON where an expression is written bare (a
  /// condition, a list, what follows `=`), a word where it's a whole word, its text inside
  /// one or in a command.
  static func valueText(
    _ value: JSONValue, span: PlanChunk.Span, keyword: String, chunk: String,
    scalars: [Unicode.Scalar]
  ) -> String {
    let before = String(String.UnicodeScalarView(scalars[..<span.start]))
    let bare =
      ["IF", "ELSE", "FOR", "WHILE", "UNTIL"].contains(keyword)
      || before.range(of: " = ") != nil && ["CONST", "STATE", "SET", "INPUT"].contains(keyword)
    // In a string an expression holds, its text.
    let inString = before.filter { $0 == "\"" }.count % 2 == 1
    if bare && span.kind == "expression" && !inString { return value.jsonText }
    if span.kind == "path" { return PlannedStatement.wordText(value) }
    let whole =
      (span.start == 0 || scalars[span.start - 1] == " ")
      && (span.end == scalars.count || scalars[span.end] == " " || scalars[span.end] == "\n")
    if whole && !["RUN", "START"].contains(keyword) { return PlannedStatement.wordText(value) }
    return value.stringValue ?? value.jsonText
  }

  /// What's under a step of a decoded plan, which has no steps: the same notes, from the
  /// fields its run keeps (docs/swift-api.md § "Checking and planning" - a decoded plan is
  /// for reading).
  static func decodedNotes(_ run: PlanRun, indent: String) -> [String] {
    let fields = run.stepFields
    guard !fields.isEmpty else { return [] }
    let reader = PlanReader(codingPath: [])
    if let work = fields["work"] {
      var lines: [String] = []
      if let needs = work["needs"], needs.objectValue?.isEmpty == false {
        lines.append(indent + "# needs " + needs.jsonText)
      }
      let calls = (try? reader.array(work["calls"], "calls").map(reader.step)) ?? []
      return lines + calls.flatMap { $0.unplacedLines(indent: indent) }
    }
    var node = PlannedStatement(
      keyword: "", options: [], arguments: [],
      at: SourceLocation(file: "", line: 0, column: 0), via: [])
    node.handledBy = (try? reader.handlings(.object(fields))) ?? []
    node.rewrittenBy = fields["rewritten-by"]?.arrayValue?.compactMap(\.stringValue) ?? []
    if fields["unpacker"] == .null, let candidates = fields["candidates"]?.arrayValue {
      node.candidates = candidates.compactMap(\.stringValue).map {
        UnpackCandidate(by: $0, extensions: [], magic: [], handler: nil)
      }
    }
    var lines = node.handlingLines(indent: indent)
    for program in fields["programs"]?.arrayValue ?? [] {
      lines.append(indent + "# uses " + PlannedStatement.programText(program))
    }
    return lines
  }

  /// Text indented, each of its lines.
  static func indented(_ text: String, _ indent: String) -> [String] {
    text.split(separator: "\n", omittingEmptySubsequences: false).map { indent + $0 }
  }
}

extension PlannedStatement {
  /// What a step's run adds under it as text: the handlers that take part, the programs it
  /// uses (docs/isolation.md § "How one is resolved"); an execute step's calls, each fully
  /// planned (docs/extensions/executable-handlers.md § "When the build is planned").
  func stepNotes(indent: String) -> [String] {
    if let execute {
      // What its work needs, as declared, then its calls.
      var needs: [String] = []
      if let declared = execute.needs.objectValue, !declared.isEmpty {
        needs.append(indent + "# needs " + execute.needs.jsonText)
      }
      return needs + execute.calls.flatMap { $0.unplacedLines(indent: indent) }
    }
    var lines = handlingLines(indent: indent)
    for program in programs ?? [] { lines.append(indent + "# uses " + Self.programText(program)) }
    return lines
  }

  /// A node's lines with no place after them: the plan's text says where nothing is written.
  func unplacedLines(indent: String) -> [String] {
    lines(indent: indent).map { line in
      guard line.hasPrefix(indent) else { return line }
      var rest = String(line.dropFirst(indent.count))
      if let place = rest.range(of: "    # ", options: .backwards) {
        rest = String(rest[..<place.lowerBound])
      }
      return indent + rest
    }
  }
}
