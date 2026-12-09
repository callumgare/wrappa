import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaRuntime

// Building the stages, in the run order.
extension Builder {
  /// Builds the target's stage in the run order: what it's built `FROM` first, then its
  /// steps in order, a stage a step adds from (`ADD stage://`) built where that step is
  /// reached, so steps are numbered in the order they run
  /// (docs/wrappfile/states-and-signals.md § "The run order"). Each stage is built in a tree
  /// of its own: empty, a clone of the stage it's built `FROM`, or a clone of the folder
  /// it's built from (docs/wrappfile/instructions.md § "STAGE"). The last stage is the
  /// target, whose tree is the app's. Cloning on APFS shares the files' blocks rather than
  /// copying them.
  func buildStages(work: URL, appName: String, appID: String) async throws -> URL {
    guard let last = plan.stages.indices.last else {
      throw WrappaError(code: .stepFailed, summary: "the plan has no stage to build")
    }
    let built = BuiltStages()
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
    let mounts = makeMounts(roots: roots, appID: appID)
    let bus = makeBus()
    await bus.start()
    do {
      try await buildStage(
        last, work: work, appName: appName, built: built, session: session, mounts: mounts,
        bus: bus)
      try await buildEnd(
        contents: built.trees[last]!, work: work, built: built, session: session, mounts: mounts,
        bus: bus)
      try await checkSignals(bus)
    } catch {
      await bus.close()
      await session.processes.stopAll()
      await mounts.removeAll()
      throw error
    }
    await bus.close()
    await mounts.removeAll()
    return built.trees[last]!.deletingLastPathComponent()
  }

  /// The build's signals: each named signal's trigger reported as the builder's event
  /// (docs/wrappfile/states-and-signals.md § "The builder's events").
  func makeBus() -> SignalBus {
    let onEvent = self.onEvent
    let buildID = self.buildID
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
      })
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
  func signalError(_ failure: SignalFailure, running: BuildEvent.Step?) -> WrappaError {
    guard let step = failure.step ?? running else {
      return WrappaError(code: .stepFailed, summary: failure.message)
    }
    return WrappaError(
      code: .stepFailed, summary: "\(step.label) failed: \(failure.message)", step: step)
  }

  /// What the run order reaches between steps: a lasting trigger, reported there, and a
  /// watcher armed, in the tree of the stage it's in
  /// (docs/wrappfile/states-and-signals.md § "Its signals").
  func reach(_ points: [PlannedPoint], bus: SignalBus, built: BuiltStages) async {
    for point in points {
      switch point {
      case .trigger(let trigger):
        emit(
          .trigger,
          ["signal": .string(trigger.signal), "data": trigger.data, "replayed": false])
        await bus.noteLasting(trigger.key, data: trigger.data)
      case .arm(let arming):
        // A top level's, with a target, is armed before any stage's tree is made, and
        // never reads one (docs/wrappfile/states-and-signals.md § "Declaring a signal").
        let contents = built.inProgress[arming.stage ?? ""]
        guard contents != nil || arming.wholeBuild else { continue }
        await bus.arm(arming, contents: contents)
      }
    }
  }

  /// Runs one step, numbered, between its events; a `START`'s `--fail-when` failing the
  /// build while it runs ends it, and fails the build naming the signal
  /// (docs/wrappfile/processes-and-mounts.md § "Ending a process early").
  func runStep(
    _ planned: PlannedStep, step: BuildEvent.Step, in tree: (stage: Int, contents: URL),
    work: URL, built: BuiltStages, session: BuildSession, mounts: BuildMounts, bus: SignalBus
  ) async throws {
    let (stage, contents) = tree
    // docs/swift-api.md § "Building" - a cancelled build throws CancellationError, and
    // starts no other step.
    try Task.checkCancellation()
    await reach(planned.before, bus: bus, built: built)
    try await checkSignals(bus)
    await bus.stepStarted(step.number)
    emit(.stepStarted, ["step": step.json, "text": .string(planned.text)])
    let started = Date()
    func finished(_ outcome: JSONValue) {
      emit(
        .stepFinished,
        [
          "step": step.json, "outcome": outcome,
          "duration": .number(Date().timeIntervalSince(started)),
        ])
    }
    let hooks =
      planned.keyword == "START" || !planned.signals.isEmpty
      ? StepSignalHooks(bus: bus, planned: planned, step: step, contents: contents) : nil
    let stages = built.byName(plan)
    let running = Task {
      try await run(
        planned, step: step, contents: contents, work: work, stages: stages,
        session: session, mounts: mounts, stage: stage, signals: hooks)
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

  /// The end steps, once the target's last step has run and what's alive in it has been
  /// stopped: each numbered on from the target's, in its stage's name, and positioned
  /// among the end steps, which have no stage events of their own
  /// (docs/wrappfile/instructions.md § "`ON BUILD END`").
  func buildEnd(
    contents: URL, work: URL, built: BuiltStages, session: BuildSession, mounts: BuildMounts,
    bus: SignalBus
  ) async throws {
    let index = plan.stages.count
    for (position, planned) in plan.buildEnd.enumerated() {
      try await checkSignals(bus)
      built.number += 1
      let step = BuildEvent.Step(
        number: built.number, stage: planned.end?.stage, position: position + 1,
        of: plan.buildEnd.count, keyword: planned.keyword, at: planned.at)
      try await runStep(
        planned, step: step, in: (index, contents), work: work, built: built,
        session: session, mounts: mounts, bus: bus)
      // A process an end step starts is stopped, and a mount removed, when its body ends.
      let next = position + 1 < plan.buildEnd.count ? plan.buildEnd[position + 1].end : nil
      if next?.body != planned.end?.body {
        await session.processes.stopStage(index)
        await mounts.removeStage(index)
      }
    }
    await reach(plan.buildEndAfter, bus: bus, built: built)
  }

  /// One stage, once, and what it needs first.
  func buildStage(
    _ index: Int, work: URL, appName: String, built: BuiltStages, session: BuildSession,
    mounts: BuildMounts, bus: SignalBus
  ) async throws {
    guard built.trees[index] == nil else { return }
    let manager = FileManager.default
    let stage = plan.stages[index]
    // What the run order reached before the stage starts, its FROM stage's included.
    await reach(stage.before, bus: bus, built: built)
    let folder = work.appending(path: "stages/\(index)", directoryHint: .isDirectory)
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    let app = folder.appending(path: appName, directoryHint: .isDirectory)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    switch stage.from {
    case .stage(let parent)?:
      guard let parentIndex = plan.stages.firstIndex(where: { $0.name == parent }) else {
        throw WrappaError(
          code: .stepFailed, summary: "the stage \(parent) isn't in the plan, to build on")
      }
      try await buildStage(
        parentIndex, work: work, appName: appName, built: built, session: session,
        mounts: mounts, bus: bus)
      let tree = built.trees[parentIndex]!
      try Self.checkSpecialFiles(in: tree, stage: parent)
      try manager.copyItem(at: tree.deletingLastPathComponent(), to: app)
    case .path(let path)?:
      let source = URL(fileURLWithPath: path)
      try Self.checkSpecialFiles(in: source, stage: stage.name ?? "")
      try manager.createDirectory(at: app, withIntermediateDirectories: true)
      try manager.copyItem(at: source, to: contents)
    case nil:
      try manager.createDirectory(at: contents, withIntermediateDirectories: true)
    }
    let stageName = stage.name.map(JSONValue.string) ?? .null
    built.inProgress[stage.name ?? ""] = contents
    defer { built.inProgress[stage.name ?? ""] = nil }
    emit(.stageStarted, ["stage": stageName])
    do {
      // A LAYER-HINT runs its body's steps in order (docs/wrappfile/instructions.md
      // § "LAYER-HINT").
      let runnable = stage.steps.flatMap(\.runnable)
      for (position, planned) in runnable.enumerated() {
        for needed in planned.stagesNeeded {
          guard let neededIndex = plan.stages.firstIndex(where: { $0.name == needed }) else {
            continue
          }
          try await buildStage(
            neededIndex, work: work, appName: appName, built: built, session: session,
            mounts: mounts, bus: bus)
        }
        built.number += 1
        let step = BuildEvent.Step(
          number: built.number, stage: stage.name, position: position + 1, of: runnable.count,
          keyword: planned.keyword, at: planned.at)
        try await runStep(
          planned, step: step, in: (index, contents), work: work, built: built,
          session: session, mounts: mounts, bus: bus)
      }
      await reach(stage.after, bus: bus, built: built)
      // docs/wrappfile/processes-and-mounts.md § "What ends them" - what's still alive at
      // the end of a stage is stopped, newest first, before a stage built FROM it starts.
      await session.processes.stopStage(index)
      await mounts.removeStage(index)
      await bus.stageFinished(stage.name)
      try await checkSignals(bus)
      try Task.checkCancellation()
    } catch {
      // docs/wrappfile/states-and-signals.md § "The builder's events" - a stage that
      // started has its end, failed or cancelled, however it ends.
      emit(
        .stageFinished,
        ["stage": stageName, "outcome": error is CancellationError ? "cancelled" : "failed"])
      throw error
    }
    emit(.stageFinished, ["stage": stageName, "outcome": "built"])
    built.trees[index] = contents
  }

  /// What the build's steps share of stores and mounts, its lock events reported as the
  /// builder's (docs/wrappfile/states-and-signals.md § "The builder's events").
  func makeMounts(roots: Roots, appID: String) -> BuildMounts {
    var lockStores: [StoreLockKey: [String]] = [:]
    for store in plan.stores {
      if let lock = store.lock { lockStores[lock, default: []] += store.names }
    }
    let onEvent = self.onEvent
    let buildID = self.buildID
    return BuildMounts(
      roots: roots, appID: appID, session: buildID, lockWait: request.lockWait,
      lockStores: lockStores.mapValues { $0.sorted() },
      onWaiting: { lock, stores, holder in
        onEvent(
          BuildEvent(
            kind: .lockWaiting, build: buildID, time: Date(),
            fields: [
              "lock": Self.lockJSON(lock, stores: stores),
              "holder": holder.map(Self.holderJSON) ?? .null,
            ]))
      },
      onTaken: { lock, stores in
        onEvent(
          BuildEvent(
            kind: .lockTaken, build: buildID, time: Date(),
            fields: ["lock": Self.lockJSON(lock, stores: stores)]))
      },
      onWarning: { message in
        onEvent(
          BuildEvent(
            kind: .warning, build: buildID, time: Date(),
            fields: ["message": .string(message), "at": .null]))
      })
  }

  /// A lock in an event: its key and sharing, and the build's stores that use it.
  static func lockJSON(_ lock: StoreLockKey, stores: [String]) -> JSONValue {
    [
      "key": .string(lock.key), "shared-by": .string(lock.sharedBy.rawValue),
      "stores": .array(stores.map(JSONValue.string)),
    ]
  }

  /// A lock's holder, as its file records it.
  static func holderJSON(_ holder: LockHolder) -> JSONValue {
    [
      "pid": .number(Double(holder.pid)), "kind": .string(holder.kind.rawValue),
      "app": .string(holder.app), "since": .string(holder.since),
    ]
  }

  /// A special file (a FIFO, a socket, a device) left in a tree fails the build where the
  /// tree is cloned, or becomes the app, naming the stage and the file: nothing can copy
  /// one, and an app can't hold one.
  static func checkSpecialFiles(in tree: URL, stage: String) throws {
    let keys: [URLResourceKey] = [.fileResourceTypeKey]
    let special: Set<URLFileResourceType> = [.namedPipe, .socket, .characterSpecial, .blockSpecial]
    guard
      let enumerator = FileManager.default.enumerator(at: tree, includingPropertiesForKeys: keys)
    else { return }
    let base = Access.realPath(tree).path(percentEncoded: false)
    for case let url as URL in enumerator {
      guard let type = try? url.resourceValues(forKeys: Set(keys)).fileResourceType,
        special.contains(type)
      else { continue }
      let path = Access.realPath(url).path(percentEncoded: false)
      let relative = String(path.hasPrefix(base) ? path.dropFirst(base.count) : Substring(path))
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      let named = stage.isEmpty ? "the build's tree" : "the stage \(stage)'s tree"
      throw WrappaError(
        code: .specialFile,
        summary: "\(named) holds \(relative), a special file (a FIFO, socket or device), which "
          + "a tree can't keep: remove it in the step that made it", path: relative)
    }
  }

}
/// The stages a build has built so far: each tree's `Contents/`, by its place in the plan,
/// and the steps run so far, to number the next. Only the build's own task uses it, one
/// step at a time.
final class BuiltStages {
  var trees: [Int: URL] = [:]
  /// The trees of the stages being built, by name (empty for the default build's top
  /// level), where what they arm watches.
  var inProgress: [String: URL] = [:]
  var number = 0

  /// The trees built, by their stages' names, for a step adding from one.
  func byName(_ plan: Plan) -> [String: URL] {
    var found: [String: URL] = [:]
    for (index, tree) in trees { if let name = plan.stages[index].name { found[name] = tree } }
    return found
  }
}
