import Foundation
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner

// The statements a build reports besides its steps' own: those worked out while planning,
// and a MOUNT, which the build runs but isn't a step
// (docs/wrapp/states-and-signals.md § "The builder's events").
extension Builder {
  /// What the run order reaches between steps: a lasting trigger, reported there, and a
  /// watcher armed, in the tree of the stage it's in
  /// (docs/wrapp/states-and-signals.md § "Its signals"). For a restored layer, its
  /// lasting triggers are reported again, `replayed`, and its watchers left to be armed
  /// where the build runs a step again: returned.
  /// docs/building/layers.md § "Build layers"
  @discardableResult
  func reach(
    _ points: [PlannedPoint], bus: SignalBus, built: BuiltStages, replayed: Bool = false,
    place: StatementPlace?
  ) async -> [PlannedArming] {
    var deferred: [PlannedArming] = []
    for point in points {
      switch point {
      case .statement(let statement):
        // docs/wrapp/states-and-signals.md § "The builder's events" - one worked out
        // while planning: its two events, one after the other; none in a stage the build
        // doesn't build at all.
        if let place { reported(statement, place: place) }
      case .trigger(let trigger):
        emit(
          .trigger,
          ["signal": .string(trigger.signal), "data": trigger.data, "replayed": .bool(replayed)])
        await bus.noteLasting(trigger.key, data: trigger.data)
      case .arm(let arming):
        if replayed {
          deferred.append(arming)
          continue
        }
        // A top level's, with a target, is armed before any stage's tree is made, and
        // never reads one (docs/wrapp/states-and-signals.md § "Declaring a signal").
        let contents = built.inProgress[arming.stage ?? ""]
        guard contents != nil || arming.wholeBuild else { continue }
        await bus.arm(arming, contents: contents)
      }
    }
    return deferred
  }

  /// A statement worked out while planning, reported where the run order reaches it:
  /// started, then finished, its outcome `planned`
  /// (docs/wrapp/states-and-signals.md § "The builder's events").
  func reported(_ statement: PlannedStatement, place: StatementPlace) {
    let json = BuildEvent.Statement(
      keyword: statement.keyword, written: statement.written ?? statement.keyword, when: .planned,
      number: nil,
      stage: place.stage, position: nil, of: place.of, at: statement.at, via: statement.via
    ).json
    emit(.statementStarted, ["statement": json])
    emit(
      .statementFinished,
      [
        "statement": json, "outcome": "planned",
        "decided": statement.decided.map(JSONValue.string) ?? .null,
        "result": statement.result ?? .null, "duration": 0,
      ])
  }

  /// Runs a node: a step, or a `MOUNT`, which isn't a step but is run, between its
  /// events, a `MOUNT`'s failure naming its line
  /// (docs/wrapp/states-and-signals.md § "The builder's events").
  func runNode(
    _ planned: PlannedStatement, step: BuildStep, in tree: (stage: Int, contents: URL),
    run: StageRun, built: BuiltStages, keys: (stage: Int, position: Int)
  ) async throws {
    let inputs = built.keys.stages[keys.stage]?.inputs[keys.position]
    let key = built.keys.stages[keys.stage]?.keys[keys.position]
    if planned.isStep {
      if request.cache == .all {
        explainMiss(planned, step: step, key: key, inputs: inputs, built: built)
      }
      try await runStep(planned, step: step, in: tree, run: run, built: built)
      // docs/building/layers.md § "Build layers" - with the cache off, nothing of the
      // layer cache is read or written, what explains a miss included.
      if request.cache == .all {
        built.recordSlot(planned, key: key, inputs: inputs, stage: step.stage)
      }
      return
    }
    try Task.checkCancellation()
    placeNow.set(step.place)
    // The statements written before it are reported before it.
    await reach(planned.before, bus: run.bus, built: built, place: step.place)
    emit(.statementStarted, ["statement": step.json])
    let started = Date()
    func finished(_ outcome: JSONValue) {
      emit(
        .statementFinished,
        [
          "statement": step.json, "outcome": outcome, "decided": .null, "result": .null,
          "duration": .number(Date().timeIntervalSince(started)),
        ])
    }
    do {
      try await self.run(
        planned, step: step, contents: tree.contents, work: run.work,
        stages: built.byName(plan), session: run.session, mounts: run.mounts,
        stage: tree.stage, prefetched: [:], bus: run.bus)
    } catch var error as WrappaError {
      finished("failed")
      error.summary =
        "\(planned.keyword) (\(planned.at.file):\(planned.at.line)) failed: "
        + error.summary.replacingOccurrences(of: "\(step.label) failed: ", with: "")
      error.statement = step.statement
      throw error
    } catch {
      finished(error is CancellationError ? "cancelled" : "failed")
      throw error
    }
    finished("ran")
  }

  /// A `MOUNT` a restored layer covers, which isn't run: its events, the outcome
  /// `restored` (docs/wrapp/states-and-signals.md § "The builder's events").
  @discardableResult
  func restoredMount(
    _ planned: PlannedStatement, step: BuildStep, run: StageRun, built: BuiltStages
  ) async -> [PlannedArming] {
    let deferred = await reach(
      planned.before, bus: run.bus, built: built, replayed: true, place: step.place)
    emit(.statementStarted, ["statement": step.json])
    emit(
      .statementFinished,
      [
        "statement": step.json, "outcome": "restored", "decided": .null, "result": .null,
        "duration": 0,
      ])
    return deferred
  }
}
