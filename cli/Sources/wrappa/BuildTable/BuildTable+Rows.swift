import Foundation
import Wrappa

extension BuildTable {
  /// How many of a running step's last lines are shown.
  static let tail = 6
  /// How many of a failed step's last lines stay.
  static let failureLines = 200

  // MARK: A statement's rows

  /// A statement's first rows: its first chunk as full writes it, or compact's one row. A
  /// failed step's, in compact, is drawn whole, as full draws it, its checksums shortened only
  /// when it doesn't fit (docs/cli/build.md § "Failures in the table").
  func statementRows(
    _ id: Int, _ state: RunState, status: TableRow.Status, grouped: Bool, whole: Bool = false
  ) -> [TableRow] {
    var rows = rowCache.rows("\(id) \(grouped) \(whole)") {
      statementRows(id, state, grouped: grouped, whole: whole)
    }
    if !rows.isEmpty { rows[0].status = status }
    return rows
  }

  private func statementRows(_ id: Int, _ state: RunState, grouped: Bool, whole: Bool)
    -> [TableRow]
  {
    let status = TableRow.Status.none
    guard let plan, let run = plan.runs[id], let statement = plan.statements[run.statement],
      var chunk = statement.content.first
    else { return [] }
    let stage = plan.stage(of: id)
    let prefix: [TableSpan] =
      isFull || stage == nil
      ? []
      : [
        TableSpan(stage! + " ", style: TableStyle.muted), .glyph("›"),
        TableSpan(" ", style: TableStyle.muted),
      ]
    if !isFull && !whole {
      chunk.isBlock = plan.isBlockStep(statement)
      let text = StatementRows.substituted(chunk, values: plan.values(of: run, chunk: 0))
      var spans = StatementRows.styled(
        text, colours: StatementRows.colours(text)[1] ?? [], offset: 0, muted: state.muted)
      if chunk.hasMoreLines {
        let style = state.muted ? TableStyle.muted : ""
        spans += [TableSpan(" ", style: style), TableSpan("…", style: style, isGlyph: true)]
      }
      return [row(prefix + spans, status: status)]
    }
    let rows = StatementRows(
      depth: isFull ? state.depth : 0, muted: state.muted, grouped: grouped, prefix: prefix,
      shortening: isFull ? shortening : .whenTooWide)
    let text = plan.text(of: statement, run)
    return rows.rows(text.chunk, values: text.values, status: status)
  }

  /// The indent of a run's rows: compact's are never indented.
  func depth(_ state: RunState) -> Int { isFull ? state.depth : 0 }

  /// A label about a statement, indented as its continued lines are, or on its rule.
  func labelRow(_ spans: [TableSpan], depth: Int, grouped: Bool) -> TableRow {
    var spans = spans
    if !spans.isEmpty { spans[0].column = depth * 2 + 4 }
    return row(grouped ? [.glyph("│", column: depth * 2 + 2)] + spans : spans)
  }

  /// A label standing for a body (`(Not taken)`, `(Loop …)`), indented as the body is.
  func bodyLabelRow(_ text: String, depth: Int, muted: Bool, link: String? = nil) -> TableRow {
    row([
      TableSpan("(\(text))", style: TableStyle.added(muted: muted), column: depth * 2, link: link)
    ])
  }

  /// A line hanging from a statement on its rule.
  func groupRow(_ line: OutputLog.Line, depth: Int, style: String, muted: Bool) -> TableRow {
    let column = depth * 2 + 2
    switch line {
    case .text(let text):
      return row([
        .glyph("│", column: column),
        TableSpan(text, style: style, column: column + 2, mayShorten: false),
      ])
    case .note(let text):
      return row([
        .glyph("│", column: column),
        TableSpan(text, style: TableStyle.added(muted: muted), column: column + 2),
      ])
    case .trigger(let signal, let data, let count):
      return row(
        [.glyph("├", column: column)]
          + triggerSpans(signal, data, count, muted: muted, column: column + 2))
    }
  }

  /// `<signal> signal triggered ×<n> (<field> = <value>, …)`.
  func triggerSpans(_ signal: String, _ data: String, _ count: Int, muted: Bool, column: Int)
    -> [TableSpan]
  {
    let style = TableStyle.added(muted: muted)
    var spans = [
      TableSpan(signal, style: muted ? TableStyle.signalMuted : TableStyle.signal, column: column),
      TableSpan(" signal triggered", style: style),
    ]
    if count > 1 {
      spans += [
        TableSpan(" ", style: style), TableSpan("×", style: style, isGlyph: true),
        TableSpan("\(count)", style: style),
      ]
    }
    if !data.isEmpty { spans.append(TableSpan(" (\(data))", style: style)) }
    return spans
  }

  /// A trigger's data as its line shows it: `done = 364, total = 1024`.
  func triggerData(_ signal: String, _ data: JSONValue?) -> String {
    guard let object = data?.objectValue else { return "" }
    let order = plan?.signalFields[signal] ?? []
    return TableText.keys(of: object, order: order).map {
      "\($0) = \(TableText.json(object[$0] ?? .null))"
    }
    .joined(separator: ", ")
  }

  /// The lines of a group: `… <n> earlier lines`, then the lines.
  func groupLines(
    _ lines: ArraySlice<OutputLog.Line>, earlier: Int, depth: Int, style: String, muted: Bool
  ) -> [TableRow] {
    var rows: [TableRow] = []
    if earlier > 0 {
      let column = depth * 2 + 2
      let added = TableStyle.added(muted: muted)
      rows.append(
        row([
          .glyph("│", column: column),
          TableSpan("…", style: added, column: column + 2, isGlyph: true),
          TableSpan(" \(earlier) earlier line\(earlier == 1 ? "" : "s")", style: added),
        ]))
    }
    return rows + lines.map { groupRow($0, depth: depth, style: style, muted: muted) }
  }

  /// A group's cap: `╰─`, and what it says.
  func capRow(_ message: [TableSpan], depth: Int, status: TableRow.Status = .none) -> TableRow {
    var spans: [TableSpan] = [.glyph("╰─", column: depth * 2 + 2)]
    if !message.isEmpty { spans += [TableSpan(" ")] + message }
    var row = row(spans, status: status)
    row.cuttable = !message.contains { $0.style == TableStyle.failure }
    return row
  }

  // MARK: A leaf's rows once it's ended

  /// Its status, by how it ended.
  func status(_ state: RunState) -> TableRow.Status {
    switch state.outcome {
    case "ran": .time(state.duration)
    case "restored": .cached
    case "failed": .failed
    case "cancelled": .cancelled
    default: .none
    }
  }

  /// What its cap says: what went wrong, or that it was cancelled, or nil for none.
  func capMessage(_ state: RunState) -> [TableSpan]? {
    switch state.outcome {
    case "failed": return failureSpans(state.error)
    case "cancelled":
      return [TableSpan("Cancelled", style: TableStyle.cancelled, mayShorten: false)]
    default: return state.cap
    }
  }

  /// A failure's message, never shortened, with its check id, linked
  /// (docs/cli/build.md § "Failures in the table").
  func failureSpans(_ error: JSONValue?, capitalised: Bool = true) -> [TableSpan] {
    var message = error?["message"]?.stringValue ?? "Failed"
    if error?["code"]?.stringValue == "download-failed",
      let failures = error?["failures"]?.arrayValue,
      failures.count == 1, let reason = failures[0]["reason"]?.stringValue
    {
      message = "Couldn't download: \(reason)"
    }
    var spans = [
      TableSpan(
        capitalised ? TableText.capitalised(message) : message, style: TableStyle.failure,
        mayShorten: false)
    ]
    if let check = error?["check"]?.stringValue {
      spans += [
        TableSpan(" ", style: TableStyle.failure),
        TableSpan(
          "[\(check)]", style: TableStyle.failure, link: Self.checkLink(check), mayShorten: false),
      ]
    }
    return spans
  }

  static func checkLink(_ check: String) -> String {
    "https://wrappa.cals.cafe/check-ids/#\(check)"
  }

  /// The lines that stay under it, and how they're drawn: a failure's last 200, in the
  /// default colour; debug's every line, muted; a `TRIGGER`'s triggers.
  func keptLines(_ id: Int, _ state: RunState) -> (
    lines: ArraySlice<OutputLog.Line>, earlier: Int, style: String
  )? {
    if state.outcome == "failed" || state.outcome == "cancelled" {
      let kept = state.log.last(Self.failureLines)
      return (kept.lines, kept.earlier, "")
    }
    // docs/cli/build.md § "Detail levels" - debug keeps a step's triggers, muted; a `TRIGGER`
    // statement's stays
    if isDebug {
      return (state.log.lines[...], state.log.earlier, TableStyle.muted)
    }
    if !state.ends && isFull {
      return (state.log.lines[...], state.log.earlier, "")
    }
    return nil
  }

  /// Its rows as pretty's table holds them once it's ended, with what's still going on after
  /// it (a layer kept) when `live`.
  func finalRows(_ id: Int, _ state: RunState, live: Bool = false) -> [TableRow] {
    let kept = keptLines(id, state).flatMap { $0.lines.isEmpty && $0.earlier == 0 ? nil : $0 }
    let cap = capMessage(state)
    var notes: [[TableSpan]] = []
    if live, state.keepingSince != nil {
      notes.append([TableSpan("Keeping a layer...", style: TableStyle.added)])
    }
    let grouped = kept != nil || cap != nil || !notes.isEmpty
    let failed = state.outcome == "failed"
    let depth = failed && !isFull ? 0 : self.depth(state)
    var rows = statementRows(id, state, status: status(state), grouped: grouped, whole: failed)
    let labels = labels(state, failed: failed)
    rows += labels.start.map { labelRow($0, depth: depth, grouped: grouped) }
    if let kept {
      rows += groupLines(
        kept.lines, earlier: kept.earlier, depth: depth, style: kept.style,
        muted: state.muted || kept.style == TableStyle.muted)
    }
    rows += (labels.end + notes).map { labelRow($0, depth: depth, grouped: grouped) }
    if grouped { rows.append(capRow(cap ?? [], depth: depth)) }
    return rows
  }

  /// The labels shown at this detail level: compact shows none but a failed step's.
  func labels(_ state: RunState, failed: Bool) -> (start: [[TableSpan]], end: [[TableSpan]]) {
    guard isFull || failed else { return ([], []) }
    return (state.startLabels, state.endLabels)
  }

  /// The rows after its first, for a run whose first rows are written already: what's said
  /// once it's ended, and its cap, with its status.
  func tailRows(_ id: Int, _ state: RunState) -> [TableRow] {
    let failed = state.outcome == "failed"
    let depth = failed && !isFull ? 0 : self.depth(state)
    var rows: [TableRow] = []
    // plain wrote its lines as they came; a step headed for a stage it needs keeps its own.
    if !isPlain, let kept = keptLines(id, state) {
      rows += groupLines(
        kept.lines, earlier: kept.earlier, depth: depth, style: kept.style,
        muted: state.muted || kept.style == TableStyle.muted)
    }
    let labels = labels(state, failed: failed)
    // compact's head has no labels: a failed step's why is said with its end's.
    let said = failed && !isFull ? labels.start + labels.end : labels.end
    rows += said.map { labelRow($0, depth: depth, grouped: true) }
    rows.append(capRow(capMessage(state) ?? [], depth: depth, status: status(state)))
    return rows
  }

  /// compact's row for a stage's steps restored from a layer: `cached │ scummvm › 1 step`.
  func cachedRow(_ group: (stage: String?, count: Int)) -> TableRow {
    var spans: [TableSpan] = []
    if let stage = group.stage {
      spans += [
        TableSpan(stage + " ", style: TableStyle.muted), .glyph("›"),
        TableSpan(" ", style: TableStyle.muted),
      ]
    }
    spans.append(
      TableSpan("\(group.count) step\(group.count == 1 ? "" : "s")", style: TableStyle.muted))
    return row(spans, status: .cached)
  }
}
