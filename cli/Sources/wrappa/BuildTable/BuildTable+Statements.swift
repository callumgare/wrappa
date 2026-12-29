import Foundation
import Wrappa

extension BuildTable {
  /// How far below a block's first row its `END` names it.
  static let endNamedFrom = 10

  mutating func started(_ event: JSONValue) {
    file = event["file"]?.stringValue ?? ""
    target = event["target"]?.stringValue
    inputs = event["inputs"]?.objectValue ?? [:]
    cacheOn = event["cache"]?.stringValue != "off"
  }

  /// The plan: the table starts, with its header (docs/cli/build.md § "Progress").
  mutating func planned(_ event: JSONValue) {
    guard let json = event["plan"] else { return }
    let plan = TablePlan(json: json)
    self.plan = plan
    append(headerRows(plan))
    // The header shows those about no statement and no place.
    for (index, warning) in plan.warnings.enumerated()
    where warning.statement == nil && warning.at == nil {
      planWarningsShown.insert(index)
    }
  }

  // MARK: Reached

  mutating func reached(_ event: JSONValue, at time: Date) {
    guard let plan, let id = event["run"]?.intValue, let run = plan.runs[id],
      let statement = plan.statements[run.statement]
    else { return }
    flushPending()
    let parentState = run.parent.flatMap { runs[$0] }
    let block = plan.isBlock(statement)
    let ends = event["ends"]?.boolValue ?? false
    // What a step only holds isn't drawn; nor, in compact, what isn't a step (docs/cli/build.md § "Detail levels").
    let inLeaf = parentState.map { !$0.block } ?? false
    let notStep = Self.isNoStep(statement)
    let visible = isFull ? !(inLeaf && !ends) : !block && ends && !notStep
    // A step that has a stage built in it (one it needs) has its first rows written first.
    if visible, let parent = run.parent, let state = parentState, !state.block, !state.headed,
      state.visible
    {
      head(parent, forChild: true)
    }
    if let parent = run.parent { headRound(of: parent, for: run) }
    var state = RunState(
      reachedAt: time, ends: ends, muted: event["unchanged"]?.boolValue ?? false,
      depth: parentState.map { $0.depth + 1 } ?? 0, visible: visible, block: block,
      log: OutputLog(limit: lineLimit))
    state.hiddenInCompact = !isFull && !block && ends && notStep
    // Why it ran: full shows it, and compact for a step that fails.
    if let reason = event["cache-miss-reason"] { state.startLabels += whyLabels(reason) }
    if isDebug, nothingToRestore(id, event) {
      state.startLabels.append([
        TableSpan("(Nothing to restore: no earlier build)", style: TableStyle.added)
      ])
    }
    // A step written as a block shows those about what's in it too, which has no row.
    let shown = plan.isBlockStep(statement) ? plan.withInner(statement) : [run.statement]
    let warnings = shown.flatMap { planWarnings(for: $0) }
    if isFull {
      state.startLabels += warnings.map { warningSpans($0.message, check: $0.check, at: nil) }
    } else if !warnings.isEmpty {
      append(warnings.map { row(warningSpans($0.message, check: $0.check, at: $0.at)) })
    }
    runs[id] = state
    guard visible else { return }
    if block {
      state.firstRow = rowCount
      runs[id] = state
      blockHead(id, statement, run, state)
      if let text = restoredLater.removeValue(forKey: id) {
        append([bodyLabelRow(text, depth: state.depth + 1, muted: false)])
      }
    } else if ends {
      running.append(id)
    } else {
      pending.append(id)
    }
  }

  /// Whether a statement isn't a step though the build runs it: compact draws no row for it.
  static func isNoStep(_ statement: TablePlan.Statement) -> Bool {
    statement.isDetachedRun || ["MOUNT", "UNMOUNT", "STOP", "WAIT"].contains(statement.keyword)
  }

  /// Whether a step reached is a stage's first that runs with no reason, the cache on and no
  /// step before it in its chain restored: debug says there was nothing to restore.
  mutating func nothingToRestore(_ id: Int, _ event: JSONValue) -> Bool {
    guard let plan, event["ends"]?.boolValue == true, let stage = plan.stageRun(of: id),
      let statement = plan.statement(of: id), !plan.isBlock(statement),
      !Self.isNoStep(statement)
    else { return false }
    let first = stagesStepped.insert(stage).inserted
    let runs = event["handled-by"] != nil
    let chain = plan.chain(ofStage: stage)
    let restoredBefore = !stagesRestored.isDisjoint(with: chain)
    if !runs { stagesRestored.insert(stage) }
    return first && runs && cacheOn && event["cache-miss-reason"] == nil && !restoredBefore
  }

  /// The plan's warnings about a statement not yet shown, marked shown.
  mutating func planWarnings(for statement: Int) -> [TablePlan.Warning] {
    guard let plan else { return [] }
    var found: [TablePlan.Warning] = []
    for (index, warning) in plan.warnings.enumerated()
    where warning.statement == statement && !planWarningsShown.contains(index) {
      planWarningsShown.insert(index)
      found.append(warning)
    }
    return found
  }

  /// A `FOR`'s round headed as its first run is reached: `(Loop 1/3, patch = "subtitles")`.
  mutating func headRound(of parent: Int, for run: TablePlan.Run) {
    guard isFull, let plan, let round = run.round, var state = runs[parent], state.visible,
      state.round != round, let statement = plan.statement(of: parent), statement.keyword == "FOR"
    else { return }
    state.round = round
    runs[parent] = state
    let rounds = plan.runs[parent]?.rounds ?? []
    let value = round < rounds.count ? TableText.json(rounds[round]) : "null"
    let text = "Loop \(round + 1)/\(rounds.count), \(plan.forName(statement)) = \(value)"
    append([bodyLabelRow(text, depth: state.depth + 1, muted: state.muted)])
  }

  /// A step's first rows written before it ends: `plain`'s at its first line of output, or a
  /// step's when a stage it needs is built in it.
  mutating func head(_ id: Int, forChild: Bool = false) {
    guard var state = runs[id], !state.headed, state.visible else { return }
    flushPending()
    var rows = statementRows(id, state, status: .none, grouped: true)
    if isFull { rows += state.startLabels.map { labelRow($0, depth: depth(state), grouped: true) } }
    append(rows, counted: forChild ? nil : 0)
    state.headed = true
    state.headedForChild = forChild
    runs[id] = state
  }

  // MARK: Blocks

  /// A block's rows as it's reached: its first line, or, for a definition, all of it.
  mutating func blockHead(
    _ id: Int, _ statement: TablePlan.Statement, _ run: TablePlan.Run, _ state: RunState
  ) {
    guard let plan else { return }
    if plan.isDefinition(statement) {
      append(definitionRows(statement.id, depth: state.depth, muted: state.muted))
      return
    }
    let rows = StatementRows(
      depth: state.depth, muted: state.muted, grouped: false, shortening: shortening)
    var chunk = statement.content.first ?? TablePlan.Chunk(display: "", at: nil, spans: [])
    if let stage = run.stage { chunk = renamed(chunk, stage: stage) }
    var head = rows.rows(chunk, values: plan.values(of: run, chunk: 0), status: .none)
    head += state.startLabels.map { labelRow($0, depth: state.depth, grouped: false) }
    if statement.keyword == "IF" {
      let taken = run.branchTaken ?? statement.content.count
      for index in 0..<min(taken, statement.content.count - 1) {
        if index > 0 {
          head += rows.rows(
            statement.content[index], values: plan.values(of: run, chunk: index), status: .none)
        }
        head.append(bodyLabelRow("Not taken", depth: state.depth + 1, muted: state.muted))
      }
      if taken > 0, taken < statement.content.count - 1 {
        head += rows.rows(
          statement.content[taken], values: plan.values(of: run, chunk: taken), status: .none)
      }
    } else if let register = plan.register(of: statement) {
      head.append(fromRow(register, depth: state.depth + 1, muted: state.muted))
    }
    append(head)
    if !state.ends { blockTail(id) }
  }

  /// A module's stage named as the run order names it.
  func renamed(_ chunk: TablePlan.Chunk, stage: String) -> TablePlan.Chunk {
    var words = chunk.display.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
      .map(String.init)
    guard words.count >= 2, words[1] != stage, words[0] == "STAGE", chunk.spans.isEmpty else {
      return chunk
    }
    words[1] = stage
    return TablePlan.Chunk(display: words.joined(separator: " "), at: chunk.at, spans: [])
  }

  /// `(From <file>:<line>)` over a custom instruction's statements, linked; a code
  /// instruction's program, unlinked.
  func fromRow(_ register: TablePlan.Statement, depth: Int, muted: Bool) -> TableRow {
    if let handler = register.handler {
      return bodyLabelRow("From \(handler)", depth: depth, muted: muted)
    }
    guard let at = register.content.first?.at else {
      return bodyLabelRow("From", depth: depth, muted: muted)
    }
    return bodyLabelRow("From \(at.file):\(at.line)", depth: depth, muted: muted, link: link(at))
  }

  /// A block's rows once its body has run: the branches after the one taken, and its `END`,
  /// with its status; none for one whose step failed or was cancelled.
  mutating func blockTail(_ id: Int) {
    guard let plan, var state = runs[id], let run = plan.runs[id],
      let statement = plan.statements[run.statement],
      !state.written
    else { return }
    state.written = true
    runs[id] = state
    if state.outcome == "failed" || state.outcome == "cancelled" { return }
    let rows = StatementRows(
      depth: state.depth, muted: state.muted, grouped: false, shortening: shortening)
    var tail: [TableRow] = []
    if statement.keyword == "IF", let taken = run.branchTaken {
      for index in (taken + 1)..<max(statement.content.count - 1, taken + 1) {
        tail += rows.rows(statement.content[index], values: nil, status: .none)
        tail.append(bodyLabelRow("Not taken", depth: state.depth + 1, muted: state.muted))
      }
    }
    guard statement.content.count > 1, let end = statement.content.last else {
      append(tail)
      return
    }
    let status: TableRow.Status = state.ends ? status(state) : .none
    var endRow = rows.rows(end, values: nil, status: status)
    if rowCount + tail.count - state.firstRow >= Self.endNamedFrom, !endRow.isEmpty {
      endRow[0].spans.append(
        TableSpan(" (of \(blockName(statement, run)))", style: TableStyle.added(muted: state.muted))
      )
    }
    append(tail + endRow)
  }

  /// What an `END` names: `stage game`, `FOR patch`, or the block's keyword.
  func blockName(_ statement: TablePlan.Statement, _ run: TablePlan.Run) -> String {
    if let stage = run.stage { return "stage \(stage)" }
    if statement.keyword == "FOR", let plan { return "FOR \(plan.forName(statement))" }
    return statement.keyword
  }

  /// A definition's rows, its body under it, though the build doesn't run it: no status and
  /// no values.
  mutating func definitionRows(_ id: Int, depth: Int, muted: Bool) -> [TableRow] {
    guard let plan, let statement = plan.statements[id] else { return [] }
    let rows = StatementRows(depth: depth, muted: muted, grouped: false, shortening: shortening)
    var result: [TableRow] = []
    if let then = plan.then(of: statement) {
      result = rows.rows(
        TablePlan.Chunk(display: plan.display(of: statement), at: nil, spans: []), values: nil,
        status: .none)
      result += [id, then.id].flatMap { planWarnings(for: $0) }.map {
        labelRow(warningSpans($0.message, check: $0.check, at: nil), depth: depth, grouped: false)
      }
      return result
    }
    for (index, chunk) in statement.content.enumerated() {
      var chunkRows = rows.rows(chunk, values: nil, status: .none)
      if index > 0, index == statement.content.count - 1, result.count >= Self.endNamedFrom,
        !chunkRows.isEmpty
      {
        chunkRows[0].spans.append(
          TableSpan(" (of \(statement.keyword))", style: TableStyle.added(muted: muted)))
      }
      result += chunkRows
      // The plan's warnings about it, under its first line.
      // docs/cli/build.md § "Progress"
      if index == 0 {
        result += planWarnings(for: id).map {
          labelRow(
            warningSpans($0.message, check: $0.check, at: nil), depth: depth, grouped: false)
        }
      }
      for body in statement.bodies.flatMap({ index < $0.count ? $0[index] : nil }) ?? [] {
        result += definitionRows(body, depth: depth + 1, muted: muted)
      }
    }
    return result
  }

  // MARK: Ended

  mutating func ended(_ event: JSONValue) {
    guard let id = event["run"]?.intValue, var state = runs[id] else { return }
    state.outcome = event["outcome"]?.stringValue
    state.duration = event["duration"]?.numberValue ?? 0
    state.error = event["error"]
    runs[id] = state
    if state.block {
      if isFull, state.visible {
        flushPending()
        blockTail(id)
      } else if !isFull, plan?.runs[id]?.stage != nil {
        flushPending()
        flushCached()
      }
      return
    }
    running.removeAll { $0 == id }
    if state.outcome == "ran", isStep(id) { stepTimes.append((id, state.duration)) }
    if state.outcome == "ran", let process = startedProcess(id, state) { processes[id] = process }
    // compact's MOUNT or WAIT that fails is drawn after all, as a step that fails is.
    if state.hiddenInCompact, state.outcome == "failed" || state.outcome == "cancelled" {
      state.visible = true
      runs[id] = state
    }
    guard state.visible else { return }
    if state.outcome == "restored", !isFull, !state.headed {
      flushPending()
      let stage = plan?.stage(of: id)
      if let group = cached, group.stage != stage { flushCached() }
      cached = (stage, (cached?.count ?? 0) + 1)
      state.written = true
      runs[id] = state
      return
    }
    if isPlain, state.headed { flushHeldTrigger(id) }
    if state.outcome == "failed" || state.outcome == "cancelled" {
      flushPending()
      writeFinal(id)
    } else {
      pending.append(id)
    }
  }

  /// Whether a run is a step, which `Slowest steps` and the footer count: not a `MOUNT`,
  /// `RUN --detach` or the like (docs/formats/events.md § "The builder's events").
  func isStep(_ id: Int) -> Bool {
    guard let statement = plan?.statement(of: id) else { return false }
    return !Self.isNoStep(statement)
  }
}
