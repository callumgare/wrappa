import Foundation
import Testing
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// A failure as fixtures' `error.json` states it: the error's JSON, as the builder's
/// events carry it (docs/formats/events.md § "An error").
func errorJSON(_ error: Error) -> WrappaTestSupport.JSONValue {
  guard let error = error as? WrappaError,
    let json = try? testJSON(error.json)
  else {
    return .object(["code": .string("not-a-wrappa-error"), "message": .string("\(error)")])
  }
  return json
}

/// An error as `error.json` describes it: a subset of `errorJSON`, and with
/// `message-contains`, each text found in its message or one of its problems', and
/// `message-lacks`, each text found in none of them.
func expectError(_ error: Error, as expected: WrappaTestSupport.JSONValue) {
  var expected = expected
  var texts: [String] = []
  var lacks: [String] = []
  if case .object(var object) = expected {
    if case .array(let wanted)? = object.removeValue(forKey: "message-contains") {
      texts = wanted.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }
    if case .array(let unwanted)? = object.removeValue(forKey: "message-lacks") {
      lacks = unwanted.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }
    expected = .object(object)
  }
  let actual = errorJSON(error)
  let difference = JSONSubset.difference(expected: expected, actual: actual)
  #expect(difference == nil, "\(difference!)\nerror: \(actual)")
  let messages =
    [(error as? WrappaError)?.summary ?? "\(error)"]
    + ((error as? WrappaError)?.problems.map(\.message) ?? [])
  for text in texts {
    #expect(messages.contains { $0.contains(text) }, "no message has \(text): \(messages)")
  }
  for text in lacks {
    #expect(!messages.contains { $0.contains(text) }, "a message has \(text): \(messages)")
  }
  if let error = error as? WrappaError { expectStepNamedInSummaryOnly(error) }
}

/// Every failure fixture's error: its `message` doesn't name the step it happened in, and its
/// summary names a step only as its keyword and where it's written.
/// docs/formats/events.md § "An error" - message doesn't name the step, as its place says where; summary does, as its keyword and file:line
func expectStepNamedInSummaryOnly(_ error: WrappaError) {
  let message: String
  if case .object(let json) = errorJSON(error), case .string(let text)? = json["message"] {
    message = text
  } else {
    message = ""
  }
  // A step named as `RUN (app.wap:3) failed: `, the summary's prefix.
  let naming = #/[A-Z][A-Z-]* \([^()]+:\d+\) failed: /#
  // The numbering nothing shows: `#5 [game 3/7] RUN`.
  let numbered = #/#[0-9-]+ \[[^\]]*\] [A-Z]/#
  #expect(
    message.firstMatch(of: naming) == nil && message.firstMatch(of: numbered) == nil,
    "the message names the step: \(message)")
  #expect(
    error.summary.firstMatch(of: numbered) == nil,
    "the summary names the step by a number: \(error.summary)")
}

/// The kit's JSON as the test support's, to compare.
func testJSON(_ value: WrappaExtensionKit.JSONValue) throws -> WrappaTestSupport.JSONValue {
  try WrappaTestSupport.JSONValue(text: value.jsonText)
}

func temporaryFolder(_ name: String) throws -> URL {
  let url =
    testTemporaryDirectory
    .appending(path: "wrappa-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

/// A build's events, as `wrappa build --events json` prints them, gathered as they come.
final class EventLog: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [BuildEvent] = []

  func append(_ event: BuildEvent) { lock.withLock { events.append(event) } }

  var json: [WrappaTestSupport.JSONValue] {
    lock.withLock { events }.compactMap { try? testJSON($0.json) }
  }

  /// The events as the kit's JSON, as wrappa-events/1's schema reads them.
  var kitJSON: [WrappaExtensionKit.JSONValue] { lock.withLock { events }.map(\.json) }
}

/// Each of a build's events checked against wrappa-events/1's JSON Schema, strict.
/// docs/formats/events.md § "The builder's events" - every event fits its JSON Schema
func checkEventsSchema(_ events: [WrappaExtensionKit.JSONValue], of fixture: FixtureCase) {
  let schema: EventsSchema
  do {
    schema = try EventsSchema.load()
  } catch {
    Issue.record("wrappa-events/1's schema can't be read: \(error)")
    return
  }
  for (index, event) in events.enumerated() {
    if let problem = schema.problem(with: event) {
      Issue.record("event \(index) doesn't fit wrappa-events/1: \(problem)\n\(event.jsonText)")
    }
    if let plan = event["plan"] { checkPlanSchema(plan) }
  }
}

/// A plan checked against wrappa-plan/2's JSON Schema, strict.
/// docs/formats/plan.md § "Its schema"
func checkPlanSchema(_ plan: WrappaExtensionKit.JSONValue) {
  do {
    if let problem = try PlanSchema.load().problem(withPlan: plan) {
      Issue.record("a plan doesn't fit wrappa-plan/2: \(problem.prefix(3000))")
    }
  } catch {
    Issue.record("wrappa-plan/2's schema can't be read: \(error)")
  }
}

/// A build's runs as its events report them, checked against its plan, whatever the
/// build's outcome: each run in the plan, reached once, in the plan's order, after the
/// block it's in, and each reached with `ends: true` ended once, after what's in it; on a
/// successful build, every run reached; no event about a run before it's reached, but a
/// restore (reported on the run of the last step it covers); a run's own output not after
/// its end; each process a `RUN --detach` started ended once; a `TRIGGER`'s trigger sent once;
/// nothing restored or replayed before a layer is restored.
/// docs/formats/events.md § "Runs reached and ended" - ends is true when the run runs something or has runs in its body, and then its statement-ended follows
/// docs/formats/events.md § "Every start has its finish"
func checkRunsEnd(_ events: [WrappaExtensionKit.JSONValue]) {
  var check = RunsCheck(
    plan: events.lazy.compactMap { event -> WrappaExtensionKit.JSONValue? in
      guard case .string("build-planned")? = event["kind"] else { return nil }
      return event["plan"]
    }.first)
  for case .object(let event) in events { check.see(event) }
  check.finish(
    succeeded: events.contains {
      $0["kind"] == .string("build-finished") && $0["outcome"] == .string("succeeded")
    })
}

/// What ``checkRunsEnd`` keeps as it reads a build's events.
private struct RunsCheck {
  /// The plan's runs in order (`run-order`, then `build-end`), each's place in it, its
  /// block, and its statement's keyword; empty without a plan.
  var order: [Int] = []
  var place: [Int: Int] = [:]
  var parent: [Int: Int] = [:]
  var keyword: [Int: String] = [:]
  var reached: Set<Int> = []
  var open: Set<Int> = []
  var ended: Set<Int> = []
  var last = -1
  var startsRan: Set<Int> = []
  var processEnds: [Int: Int] = [:]
  var triggers: Set<String> = []
  /// Whether a layer has been restored yet: only one that is makes runs `restored`.
  var restoredALayer = false

  init(plan: WrappaExtensionKit.JSONValue?) {
    guard let plan else { return }
    var keywords: [Int: String] = [:]
    for statement in plan["statements"]?.arrayValue ?? [] {
      guard let id = statement["id"]?.intValue else { continue }
      keywords[id] = plannedKeyword(statement)
    }
    let runs = (plan["run-order"]?.arrayValue ?? []) + (plan["build-end"]?.arrayValue ?? [])
    for run in runs {
      guard let id = run["run"]?.intValue else { continue }
      place[id] = order.count
      order.append(id)
      if let up = run["in"]?.intValue { parent[id] = up }
      if let statement = run["statement"]?.intValue { keyword[id] = keywords[statement] }
    }
  }

  func within(_ run: Int, _ block: Int) -> Bool {
    var current = parent[run]
    while let id = current {
      if id == block { return true }
      current = parent[id]
    }
    return false
  }

  mutating func see(_ event: [String: WrappaExtensionKit.JSONValue]) {
    guard case .string(let kind)? = event["kind"] else { return }
    if kind == "process-ended", let run = event["run"]?.intValue {
      processEnds[run, default: 0] += 1
    }
    if kind == "signal-triggered" { seeTrigger(event) }
    if kind == "layer-restoring-finished", event["outcome"] == .string("succeeded") {
      restoredALayer = true
    }
    // docs/formats/events.md § "Runs reached and ended" - only a layer that's restored makes its runs restored and its lasting triggers replayed
    if !restoredALayer,
      kind == "statement-ended" && event["outcome"] == .string("restored")
        || kind == "signal-triggered" && event["replayed"] == .bool(true)
    {
      Issue.record("\(kind) is restored or replayed before any layer is restored: \(event)")
    }
    guard case .number(let number)? = event["run"] else { return }
    let run = Int(number)
    if !order.isEmpty, place[run] == nil { Issue.record("run \(run) isn't in the plan: \(kind)") }
    switch kind {
    case "statement-reached": reach(run, ends: event["ends"] == .bool(true))
    case "statement-ended": end(run, outcome: event["outcome"])
    case "layer-restoring-started", "layer-restoring-finished":
      // docs/formats/events.md § "Runs reached and ended" - so before every run it restores is reached
      break
    default:
      if !reached.contains(run) { Issue.record("\(kind) is about run \(run) before it's reached") }
      // docs/formats/events.md § "Every run is in the plan" - what a mount type's remove steps write is reported on the UNMOUNT's run, or, for a mount removed at its stage's end, on its MOUNT's
      if kind == "output", event["process"] == nil, ended.contains(run), keyword[run] != "MOUNT" {
        Issue.record("run \(run)'s output comes after its end")
      }
    }
  }

  /// A `TRIGGER`'s trigger, by its run, its statement and whether it's replayed.
  mutating func seeTrigger(_ event: [String: WrappaExtensionKit.JSONValue]) {
    guard let run = event["run"]?.intValue, case .object(let by)? = event["by"],
      by.keys.sorted() == ["trigger"]
    else { return }
    let key = "\(run) \(by["trigger"].map(\.jsonText) ?? "") \(event["replayed"]?.jsonText ?? "")"
    if !triggers.insert(key).inserted { Issue.record("a TRIGGER's trigger is sent twice: \(key)") }
  }

  mutating func reach(_ run: Int, ends: Bool) {
    if !reached.insert(run).inserted { Issue.record("run \(run) is reached twice") }
    if let at = place[run] {
      if at < last { Issue.record("run \(run) is reached out of the plan's order") }
      last = max(last, at)
    }
    if let up = parent[run], !reached.contains(up) || ended.contains(up) {
      Issue.record("run \(run) is reached outside its block \(up)")
    }
    if ends { open.insert(run) }
  }

  mutating func end(_ run: Int, outcome: WrappaExtensionKit.JSONValue?) {
    if open.remove(run) == nil {
      Issue.record("run \(run) ends without being reached with ends: true, or ends twice")
    }
    ended.insert(run)
    if let inside = open.first(where: { within($0, run) }) {
      Issue.record("run \(run) ends before run \(inside), which is in it")
    }
    if keyword[run] == "RUN --detach", outcome == .string("ran") { startsRan.insert(run) }
  }

  func finish(succeeded: Bool) {
    if !open.isEmpty { Issue.record("runs reached that never end: \(open.sorted())") }
    if succeeded {
      let missed = order.filter { !reached.contains($0) }
      if !missed.isEmpty { Issue.record("runs never reached in a build that succeeded: \(missed)") }
    }
    for (run, count) in processEnds where count > 1 {
      Issue.record("run \(run)'s process ends \(count) times")
    }
    // docs/formats/events.md § "Runs reached and ended" - the process's own end is its process-ended, which every started process has
    for run in startsRan.sorted() where processEnds[run] == nil {
      Issue.record("run \(run)'s started process has no process-ended")
    }
  }
}

/// Builds, cancelling the build from its own event handler at the first event that
/// matches `pattern` (as a subset), so the builder sees the cancellation before it goes on
/// (Tests/Fixtures/README.md, under "Events"). The build must end in `CancellationError`.
func buildCancelling(
  _ wrappa: Wrappa, _ request: BuildRequest, at pattern: WrappaTestSupport.JSONValue,
  onEvent: @escaping @Sendable (BuildEvent) -> Void
) async {
  let canceller = Canceller()
  let task = Task {
    try await wrappa.build(request) { event in
      onEvent(event)
      if !canceller.requested, let json = try? testJSON(event.json),
        JSONSubset.difference(expected: pattern, actual: json) == nil
      {
        canceller.cancel()
      }
    }
  }
  canceller.set(task)
  do {
    _ = try await task.value
    Issue.record("built, but the case cancels it at \(pattern)")
  } catch is CancellationError {
  } catch {
    Issue.record("cancelled at \(pattern), but failed otherwise: \(error)")
  }
  #expect(canceller.requested, "the build never reported an event matching \(pattern)")
}

/// Cancels a build's task, once it's known, when asked: an event may ask before it is.
final class Canceller: @unchecked Sendable {
  private let lock = NSLock()
  private var task: Task<StagedApp, Error>?
  private var asked = false

  /// Whether it's been asked to cancel.
  var requested: Bool { lock.withLock { asked } }

  func cancel() {
    let task = lock.withLock { () -> Task<StagedApp, Error>? in
      asked = true
      return self.task
    }
    task?.cancel()
  }

  func set(_ task: Task<StagedApp, Error>) {
    if lock.withLock({ () -> Bool in
      self.task = task
      return asked
    }) {
      task.cancel()
    }
  }
}

/// A plan's statement's keyword, `RUN --detach` for one, which isn't a step.
func plannedKeyword(_ statement: WrappaExtensionKit.JSONValue) -> String? {
  if statement["detached"]?.boolValue == true { return "RUN --detach" }
  return statement["instruction"]?.stringValue ?? statement["instruction"]?["keyword"]?.stringValue
}

/// Each run's statement's line and keyword, by run, from a build's `build-planned` plan
/// (docs/formats/events.md § "The builder's events" - a reader looks a run and its statement up
/// in the plan).
func plannedRuns(_ events: [BuildEvent]) -> [Int: (line: Int, keyword: String)] {
  guard let plan = events.first(where: { $0.kind == .buildPlanned })?.fields["plan"],
    case .array(let statements)? = plan["statements"],
    case .array(let order)? = plan["run-order"]
  else { return [:] }
  var byID: [Int: (line: Int, keyword: String)] = [:]
  for statement in statements {
    guard let id = statement["id"]?.intValue,
      let line = statement["content"]?.arrayValue?.first?["at"]?["line"]?.intValue
    else { continue }
    byID[id] = (line, plannedKeyword(statement) ?? "")
  }
  var runs: [Int: (line: Int, keyword: String)] = [:]
  for run in order {
    guard let id = run["run"]?.intValue, let statement = run["statement"]?.intValue,
      let found = byID[statement]
    else { continue }
    runs[id] = found
  }
  return runs
}

/// The steps' `statement-ended` outcomes, by their line, the counted steps only.
func stepOutcomes(_ events: [BuildEvent]) -> [(line: Int, outcome: String)] {
  let runs = plannedRuns(events)
  return events.compactMap { event in
    guard event.kind == .statementEnded, let run = event.run, let found = runs[run],
      ![
        "STAGE", "IF", "FOR", "LAYER-HINT", "USE", "MOUNT", "UNMOUNT", "RUN --detach", "STOP",
        "WAIT",
      ]
      .contains(found.keyword),
      let outcome = event.fields["outcome"]?.stringValue
    else { return nil }
    return (found.line, outcome)
  }
}
