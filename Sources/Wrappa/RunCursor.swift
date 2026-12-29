import Foundation
import WrappaExtensionKit
import WrappaPlanner

/// Where the builder's events go: each one stamped with the build's id and its time, and
/// dropped while it's about a run in a block muted (a stage built again, its runs reported
/// already as restored).
final class EventSink: @unchecked Sendable {
  let buildID: String
  private let deliver: @Sendable (BuildEvent) -> Void
  private let lock = NSLock()
  /// The blocks muted, each as often as it's muted, and the plan's runs' parents.
  private var muted: [Int] = []
  private var parents: [Int: Int] = [:]
  /// Told each time the build starts a step.
  var onStepStarted: @Sendable () -> Void = {}

  init(buildID: String, deliver: @escaping @Sendable (BuildEvent) -> Void) {
    self.buildID = buildID
    self.deliver = deliver
  }

  /// The plan's runs' parents, which say what's in a block muted.
  func know(parents: [Int: Int]) { lock.withLock { self.parents = parents } }

  /// Runs `body` with every event about `block`, or a run in it, dropped: only those, so
  /// what else happens meanwhile (another run's output, a watcher's trigger, a process's
  /// end) is still reported, whichever task or thread sends it.
  func muting<T>(_ block: Int, _ body: () async throws -> T) async rethrows -> T {
    lock.withLock { muted.append(block) }
    defer {
      lock.withLock {
        if let index = muted.lastIndex(of: block) { muted.remove(at: index) }
      }
    }
    return try await body()
  }

  /// Whether an event about `run` is dropped.
  private func isMuted(_ run: Int) -> Bool {
    lock.withLock {
      guard !muted.isEmpty else { return false }
      var current: Int? = run
      while let id = current {
        if muted.contains(id) { return true }
        current = parents[id]
      }
      return false
    }
  }

  func send(_ kind: BuildEvent.Kind, _ fields: [String: JSONValue] = [:]) {
    send(BuildEvent(kind: kind, build: buildID, time: Date(), fields: fields))
  }

  /// An event made elsewhere, unless it's about a run muted, or about no run where its
  /// kind must be: an event that would be about a run has nowhere to be reported without
  /// one (docs/formats/events.md § "The builder's events" - a field that doesn't apply is
  /// absent, never null).
  func send(_ event: BuildEvent) {
    var event = event
    if event.fields["run"] == .null, event.kind != .signalTriggered {
      guard event.kind == .warning else { return }
      event.fields["run"] = nil
    }
    if case .number(let run)? = event.fields["run"], isMuted(Int(run)) { return }
    deliver(event)
  }
}

/// The run whose work is running in this task, which the events its work sends (output,
/// downloads, locks, warnings) are about (docs/formats/events.md § "The builder's events").
enum RunningNow {
  @TaskLocal static var run: Int?

  /// The run as an event's `run`.
  static var json: JSONValue { run.map { .number(Double($0)) } ?? .null }
}

/// The plan's runs as the build reaches and ends them: the one place `statement-reached`
/// and `statement-ended` are sent from, so every run in the plan is reached once, in run
/// order, and every block's `statement-reached` and `statement-ended` bracket its body's
/// events (docs/formats/events.md § "Runs reached and ended").
///
/// The builder moves it on wherever it knows the run it's at (a step, a `MOUNT`, a
/// statement worked out while planning, a `STAGE`); every run before that one not reached
/// yet is reached first. A block is ended once a run outside it is reached, at its stage's
/// end, or at the build's end, so its end comes after the last layer kept in it.
final class RunCursor: @unchecked Sendable {
  /// A run reached that hasn't ended: when it was reached, and what's ended in it.
  private struct Open {
    var run: Int
    var reached: Date
    var ran = 0
    var restored = 0
    var failed = false
    var cancelled = false
  }

  /// How many steps ended each way (docs/formats/events.md § "The builder's events" - steps).
  struct Steps {
    var ran = 0
    var restored = 0
    var failed = 0
    var cancelled = 0

    var json: JSONValue {
      [
        "ran": .number(Double(ran)), "restored": .number(Double(restored)),
        "failed": .number(Double(failed)), "cancelled": .number(Double(cancelled)),
      ]
    }
  }

  private let sink: EventSink
  private let lock = NSLock()
  /// The runs' ids in order, each run's parent and whether it ends, by id.
  private let order: [Int]
  private let parent: [Int: Int]
  private let endsRuns: Set<Int>
  /// The runs that are steps `steps` counts: not a `MOUNT`, `UNMOUNT`, `RUN --detach`,
  /// `STOP` or
  /// `WAIT`.
  private let countedSteps: Set<Int>
  private var next = 0
  private var reached: Set<Int> = []
  private var open: [Open] = []
  private var steps = Steps()
  /// The runs whose `statement-ended` carried an error.
  private var errored: Set<Int> = []
  /// Whether a run the builder doesn't say of is unchanged: a statement worked out while
  /// planning, a block. Called as it's reached, under the cursor's lock.
  /// docs/building/what-builds-keep.md § "Statements unchanged since an earlier build"
  private var decide: (Int) -> Bool = { _ in false }

  init(plan: Plan, sink: EventSink) {
    self.sink = sink
    order = plan.runs.map(\.run)
    var parent: [Int: Int] = [:]
    var withBody: Set<Int> = []
    for run in plan.runs {
      if let up = run.parent {
        parent[run.run] = up
        withBody.insert(up)
      }
    }
    self.parent = parent
    sink.know(parents: parent)
    var ends = withBody
    var counted: Set<Int> = []
    for (id, node) in plan.stepsByRun where node.isStep || node.keyword == "MOUNT" {
      ends.insert(id)
      if node.isStep && !node.isDetachedRun && !Self.notCounted.contains(node.keyword) {
        counted.insert(id)
      }
    }
    endsRuns = ends
    countedSteps = counted
  }

  /// What the builder runs that isn't a step `steps` counts, beside a `RUN --detach`.
  static let notCounted: Set<String> = ["MOUNT", "UNMOUNT", "STOP", "WAIT"]

  /// The steps ended so far, each way.
  var stepCounts: Steps { lock.withLock { steps } }

  /// Says how a run the builder doesn't say of is found unchanged.
  func decideUnchanged(_ decide: @escaping (Int) -> Bool) { lock.withLock { self.decide = decide } }

  /// Whether a run is reached already.
  func isReached(_ run: Int) -> Bool { lock.withLock { reached.contains(run) } }

  /// Whether a run has a `statement-ended` to come: it runs something, or has runs in it.
  func ends(_ run: Int) -> Bool { endsRuns.contains(run) }

  /// Whether a run is a step `steps` counts.
  func isCountedStep(_ run: Int) -> Bool { countedSteps.contains(run) }

  /// Whether `run` is `ancestor`, or in it.
  private func isWithin(_ run: Int, _ ancestor: Int) -> Bool {
    var current: Int? = run
    while let id = current {
      if id == ancestor { return true }
      current = parent[id]
    }
    return false
  }

  /// Reaches every run not reached yet up to `run`, then `run` itself with `fields` (its
  /// `unchanged`, `handled-by`, …), each block open that isn't one it's in ended first.
  /// A run reached already is left as it is. `unchanged` nil, and for the runs before it,
  /// is decided (``decideUnchanged(_:)``).
  func reach(through run: Int?, unchanged: Bool? = nil, fields: [String: JSONValue] = [:]) {
    guard let run else { return }
    lock.lock()
    defer { lock.unlock() }
    guard !reached.contains(run), let target = order.firstIndex(of: run) else { return }
    while next <= target {
      let id = order[next]
      next += 1
      guard !reached.contains(id) else { continue }
      reachOne(id, unchanged: id == run ? unchanged : nil, fields: id == run ? fields : [:])
    }
  }

  /// Reaches every run left in a block (its statements worked out while planning, last in
  /// it), without ending it.
  func reachRest(of block: Int?) {
    guard let block else { return }
    lock.lock()
    defer { lock.unlock() }
    while next < order.count, isWithin(order[next], block) {
      let id = order[next]
      next += 1
      guard !reached.contains(id) else { continue }
      reachOne(id, unchanged: nil, fields: [:])
    }
  }

  /// Reaches every run left, and ends every block open: the build's end.
  func reachAll() {
    lock.lock()
    defer { lock.unlock() }
    while next < order.count {
      let id = order[next]
      next += 1
      guard !reached.contains(id) else { continue }
      reachOne(id, unchanged: nil, fields: [:])
    }
    while !open.isEmpty { endTop(outcome: nil, duration: nil, fields: [:]) }
  }

  private func reachOne(_ id: Int, unchanged: Bool?, fields: [String: JSONValue]) {
    // A block open that this run isn't in is done.
    while let top = open.last, !isWithin(id, top.run) {
      endTop(outcome: nil, duration: nil, fields: [:])
    }
    reached.insert(id)
    var event = fields
    event["run"] = .number(Double(id))
    event["ends"] = .bool(endsRuns.contains(id))
    event["unchanged"] = .bool(unchanged ?? decide(id))
    sink.send(.statementReached, event)
    if endsRuns.contains(id) { open.append(Open(run: id, reached: Date())) }
  }

  /// Ends a run the builder ran (a step, a `MOUNT`, …): its outcome, its duration, and
  /// its other fields (`handled-by`, `error`). Each block open inside it is ended first.
  func end(
    _ run: Int?, outcome: String, duration: Double? = nil, fields: [String: JSONValue] = [:]
  ) {
    guard let run else { return }
    lock.lock()
    defer { lock.unlock() }
    guard open.contains(where: { $0.run == run }) else { return }
    while let top = open.last, top.run != run {
      endTop(outcome: nil, duration: nil, fields: [:])
    }
    endTop(outcome: outcome, duration: duration, fields: fields)
  }

  /// Ends a block, and every run open inside it, once what's left in it is reached.
  func close(_ block: Int?) {
    guard let block else { return }
    lock.lock()
    defer { lock.unlock() }
    guard open.contains(where: { $0.run == block }) else { return }
    while let top = open.last {
      endTop(outcome: nil, duration: nil, fields: [:])
      if top.run == block { break }
    }
  }

  /// Ends every run open, innermost first, as the build fails or is cancelled: `failed`
  /// or `cancelled`, with no error of their own but `error` on `carrier`'s, the run whose
  /// failure it is.
  /// docs/formats/events.md § "Every start has its finish"
  /// docs/formats/events.md § "An error" - a block that failed because a run in it did carries none
  func endAll(_ outcome: String, error: JSONValue? = nil, on carrier: Int? = nil) {
    lock.lock()
    defer { lock.unlock() }
    while let top = open.last {
      let fields: [String: JSONValue] =
        top.run == carrier ? (error.map { ["error": $0] } ?? [:]) : [:]
      endTop(outcome: outcome, duration: nil, fields: fields)
    }
  }

  /// The innermost run open, if any.
  var innermostOpen: Int? { lock.withLock { open.last?.run } }

  /// Whether a run is open: reached, its `statement-ended` to come.
  func isOpen(_ run: Int) -> Bool { lock.withLock { open.contains { $0.run == run } } }

  /// Whether a run's `statement-ended` carried an error.
  func endedWithError(_ run: Int) -> Bool { lock.withLock { errored.contains(run) } }

  /// A step ended, counted by how.
  private func count(_ ended: Open, _ outcome: String) {
    guard countedSteps.contains(ended.run) else { return }
    switch outcome {
    case "ran": steps.ran += 1
    case "restored": steps.restored += 1
    case "failed": steps.failed += 1
    default: steps.cancelled += 1
    }
  }

  /// Ends the innermost run open. With no outcome given, a block's is worked out: failed
  /// or cancelled when a run in it was, restored when every step in it was, ran otherwise
  /// (docs/formats/events.md § "Runs reached and ended" - a block's outcome).
  private func endTop(outcome given: String?, duration: Double?, fields: [String: JSONValue]) {
    guard let top = open.popLast() else { return }
    let outcome: String
    if let given {
      outcome = given
    } else if top.failed {
      outcome = "failed"
    } else if top.cancelled {
      outcome = "cancelled"
    } else if top.restored > 0 && top.ran == 0 {
      outcome = "restored"
    } else {
      outcome = "ran"
    }
    count(top, outcome)
    if !open.isEmpty {
      let index = open.count - 1
      let counted = countedSteps.contains(top.run)
      switch outcome {
      case "ran":
        open[index].ran += (counted ? 1 : 0) + top.ran
        open[index].restored += top.restored
      case "restored":
        open[index].restored += (counted ? 1 : 0) + top.restored
        open[index].ran += top.ran
      case "failed": open[index].failed = true
      default: open[index].cancelled = true
      }
    }
    var event = fields
    if fields["error"] != nil { errored.insert(top.run) }
    event["run"] = .number(Double(top.run))
    event["outcome"] = .string(outcome)
    event["duration"] = .number(duration ?? Date().timeIntervalSince(top.reached))
    sink.send(.statementEnded, event)
  }
}
