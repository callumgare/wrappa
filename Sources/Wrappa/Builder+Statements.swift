import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner

// What the run order reaches besides the steps the builder runs: the statements worked out
// while planning, triggers and watchers armed; and a MOUNT, which the build runs but isn't
// a step (docs/formats/events.md § "Runs reached and ended").
extension Builder {
  /// What the run order reaches between steps: a statement worked out while planning, its
  /// run reached; a lasting trigger, reported there; and a watcher armed, in the tree of
  /// the stage it's in (docs/wrapp/variables-and-signals.md § "Its signals"). For a restored
  /// layer, its lasting triggers are reported again, `replayed`, and its watchers left to
  /// be armed where the build runs a step again: returned.
  /// docs/building/what-builds-keep.md § "Layers"
  @discardableResult
  func reach(
    _ points: [PlannedPoint], bus: SignalBus, built: BuiltStages, replayed: Bool = false
  ) async -> [PlannedArming] {
    var deferred: [PlannedArming] = []
    for point in points {
      switch point {
      case .statement(let statement):
        cursor.reach(through: statement.run)
      case .trigger(let trigger):
        // docs/formats/events.md § "Triggers" - a TRIGGER's signal-triggered follows its
        // statement-reached.
        cursor.reach(through: trigger.run)
        emit(.signalTriggered, triggerFields(trigger, replayed: replayed))
        await bus.noteLasting(trigger.key, data: trigger.data)
      case .arm(let arming):
        if replayed {
          deferred.append(arming)
          continue
        }
        // A top level's, with a target, is armed before any stage's tree is made, and
        // never reads one (docs/wrapp/instructions/signal.md § "SIGNAL").
        let contents = built.inProgress[arming.stage ?? ""]
        guard contents != nil || arming.wholeBuild else { continue }
        await bus.arm(arming, contents: contents)
      }
    }
    return deferred
  }

  /// A trigger that follows the run order, as its `signal-triggered` has it: its run, and
  /// what caused it, a `TRIGGER`, or an `ON` that heard another trigger and the `TRIGGER`
  /// in its body (docs/formats/events.md § "Triggers").
  func triggerFields(_ trigger: PlannedTrigger, replayed: Bool) -> [String: JSONValue] {
    // docs/formats/events.md § "The builder's events" - a field that doesn't apply is absent.
    var by: [String: JSONValue] = [:]
    by["trigger"] = plan.statementID(at: trigger.at).map { .number(Double($0)) }
    by["on"] = trigger.on.flatMap { plan.statementID(at: $0) }.map { .number(Double($0)) }
    return [
      "run": trigger.run.map { .number(Double($0)) } ?? .null,
      "signal": .string(trigger.signal), "data": trigger.data, "by": .object(by),
      "replayed": .bool(replayed),
    ]
  }

  /// The handlers that take part in a node, by name, each once
  /// (docs/formats/events.md § "Handlers a step uses").
  static func handlerNames(_ names: [String]) -> JSONValue {
    .array(
      names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.map(
        JSONValue.string))
  }

  /// Ends a node the builder ran: its outcome, how long it took, the handlers that took
  /// part, and its error when it failed (docs/formats/events.md § "Runs reached and ended").
  func endNode(
    _ step: BuildStep, outcome: String, started: Date, handledBy: [String]?,
    error: (any Error)? = nil
  ) {
    var fields: [String: JSONValue] = [:]
    if let handledBy { fields["handled-by"] = Self.handlerNames(handledBy) }
    // docs/formats/events.md § "Runs reached and ended" - nesting is the plan's: what's left
    // in a node that ran (a signal's PARAMs) is reached before its end.
    if outcome == "ran" { cursor.reachRest(of: step.run) }
    if outcome == "failed", let error {
      var failed = (error as? WrappaError) ?? WrappaError(code: .stepFailed, summary: "\(error)")
      if failed.run == nil { failed.place(step.place) }
      fields["error"] = failed.json
    }
    cursor.end(
      step.run, outcome: outcome, duration: Date().timeIntervalSince(started), fields: fields)
  }

  /// Runs a node: a step, or a `MOUNT`, which isn't a step but is run, between its
  /// `statement-reached` and `statement-ended`, a `MOUNT`'s failure naming its line
  /// (docs/formats/events.md § "Runs reached and ended" - a MOUNT isn't a step, but the build
  /// runs it).
  func runNode(
    _ planned: PlannedStatement, step: BuildStep, in tree: (stage: Int, contents: URL),
    run: StageRun, built: BuiltStages, keys: (stage: Int, position: Int)
  ) async throws {
    if planned.isStep {
      noteWhy(planned, step: step, keys: keys, built: built)
      try await runStep(planned, step: step, in: tree, run: run, built: built)
      recordRan(planned, step: step, keys: keys, built: built)
      return
    }
    try Task.checkCancellation()
    // The statements written before it are reached before it.
    await reach(planned.before, bus: run.bus, built: built)
    let handledBy = planned.handledBy.map(\.by)
    cursor.reach(through: step.run, fields: ["handled-by": Self.handlerNames(handledBy)])
    let started = Date()
    do {
      try await RunningNow.$run.withValue(step.run) {
        try await self.run(
          planned, step: step, contents: tree.contents, work: run.work,
          stages: built.byName(plan), session: run.session, mounts: run.mounts,
          stage: tree.stage, prefetched: [:], bus: run.bus)
      }
    } catch var error as WrappaError {
      // docs/formats/events.md § "An error" - the summary names the step; the message doesn't.
      let prefix = "\(step.label) failed: "
      let reason =
        error.summary.hasPrefix(prefix)
        ? String(error.summary.dropFirst(prefix.count)) : error.summary
      if error.message == nil { error.message = reason.prefix(1).uppercased() + reason.dropFirst() }
      error.summary = prefix + reason
      error.place(step.place)
      endNode(step, outcome: "failed", started: started, handledBy: handledBy, error: error)
      throw error
    } catch {
      endNode(
        step, outcome: error is CancellationError ? "cancelled" : "failed", started: started,
        handledBy: handledBy, error: error)
      throw error
    }
    endNode(step, outcome: "ran", started: started, handledBy: handledBy)
  }

  /// A step or `MOUNT` a restored layer covers, which isn't run: reached, unchanged, then
  /// ended `restored`, its duration 0, after the lasting triggers before it, replayed, and
  /// the stages it needs, reported as restored
  /// (docs/formats/events.md § "Runs reached and ended" - a restored step has statement-ended
  /// too). The layer is restored before the first node it covers is reached, so a node is
  /// reported restored only once it is.
  @discardableResult
  func restoredNode(
    _ planned: PlannedStatement, step: BuildStep, run: StageRun, built: BuiltStages
  ) async -> [PlannedArming] {
    let deferred = await reach(planned.before, bus: run.bus, built: built, replayed: true)
    if planned.isStep { await run.bus.stepStarted(step.number) }
    cursor.reach(through: step.run, unchanged: true)
    for needed in planned.stagesNeeded {
      if let index = plan.stages.firstIndex(where: { $0.name == needed }) {
        await replayCovered(index, run: run, built: built)
      }
    }
    cursor.reachRest(of: step.run)
    cursor.end(step.run, outcome: "restored", duration: 0)
    if planned.isStep { await run.bus.stepFinished(step.number) }
    return deferred
  }
}
