import Darwin
import Foundation
import WrappaExecutor
import WrappaExtensionKit

/// A mount of a registered type in place in a launch: its handling, where it was placed
/// among the launch's steps, and what its place steps set aside.
struct LaunchTypeMount: Sendable {
  var name: String?
  var handling: JSONValue
  var step: Int
  var asides: SetAsides
}

// A mount of a registered type in a launch: its place steps run at its `MOUNT`, or
// before its `RUN`, and its remove steps at its `UNMOUNT`, after its `RUN`, or at the
// launch's end, whatever happened; what its place steps set aside is put back after.
// - docs/wrapp/instructions/launch.md § "The block form"
// - docs/wrapp/instructions/mount.md § "MOUNT"
// - docs/extensions/protocol/actions.md § "Mount types"
// - docs/extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside"
extension LaunchSession {
  /// A step's mounts of registered types, each its handling.
  static func typeMounts(of node: LaunchNode) -> [JSONValue] {
    (node.json["handled-by"]?.arrayValue ?? []).filter { $0["point"] == "mount-type" }
  }

  /// A `MOUNT`: placed, and kept until its `UNMOUNT` or the launch's end.
  func mount(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    guard let handling = Self.typeMounts(of: node).first else {
      throw failure(node, "it names no mount type")
    }
    let placed = try await placeTypeMount(handling, at: node)
    var kept = placed
    kept.name = node.json["as"]?.stringValue
    mounted.append(kept)
    log?.line("\(node.named): \(kept.name ?? "its mount") is in place")
    return quitSignal != nil ? .quit : .next
  }

  /// An `UNMOUNT`: the mount it names removed, if it's in place; one that isn't does
  /// nothing.
  func unmount(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    guard let name = node.arguments.first?["value"]?.stringValue,
      let index = mounted.lastIndex(where: { $0.name == name })
    else { return .next }
    let mount = mounted.remove(at: index)
    if let failed = await removeTypeMount(mount, at: node) { throw failed }
    return quitSignal != nil ? .quit : .next
  }

  /// A `RUN` with mounts of registered types: each placed before it, and removed after it,
  /// newest first, whatever happened; a `RUN --detach`'s once its process has been stopped
  /// or waited for.
  func runMounted(_ node: LaunchNode) async throws(LaunchFailure) -> Flow {
    let mounts = LaunchProcessMounts()
    var flow = Flow.next
    var failed: LaunchFailure?
    running: do throws(LaunchFailure) {
      for handling in Self.typeMounts(of: node) {
        mounts.placed.append(try await placeTypeMount(handling, at: node))
      }
      var fields = node.json.objectValue ?? [:]
      fields["handled-by"] = .array(
        (fields["handled-by"]?.arrayValue ?? []).filter { $0["point"] != "mount-type" })
      let own = LaunchNode(.object(fields))
      guard node.isDetachedRun else {
        flow = try await run(own)
        break running
      }
      if let handling = Self.commandRunner(of: own) {
        flow = try await runHandledSteps(own, by: handling, mounts: mounts)
      } else {
        flow = try await start(own, mounts: mounts)
      }
      // Its process has them now, unless a quit came before it started.
      if mounts.isTaken { return flow }
    } catch {
      failed = error
      // One that started, and failed before it was ready, is over; one that's no longer
      // alive is being ended by what took it, which removes them.
      if mounts.isTaken {
        if let index = alive.firstIndex(where: { $0.mounts === mounts }) {
          await stopProcess(alive.remove(at: index))
        }
        throw error
      }
    }
    let unremoved = await removeMounts(mounts, at: node)
    if let failed = failed ?? unremoved { throw failed }
    return flow
  }

  /// Its place steps run; when one fails, what was placed is removed again.
  private func placeTypeMount(_ handling: JSONValue, at node: LaunchNode)
    async throws(LaunchFailure) -> LaunchTypeMount
  {
    let mount = LaunchTypeMount(
      name: nil, handling: handling, step: stepsStarted + 1, asides: SetAsides())
    let replaces = handling["replaces-target"]?.boolValue == true
    try checkTargetOutsideApp(handling, at: node)
    do throws(LaunchFailure) {
      try await runTypeSteps(
        handling, "place", at: node, asides: replaces ? mount.asides : nil)
    } catch {
      _ = await removeTypeMount(mount, at: node)
      throw error
    }
    return mount
  }

  /// docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a type used in a
  /// launch has its target outside the app: a `target` setting that resolves inside the
  /// app bundle fails the step before its place steps run. A target that isn't an
  /// absolute path (a `store://` path, a Windows path the type reads its own way) is
  /// outside the app, or the type's to read.
  private func checkTargetOutsideApp(_ handling: JSONValue, at node: LaunchNode)
    throws(LaunchFailure)
  {
    var target = handling["target"]?.stringValue
    if target == nil, let expression = handling["target-reached"] {
      target = try value(expression, at: node).stringValue
    }
    guard let target, target.hasPrefix("/") else { return }
    let app = Self.real(settings.app.contents.deletingLastPathComponent()).pathComponents
    guard Self.real(URL(fileURLWithPath: target)).pathComponents.starts(with: app) else {
      return
    }
    throw failure(
      node,
      "its mount's target \(target) is in the app, which a launch never changes: a mount in "
        + "a launch has its target outside the app")
  }

  /// Its remove steps, whatever happens, a quit included; then what was set aside put
  /// back. What failed, if anything.
  func removeTypeMount(_ mount: LaunchTypeMount, at node: LaunchNode) async -> LaunchFailure? {
    // Not the launch's task: a quit removes what's in place all the same.
    let removing = Task { () async -> LaunchFailure? in
      var failed: LaunchFailure?
      do throws(LaunchFailure) {
        try await self.runTypeSteps(mount.handling, "remove", at: node, asides: nil)
      } catch {
        failed = error
      }
      let unplaced = await mount.asides.putBack()
      if let first = unplaced.first { failed = failed ?? self.failure(node, first) }
      return failed
    }
    return await removing.value
  }

  /// A mount type's place or remove steps, in order, part of the step they're for: each
  /// execute step sent to the app's copy of its program as the type's, with what's alive,
  /// its mounts included, as it's sent.
  private func runTypeSteps(
    _ handling: JSONValue, _ which: String, at node: LaunchNode, asides: SetAsides?
  ) async throws(LaunchFailure) {
    let handler = handling["handler"].flatMap { $0 == .null ? nil : $0 }
    let by = handling["by"]?.stringValue ?? ""
    let name = handling["name"]?.stringValue ?? ""
    for json in handling[which]?.arrayValue ?? [] {
      guard let handler, json["execute"] != nil else {
        _ = try await run(LaunchNode(json))
        continue
      }
      let step = LaunchNode(json).named(as: node.keyword)
      let number = nextStep()
      let temp = try handlerTemp(number, at: step)
      defer { try? FileManager.default.removeItem(at: temp) }
      let (_, context) = aliveContext(by: by, mounts: true)
      let work = try executeWork(
        step, handler: handler, number: number, temp: temp, context: context,
        provider: .mountType, providerName: name, asides: asides)
      do {
        try await work.value
      } catch {
        throw failure(step, "\(error)")
      }
      log?.line("\(step.named) ended: its mount type's work is done")
    }
  }

  /// The mounts in place, as `context.alive` lists them, by the step that placed each.
  func mountsAlive() -> [(step: Int, entry: JSONValue)] {
    (mounted + alive.flatMap(\.mounts.placed)).map { mount in
      (
        mount.step,
        [
          "as": mount.name.map(JSONValue.string) ?? .null,
          "target": mount.handling["target"] ?? .null,
        ]
      )
    }
  }

  /// At launch, a path outside the app that its needs reach: in a store's folder its
  /// `stores` need lets it write.
  ///
  /// docs/extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside"
  /// Each is recorded first in the journal of the store it's in, so a launch a crash ends
  /// has it put back by the next.
  static func setAside(
    _ path: String, writable: [URL], app: URL, _ asides: SetAsides,
    journals: [(contents: URL, journal: SetAsideJournal)] = []
  ) async throws {
    let asked = URL(fileURLWithPath: path)
    let real = Access.realPath(asked.deletingLastPathComponent()).appending(
      path: asked.lastPathComponent)
    let parts = real.pathComponents
    let inApp = parts.starts(with: Access.realPath(app).pathComponents)
    let reached = writable.contains { parts.starts(with: Access.realPath($0).pathComponents) }
    guard SetAsides.namesAPlace(path), !inApp, reached else {
      throw ExecuteFailed(
        "asked to set aside \(path), which isn't outside the app in a folder its needs let "
          + "it write")
    }
    // Only what's in such a folder: the folder itself would be moved out of it, beside
    // its store's own files, where no later launch would put it back.
    guard !writable.contains(where: { Access.realPath($0).pathComponents == parts }) else {
      throw ExecuteFailed(
        "asked to set aside \(path), which is a folder its needs let it write, not "
          + "something in one: only what's in it may be set aside")
    }
    let journal = journals.first { parts.starts(with: Access.realPath($0.contents).pathComponents) }
    try await asides.setAside(real, journal: journal?.journal)
  }

  /// The journals of the launch's stores, where what's set aside in each is recorded.
  func setAsideJournals() -> [(contents: URL, journal: SetAsideJournal)] {
    guard let session = sessionFolder?.folder else { return [] }
    return (stores?.locations ?? []).map { named in
      (
        named.location.contents,
        SetAsideJournal(folder: named.location.setAsidesFolder, session: session)
      )
    }
  }

  /// docs/extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside"
  /// - what a launch a crash ended had set aside in one of this launch's stores is put
  /// back before the first step.
  func recoverSetAsides() {
    for named in stores?.locations ?? [] {
      for line in SetAsides.recover(
        named.location.setAsidesFolder, contents: named.location.contents)
      {
        log?.line(line)
      }
    }
  }

  /// The folders a step's granted needs let it write: each `stores` need's with `write`.
  static func writableFolders(_ granted: JSONValue) -> [URL] {
    (granted["stores"]?.arrayValue ?? []).compactMap { item in
      guard item["write"]?.boolValue == true, let folder = item["folder"]?.stringValue else {
        return nil
      }
      return URL(fileURLWithPath: folder)
    }
  }
}
