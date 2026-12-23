import Foundation
import Synchronization
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaRuntime

/// A store a step reaches, as the plan worked it out: its key, retention, sharing and
/// lock (docs/wrapp/instructions/store.md § "STORE").
package struct BuildStore: Sendable, Hashable {
  package var key: String
  package var retention: StoreRetention
  package var sharedBy: StoreSharing
  package var lock: StoreLockKey?

  package init(
    key: String, retention: StoreRetention, sharedBy: StoreSharing, lock: StoreLockKey?
  ) {
    self.key = key
    self.retention = retention
    self.sharedBy = sharedBy
    self.lock = lock
  }
}

/// A mount in place in a tree: what's at its target, the folders made for it, and the
/// lock held while it's there.
package struct MountInPlace: Sendable {
  /// The tree it's placed in, which removing it mustn't leave.
  var tree: AppTree
  /// Its target in the tree, its real path when placed.
  var target: URL
  /// The folders made above its target, deepest first, removed again if they're empty.
  var madeFolders: [URL]
  /// A store's lock it holds while it's in place.
  var lock: StoreLockKey?
  /// What outside the tree it links to: a store's folder, which its steps may write.
  var outside: URL?
  /// A `MOUNT`'s `AS` name, and its stage's place in the plan.
  var name: String?
  var stage: Int
  /// When it was kept, so what's in place is removed newest first.
  var seq = 0
}

/// A `MOUNT` of a registered type, kept: what removes it, its remove steps and all, which
/// runs whatever happens (docs/extensions/extension-points.md § "REGISTER MOUNT-TYPE").
package struct KeptTypeMount: Sendable {
  package var name: String?
  package var stage: Int
  package var remove: @Sendable () async throws -> Void
  var seq = 0

  package init(name: String?, stage: Int, remove: @escaping @Sendable () async throws -> Void) {
    self.name = name
    self.stage = stage
    self.remove = remove
  }
}

/// What a build's steps share of stores and mounts: each store's folder, made once, each
/// lock, taken once and held while a step or mount needs it, and the mounts a `MOUNT`
/// placed (docs/wrapp/stores.md § "How a lock is held",
/// docs/wrapp/processes-and-mounts.md § "What ends them").
package actor BuildMounts {
  package let roots: Roots
  /// The app being built: a store's app, and the lock's holder.
  package let appID: String
  /// The build's session, whose folder its session stores are in.
  package let session: String
  /// How long a step waits for a lock another holds; nil: for ever.
  package let lockWait: Duration?
  /// The names of the build's stores that use each lock, for its events.
  package let lockStores: [StoreLockKey: [String]]
  private let onWaiting: @Sendable (StoreLockKey, [String], LockHolder?) -> Void
  private let onTaken: @Sendable (StoreLockKey, [String]) -> Void
  /// The wait for a lock ended without it: `timed-out` or `cancelled`.
  private let onGivenUp: @Sendable (StoreLockKey, [String], String) -> Void
  /// The app's name, which a lock's holder records when it's known.
  package let appName: String?
  /// Hands on a warning: a mount whose target now leads out of the tree, left in place.
  private let onWarning: @Sendable (String) -> Void
  private var opened: [BuildStore: StoreLocation] = [:]
  private var locks: [StoreLockKey: (lock: StoreLock, count: Int)] = [:]
  /// The mounts `MOUNT`s placed, oldest first.
  private var kept: [MountInPlace] = []
  private var keptTypes: [KeptTypeMount] = []
  /// A step's mounts, by the id its instruction is given.
  private var placed: [Int: MountInPlace] = [:]
  private var nextID = 0

  package init(
    roots: Roots, appID: String, session: String, lockWait: Duration?,
    lockStores: [StoreLockKey: [String]],
    onWaiting: @escaping @Sendable (StoreLockKey, [String], LockHolder?) -> Void,
    onTaken: @escaping @Sendable (StoreLockKey, [String]) -> Void,
    onGivenUp: @escaping @Sendable (StoreLockKey, [String], String) -> Void = { _, _, _ in },
    appName: String? = nil,
    onWarning: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.onGivenUp = onGivenUp
    self.appName = appName
    self.onWarning = onWarning
    self.roots = roots
    self.appID = appID
    self.session = session
    self.lockWait = lockWait
    self.lockStores = lockStores
    self.onWaiting = onWaiting
    self.onTaken = onTaken
  }

  /// Opens a store for a step: its folder and link made, its lock taken if it has one,
  /// then `contents/` and `store.json` made or checked
  /// (docs/internals/building.md § "A store's lock file" - to make or open a store). Returns
  /// the lock taken, for the caller to release.
  package func open(_ store: BuildStore) async throws -> (StoreLocation, StoreLockKey?) {
    let location: StoreLocation
    if let known = opened[store] {
      location = known
    } else {
      location = try StoreLocation(
        app: appID, key: store.key, retention: store.retention, sharedBy: store.sharedBy,
        lock: store.lock, roots: roots, session: .build(session))
    }
    try location.prepare()
    var held: StoreLockKey?
    if location.lockFile != nil, let key = location.declaration.lock {
      try await take(key, for: location)
      held = key
    }
    do {
      try location.complete()
    } catch {
      if let held { release(held) }
      throw error
    }
    opened[store] = location
    return (location, held)
  }

  /// Takes a lock, or counts one more use of it when the build holds it already: within
  /// a build every step that needs it shares the one open file.
  private func take(_ key: StoreLockKey, for location: StoreLocation) async throws {
    if let held = locks[key] {
      locks[key] = (held.lock, held.count + 1)
      return
    }
    let names = lockStores[key] ?? []
    let onWaiting = self.onWaiting
    let waited = Mutex(false)
    let lock: StoreLock
    do {
      lock = try await StoreLock.take(
        for: location, holder: .build(appID, name: appName), wait: lockWait
      ) { holder in
        waited.withLock { $0 = true }
        onWaiting(key, names, holder)
      }
    } catch {
      // docs/formats/events.md § "Every start has its finish" - a wait for a lock ends taken or
      // given up.
      if waited.withLock({ $0 }) {
        onGivenUp(key, names, error is CancellationError ? "cancelled" : "timed-out")
      }
      throw error
    }
    if let held = locks[key] {
      // Taken meanwhile by another use of this build's: the one file is shared.
      lock.release()
      locks[key] = (held.lock, held.count + 1)
    } else {
      locks[key] = (lock, 1)
    }
    if waited.withLock({ $0 }) { onTaken(key, names) }
  }

  /// Lets go of one use of a lock; the last lets the lock go.
  package func release(_ key: StoreLockKey) {
    guard let held = locks[key] else { return }
    if held.count > 1 {
      locks[key] = (held.lock, held.count - 1)
    } else {
      held.lock.release()
      locks[key] = nil
    }
  }

  /// A step's mount, placed, by the id its instruction holds it by.
  package func add(_ mount: MountInPlace) -> Int {
    nextID += 1
    var mount = mount
    mount.seq = AliveOrder.next()
    placed[nextID] = mount
    return nextID
  }

  package func take(placed id: Int) -> MountInPlace? {
    placed.removeValue(forKey: id)
  }

  /// A `MOUNT`'s mount, kept until its `UNMOUNT` or its stage's end.
  package func keep(_ mount: MountInPlace) {
    var mount = mount
    if mount.seq == 0 { mount.seq = AliveOrder.next() }
    kept.append(mount)
  }

  /// A `MOUNT` of a registered type, kept until its `UNMOUNT` or its stage's end.
  package func keep(_ mount: KeptTypeMount) {
    var mount = mount
    mount.seq = AliveOrder.next()
    keptTypes.append(mount)
  }

  /// The newest kept mount of a registered type with a name, taken off the list.
  package func take(keptType name: String) -> KeptTypeMount? {
    guard let index = keptTypes.lastIndex(where: { $0.name == name }) else { return nil }
    return keptTypes.remove(at: index)
  }

  /// Removes a kept mount of a registered type, its failure a warning.
  private func remove(_ mount: KeptTypeMount) async {
    do {
      try await mount.remove()
    } catch {
      onWarning("a mount of a registered type failed as it was removed: \(error)")
    }
  }

  /// The newest kept mount with a name, taken off the list.
  package func take(kept name: String) -> MountInPlace? {
    guard let index = kept.lastIndex(where: { $0.name == name }) else { return nil }
    return kept.remove(at: index)
  }

  /// What the mounts in place link to outside the tree, which a step may write.
  package var outside: [URL] {
    (kept + Array(placed.values)).compactMap(\.outside)
  }

  /// One more use of the lock of each store a mount in place links to, for a process
  /// started now, whose sandbox lets it write there until it ends, however soon the
  /// mount goes: each is released when the process ends
  /// (docs/wrapp/processes-and-mounts.md § "What ends them").
  package func holdLinkedLocks() -> [StoreLockKey] {
    let linked = (kept + Array(placed.values)).filter { $0.outside != nil }.compactMap(\.lock)
    for key in linked {
      if let held = locks[key] { locks[key] = (held.lock, held.count + 1) }
    }
    return linked.filter { locks[$0] != nil }
  }

  /// Removes a mount: what's at its target, the folders made for it that are empty, and
  /// its lock (docs/wrapp/processes-and-mounts.md § "What ends them").
  ///
  /// Each path is checked again first, as a step may have changed the tree since: a
  /// folder above the target replaced by a link leading out of the app
  /// (`rm -rf dir && ln -s ~/Documents dir`) would otherwise have the removal follow it
  /// (docs/isolation.md § "The Mac's own system files" - a build never writes outside
  /// the app). One that no longer leads where it was placed is left, with a warning.
  package func remove(_ mount: MountInPlace) {
    if Self.stillAt(mount.target, in: mount.tree) {
      try? AppTree.removeTree(mount.target)
    } else {
      onWarning(
        "the mount at \(mount.target.path(percentEncoded: false)) wasn't removed: a link "
          + "now on its path leads elsewhere, so removing it could reach outside the app")
    }
    for folder in mount.madeFolders where Self.stillAt(folder, in: mount.tree) {
      _ = rmdir(folder.path(percentEncoded: false))
    }
    if let lock = mount.lock { release(lock) }
  }

  /// Whether a path in the tree still really is where it was when placed: its folder's
  /// real path the same, and in the app.
  private static func stillAt(_ path: URL, in tree: AppTree) -> Bool {
    guard let now = try? tree.placeable(path) else { return false }
    return HostPath.normalized(now) == HostPath.normalized(path)
  }

  /// Where the newest mount in place came alive in the build's order: a `MOUNT`'s of a
  /// stage's; with `stage` nil, any, a step's own included.
  package func newest(stage: Int?) -> Int? {
    let ofStage = { (of: Int) in stage == nil || of == stage }
    var orders = kept.filter { ofStage($0.stage) }.map(\.seq)
    orders += keptTypes.filter { ofStage($0.stage) }.map(\.seq)
    if stage == nil { orders += placed.values.map(\.seq) }
    return orders.max()
  }

  /// Removes the newest mount in place, as ``newest(stage:)`` finds it: a registered
  /// type's by its remove steps, which remove the mounts they needed with them.
  package func removeNewest(stage: Int?) async {
    guard let order = newest(stage: stage) else { return }
    if let index = keptTypes.firstIndex(where: { $0.seq == order }) {
      await remove(keptTypes.remove(at: index))
    } else if let index = kept.firstIndex(where: { $0.seq == order }) {
      remove(kept.remove(at: index))
    } else if let id = placed.first(where: { $0.value.seq == order })?.key,
      let mount = placed.removeValue(forKey: id)
    {
      remove(mount)
    }
  }

  /// Lets go of every lock the build holds: once a failed or cancelled build has removed
  /// everything in place.
  package func releaseLocks() {
    for (_, held) in locks { held.lock.release() }
    locks = [:]
  }
}

/// docs/wrapp/processes-and-mounts.md § "What ends them" - what's alive at a stage's
/// end, or everything alive when a step fails or the build is cancelled, is ended newest
/// first, processes and mounts interleaved by when each came alive: a mount placed after a
/// process started is removed before that process is stopped, so its remove steps see it
/// alive, and a process started beside a mount is stopped before the mount goes.
/// With `stage` nil, everything, and then every lock is let go.
package func endAlive(stage: Int?, processes: ProcessTable, mounts: BuildMounts) async {
  while true {
    let process = await processes.newest(stage: stage)
    let mount = await mounts.newest(stage: stage)
    if let process, process > (mount ?? .min) {
      await processes.stopNewest(stage: stage)
    } else if mount != nil {
      await mounts.removeNewest(stage: stage)
    } else {
      break
    }
  }
  if stage == nil { await mounts.releaseLocks() }
}
