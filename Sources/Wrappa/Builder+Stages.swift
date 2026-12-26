import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

// Building the stages, in the run order, from the deepest layer each has kept.
extension Builder {
  /// Builds the target's stage in the run order: what it's built `FROM` first, then its
  /// steps in order, a stage a step adds from (`ADD stage://`) built where that step is
  /// reached (docs/execution-model.md § "The run order"). Each stage is built
  /// in a tree of its own: empty, a clone of the stage it's built `FROM`, or a clone of the
  /// folder it's built from (docs/wrapp/instructions/stage.md § "STAGE"), or the deepest
  /// layer it has kept, restored (docs/building/what-builds-keep.md § "Layers"). The last stage
  /// is the target, whose tree is the app's.
  func buildStages(work: URL, appName: String, appID: String) async throws -> (
    app: URL, stages: [String: URL]
  ) {
    guard let last = plan.stages.indices.last else {
      throw WrappaError(code: .stepFailed, summary: "the plan has no stage to build")
    }
    // docs/wrapp/processes-and-mounts.md § "What ends them" - a failed step, or a
    // cancelled build, stops everything alive, newest first.
    // docs/wrapp/stores.md § "Where each lives" - the build's session stores are in
    // its session's folder, removed when it ends.
    let roots = wrappa.configuration.roots
    let session = BuildSession(
      folder: BuildSession.folder(temporary: roots.temporary, build: buildID),
      searchPath: wrappa.configuration.searchPath.folders,
      // docs/formats/events.md § "Every run is in the plan" - a started process's output is
      // reported on its START's run, through the step that started it.
      onProcessOutput: { _, _, _ in })
    defer { try? AppTree.removeTree(session.folder) }
    // docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes" - what the build starts,
    // and the images it attaches, are stopped and detached even if wrappa ends mid-build.
    // Told `done` once the build has stopped them itself, before its folders go.
    let watcher = startWatcher(work: work, session: session.folder)
    defer { watcher?.done() }
    let built = try await prepareLayers(work: work)
    // Every layer the build restores is held until it ends, so it isn't pruned meanwhile.
    defer { built.releaseLeases() }
    let mounts = makeMounts(roots: roots, appID: appID)
    let bus = makeBus()
    await bus.start()
    let run = StageRun(work: work, appName: appName, session: session, mounts: mounts, bus: bus)
    do {
      // docs/building/what-builds-keep.md § "Layers" - the build's end layer, of the finished
      // tree, restores the whole build.
      let whole = try built.lease(built.keys.endLayer, cache: request.cache)
      // docs/formats/events.md § "The builder's events" - with a target, the
      // top level's statements come first, as it runs first.
      if let top = plan.topLevel {
        await reach(top, bus: bus, built: built)
      }
      try await buildStage(last, run: run, built: built, whole: whole)
      // docs/wrapp/instructions/app.md § "APP" - an icon in another stage's tree
      // (stage://…) is copied in after the last step, so that stage is built by then.
      if let icon = plan.app.icon, let (name, _) = StagePath.split(icon),
        let index = plan.stages.firstIndex(where: { $0.name == name })
      {
        try await buildStage(index, run: run, built: built)
      }
      try await buildEnd(contents: built.trees[last]!, run: run, built: built)
      try await checkSignals(bus)
    } catch {
      await built.earlier?.recordReached()
      await bus.close()
      await bus.endWatches()
      await endAlive(stage: nil, processes: session.processes, mounts: mounts)
      throw error
    }
    await bus.close()
    await bus.endWatches()
    await endAlive(stage: nil, processes: session.processes, mounts: mounts)
    // docs/formats/events.md § "Every start has its finish" - every run reached ends before the
    // build goes on to sign.
    cursor.reachAll()
    // docs/internals/building.md § "The record of run keys" - a build records the run key of
    // every statement worked out while planning that it reaches
    await built.earlier?.recordReached()
    return (built.trees[last]!.deletingLastPathComponent(), built.byName(plan))
  }

  /// Starts the build's watcher; one that can't be started is a warning, and the build
  /// goes on.
  /// docs/internals/sandbox-and-processes.md § "When wrappa ends mid-build"
  func startWatcher(work: URL, session: URL) -> BuildWatch.Watcher? {
    do {
      let launcher = try LauncherResource.locate(override: wrappa.configuration.resourceFolder)
      return try BuildWatch.Watcher.start(
        launcher: launcher, folders: BuildWatch.Folders(work: work, session: session))
    } catch {
      events.send(
        .warning,
        BuildEvent.warningFields(
          "what this build starts won't be stopped if wrappa ends mid-build: its watcher "
            + "couldn't be started: \(error)", at: nil, statement: nil))
      return nil
    }
  }

  /// The build's signals: each named signal's trigger reported as the builder's event, in
  /// the run it happened in, or else the step running (docs/formats/events.md § "Triggers").
  func makeBus() -> SignalBus {
    let events = self.events
    let host = wrappa.handlers
    let runningStep = self.runningStep
    let plan = self.plan
    return SignalBus(
      plan: plan, interval: wrappa.configuration.watchInterval,
      report: { signal, data, cause in
        let run = cause.run ?? runningStep.get()
        events.send(
          .signalTriggered,
          [
            "run": run.map { .number(Double($0)) } ?? .null, "signal": .string(signal),
            "data": data, "by": cause.by, "replayed": false,
          ])
      },
      warn: { message, at in
        events.send(
          .warning,
          BuildEvent.warningFields(
            message, at: at, statement: at.flatMap { plan.statementID(at: $0) }))
      },
      watching: BusWatching(
        helloLimit: host.limits.hello, unwatchLimit: host.limits.unwatch,
        temporaryRoot: FileManager.default.temporaryDirectory,
        access: Result { try stepAccess() },
        searchPath: wrappa.configuration.searchPath.folders,
        log: { level, message in host.logLine(level, message) }))
  }

  /// Fails the build if its signals have, while no step was running: a `START`'s
  /// `--fail-when` triggering between steps, or as a stage's end stops its process
  /// (docs/wrapp/processes-and-mounts.md § "Ending a process early").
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
      code: .stepFailed, step: step, failed: failure.message)
  }

  /// A step's `statement-reached`, with the handlers known before it runs
  /// (docs/formats/events.md § "Handlers a step uses"), and why it wasn't restored when that's
  /// known (docs/formats/events.md § "Why a step ran"); nothing when it's reached already.
  func reachStep(_ planned: PlannedStatement, step: BuildStep, built: BuiltStages) {
    var fields: [String: JSONValue] = ["handled-by": Self.handlerNames(planned.handledBy.map(\.by))]
    if let run = step.run, let reason = built.missReasons.removeValue(forKey: run) {
      fields["cache-miss-reason"] = reason
    }
    cursor.reach(through: step.run, unchanged: false, fields: fields)
  }

  /// Runs one step, numbered, between its `statement-reached` and `statement-ended`; a
  /// `START`'s `--fail-when` failing the build while it runs ends it, and fails the build
  /// naming the signal (docs/wrapp/processes-and-mounts.md § "Ending a process early").
  func runStep(
    _ given: PlannedStatement, step: BuildStep, in tree: (stage: Int, contents: URL),
    run: StageRun, built: BuiltStages
  ) async throws {
    let (stage, contents) = tree
    let bus = run.bus
    // docs/swift-api.md § "Building" - a cancelled build throws CancellationError, and
    // starts no other step.
    try Task.checkCancellation()
    await reach(given.before, bus: bus, built: built)
    let started = Date()
    // docs/extensions/protocol/actions.md § "The actions" - an unpacker decided
    // when built is decided before the step starts, where its archive can be had, so
    // it's among the handlers its statement-reached names
    // (docs/formats/events.md § "Handlers a step uses").
    let planned: PlannedStatement
    let held = events.holding()
    do {
      planned = try await decidedFirst(
        given, step: step, work: run.work, built: built, held: held)
    } catch let cancelled as CancellationError {
      reachStep(given, step: step, built: built)
      held.release()
      endNode(step, outcome: "cancelled", started: started, handledBy: given.handledBy.map(\.by))
      throw cancelled
    } catch {
      reachStep(given, step: step, built: built)
      held.release()
      await bus.stepStarted(step.number)
      let failed = failure(error, step: step, lastLines: [])
      endNode(
        step, outcome: "failed", started: started, handledBy: given.handledBy.map(\.by),
        error: failed)
      throw failed
    }
    reachStep(planned, step: step, built: built)
    held.release()
    // docs/formats/events.md § "Runs reached and ended" - a SIGNAL's PARAMs come after the
    // statement-reached of the step that arms it.
    for param in given.signals.flatMap(\.params) { cursor.reach(through: param.run) }
    try await checkSignals(bus)
    await bus.stepStarted(step.number)
    events.onStepStarted()
    let handledAsItRan = Locked<[String]>([])
    // docs/formats/events.md § "Handlers a step uses" - statement-ended names every registered
    // handler that took part, those chosen as it ran included.
    func finished(_ outcome: String, error: (any Error)? = nil) {
      endNode(
        step, outcome: outcome, started: started,
        handledBy: planned.handledBy.map(\.by) + handledAsItRan.get(), error: error)
    }
    let hooks =
      planned.keyword == "START" || !planned.signals.isEmpty || planned.with?.hears == true
      ? StepSignalHooks(bus: bus, planned: planned, step: step, contents: contents) : nil
    if planned.execute != nil { await hooks?.useStarted() }
    let stages = built.byName(plan)
    var prefetched = built.keys.failed.mapValues { Result<Prefetched, any Error>.failure($0) }
    for (url, got) in built.keys.fetched { prefetched[url] = .success(got) }
    // docs/formats/events.md § "Triggers" - a watcher's trigger is otherwise in the step
    // running: one the steps count.
    let counted = step.run.map { cursor.isCountedStep($0) } ?? false
    if counted { runningStep.set(step.run) }
    defer { if counted { runningStep.set(nil) } }
    let running = Task {
      try await RunningNow.$run.withValue(step.run) {
        try await HandledAsItRan.$names.withValue(handledAsItRan) {
          try await self.run(
            planned, step: step, contents: contents, work: run.work, stages: stages,
            session: run.session, mounts: run.mounts, stage: stage, signals: hooks,
            prefetched: prefetched, bus: bus)
        }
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
      finished(caught is CancellationError ? "cancelled" : "failed", error: caught)
      throw caught
    }
    finished("ran")
  }

  /// A stage a restored layer covers, which isn't built: reported where the run order would
  /// have built it, its runs reached and ended `restored`, with no layer events of its
  /// own, its lasting triggers replayed (docs/formats/events.md § "Runs reached and ended" - a
  /// stage a restored layer covers).
  /// docs/building/what-builds-keep.md § "Layers" - a stage nothing still to run reads isn't
  /// built at all, but its steps are reported as restored all the same.
  func replayCovered(_ index: Int, run: StageRun, built: BuiltStages) async {
    guard built.trees[index] == nil, built.covered.insert(index).inserted else { return }
    let stage = plan.stages[index]
    let layout = StageLayout(stage.steps)
    if case .stage(let parent)? = stage.from,
      let parentIndex = plan.stages.firstIndex(where: { $0.name == parent })
    {
      await replayCovered(parentIndex, run: run, built: built)
    }
    await reach(stage.before, bus: run.bus, built: built, replayed: true)
    let stageRun = stageRun(stage)
    cursor.reach(through: stageRun)
    var position = 0
    for (offset, node) in layout.nodes.enumerated() {
      let step = BuildStep(
        node, plan: plan, number: built.number(stage: index, position: position),
        stage: stage.name)
      await restoredNode(node, step: step, run: run, built: built)
      noteRestored(index, position: offset, step: step, built: built)
      if node.isStep { position += 1 }
    }
    await reach(layout.trailing + stage.after, bus: run.bus, built: built, replayed: true)
    cursor.reachRest(of: stageRun)
    cursor.close(stageRun)
  }

  /// The end steps, once the target's last step has run and what's alive in it has been
  /// stopped: each numbered on from the target's, in its stage's name, and positioned
  /// among the end steps (docs/wrapp/instructions/on.md § "`ON BUILD END`"). The build's end
  /// layer, of the finished tree, is restored where it's kept, and kept where it isn't
  /// (docs/building/what-builds-keep.md § "Layers"), on the run of the last end step, or else
  /// the target's last step.
  func buildEnd(contents: URL, run: StageRun, built: BuiltStages) async throws {
    let index = plan.stages.count
    _ = await built.keys.workOutEnd()
    let layout = StageLayout(plan.buildEnd)
    let nodes = layout.nodes
    let app = contents.deletingLastPathComponent()
    let layerRun =
      nodes.last(where: \.isStep)?.run ?? nodes.last?.run
      ?? plan.stages.last.flatMap { StageLayout($0.steps).nodes.last(where: \.isStep)?.run }
    var restored = built.wholeRestored
    var restoring: LayerLease?
    if !restored, request.cache == .all, built.ranAny {
      // A target whose keys were worked out as it ran may find the end layer now.
      restoring = try built.lease(built.keys.endLayer, cache: request.cache)
      if restoring != nil, nodes.isEmpty { restored = true }
    }
    var position = 0
    var sinceCheck: [String] = []
    for (offset, planned) in nodes.enumerated() {
      try await checkSignals(run.bus)
      let step = BuildStep(
        planned, plan: plan, number: built.endNumber(position), stage: planned.end?.stage)
      if planned.isStep { position += 1 }
      if let lease = restoring, offset == 0 {
        restoring = nil
        // docs/formats/events.md § "Runs reached and ended" - the restore comes before the first
        // node it covers is reached.
        restored = try await restoreLayer(lease, to: app, built: built, run: layerRun)
      }
      if restored {
        await restoredNode(planned, step: step, run: run, built: built)
        noteRestored(index, position: offset, step: step, built: built)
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
        try checkLinks(in: app, since: sinceCheck)
        sinceCheck = []
      }
    }
    await reach(
      layout.trailing + plan.buildEndAfter, bus: run.bus, built: built, replayed: restored)
    if !restored, request.cache == .all, let key = built.keys.endLayer {
      try await keepLayer(app, key: key, stage: nil, built: built, run: layerRun)
    }
  }
}
