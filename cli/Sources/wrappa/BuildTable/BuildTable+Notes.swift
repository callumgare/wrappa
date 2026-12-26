import Foundation
import Wrappa

extension BuildTable {
  // MARK: Output and triggers

  /// A line a run, or a process it started, wrote (docs/cli/build.md § "Progress").
  mutating func output(_ event: JSONValue) {
    guard let id = event["run"]?.intValue, let line = event["line"]?.stringValue else { return }
    let text = TableText.cleaned(line)
    if let name = event["process"]?.stringValue, processes[id] != nil {
      processes[id]?.name = name
      processLine(id, .text(text))
      return
    }
    hang(id, .text(text))
  }

  mutating func dropped(_ event: JSONValue) {
    guard let id = event["run"]?.intValue, let count = event["count"]?.intValue else { return }
    let note = OutputLog.Line.note("(\(count) line\(count == 1 ? "" : "s") dropped)")
    if event["process"] != nil, processes[id] != nil {
      processLine(id, note)
    } else {
      hang(id, note)
    }
  }

  /// A trigger: a line among the output of the run it happened during, or, for a `TRIGGER`,
  /// a group of its own under it; a replayed one, or one with no run, in debug alone
  /// (docs/cli/build.md § "Progress").
  mutating func triggered(_ event: JSONValue) {
    guard let signal = event["signal"]?.stringValue else { return }
    let replayed = event["replayed"]?.boolValue ?? false
    if replayed && !isDebug { return }
    let line = OutputLog.Line.trigger(
      signal: signal, data: triggerData(signal, event["data"]), count: 1)
    guard let id = event["run"]?.intValue else {
      if isDebug {
        flushPending()
        append([
          row(
            [.glyph("├", column: 2)]
              + triggerSpans(signal, triggerData(signal, event["data"]), 1, muted: true, column: 4))
        ])
      }
      return
    }
    if processes[id] != nil {
      processLine(id, line)
    } else {
      hang(id, line)
    }
  }

  /// A line hanging from a run: kept, and written at once by `plain` for a step running.
  mutating func hang(_ id: Int, _ line: OutputLog.Line) {
    guard runs[id] != nil else { return }
    // In place: a copy of the run's state would copy its lines, for each line.
    let previous = runs[id]?.log.last
    let change = runs[id]?.log.add(line)
    guard let state = runs[id], isPlain, state.ends, state.visible, state.outcome == nil else {
      return
    }
    head(id)
    let depth = depth(state)
    // A run of one signal's triggers is written once it ends.
    if change == .added, let previous, previous.isTrigger {
      append([groupRow(previous, depth: depth, style: "", muted: false)], counted: 0)
    }
    if !line.isTrigger {
      append([groupRow(line, depth: depth, style: "", muted: false)], counted: 0)
    }
  }

  /// `plain`'s last trigger of a step, held back until its run of them ends.
  mutating func flushHeldTrigger(_ id: Int) {
    guard let state = runs[id], let last = state.log.last, last.isTrigger else { return }
    append([groupRow(last, depth: depth(state), style: "", muted: false)], counted: 0)
  }

  // MARK: Started processes

  /// A process a `START` began: its name, as `START … AS` gives it or its command's first
  /// word, and its command (docs/cli/build.md § "Progress").
  func startedProcess(_ id: Int, _ state: RunState) -> ProcessState? {
    guard let plan, let statement = plan.statement(of: id), statement.keyword == "START",
      let run = plan.runs[id]
    else { return nil }
    var chunk = statement.content.first ?? .init(display: "", at: nil, spans: [])
    chunk.isBlock = plan.isBlockStep(statement)
    let text = StatementRows.substituted(chunk, values: plan.values(of: run, chunk: 0))
    var words = TableText.words(text).dropFirst().drop { $0.hasPrefix("--") }.map { $0 }
    var name: String?
    if words.count >= 2, words[words.count - 2] == "AS" {
      name = words.last
      words.removeLast(2)
    } else if chunk.isBlock, words.first == "AS", words.count >= 2 {
      // A block's name is on its first line, before its command.
      name = words[1]
      words.removeFirst(2)
    }
    let command = words.joined(separator: " ")
    return ProcessState(
      run: id, name: name ?? (words.first ?? ""), command: command, since: state.reachedAt,
      depth: depth(state), log: OutputLog(limit: lineLimit))
  }

  mutating func processLine(_ id: Int, _ line: OutputLog.Line) {
    guard processes[id] != nil else { return }
    let previous = processes[id]?.log.last
    let change = processes[id]?.log.add(line)
    guard let process = processes[id], isPlain else { return }
    flushPending()
    if change == .added, let previous, previous.isTrigger {
      append([processLineRow(process, previous)], counted: 0)
    }
    if !line.isTrigger { append([processLineRow(process, line)], counted: 0) }
  }

  /// `plain`'s line of a started process: `server │ Listening on port 8123`.
  func processLineRow(_ process: ProcessState, _ line: OutputLog.Line) -> TableRow {
    var spans = [
      TableSpan(process.name + " ", style: TableStyle.muted, column: process.depth * 2),
      .glyph("│"), TableSpan(" "),
    ]
    switch line {
    case .text(let text): spans.append(TableSpan(text, mayShorten: false))
    case .note(let text): spans.append(TableSpan(text, style: TableStyle.added))
    case .trigger(let signal, let data, let count):
      spans += triggerSpans(
        signal, data, count, muted: false,
        column: process.depth * 2 + DisplayWidth.of(process.name) + 3)
    }
    return row(spans)
  }

  /// A process's row: `server › ./server.sh`, and how it ended.
  func processRow(_ process: ProcessState, status: TableRow.Status, ending: String?) -> TableRow {
    var spans = [
      TableSpan(process.name + " ", style: TableStyle.muted, column: process.depth * 2),
      .glyph("›"),
      TableSpan(" ", style: TableStyle.muted), TableSpan(process.command),
    ]
    if let ending { spans.append(TableSpan(" (\(ending))", style: TableStyle.added)) }
    return row(spans, status: status)
  }

  /// A started process's end: a finished row in its live group's place, its lines kept when
  /// it didn't end as it should, or in debug.
  mutating func processEnded(_ event: JSONValue) {
    guard let id = event["run"]?.intValue, var process = processes.removeValue(forKey: id) else {
      return
    }
    if let name = event["process"]?.stringValue { process.name = name }
    flushPending()
    let outcome = event["outcome"]?.stringValue ?? "stopped"
    let ending: String
    switch outcome {
    case "exited": ending = "Exited"
    case "stopped": ending = "Stopped"
    default:
      if let signal = event["signal"]?.stringValue {
        ending = "Ended by \(signal)"
      } else {
        ending = "Exited with status \(event["exit-code"]?.intValue.map(String.init) ?? "?")"
      }
    }
    let failed = outcome == "failed"
    if failed { failureShown = true }
    let status: TableRow.Status = failed ? .failed : .time(event["duration"]?.numberValue ?? 0)
    var rows = [processRow(process, status: status, ending: ending)]
    if !isPlain, failed || isDebug, !process.log.isEmpty {
      let kept =
        failed ? process.log.last(Self.failureLines) : (process.log.lines[...], process.log.earlier)
      rows += groupLines(
        kept.0, earlier: kept.1, depth: process.depth, style: failed ? "" : TableStyle.muted,
        muted: !failed)
      rows.append(capRow([], depth: process.depth))
    }
    append(rows)
  }

  // MARK: Warnings

  /// A warning the build came across: under its run's statement, or, in compact, a row saying
  /// where it's written, ending with its check id when a check found it
  /// (docs/cli/build.md § "Progress").
  mutating func warned(_ event: JSONValue) {
    let message = event["message"]?.stringValue ?? ""
    let check = event["check"]?.stringValue
    let at = TablePlan.place(event["at"])
    let id = event["run"]?.intValue
    guard let id, var state = runs[id], state.visible, !state.written else {
      // Its run's rows are written, or it's about no run: a row of its own.
      flushPending()
      if let id, let state = runs[id], state.visible, isFull {
        append([
          labelRow(
            warningSpans(message, check: check, at: nil), depth: depth(state), grouped: false)
        ])
      } else {
        append([row(warningSpans(message, check: check, at: at))])
      }
      return
    }
    if isFull {
      state.endLabels.append(warningSpans(message, check: check, at: nil))
    } else {
      state.warningRows.append(warningSpans(message, check: check, at: at))
    }
    runs[id] = state
  }

  /// `(Warning: <message> [<check>])`, in italic yellow, where it's written first in compact.
  func warningSpans(_ message: String, check: String?, at: TablePlan.Place?) -> [TableSpan] {
    var spans = [TableSpan("(Warning: ", style: TableStyle.warning)]
    if let at {
      spans += [
        TableSpan("\(at.file):\(at.line)", style: TableStyle.warning, link: link(at)),
        TableSpan(": ", style: TableStyle.warning),
      ]
    }
    spans.append(TableSpan(message, style: TableStyle.warning))
    if let check {
      spans += [
        TableSpan(" ", style: TableStyle.warning),
        TableSpan("[\(check)]", style: TableStyle.warning, link: Self.checkLink(check)),
      ]
    }
    spans.append(TableSpan(")", style: TableStyle.warning))
    return spans
  }

  // MARK: Why a step ran

  /// Why a step ran, from its `cache-miss-reason`
  /// (docs/building/what-builds-keep.md § "Why a step ran").
  func whyLabels(_ reason: JSONValue) -> [[TableSpan]] {
    let texts: [String]
    switch reason["kind"]?.stringValue {
    case "changed":
      texts = (reason["differs"]?.arrayValue ?? []).map { differs in
        let input = differs["input"]?.stringValue ?? "input"
        var name = differs["name"]?.stringValue ?? "its \(input)"
        if name.hasPrefix("--") { name = "its \(name)" }
        if let before = differs["before"], let after = differs["after"] {
          return "Changed: \(name), \(TableText.json(before)) → \(TableText.json(after))"
        }
        return "Changed: \(name)"
      }
    case "new": texts = ["New: no earlier build had a step here"]
    case "pruned": texts = ["Unchanged, but its layer was pruned"]
    case "from":
      let from =
        reason["stage"]?.stringValue ?? reason["folder"]?.stringValue.map {
          TableText.path($0, home: options.home)
        } ?? "?"
      texts = ["Built FROM \(from), which changed"]
    case "always":
      texts = [
        reason["reason"]?.stringValue == "session-store"
          ? "Runs on every build: it writes a session store"
          : "Runs on every build: what it downloads is only known when built"
      ]
    default: texts = []
    }
    return texts.map { [TableSpan("(\($0))", style: TableStyle.added)] }
  }
}
