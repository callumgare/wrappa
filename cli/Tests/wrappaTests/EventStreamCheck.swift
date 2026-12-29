import Foundation
import WrappaExtensionKit

/// What a schema can't say of a build's events: that they're one build, in order, coherent
/// with the plan its `build-planned` carries. Each rule is the spec's, in
/// docs/formats/events.md § "The builder's events" and the sections under it.
struct EventStreamCheck {
  let events: [JSONValue]
  var problems: [String] = []

  var runs: [Int: JSONValue] = [:]
  var statements: [Int: JSONValue] = [:]
  var signals: [String: JSONValue] = [:]
  var bodies: Set<Int> = []
  /// How each run that has a `statement-ended` ended.
  var outcomes: [Int: String] = [:]
  /// The build's cache policy, as `build-started` gives it.
  var cache = "all"

  /// Steps are what change the tree (docs/glossary.md § "Step"), and an execute step.
  static let stepInstructions: Set<String> = ["ADD", "RUN", "EDIT"]

  init(events: [JSONValue]) {
    self.events = events
    cache = events.first?["cache"]?.stringValue ?? "all"
    if let plan = events.first(where: { $0["kind"] == "build-planned" })?["plan"] {
      let order = (plan["run-order"]?.arrayValue ?? []) + (plan["build-end"]?.arrayValue ?? [])
      for run in order {
        if let id = run["run"]?.intValue { runs[id] = run }
        if let parent = run["in"]?.intValue { bodies.insert(parent) }
      }
      for statement in plan["statements"]?.arrayValue ?? [] {
        if let id = statement["id"]?.intValue { statements[id] = statement }
      }
      for signal in plan["signals"]?.arrayValue ?? [] {
        if let name = signal["name"]?.stringValue { signals[name] = signal }
      }
    }
    for event in events where event["kind"] == "statement-ended" {
      if let run = event["run"]?.intValue, let outcome = event["outcome"]?.stringValue {
        outcomes[run] = outcome
      }
    }
  }

  /// Every rule's problems, none when the stream keeps them all.
  static func problems(of events: [JSONValue]) -> [String] {
    var check = EventStreamCheck(events: events)
    check.checkOneBuild()
    if !check.runs.isEmpty {
      check.checkNesting()
      check.checkCaching()
      check.checkTriggers()
      check.checkProcesses()
      check.checkBlockOutcomes()
      check.checkUnchangedChains()
      check.checkReasons()
      check.checkLayers()
      check.checkStepEvents()
      check.checkDownloads()
      check.checkWarnings()
    }
    check.checkPairs()
    check.checkErrors()
    check.checkSteps()
    return check.problems
  }

  mutating func fail(_ index: Int, _ message: String) {
    problems.append("event \(index + 1) (\(events[index]["kind"]?.stringValue ?? "?")): \(message)")
  }

  // MARK: - The rules

  /// It starts with build-started and ends with build-finished, one build, in time order;
  /// build-planned follows build-started, or, when planning fails, build-finished does, its
  /// error the problems. (docs/formats/events.md § "An error" - a planning failure has no plan.)
  private mutating func checkOneBuild() {
    guard let first = events.first, let last = events.last else {
      problems.append("no events")
      return
    }
    if first["kind"] != "build-started" { fail(0, "the first event isn't build-started") }
    if last["kind"] != "build-finished" { fail(events.count - 1, "the last isn't build-finished") }
    for (index, event) in events.enumerated() {
      if event["build"] != first["build"] { fail(index, "another build's id") }
      let kind = event["kind"]?.stringValue
      if index > 0 && kind == "build-started" { fail(index, "a second build-started") }
      if index < events.count - 1 && kind == "build-finished" { fail(index, "events after it") }
      if index > 0, let time = Self.date(event), let before = Self.date(events[index - 1]),
        time < before
      {
        fail(index, "its time is before the event before it")
      }
    }
    if runs.isEmpty {
      if events.count != 2 { problems.append("a build with no plan has events besides its two") }
      if last["error"]?["problems"]?.arrayValue?.isEmpty ?? true {
        fail(events.count - 1, "a planning failure's error has no problems")
      }
    } else if events.count < 2 || events[1]["kind"] != "build-planned" {
      problems.append("build-planned doesn't follow build-started")
    }
  }

  static func date(_ event: JSONValue) -> Date? {
    guard let text = event["time"]?.stringValue else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: text)
  }

  /// Each run is reached once, in run order, inside the run its `in` names; one that `ends`
  /// is ended once, before the block it's in is, so reached and ended bracket by `in`. Every
  /// event about a run is about one in the plan, after it's reached.
  /// (docs/formats/events.md § "Runs reached and ended", § "Every run is in the plan")
  private mutating func checkNesting() {
    var open: [Int] = []
    var reached: Set<Int> = []
    var latest = 0
    for (index, event) in events.enumerated() {
      switch event["kind"]?.stringValue {
      case "statement-reached":
        guard let run = event["run"]?.intValue, let planned = runs[run] else {
          fail(index, "a run the plan doesn't hold")
          continue
        }
        if !reached.insert(run).inserted { fail(index, "run \(run) is reached twice") }
        if run < latest { fail(index, "run \(run) is reached after run \(latest)") }
        latest = max(latest, run)
        if open.last != planned["in"]?.intValue {
          fail(
            index,
            "run \(run) is in \(planned["in"] ?? "nothing"), but \(open.last.map(String.init) ?? "nothing") is open"
          )
        }
        let ends = event["ends"]?.boolValue ?? false
        if ends != (bodies.contains(run) || isStep(run) || runsSomething(run)) {
          fail(index, "run \(run)'s ends is \(ends)")
        }
        if ends { open.append(run) }
      case "statement-ended":
        let run = event["run"]?.intValue
        if open.last != run {
          fail(
            index,
            "run \(run.map(String.init) ?? "?") ends, but \(open.last.map(String.init) ?? "nothing") is open"
          )
        } else {
          open.removeLast()
        }
      case "build-finished":
        if !open.isEmpty { fail(index, "runs \(open) are still open") }
      // A restore comes as the build reaches the first step of its stage it covers, which may
      // be before the step whose layer it is (checkLayers).
      case "layer-restoring-started", "layer-restoring-finished": break
      default:
        if let run = event["run"]?.intValue, !reached.contains(run) {
          fail(index, "about run \(run), which isn't reached")
        }
      }
    }
  }

  /// Each `*-started` has its `*-finished`, and a wait for a lock its end; none is left
  /// open when the build finishes. (docs/formats/events.md § "Every start has its finish")
  private mutating func checkPairs() {
    var open: Set<String> = []
    for (index, event) in events.enumerated() {
      let kind = event["kind"]?.stringValue ?? ""
      let run = event["run"]?.intValue.map(String.init) ?? ""
      let (key, starts) = Self.pair(of: event)
      if kind == "download-progress" && !open.contains(where: { $0.hasPrefix("download \(run) ") })
      {
        fail(index, "progress of a download that isn't going on")
      }
      if kind == "build-finished" && !open.isEmpty {
        fail(index, "\(open.sorted()) never finished")
      }
      guard var key else { continue }
      // A download is keyed by its run and URL; one served by a mirror finishes with the
      // mirror's URL, closing its run's one download.
      if kind == "download-finished", !open.contains(key) {
        let ofRun = open.filter { $0.hasPrefix("download \(run) ") }
        if ofRun.count == 1, let only = ofRun.first { key = only }
      }
      if starts {
        if !open.insert(key).inserted { fail(index, "\(key) started again before it finished") }
      } else if open.remove(key) == nil {
        fail(index, "\(key) finished without starting")
      }
    }
  }

  /// What an event starts or finishes, named to match its other half, and whether it starts
  /// it; `nil` for an event that's neither.
  static func pair(of event: JSONValue) -> (key: String?, starts: Bool) {
    let kind = event["kind"]?.stringValue ?? ""
    let run = event["run"]?.intValue.map(String.init) ?? ""
    let lock = event["lock"]?["key"]?.stringValue ?? ""
    // A build's own start and finish bracket the stream, checked apart.
    for suffix in ["-started", "-finished"]
    where kind.hasSuffix(suffix) && !kind.hasPrefix("build-") {
      let what = kind.dropLast(suffix.count)
      let url = event["url"]?.stringValue.map { " \($0)" } ?? ""
      let key = what == "signing" || what == "installing" ? String(what) : "\(what) \(run)\(url)"
      return (key, suffix == "-started")
    }
    return switch kind {
    case "lock-waiting": ("lock \(run) \(lock)", true)
    case "lock-taken", "lock-given-up": ("lock \(run) \(lock)", false)
    default: (nil, false)
    }
  }

  /// A failed outcome carries `error`, and nothing else does, but for a block that failed
  /// as a run in it did; an error placed at a run names that run's statement.
  /// (docs/formats/events.md § "An error")
  private mutating func checkErrors() {
    for (index, event) in events.enumerated() {
      guard let outcome = event["outcome"]?.stringValue else { continue }
      let error = event["error"]
      let block = event["kind"] == "statement-ended" && bodies.contains(event["run"]?.intValue ?? 0)
      if outcome != "failed" && error != nil || outcome == "failed" && error == nil && !block {
        fail(index, "outcome \(outcome) with\(error == nil ? "out" : "") an error")
      }
      if let run = error?["run"]?.intValue, let planned = runs[run],
        planned["statement"] != error?["statement"]
      {
        fail(index, "its error's statement isn't run \(run)'s")
      }
    }
  }

  /// build-finished's `steps` counts each step once, by how it ended; a MOUNT, RUN --detach or
  /// the like isn't counted. (docs/formats/events.md § "The builder's events" - steps)
  private mutating func checkSteps() {
    var counted: [String: Int] = ["ran": 0, "restored": 0, "failed": 0, "cancelled": 0]
    for event in events where event["kind"] == "statement-ended" {
      if let run = event["run"]?.intValue, isStep(run), let outcome = event["outcome"]?.stringValue
      {
        counted[outcome, default: 0] += 1
      }
    }
    guard let index = events.indices.last, let steps = events[index]["steps"] else { return }
    for (name, count) in counted where steps[name]?.intValue != count {
      fail(index, "steps.\(name) is \(steps[name] ?? "absent"), but \(count) steps ended \(name)")
    }
  }

  /// A restored step is unchanged, with no reason and no handlers; a step that ran isn't
  /// unchanged, and names its handlers; a statement that isn't a step has neither.
  /// (docs/formats/events.md § "Runs reached and ended", § "Why a step ran", § "Handlers a step uses")
  private mutating func checkCaching() {
    for (index, event) in events.enumerated() {
      let kind = event["kind"]?.stringValue
      guard kind == "statement-reached" || kind == "statement-ended",
        let run = event["run"]?.intValue
      else { continue }
      let ran = isStep(run) && outcomes[run] != nil && outcomes[run] != "restored"
      let mounted =
        instruction(ofRun: run) == "MOUNT" && outcomes[run] != nil
        && outcomes[run] != "restored"
      if (event["handled-by"] != nil) != (ran || mounted) {
        fail(
          index,
          "run \(run) has handled-by\(ran || mounted ? " missing" : ", but didn't run a step or a MOUNT")"
        )
      }
      guard kind == "statement-reached" else { continue }
      if event["cache-miss-reason"] != nil && !ran {
        fail(index, "run \(run) has a cache-miss-reason, but didn't run a step")
      }
      if isStep(run), let outcome = outcomes[run],
        event["unchanged"]?.boolValue != (outcome == "restored")
      {
        fail(
          index, "step \(run) \(outcome), but its unchanged is \(event["unchanged"] ?? "absent")")
      }
    }
  }

  /// A trigger names a signal in the plan, with data its schema takes, and what caused it:
  /// a `TRIGGER` follows its own statement-reached; an `ON`'s names the `ON` and the
  /// `TRIGGER` in its body; a watcher's the `SIGNAL` or `ON` it's in.
  /// (docs/formats/events.md § "Triggers")
  private mutating func checkTriggers() {
    for (index, event) in events.enumerated() where event["kind"] == "signal-triggered" {
      guard let name = event["signal"]?.stringValue, let signal = signals[name] else {
        fail(index, "a signal the plan doesn't hold")
        continue
      }
      if let schema = signal["schema"], let data = event["data"],
        let problem = Schema(json: schema).problem(with: data)
      {
        fail(index, "its data doesn't fit \(name)'s schema: \(problem)")
      }
      let by = event["by"] ?? [:]
      checkCause(index, by)
      if let trigger = by["trigger"]?.intValue, instruction(of: trigger) != "TRIGGER" {
        fail(index, "by.trigger \(trigger) isn't a TRIGGER")
      }
      if let on = by["on"]?.intValue, instruction(of: on) != "ON" {
        fail(index, "by.on \(on) isn't an ON")
      }
      if let watcher = by["watcher"]?.intValue,
        !["SIGNAL", "ON"].contains(instruction(of: watcher))
      {
        fail(index, "by.watcher \(watcher) isn't a SIGNAL or an ON")
      }
      if by["on"] == nil, let trigger = by["trigger"]?.intValue {
        let run = event["run"]?.intValue.flatMap { runs[$0] }
        if run?["statement"]?.intValue != trigger {
          fail(index, "a TRIGGER's trigger isn't on its own run")
        }
      }
    }
  }

  /// Every process a `RUN --detach` began has one `process-ended`, on its run, before the
  /// build finishes, and writes nothing after it, as wrappa stops what's still alive.
  /// (docs/formats/events.md § "Runs reached and ended" - a process's own end is its
  /// process-ended)
  private mutating func checkProcesses() {
    var alive: Set<Int> = []
    for (index, event) in events.enumerated() {
      let run = event["run"]?.intValue ?? 0
      switch event["kind"]?.stringValue {
      case "statement-ended" where instruction(ofRun: run) == "RUN --detach":
        if event["outcome"] == "ran" { alive.insert(run) }
      case "statement-ended" where runs[run]?["stage"] != nil:
        // A process ends at the latest at its stage's end.
        let stage = runs[run]?["stage"]
        for start in alive where stageRun(of: start).flatMap({ runs[$0]?["stage"] }) == stage {
          fail(index, "stage \(stage ?? "?") ends while run \(start)'s process is alive")
        }
      case "process-ended":
        if instruction(ofRun: run) != "RUN --detach" {
          fail(index, "run \(run) isn't a RUN --detach")
        }
        if alive.remove(run) == nil { fail(index, "run \(run)'s process isn't alive") }
      case "output" where event["process"] != nil:
        if !alive.contains(run) { fail(index, "output of a process that isn't alive") }
      case "build-finished":
        if !alive.isEmpty { fail(index, "the processes of runs \(alive.sorted()) never ended") }
      default: break
      }
    }
  }

  // MARK: - The plan

  func instruction(ofRun run: Int) -> String? {
    runs[run]?["statement"]?.intValue.flatMap { instruction(of: $0) }
  }

  /// Its keyword, or `RUN --detach` for one, which isn't a step.
  func instruction(of statement: Int) -> String? {
    let found = statements[statement]?["instruction"]
    if statements[statement]?["detached"] == true { return "RUN --detach" }
    return found?.stringValue ?? found?["keyword"]?.stringValue
  }

  func isStep(_ run: Int) -> Bool {
    guard let id = runs[run]?["statement"]?.intValue, let statement = statements[id] else {
      return false
    }
    return statement["execute"]?.boolValue == true
      || Self.stepInstructions.contains(instruction(of: id) ?? "")
  }

  /// A statement that runs something without being a step: ended as a step is. One in a
  /// `WITH` is part of its step.
  func runsSomething(_ run: Int) -> Bool {
    if let parent = runs[run]?["in"]?.intValue, isStep(parent) { return false }
    guard let id = runs[run]?["statement"]?.intValue else { return false }
    return ["MOUNT", "UNMOUNT", "RUN --detach", "STOP", "WAIT"].contains(instruction(of: id) ?? "")
  }
}
