import Foundation
import WrappaRuntime

/// The stores a launch reads, `stores[].launch` in its `launch.json`, made or checked and
/// locked before its first step, whatever its form, and their locks held until it ends
/// (docs/wrappfile/stores.md § "At launch", docs/app-runtime.md § "Stores and locks").
/// A store only the build uses is neither made, checked nor locked.
package final class LaunchStores: Sendable {
  /// The launch's stores, in `launch.json`'s order.
  package let locations: [Named]
  /// The locks held, one for each lock however many stores share it.
  private let locks: [StoreLock]

  /// A store the launch reads, by the names `launch.json` records it under.
  package struct Named: Sendable {
    package var names: [String]
    package var location: StoreLocation
  }

  private init(locations: [Named], locks: [StoreLock]) {
    self.locations = locations
    self.locks = locks
  }

  /// Opens the launch's stores: each one's `store.json` is checked and its folders and
  /// link made (`prepare()`), every one before any lock is taken, so a store declared
  /// otherwise fails the launch before anything starts; then their locks are taken, in
  /// key order, each waited for without end, the log naming whoever holds it; then each
  /// is made or checked holding them (`complete()`). Nil when `quitting` says the person
  /// quit while a lock was waited for.
  package static func open(
    _ stores: [LaunchDocument.Store], app: String, roots: Roots, session: String,
    log: LaunchLog?, quitting: @Sendable () async -> Bool
  ) async throws(LaunchFailure) -> LaunchStores? {
    var named: [Named] = []
    for store in stores where store.launch {
      named.append(
        Named(
          names: store.names,
          location: try location(of: store, app: app, roots: roots, session: session)))
    }
    for store in named {
      do {
        try store.location.prepare()
      } catch {
        throw LaunchFailure("can't open the store \(store.location.key): \(error)")
      }
    }
    var locks: [StoreLock] = []
    for location in lockOrder(named.map(\.location)) {
      guard
        let lock = try await take(
          location, holder: .app(app), log: log, quitting: quitting)
      else { return nil }
      locks.append(lock)
    }
    for store in named {
      do {
        try store.location.complete()
      } catch {
        throw LaunchFailure("can't open the store \(store.location.key): \(error)")
      }
    }
    if !named.isEmpty {
      log?.line(
        "opened the launch's stores: \(named.map(\.location.key).joined(separator: ", "))")
    }
    return LaunchStores(locations: named, locks: locks)
  }

  /// Releases every lock the launch holds. Releasing them again does nothing.
  package func release() {
    for lock in locks { lock.release() }
  }

  /// The folder (`contents/`) of the store a launch's read names: `store.saves` finds the
  /// store recorded under `saves`, `platform::store.sign-in` the one under
  /// `platform::sign-in` (docs/building/planning.md § "Its schema" - `stores`).
  package func contents(read: String) -> URL? {
    guard let name = Self.storeName(read: read) else { return nil }
    return locations.first { $0.names.contains(name) }?.location.contents
  }

  /// A read's store name: `store.<name>` is `<name>`, `<modules>::store.<name>` is
  /// `<modules>::<name>`; nil for a read that isn't of a store.
  package static func storeName(read: String) -> String? {
    if read.hasPrefix("store.") { return String(read.dropFirst("store.".count)) }
    guard let range = read.range(of: "::store.") else { return nil }
    return read[..<range.lowerBound] + "::" + read[range.upperBound...]
  }

  /// A store's location, from its declaration as `launch.json` records it; a session
  /// store is the launch's own, in its session folder.
  static func location(
    of store: LaunchDocument.Store, app: String, roots: Roots, session: String
  ) throws(LaunchFailure) -> StoreLocation {
    guard let retention = StoreRetention(rawValue: store.retention),
      let sharedBy = StoreSharing(rawValue: store.sharedBy)
    else {
      throw LaunchFailure(
        "can't read the app's launch: the store \(store.key) is recorded with retention "
          + "\(store.retention) and sharing \(store.sharedBy), which this launcher doesn't know")
    }
    var lock: StoreLockKey?
    if let recorded = store.lock {
      guard let sharing = StoreSharing(rawValue: recorded.sharedBy) else {
        throw LaunchFailure(
          "can't read the app's launch: the store \(store.key)'s lock is shared by "
            + "\(recorded.sharedBy), which this launcher doesn't know")
      }
      lock = StoreLockKey(key: recorded.key, sharedBy: sharing)
    }
    do {
      return try StoreLocation(
        app: app, key: store.key, retention: retention, sharedBy: sharedBy, lock: lock,
        roots: roots, session: .launch(session))
    } catch {
      throw LaunchFailure("can't open the store \(store.key): \(error)")
    }
  }

  /// The stores whose locks are taken, one for each lock, in the order they're taken:
  /// by the lock's key, then its sharing, `app-bundle-id` first
  /// (docs/wrappfile/stores.md § "How a lock is held" - a launch's before its first step).
  static func lockOrder(_ locations: [StoreLocation]) -> [StoreLocation] {
    var seen: Set<StoreLockKey> = []
    var taken: [(lock: StoreLockKey, location: StoreLocation)] = []
    for location in locations {
      guard location.lockFile != nil, let lock = location.declaration.lock,
        seen.insert(lock).inserted
      else { continue }
      taken.append((lock, location))
    }
    return taken.sorted {
      ($0.lock.key, $0.lock.sharedBy == .appBundleID ? 0 : 1)
        < ($1.lock.key, $1.lock.sharedBy == .appBundleID ? 0 : 1)
    }.map(\.location)
  }

  /// Takes one lock, trying again each second while another holds it, without end: the
  /// log names the holder at the first refusal, and again whenever another holds it.
  /// Nil when the person quit meanwhile.
  static func take(
    _ location: StoreLocation, holder: LockHolder, log: LaunchLog?,
    quitting: @Sendable () async -> Bool
  ) async throws(LaunchFailure) -> StoreLock? {
    var waited = false
    var named: LockHolder?
    while true {
      let result: StoreLock.TakeResult
      do {
        result = try StoreLock.tryTake(for: location, holder: holder)
      } catch {
        throw LaunchFailure("can't take the lock of the store \(location.key): \(error)")
      }
      switch result {
      case .taken(let lock):
        if waited { log?.line("took the lock of the store \(location.key)") }
        return lock
      case .refused(let current):
        if !waited || current?.pid != named?.pid || current?.app != named?.app {
          waited = true
          named = current
          let lock = location.declaration.lock.map(\.key) ?? location.key
          log?.line(
            "waiting for the lock \(lock) of the store \(location.key): held by "
              + (current.map(\.summary) ?? "another, which records no holder"))
        }
      }
      for _ in 0..<10 {
        if await quitting() { return nil }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }
}
