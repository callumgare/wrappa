import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaPlanner
import WrappaRuntime

/// A mount of a registered type in place: its handling, the mounts its steps need, and
/// what its place steps had set aside.
struct PlacedTypeMount: Sendable {
  var handling: PlannedHandling
  var needed: [PlacedMount]
  var asides: SetAsides
}

// A mount of a registered type, built: its target checked, the mounts its steps need
// placed, its place steps run, then, once its step is done or at its `UNMOUNT`, its remove
// steps, whatever happened, and what was set aside put back.
// - docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE"
// - docs/extensions/protocol/actions.md § "Mount types"
// - docs/extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside"
extension Builder {
  /// The step without its mounts of registered types: what its own instruction runs.
  static func withoutTypeMounts(_ planned: PlannedStatement) -> PlannedStatement {
    var own = planned
    own.handledBy = planned.handledBy.filter { $0.point != .mountType }
    own.options = planned.options.filter { option in
      guard option.name == "mount", let type = option.value?["type"]?.stringValue else {
        return true
      }
      return ["store", "bind", "fetch"].contains(type)
    }
    return own
  }

  /// A `RUN`'s body with its mounts of registered types in place around it, removed after
  /// it whatever happens.
  func withTypeMounts(
    _ types: [PlannedHandling], at place: HandlingPlace,
    _ body: @escaping () async throws -> Void
  ) async throws {
    var placed: [PlacedTypeMount] = []
    do {
      for handling in types { placed.append(try await placeTypeMount(handling, at: place)) }
      try await body()
    } catch {
      for mount in placed.reversed() { try? await removeTypeMount(mount, at: place) }
      throw error
    }
    var failure: (any Error)?
    for mount in placed.reversed() {
      do {
        try await removeTypeMount(mount, at: place)
      } catch {
        failure = failure ?? error
      }
    }
    if let failure { throw failure }
  }

  /// A `MOUNT` of a registered type: placed, and kept until its `UNMOUNT` or its stage's
  /// end, removed there by its remove steps.
  func keepTypeMount(_ handling: PlannedHandling, at place: HandlingPlace) async throws {
    let placed = try await placeTypeMount(handling, at: place)
    await place.execute.mounts.keep(
      KeptTypeMount(name: handling.mountName, stage: place.execute.stage) {
        try await self.removeKept(placed, at: place)
      })
  }

  /// A `RUN --detach`'s mounts of registered types, in place before its process starts and
  /// removed once it has ended
  /// (docs/wrapp/instructions/run.md § "`RUN --detach`").
  func keepTypeMounts(
    _ types: [PlannedHandling], at place: HandlingPlace,
    forProcessOf body: @escaping () async throws -> Void
  ) async throws {
    let mounts = place.context.processMounts
    do {
      for handling in types {
        let placed = try await placeTypeMount(handling, at: place)
        mounts.keep { try await self.removeKept(placed, at: place) }
      }
      try await body()
    } catch {
      if let unremoved = await mounts.notStarted() {
        warning(at: place.execute.step.at, run: place.execute.step.run)(
          "a mount failed as it was removed: \(unremoved)")
      }
      throw error
    }
  }

  /// Removes a mount of a registered type kept past its step.
  private func removeKept(_ placed: PlacedTypeMount, at place: HandlingPlace) async throws {
    // Its step's temporary folder is gone by now: its remove steps have one again.
    try? FileManager.default.createDirectory(
      at: place.temporary, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: place.temporary) }
    // docs/formats/events.md § "Every run is in the plan" - what its remove steps write is
    // on its UNMOUNT's run, or, removed as its stage ends, its MOUNT's.
    var removing = place
    if let remover = RunningNow.run {
      removing.execute.step.run = remover
      removing.execute.step.statement = self.plan.run(remover)?.statement
    }
    do {
      try await self.removeTypeMount(placed, at: removing)
    } catch {
      await place.context.finish()
      throw error
    }
    await place.context.finish()
  }

  /// Its target checked, the mounts its steps need placed, and its place steps run; when
  /// one fails, what was placed is removed again.
  private func placeTypeMount(_ handling: PlannedHandling, at place: HandlingPlace)
    async throws -> PlacedTypeMount
  {
    let contents = place.execute.contents
    // docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE" - a target that already
    // exists fails the step, naming it, unless the type replaces its target.
    if let target = handling.mountTarget, !handling.replacesTarget {
      let path = try AppPath.resolve(target, in: contents)
      var info = stat()
      if lstat(path.path(percentEncoded: false), &info) == 0 {
        throw ExecuteFailed(
          "the mount's target \(target) is already in the tree: a mount is placed where "
            + "nothing is, unless its type (\(handling.typeName ?? handling.by)) replaces its "
            + "target")
      }
    }
    // docs/extensions/protocol/actions.md § "Mount types" - a mounts need of wrappa's
    // own types is placed before the first place step and removed after the last remove
    // step.
    var specs: [MountSpec] = []
    for step in handling.place + handling.remove {
      for item in step.execute?.needs["mounts"]?.arrayValue ?? [] {
        do {
          specs.append(try MountSpec.parse(item))
        } catch {
          throw ExecuteFailed("its mounts need: \(error.message)")
        }
      }
    }
    let needed = try await place.context.placeMounts(specs)
    let mount = PlacedTypeMount(handling: handling, needed: needed, asides: SetAsides())
    do {
      let asides = mount.asides
      var setAside: ExecuteResponder.SetAside?
      if handling.replacesTarget {
        setAside = { @Sendable path in
          try await Self.setAside(path, of: handling, asides, in: contents)
        }
      }
      try await runTypeSteps(handling.place, at: place, setAside: setAside)
    } catch {
      try? await removeTypeMount(mount, at: place)
      throw error
    }
    return mount
  }

  /// Its remove steps, whatever happens, a cancelled build's included; then what was set
  /// aside put back and the mounts its steps needed removed.
  func removeTypeMount(_ mount: PlacedTypeMount, at place: HandlingPlace) async throws {
    // Not the build's task: a cancelled build removes what's in place all the same.
    let removing = Task {
      var failure: (any Error)?
      do {
        try await self.runTypeSteps(mount.handling.remove, at: place, setAside: nil)
      } catch {
        failure = error
      }
      let unplaced = await mount.asides.putBack()
      await place.context.removeMounts(mount.needed)
      if let failure { throw failure }
      if let first = unplaced.first { throw ExecuteFailed(first) }
    }
    try await removing.value
  }

  /// A mount type's place or remove steps, in order, part of the step they're for.
  private func runTypeSteps(
    _ steps: [PlannedStatement], at place: HandlingPlace, setAside: ExecuteResponder.SetAside?
  ) async throws {
    for node in steps.flatMap(\.runnable) {
      let node = node.replacingStepTemp(with: place.stepTemp)
      guard let execute = node.execute else {
        try await run(
          node, step: place.execute.step, contents: place.execute.contents,
          work: place.execute.work, stages: place.execute.stages,
          session: place.execute.session, mounts: place.execute.mounts,
          stage: place.execute.stage, prefetched: place.execute.prefetched,
          bus: place.execute.bus, lines: place.lines, sharing: place.temporary)
        continue
      }
      try await runExecute(
        node, execute, context: place.context, at: place.execute, lines: place.lines,
        typeMount: TypeMountWork(setAside: setAside))
    }
  }

  /// At build, a path in the tree that its writes name.
  ///
  /// docs/extensions/protocol/needs.md § "`set-aside`: moving a target's contents aside"
  static func setAside(
    _ path: String, of handling: PlannedHandling, _ asides: SetAsides, in contents: URL
  ) async throws {
    guard SetAsides.namesAPlace(path) else {
      throw ExecuteFailed(
        "\(handling.typeName ?? handling.by) asked to set aside \(path), which doesn't name a "
          + "file or folder: its last part is ., .. or empty")
    }
    let asked = URL(fileURLWithPath: path)
    let real = Access.realPath(asked.deletingLastPathComponent()).appending(
      path: asked.lastPathComponent)
    let tree = Access.realPath(contents.deletingLastPathComponent()).pathComponents
    let named = handling.writes.contains { write in
      guard let written = try? AppPath.resolve(write, in: contents) else { return false }
      let parts = Access.realPath(written.deletingLastPathComponent()).appending(
        path: written.lastPathComponent
      ).pathComponents
      return real.pathComponents.starts(with: parts)
    }
    guard real.pathComponents.starts(with: tree), named else {
      throw ExecuteFailed(
        "\(handling.typeName ?? handling.by) asked to set aside \(path), which isn't a path "
          + "its writes name: " + handling.writes.joined(separator: ", "))
    }
    try await asides.setAside(real)
  }
}
