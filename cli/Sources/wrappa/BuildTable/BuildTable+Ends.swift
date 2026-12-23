import Foundation
import Wrappa

extension BuildTable {
  // MARK: The header and the footer

  /// The rule's corner and the gutter's width: `──────────┬─`.
  static func rule(_ corner: String) -> TableSpan {
    .glyph(String(repeating: "─", count: TableRow.statusWidth + 1) + corner + "─")
  }

  /// The header: the file built, then what it was given.
  /// docs/cli/build.md § "The header and the footer"
  func headerRows(_ plan: TablePlan) -> [TableRow] {
    var rows = [
      TableRow(
        isRule: true,
        spans: [
          Self.rule("┬"), TableSpan(" Building "),
          // Its name, as the plan's places name it: the CLI gives the library its path in
          // full (docs/cli/build.md § "The header and the footer").
          TableSpan(
            URL(fileURLWithPath: file).lastPathComponent, style: TableStyle.bold,
            link: fileLink(file)),
        ])
    ]
    let headerWarnings = plan.warnings.filter { $0.statement == nil && $0.at == nil }
    var unread = Set<Int>()
    let labels = (target == nil ? [] : ["Target"]) + (inputs.isEmpty ? [] : ["Input"])
    let width = labels.map(\.count).max() ?? 0
    func label(_ text: String) -> TableSpan {
      TableSpan(
        text + String(repeating: " ", count: width - text.count + 1), style: TableStyle.muted)
    }
    if let target { rows.append(row([label("Target"), TableSpan(target)])) }
    for name in inputs.keys.sorted() {
      var spans = [label("Input"), TableSpan("\(name) = \(TableText.json(inputs[name] ?? .null))")]
      // An input the target never reads has its warning on its row.
      if let index = headerWarnings.indices.first(where: {
        headerWarnings[$0].check == "unread-input"
          && headerWarnings[$0].message.hasSuffix("input.\(name)")
      }) {
        unread.insert(index)
        spans +=
          [TableSpan("  ")]
          + warningSpans(headerWarnings[index].message, check: headerWarnings[index].check, at: nil)
      }
      rows.append(row(spans))
    }
    for (index, warning) in headerWarnings.enumerated() where !unread.contains(index) {
      rows.append(row(warningSpans(warning.message, check: warning.check, at: nil)))
    }
    return rows + [blankRow]
  }

  /// A link to a file the plan names, from the `.wap` file's folder.
  func fileLink(_ path: String) -> String {
    let base = URL(fileURLWithPath: options.directory, isDirectory: true)
    let wap = URL(fileURLWithPath: file, relativeTo: base).deletingLastPathComponent()
    let url =
      path == file
      ? URL(fileURLWithPath: file, relativeTo: base) : URL(fileURLWithPath: path, relativeTo: wap)
    return normalized(url).absoluteString
  }

  /// A link to a line of a file: `app.wap:20` (docs/cli/build.md § "Links in the table").
  func link(_ at: TablePlan.Place) -> String {
    fileLink(at.file) + "#L\(at.line)"
  }

  // MARK: Signing and installing

  /// Signing and installing, each a row of its own after a blank one
  /// (docs/cli/build.md § "The header and the footer").
  mutating func signingOrInstalling(_ kind: String, _ event: JSONValue, at time: Date) {
    flushPending()
    flushCached()
    if !signedOrInstalled {
      signedOrInstalled = true
      append([blankRow])
    }
    // Only the start names the path: the finish says how it went.
    if let path = event["path"]?.stringValue { installPath = path }
    let shown = installPath.map { TableText.path($0, home: options.home) } ?? ""
    let pathLink = installPath.map { URL(fileURLWithPath: $0).absoluteString }
    if kind == "signing-started" { signingIdentity = event["identity"]?.stringValue }
    let identity = signingIdentity ?? "ad hoc"
    switch kind {
    case "signing-started": phase = Phase(text: "Signing (\(identity))...", since: time)
    case "installing-started":
      let copying = event["copies"]?.boolValue == true ? " (copying to another volume)" : ""
      phase = Phase(text: "Moving to \(shown)\(copying)...", since: time)
    default:
      phase = nil
      let signing = kind == "signing-finished"
      let doing: [TableSpan] =
        signing
        ? [TableSpan("Signing (\(identity))")]
        : [TableSpan("Moving to "), TableSpan(shown, link: pathLink)]
      switch event["outcome"]?.stringValue {
      case "succeeded":
        let done: [TableSpan] =
          signing
          ? [TableSpan("Signed (\(identity))")]
          : [TableSpan("Moved to "), TableSpan(shown, link: pathLink)]
        append([row(done, status: .time(event["duration"]?.numberValue ?? 0))])
      case "cancelled":
        append([
          row(doing, status: .cancelled),
          capRow(
            [TableSpan("Cancelled", style: TableStyle.cancelled, mayShorten: false)], depth: 0),
        ])
      default:
        failureShown = true
        append([row(doing, status: .failed), capRow(failureSpans(event["error"]), depth: 0)])
      }
    }
  }

  // MARK: The end

  mutating func buildFinished(_ event: JSONValue) {
    isFinished = true
    guard plan != nil else {
      // Planning failed: no table, its problems as `wrappa lint` prints them
      // (docs/cli/build.md § "Failures in the table"). Cancelled while planning: `error: cancelled`
      // (docs/cli/build.md § "Stopping a build").
      if event["outcome"]?.stringValue == "cancelled" {
        problemLines = ["error: cancelled"]
        return
      }
      let error = event["error"]
      let problems = error?["problems"]?.arrayValue ?? []
      problemLines =
        problems.isEmpty
        ? (error.map { ["error: \($0["message"]?.stringValue ?? "the build failed")"] } ?? [])
        : problems.map { problem in
          let at = problem["at"]
          return problemLine(
            level: problem["severity"]?.stringValue ?? "error",
            check: problem["check"]?.stringValue,
            message: problem["message"]?.stringValue ?? "", file: at?["file"]?.stringValue,
            line: at?["line"]?.intValue, column: at?["column"]?.intValue)
        }
      return
    }
    flushPending()
    for id in running { writeFinal(id) }
    running = []
    flushCached()
    // Nothing is going on once the build has finished: a process still alive is written as
    // it was last seen.
    for process in processes.values.sorted(by: { $0.run < $1.run }) {
      append([processRow(process, status: .none, ending: nil)])
    }
    processes = [:]
    keeping = [:]
    restoring = nil
    phase = nil
    // The plan's warnings no row has shown, each a row saying where it's written.
    if let plan {
      for (index, warning) in plan.warnings.enumerated() where !planWarningsShown.contains(index) {
        planWarningsShown.insert(index)
        append([row(warningSpans(warning.message, check: warning.check, at: warning.at))])
      }
    }
    if event["outcome"]?.stringValue == "failed", let error = event["error"], !shown(error) {
      append(unheldFailureRows(error))
    }
    if isDebug, !stepTimes.isEmpty { append(slowestRows()) }
    append([blankRow, footerRow(event)])
  }

  /// Whether a row has drawn the build's failure: a run's, in its cap, or a started process's,
  /// signing's or installing's. A block's own failure (a check at its end) has no row, as a
  /// block's rows are its statement's, not a step's.
  func shown(_ error: JSONValue) -> Bool {
    if failureShown { return true }
    guard let id = error["run"]?.intValue else { return !failuresDrawn.isEmpty }
    return failuresDrawn.contains(id)
  }

  /// A failure no row holds: one found after planning but before the first step (an app at
  /// `--out` with another id, an app with no id), or a block's own: a row of its own after
  /// the statements, `failed`, in red, never shortened, with its check id; a row a problem
  /// when it's problems (docs/cli/build.md § "Failures in the table").
  func unheldFailureRows(_ error: JSONValue) -> [TableRow] {
    let problems = error["problems"]?.arrayValue ?? []
    let failures = problems.isEmpty ? [error] : problems
    var rows = signedOrInstalled ? [] : [blankRow]
    for (index, failure) in failures.enumerated() {
      var shown = row(failureSpans(failure), status: index == 0 ? .failed : .none)
      shown.cuttable = false
      rows.append(shown)
    }
    return rows
  }

  /// The footer: the build's outcome, bold, and its counts, muted.
  func footerRow(_ event: JSONValue) -> TableRow {
    let duration = TableText.time(event["duration"]?.numberValue ?? 0)
    let (text, style): (String, String) =
      switch event["outcome"]?.stringValue {
      case "succeeded": ("Built in \(duration)", TableStyle.bold)
      case "cancelled": ("Cancelled after \(duration)", TableStyle.cancelledOutcome)
      default: ("Failed after \(duration)", TableStyle.failedStatus)
      }
    let steps = event["steps"]
    let count = { (name: String) in steps?[name]?.intValue ?? 0 }
    var counts = [
      "\(count("ran")) step\(count("ran") == 1 ? "" : "s") ran",
      "\(count("restored")) restored from cache",
    ]
    if count("failed") > 0 { counts.append("\(count("failed")) failed") }
    if count("cancelled") > 0 { counts.append("\(count("cancelled")) cancelled") }
    return TableRow(
      isRule: true,
      spans: [
        Self.rule("┴"), TableSpan(" "), TableSpan(text, style: style),
        TableSpan(" (\(counts.joined(separator: ", ")))", style: TableStyle.muted),
      ])
  }

  /// debug's `Slowest steps`: the three slowest, each with its time and its short form
  /// (docs/cli/build.md § "Detail levels").
  func slowestRows() -> [TableRow] {
    let slowest = stepTimes.enumerated().sorted {
      $0.element.duration != $1.element.duration
        ? $0.element.duration > $1.element.duration : $0.offset < $1.offset
    }.prefix(3)
    return [blankRow, row([TableSpan("Slowest steps")])]
      + slowest.map { row(shortForm($0.element.run), status: .time($0.element.duration)) }
  }

  /// A step's short form: its keyword and its first word that isn't an option (an `ADD` of a
  /// URL, the URL's last path component), with each `FOR` name it's under:
  /// `RUN patch (patch = "widescreen")`.
  func shortForm(_ id: Int) -> [TableSpan] {
    guard let plan, let run = plan.runs[id], let statement = plan.statements[run.statement],
      let chunk = statement.content.first
    else { return [] }
    let words = TableText.words(
      StatementRows.substituted(chunk, values: plan.values(of: run, chunk: 0)))
    var word = words.dropFirst().first { !$0.hasPrefix("--") && $0 != "\\" } ?? ""
    if word.hasPrefix("\""), word.hasSuffix("\""), word.count >= 2 {
      word = String(word.dropFirst().dropLast())
    }
    if statement.keyword == "ADD", word.contains("://"), let url = URL(string: word) {
      word = url.lastPathComponent
    }
    var bindings: [String] = []
    var child = run
    while let parentId = child.parent, let parent = plan.runs[parentId] {
      if let round = child.round, let parentStatement = plan.statements[parent.statement],
        parentStatement.keyword == "FOR", let rounds = parent.rounds, round < rounds.count
      {
        bindings.insert(
          "\(plan.forName(parentStatement)) = \(TableText.json(rounds[round]))", at: 0)
      }
      child = parent
    }
    let keyword = words.first ?? statement.keyword
    var spans = [TableSpan("\(keyword) \(word)", column: 2)]
    if !bindings.isEmpty {
      spans.append(TableSpan(" (\(bindings.joined(separator: ", ")))", style: TableStyle.added))
    }
    return spans
  }

  // MARK: The live rows

  /// The rows of what's still going on, which `pretty` redraws: runs whose rows aren't final,
  /// started processes, the running step, a layer restored, signing or installing.
  func liveRows() -> [TableRow] {
    var rows: [TableRow] = []
    for id in pending {
      if let state = runs[id] { rows += finalRows(id, state, live: true) }
    }
    if let cached { rows.append(cachedRow(cached)) }
    for (id, _) in keeping.sorted(by: { $0.key < $1.key }) {
      if let state = runs[id] {
        rows.append(
          labelRow(
            [TableSpan("Keeping a layer...", style: TableStyle.added)], depth: depth(state),
            grouped: false))
      }
    }
    for process in processes.values.sorted(by: { $0.run < $1.run }) {
      rows.append(processRow(process, status: .running(since: process.since), ending: nil))
      let tail = process.log.last(Self.tail)
      if !tail.lines.isEmpty {
        rows += groupLines(
          tail.lines, earlier: tail.earlier, depth: process.depth, style: TableStyle.muted,
          muted: false)
        rows.append(capRow([], depth: process.depth))
      }
    }
    for id in running {
      guard let state = runs[id] else { continue }
      if state.visible && !state.headed {
        rows += runningRows(id, state)
      } else if state.visible {
        // Its first rows are written, a stage it needs built under them: its open cap.
        rows.append(capRow([], depth: depth(state), status: .running(since: state.reachedAt)))
      } else if let waiting = state.waiting {
        // compact's MOUNT, which has no row of its own, waiting for a lock.
        rows.append(
          row(
            [TableSpan(waiting, style: TableStyle.added)],
            status: .running(since: state.reachedAt)))
      }
    }
    if let restoring { rows.append(restoringRow(restoring.run)) }
    if let phase { rows.append(row([TableSpan(phase.text)], status: .running(since: phase.since))) }
    return rows
  }

  /// A running step: its spinner and time, why it ran, what it's waiting for or downloading,
  /// and its last lines (docs/cli/build.md § "A step's output").
  func runningRows(_ id: Int, _ state: RunState) -> [TableRow] {
    let notes = state.waiting.map { [$0] } ?? state.downloading.map(\.text)
    let tail = state.log.last(Self.tail)
    let grouped = !notes.isEmpty || !tail.lines.isEmpty
    let depth = depth(state)
    var rows = statementRows(id, state, status: .running(since: state.reachedAt), grouped: grouped)
    let labels = labels(state, failed: false)
    rows += labels.start.map { labelRow($0, depth: depth, grouped: grouped) }
    rows += groupLines(
      tail.lines, earlier: tail.earlier, depth: depth, style: TableStyle.muted, muted: false)
    rows += labels.end.map { labelRow($0, depth: depth, grouped: grouped) }
    rows += notes.map {
      labelRow([TableSpan($0, style: TableStyle.added)], depth: depth, grouped: true)
    }
    if grouped { rows.append(capRow([], depth: depth)) }
    return rows
  }

  /// `Restoring a layer...`, under its stage's row.
  func restoringRow(_ id: Int) -> TableRow {
    guard isFull else {
      var spans: [TableSpan] = []
      if let stage = plan?.stage(of: id) {
        spans += [
          TableSpan(stage + " ", style: TableStyle.muted), .glyph("›"),
          TableSpan(" ", style: TableStyle.muted),
        ]
      }
      return row(spans + [TableSpan("Restoring a layer...", style: TableStyle.added)])
    }
    var row = labelRestored(id, "(Restoring a layer...)")
    if !row.spans.isEmpty { row.spans[0].text = "Restoring a layer..." }
    return row
  }
}
