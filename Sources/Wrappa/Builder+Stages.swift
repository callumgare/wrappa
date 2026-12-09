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
    do {
      try await buildStage(
        last, work: work, appName: appName, built: built, session: session, mounts: mounts)
    } catch {
      await session.processes.stopAll()
      await mounts.removeAll()
      throw error
    }
    await mounts.removeAll()
    return built.trees[last]!.deletingLastPathComponent()
  }

  /// One stage, once, and what it needs first.
  func buildStage(
    _ index: Int, work: URL, appName: String, built: BuiltStages, session: BuildSession,
    mounts: BuildMounts
  ) async throws {
    guard built.trees[index] == nil else { return }
    let manager = FileManager.default
    let stage = plan.stages[index]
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
        mounts: mounts)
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
    emit(.stageStarted, ["stage": stageName])
    // A LAYER-HINT runs its body's steps in order (docs/wrappfile/instructions.md § "LAYER-HINT").
    let runnable = stage.steps.flatMap(\.runnable)
    for (position, planned) in runnable.enumerated() {
      for needed in planned.stagesNeeded {
        guard let neededIndex = plan.stages.firstIndex(where: { $0.name == needed }) else {
          continue
        }
        try await buildStage(
          neededIndex, work: work, appName: appName, built: built, session: session,
          mounts: mounts)
      }
      built.number += 1
      let step = BuildEvent.Step(
        number: built.number, stage: stage.name, position: position + 1, of: runnable.count,
        keyword: planned.keyword, at: planned.at)
      emit(.stepStarted, ["step": step.json, "text": .string(planned.text)])
      let started = Date()
      do {
        try await run(
          planned, step: step, contents: contents, work: work, stages: built.byName(plan),
          session: session, mounts: mounts, stage: index)
      } catch {
        emit(
          .stepFinished,
          [
            "step": step.json, "outcome": "failed",
            "duration": .number(Date().timeIntervalSince(started)),
          ])
        emit(.stageFinished, ["stage": stageName, "outcome": "failed"])
        throw error
      }
      emit(
        .stepFinished,
        [
          "step": step.json, "outcome": "ran",
          "duration": .number(Date().timeIntervalSince(started)),
        ])
    }
    // docs/wrappfile/processes-and-mounts.md § "What ends them" - what's still alive at
    // the end of a stage is stopped, newest first, before a stage built FROM it starts.
    await session.processes.stopStage(index)
    await mounts.removeStage(index)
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
/// and the steps run so far, to number the next.
final class BuiltStages {
  var trees: [Int: URL] = [:]
  var number = 0

  /// The trees built, by their stages' names, for a step adding from one.
  func byName(_ plan: Plan) -> [String: URL] {
    var found: [String: URL] = [:]
    for (index, tree) in trees { if let name = plan.stages[index].name { found[name] = tree } }
    return found
  }
}
