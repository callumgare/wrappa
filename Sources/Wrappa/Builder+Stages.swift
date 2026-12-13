import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

// Building the stages, in the run order, from the deepest layer each has kept.
extension Builder {
  /// Builds the target's stage in the run order: what it's built `FROM` first, then its
  /// steps in order, a stage a step adds from (`ADD stage://`) built where that step is
  /// reached (docs/wrappfile/states-and-signals.md § "The run order"). Each stage is built
  /// in a tree of its own: empty, a clone of the stage it's built `FROM`, or a clone of the
  /// folder it's built from (docs/wrappfile/instructions.md § "STAGE"), or the deepest
  /// layer it has kept, restored (docs/building/layers.md § "Build layers"). The last stage
  /// is the target, whose tree is the app's.
  func buildStages(work: URL, appName: String, appID: String) async throws -> (
    app: URL, stages: [String: URL]
  ) {
    guard let last = plan.stages.indices.last else {
      throw WrappaError(code: .stepFailed, summary: "the plan has no stage to build")
    }
    // docs/wrappfile/processes-and-mounts.md § "What ends them" - a failed step, or a
    // cancelled build, stops everything alive, newest first.
    // docs/wrappfile/stores.md § "Where each lives" - the build's session stores are in
    // its session's folder, removed when it ends.
    let roots = wrappa.configuration.roots
    let session = BuildSession(
      folder: roots.temporary.appending(
        path: "wrappa/sessions/\(buildID)", directoryHint: .isDirectory),
      searchPath: wrappa.configuration.searchPath.folders,
      onProcessOutput: { [onEvent, buildID] name, stream, line in
        onEvent(
          BuildEvent(
            kind: .output, build: buildID, time: Date(),
            fields: [
              "source": ["process": name.map(JSONValue.string) ?? .null],
              "stream": .string(stream.rawValue), "line": .string(line),
            ]))
      })
    defer { try? AppTree.removeTree(session.folder) }
    let built = try await prepareLayers(work: work)
    // Every layer the build restores is held until it ends, so it isn't pruned meanwhile.
    defer { built.releaseLeases() }
    let mounts = makeMounts(roots: roots, appID: appID)
    let bus = makeBus()
    await bus.start()
    let run = StageRun(work: work, appName: appName, session: session, mounts: mounts, bus: bus)
    do {
      // docs/building/layers.md § "Build layers" - the build's end layer, of the finished
      // tree, restores the whole build.
      let whole = try built.lease(built.keys.endLayer, cache: request.cache)
      // docs/wrappfile/states-and-signals.md § "The builder's events" - with a target, the
      // top level's statements come first, as it runs first.
      if let top = plan.topLevel {
        await reach(top, bus: bus, built: built, place: StatementPlace(stage: nil, of: nil))
      }
      try await buildStage(last, run: run, built: built, whole: whole)
      // docs/wrappfile/instructions.md § "APP" - an icon in another stage's tree
      // (stage://…) is copied in after the last step, so that stage is built by then.
      if let icon = plan.app.icon, let (name, _) = StagePath.split(icon),
        let index = plan.stages.firstIndex(where: { $0.name == name })
      {
        try await buildStage(index, run: run, built: built)
      }
      try await buildEnd(contents: built.trees[last]!, run: run, built: built, whole: whole)
      try await checkSignals(bus)
    } catch {
      await bus.close()
      await bus.endWatches()
      await endAlive(stage: nil, processes: session.processes, mounts: mounts)
      throw error
    }
    await bus.close()
    await bus.endWatches()
    await endAlive(stage: nil, processes: session.processes, mounts: mounts)
    return (built.trees[last]!.deletingLastPathComponent(), built.byName(plan))
  }

  /// The build's signals: each named signal's trigger reported as the builder's event
  /// (docs/wrappfile/states-and-signals.md § "The builder's events").
  func makeBus() -> SignalBus {
    let onEvent = self.onEvent
    let buildID = self.buildID
    let host = wrappa.handlers
    let placeNow = self.placeNow
    let builder = self
    return SignalBus(
      plan: plan, interval: wrappa.configuration.watchInterval,
      report: { signal, data in
        onEvent(
          BuildEvent(
            kind: .trigger, build: buildID, time: Date(),
            fields: ["signal": .string(signal), "data": data, "replayed": false]))
      },
      warn: { message, at in
        onEvent(
          BuildEvent(
            kind: .warning, build: buildID, time: Date(),
            fields: [
              "message": .string(message),
              "at": at.map { ["file": .string($0.file), "line": .number(Double($0.line))] }
                ?? .null,
            ]))
      },
      watching: BusWatching(
        helloLimit: host.limits.hello, unwatchLimit: host.limits.unwatch,
        temporaryRoot: FileManager.default.temporaryDirectory,
        access: Result { try stepAccess() },
        searchPath: wrappa.configuration.searchPath.folders,
        log: { level, message in host.logLine(level, message) }),
      statement: { statement in builder.reported(statement, place: placeNow.get()) })
  }

  /// Fails the build if its signals have, while no step was running: a `START`'s
  /// `--fail-when` triggering between steps, or as a stage's end stops its process
  /// (docs/wrappfile/processes-and-mounts.md § "Ending a process early").
  func checkSignals(_ bus: SignalBus) async throws {
    guard let failure = await bus.failure else { return }
    throw signalError(failure, running: nil)
  }

  /// What the build fails with when its signals fail it: naming the `START` whose
  /// `--fail-when` triggered, or else the step running then, if any.
  func signalError(_ failure: SignalFailure, running: BuildStep?) -> WrappaError {
    guard !failure.ofTheBuild, let step = failure.step ?? running else {
      return WrappaError(code: .stepFailed, summary: failure.message)
    }
    return WrappaError(
      code: .stepFailed, summary: "\(step.label) failed: \(failure.message)", step: step)
  }

  /// What the run order reaches between steps: a lasting trigger, reported there, and a
  /// watcher armed, in the tree of the stage it's in
  /// (docs/wrappfile/states-and-signals.md § "Its signals"). For a restored layer, its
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
        // docs/wrappfile/states-and-signals.md § "The builder's events" - one worked out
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
        // never reads one (docs/wrappfile/states-and-signals.md § "Declaring a signal").
        let contents = built.inProgress[arming.stage ?? ""]
        guard contents != nil || arming.wholeBuild else { continue }
        await bus.arm(arming, contents: contents)
      }
    }
    return deferred
  }

  /// A statement worked out while planning, reported where the run order reaches it:
  /// started, then finished, its outcome `planned`
  /// (docs/wrappfile/states-and-signals.md § "The builder's events").
  func reported(_ statement: PlannedStatement, place: StatementPlace) {
    let json = BuildEvent.Statement(
      keyword: statement.keyword, written: statement.written, when: .planned, number: nil,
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

  /// Runs one step, numbered, between its events; a `START`'s `--fail-when` failing the
  /// build while it runs ends it, and fails the build naming the signal
  /// (docs/wrappfile/processes-and-mounts.md § "Ending a process early").
  func runStep(
    _ given: PlannedStep, step: BuildStep, in tree: (stage: Int, contents: URL),
    run: StageRun, built: BuiltStages
  ) async throws {
    let (stage, contents) = tree
    let bus = run.bus
    // docs/swift-api.md § "Building" - a cancelled build throws CancellationError, and
    // starts no other step.
    try Task.checkCancellation()
    placeNow.set(step.place)
    await reach(given.before, bus: bus, built: built, place: step.place)
    try await checkSignals(bus)
    // docs/extensions/extension-points.md § "Which one is used" - an unpacker decided
    // when built is decided before the step starts, where its archive can be had.
    let planned: PlannedStep
    do {
      planned = try await decidedFirst(given, step: step, work: run.work, built: built)
    } catch let cancelled as CancellationError {
      throw cancelled
    } catch {
      await bus.stepStarted(step.number)
      let started = startedFields(given, step: step)
      emit(.statementStarted, started)
      var fields: [String: JSONValue] = [
        "statement": step.json, "outcome": "failed", "decided": .null, "result": .null,
        "duration": 0,
      ]
      fields["handled-by"] = started["handled-by"]
      emit(.statementFinished, fields)
      throw failure(error, step: step, lastLines: [])
    }
    await bus.stepStarted(step.number)
    emit(.statementStarted, startedFields(planned, step: step))
    let started = Date()
    let handledAsItRan = Locked<[String]>([])
    func finished(_ outcome: JSONValue) {
      var fields: [String: JSONValue] = [
        "statement": step.json, "outcome": outcome, "decided": .null, "result": .null,
        "duration": .number(Date().timeIntervalSince(started)),
      ]
      // docs/wrappfile/states-and-signals.md § "The builder's events" - statement-finished
      // names every registered handler that took part, those chosen as it ran included.
      let names = (planned.handledBy.map(\.by) + handledAsItRan.get()).reduce(into: [String]()) {
        if !$0.contains($1) { $0.append($1) }
      }
      if !names.isEmpty { fields["handled-by"] = .array(names.map(JSONValue.string)) }
      emit(.statementFinished, fields)
    }
    let hooks =
      planned.keyword == "START" || !planned.signals.isEmpty
      ? StepSignalHooks(bus: bus, planned: planned, step: step, contents: contents) : nil
    let stages = built.byName(plan)
    var prefetched = built.keys.failed.mapValues { Result<Prefetched, any Error>.failure($0) }
    for (url, got) in built.keys.fetched { prefetched[url] = .success(got) }
    let running = Task {
      try await HandledAsItRan.$names.withValue(handledAsItRan) {
        try await self.run(
          planned, step: step, contents: contents, work: run.work, stages: stages,
          session: run.session, mounts: run.mounts, stage: stage, signals: hooks,
          prefetched: prefetched, bus: bus)
      }
    }
    // A START's --fail-when, or another failure of the signals, while the step runs
    // cancels it.
    await bus.running { running.cancel() }
    var caught: (any Error)?
    do {
      try await withTaskCancellationHandler {
        try await running.value
      } onCancel: {
        running.cancel()
      }
    } catch {
      caught = error
    }
    await bus.running(nil)
    if caught == nil { await bus.stepFinished(step.number) }
    if let failure = await bus.failure {
      // A step that had run before the failure came ran; one it ended was cancelled.
      finished(caught == nil ? "ran" : "cancelled")
      throw signalError(failure, running: step)
    }
    if let caught {
      finished(caught is CancellationError ? "cancelled" : "failed")
      throw caught
    }
    finished("ran")
  }

  /// A step's `statement-started`: the step, its line as planned, and the registered
  /// handlers that take
  /// part in it, by name (docs/wrappfile/states-and-signals.md § "The builder's events").
  func startedFields(_ planned: PlannedStep, step: BuildStep) -> [String: JSONValue] {
    // Its line as planned, an unpacker decided when built in it.
    var step = step
    step.planned = planned.text
    var fields: [String: JSONValue] = ["statement": step.json]
    let names = planned.handledBy.map(\.by).reduce(into: [String]()) {
      if !$0.contains($1) { $0.append($1) }
    }
    if !names.isEmpty { fields["handled-by"] = .array(names.map(JSONValue.string)) }
    return fields
  }

  /// A step a restored layer covers, reported as any step is: its own events, the outcome
  /// `restored`, and the lasting triggers before it replayed
  /// (docs/wrappfile/states-and-signals.md § "The builder's events").
  func restoredStep(
    _ planned: PlannedStep, step: BuildStep, run: StageRun, built: BuiltStages
  )
    async -> [PlannedArming]
  {
    // docs/wrappfile/states-and-signals.md § "The builder's events" - the statements reached
    // before it are its stage's, reported before a stage it needs, as when it runs.
    var planned = planned
    if !planned.stagesNeeded.isEmpty {
      await reach(
        planned.before.filter { $0.statement != nil }, bus: run.bus, built: built,
        replayed: true, place: step.place)
      planned.before.removeAll { $0.statement != nil }
    }
    for needed in planned.stagesNeeded {
      if let index = plan.stages.firstIndex(where: { $0.name == needed }) {
        await replayCovered(index, run: run, built: built)
      }
    }
    let deferred = await reach(
      planned.before, bus: run.bus, built: built, replayed: true, place: step.place)
    await run.bus.stepStarted(step.number)
    emit(.statementStarted, startedFields(planned, step: step))
    emit(
      .statementFinished,
      [
        "statement": step.json, "outcome": "restored", "decided": .null, "result": .null,
        "duration": 0,
      ])
    await run.bus.stepFinished(step.number)
    return deferred
  }

  /// A stage a restored layer covers, which isn't built: its lasting triggers replayed
  /// in the run order, and no events of its own
  /// (docs/building/layers.md § "Build layers" - a stage nothing still to run reads isn't
  /// built at all).
  func replayCovered(_ index: Int, run: StageRun, built: BuiltStages) async {
    guard built.trees[index] == nil, built.covered.insert(index).inserted else { return }
    let stage = plan.stages[index]
    await reach(stage.before, bus: run.bus, built: built, replayed: true, place: nil)
    if case .stage(let parent)? = stage.from,
      let parentIndex = plan.stages.firstIndex(where: { $0.name == parent })
    {
      await replayCovered(parentIndex, run: run, built: built)
    }
    let layout = StageLayout(stage.steps)
    for node in layout.nodes {
      for needed in node.stagesNeeded {
        if let neededIndex = plan.stages.firstIndex(where: { $0.name == needed }) {
          await replayCovered(neededIndex, run: run, built: built)
        }
      }
      await reach(node.before, bus: run.bus, built: built, replayed: true, place: nil)
    }
    await reach(
      layout.trailing + stage.after, bus: run.bus, built: built, replayed: true, place: nil)
  }

  /// The end steps, once the target's last step has run and what's alive in it has been
  /// stopped: each numbered on from the target's, in its stage's name, and positioned
  /// among the end steps, which have no stage events of their own
  /// (docs/wrappfile/instructions.md § "`ON BUILD END`"). The build's end layer, of the
  /// finished tree, is restored where it's kept, and kept where it isn't
  /// (docs/building/layers.md § "Build layers").
  func buildEnd(contents: URL, run: StageRun, built: BuiltStages, whole: LayerLease?)
    async throws
  {
    let index = plan.stages.count
    let endKeys = await built.keys.workOutEnd()
    var restored = whole
    if restored == nil, request.cache == .all, built.ranAny {
      // A target whose keys were worked out as it ran may find the end layer now.
      restored = try built.lease(built.keys.endLayer, cache: request.cache)
      if let restored {
        let app = contents.deletingLastPathComponent()
        try AppTree.removeTree(app)
        try restoreLayer(restored, to: app, built: built)
      }
    }
    let layout = StageLayout(plan.buildEnd)
    let nodes = layout.nodes
    var position = 0
    var sinceCheck: [String] = []
    for (offset, planned) in nodes.enumerated() {
      try await checkSignals(run.bus)
      let step = BuildStep(
        planned, number: built.endNumber(position), stage: planned.end?.stage,
        position: position + 1, of: plan.buildEnd.flatMap(\.runnable).count)
      if planned.isStep { position += 1 }
      if restored != nil {
        if planned.isStep {
          _ = await restoredStep(planned, step: step, run: run, built: built)
        } else {
          await restoredMount(planned, step: step, run: run, built: built)
        }
        continue
      }
      try await runNode(
        planned, step: step, in: (index, contents), run: run, built: built,
        keys: (index, offset))
      sinceCheck.append(step.label)
      // A process an end step starts is stopped, and a mount removed, when its body ends.
      let next = offset + 1 < nodes.count ? nodes[offset + 1].end : nil
      if next?.body != planned.end?.body {
        await endAlive(stage: index, processes: run.session.processes, mounts: run.mounts)
      }
      if offset < layout.aliveAfter.count, !layout.aliveAfter[offset] {
        try checkLinks(in: contents.deletingLastPathComponent(), since: sinceCheck)
        sinceCheck = []
      }
    }
    await reach(
      layout.trailing + plan.buildEndAfter, bus: run.bus, built: built,
      replayed: restored != nil,
      place: StatementPlace(stage: nil, of: plan.buildEnd.flatMap(\.runnable).count))
    if restored == nil, request.cache == .all, let key = built.keys.endLayer {
      keepLayer(contents.deletingLastPathComponent(), key: key, stage: nil, built: built)
    }
  }

  /// Runs a node: a step, or a `MOUNT`, which isn't a step but is run, between its
  /// events, a `MOUNT`'s failure naming its line
  /// (docs/wrappfile/states-and-signals.md § "The builder's events").
  func runNode(
    _ planned: PlannedStep, step: BuildStep, in tree: (stage: Int, contents: URL),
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
  /// `restored` (docs/wrappfile/states-and-signals.md § "The builder's events").
  @discardableResult
  func restoredMount(
    _ planned: PlannedStep, step: BuildStep, run: StageRun, built: BuiltStages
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
