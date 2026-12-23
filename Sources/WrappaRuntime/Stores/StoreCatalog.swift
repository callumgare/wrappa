import Foundation

/// The kept and cache stores on the Mac, as `wrappa store list` and `remove` find them:
/// through the index of apps with stores, then those apps' `stores/`, and wrappa's own
/// stores shared by key; never other folders, never session stores
/// (docs/internals/building.md § "A store's folder", docs/cli/store.md § "wrappa store").
package enum StoreCatalog {
  /// One store found.
  package struct Entry: Sendable, Hashable {
    /// Its key, as its folder is named.
    package var key: String
    package var retention: StoreRetention
    package var sharedBy: StoreSharing
    /// The app whose store it is; nil for one shared by key.
    package var app: String?
    /// Bytes, of its whole folder: `contents/` and `store.json`.
    package var size: Int64
    /// Its folder.
    package var folder: URL
    /// Its lock's state; nil for a store without one.
    package var lock: LockState?
  }

  /// Whose store to remove.
  package enum Whose: Sendable, Hashable {
    /// One app's store shared by its app.
    case app(String)
    /// That key's store of every app in the index.
    case allApps
    /// The store shared by key.
    case shared
  }

  /// The apps in the index, sorted; `wrappa` and hidden files left out.
  package static func indexedApps(roots: Roots) -> [String] {
    let index = roots.applicationSupport.appending(path: "wrappa/apps", directoryHint: .isDirectory)
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: index.path(percentEncoded: false)))
      ?? []
    return names.filter { StoreAppID.problem($0) == nil }.sorted()
  }

  /// The folders stores of one owner are in, each with its retention.
  static func owners(_ app: String?, roots: Roots) -> [(StoreRetention, URL)] {
    let owner = app ?? "wrappa"
    return [
      (.keep, roots.applicationSupport.appending(path: owner).appending(path: "stores")),
      (.cache, roots.caches.appending(path: owner).appending(path: "stores")),
    ]
  }

  /// Every kept and cache store: the indexed apps', then wrappa's shared by key; sorted by
  /// key, then app, then retention.
  package static func list(roots: Roots) throws -> [Entry] {
    var entries: [Entry] = []
    for app in indexedApps(roots: roots).map(Optional.some) + [nil] {
      for (retention, stores) in owners(app, roots: roots) {
        let names =
          (try? FileManager.default.contentsOfDirectory(atPath: stores.path(percentEncoded: false)))
          ?? []
        for name in names where !name.hasPrefix(".") {
          let folder = stores.appending(path: name)
          var isFolder: ObjCBool = false
          guard
            FileManager.default.fileExists(
              atPath: folder.path(percentEncoded: false), isDirectory: &isFolder),
            isFolder.boolValue
          else { continue }
          entries.append(
            Entry(
              key: name, retention: retention, sharedBy: app == nil ? .key : .appBundleID,
              app: app, size: size(of: folder), folder: folder,
              lock: hasLock(folder) ? StoreLock.state(link: folder.appending(path: "lock")) : nil
            ))
        }
      }
    }
    return entries.sorted {
      ($0.key, $0.app ?? "", $0.retention == .keep ? 0 : 1)
        < ($1.key, $1.app ?? "", $1.retention == .keep ? 0 : 1)
    }
  }

  /// Whether a store has a lock: its `store.json` records one, or it has a link.
  static func hasLock(_ folder: URL) -> Bool {
    var info = stat()
    if lstat(folder.appending(path: "lock").path(percentEncoded: false), &info) == 0 {
      return true
    }
    let recorded = (try? Data(contentsOf: folder.appending(path: "store.json")))
      .flatMap { try? StoreDeclaration(jsonText: $0) }
    return recorded?.lock != nil
  }

  /// The bytes of a folder's files, links not followed.
  static func size(of folder: URL) -> Int64 {
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
    guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys)
    else { return 0 }
    var total: Int64 = 0
    for case let file as URL in walk {
      guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
      else { continue }
      total += Int64(values.fileSize ?? 0)
    }
    return total
  }

  /// Removes a key's store, or stores: `whose` says whose; `retention` is needed only when
  /// a kept and a cache store of one owner have the key, and given otherwise is wrong
  /// (`wrongRequest`). A store whose lock is held is left alone (`locked`, naming the
  /// holder); with `allApps`, the others are removed first. No such store is `notFound`.
  package static func remove(
    key given: String, whose: Whose, retention: StoreRetention?, roots: Roots
  ) throws {
    if let problem = StoreKey.problem(given) {
      throw StoreError(.wrongRequest, problem, key: given)
    }
    if retention == .session {
      throw StoreError(
        .wrongRequest, "a session store isn't removed: it's gone when its build ends", key: given)
    }
    let key = StoreKey.onDisk(given)
    let apps: [String?]
    switch whose {
    case .app(let id):
      if let problem = StoreAppID.problem(id) {
        throw StoreError(.wrongRequest, problem, key: key)
      }
      apps = [id]
    case .allApps: apps = indexedApps(roots: roots)
    case .shared: apps = [nil]
    }
    // Each owner's stores of the key, by retention.
    var found: [(app: String?, stores: [(StoreRetention, URL)])] = []
    for app in apps {
      let stores = owners(app, roots: roots).map { ($0.0, $0.1.appending(path: key)) }
        .filter { FileManager.default.fileExists(atPath: $0.1.path(percentEncoded: false)) }
      if !stores.isEmpty { found.append((app, stores)) }
    }
    guard !found.isEmpty else {
      throw StoreError(.notFound, "there's no store \(key) \(describe(whose))", key: key)
    }
    let ambiguous = found.contains { $0.stores.count > 1 }
    if ambiguous, retention == nil {
      throw StoreError(
        .wrongRequest,
        "a kept and a cache store both have the key \(key): say which with --retention keep or cache",
        key: key)
    }
    if !ambiguous, retention != nil {
      throw StoreError(
        .wrongRequest,
        "--retention is only for a key a kept and a cache store both have, and \(key) isn't",
        key: key)
    }
    var refused: [StoreError] = []
    for (app, stores) in found {
      for (storeRetention, folder) in stores where retention == nil || storeRetention == retention {
        do {
          try removeFolder(folder, key: key, app: app, roots: roots)
        } catch let error as StoreError where error.kind == .locked {
          refused.append(error)
        }
      }
    }
    if let first = refused.first {
      var error = first
      error.message = refused.map(\.message).joined(separator: "\n")
      throw error
    }
  }

  static func describe(_ whose: Whose) -> String {
    switch whose {
    case .app(let id): "of the app \(id)"
    case .allApps: "of any app in the index"
    case .shared: "shared by key"
    }
  }

  /// Removes one store's folder: takes its lock without waiting (held, it's left alone),
  /// empties its holder, renames the folder to a hidden sibling, releases the lock, then
  /// deletes what was renamed. A store without a lock is removed regardless
  /// (docs/internals/building.md § "A store's lock file").
  ///
  /// `declaredLock` is the lock's file as a declaration gives it (`.some(nil)`: it has
  /// none); without a declaration, it's worked out from `store.json`, or failing that from
  /// the link itself, and the link is checked to lead there either way.
  package static func removeFolder(
    _ folder: URL, key: String, app: String?, roots: Roots, declaredLock: URL?? = nil
  ) throws {
    let link = folder.appending(path: "lock").path(percentEncoded: false)
    var info = stat()
    let hasLink = lstat(link, &info) == 0
    let expected = declaredLock ?? recordedLockFile(folder, app: app, roots: roots)
    var descriptor: Int32 = -1
    if hasLink {
      guard let expected = expected ?? linkedLockFile(link, app: app, roots: roots) else {
        throw StoreError(
          .lockElsewhere,
          "the store \(key)'s lock link, \(link), doesn't lead to a lock's file, so the store is left alone",
          key: key)
      }
      descriptor = open(link, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
      if descriptor >= 0 {
        try check(descriptor, link: link, expected: expected, folder: folder, key: key)
      } else if !StoreLocation.vanished(errno) {
        throw StoreError.posix("couldn't open the lock", link, key: key)
      }
    } else if let expected {
      descriptor = open(expected.path(percentEncoded: false), O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
      if descriptor >= 0 {
        try check(descriptor, link: link, expected: expected, folder: folder, key: key)
      }
    }
    // A lock whose file can't be opened (its folder gone) is held by nobody.
    let aside = folder.deletingLastPathComponent()
      .appending(path: ".removing-\(key)-\(UUID().uuidString.prefix(8).lowercased())")
    let renamed = rename(folder.path(percentEncoded: false), aside.path(percentEncoded: false))
    let code = errno
    if descriptor >= 0 { close(descriptor) }
    guard renamed == 0 else {
      if StoreLocation.vanished(code) { return }
      throw StoreError.posix("couldn't remove", folder.path(percentEncoded: false), code: code)
    }
    try deleteAside(aside, key: key)
  }

  /// Takes the lock on an open file, checked to be the lock's, and empties its holder;
  /// held by another, the store is left alone (`locked`, naming the holder).
  private static func check(
    _ descriptor: Int32, link: String, expected: URL, folder: URL, key: String
  ) throws {
    switch try StoreLock.attempt(descriptor, link: link, expected: expected, key: key) {
    case .free:
      StoreLock.clearHolder(descriptor)
    case .held(let holder):
      throw StoreError(
        .locked,
        "the store \(key) at \(folder.path(percentEncoded: false)) is in use, so it's left alone: its lock is held by \(holder?.summary ?? "another")",
        key: key, holder: holder)
    }
  }

  /// The lock's file `store.json` records, if it records one.
  private static func recordedLockFile(_ folder: URL, app: String?, roots: Roots) -> URL? {
    let recorded = (try? Data(contentsOf: folder.appending(path: "store.json")))
      .flatMap { try? StoreDeclaration(jsonText: $0) }
    return recorded?.lock.flatMap {
      StoreLocation.lockFile(for: $0, app: recorded?.app ?? app, roots: roots)
    }
  }

  /// The lock's file a link names, for a store with no `store.json`: its last part is the
  /// lock's key, in wrappa's `locks/` for one shared by key, or the app's own. Nil when
  /// it names no lock's file.
  private static func linkedLockFile(_ link: String, app: String?, roots: Roots) -> URL? {
    guard let text = try? FileManager.default.destinationOfSymbolicLink(atPath: link) else {
      return nil
    }
    let parts = text.split(separator: "/").map(String.init)
    guard parts.count >= 3, let name = parts.last, StoreKey.problem(name) == nil,
      parts[parts.count - 2] == "locks"
    else { return nil }
    let sharedBy: StoreSharing = parts[parts.count - 3] == "wrappa" ? .key : .appBundleID
    return StoreLocation.lockFile(
      for: StoreLockKey(key: name, sharedBy: sharedBy), app: app, roots: roots)
  }

  /// Deletes a store's folder once renamed aside. A maker that looked its folder up just
  /// before the rename can still be writing in it, so a folder not yet empty is tried
  /// again, for up to a second.
  private static func deleteAside(_ aside: URL, key: String) throws {
    var lastError: Error?
    for _ in 0..<100 {
      do {
        try FileManager.default.removeItem(at: aside)
        return
      } catch {
        lastError = error
        var info = stat()
        if lstat(aside.path(percentEncoded: false), &info) != 0 { return }
        usleep(10_000)
      }
    }
    throw StoreError(
      .failed,
      "couldn't delete \(aside.path(percentEncoded: false)), the store \(key) renamed aside: \(lastError.map { "\($0)" } ?? "")",
      key: key)
  }
}

extension StoreLocation {
  /// Removes the store: its lock taken without waiting (held, it's left alone, failing
  /// with `locked`), its folder renamed aside, the lock released, then what was renamed
  /// deleted. Its link goes with it; the lock's file stays. A store that isn't there is
  /// left as it is.
  public func remove() throws {
    try StoreCatalog.removeFolder(
      folder, key: key, app: appID, roots: roots, declaredLock: .some(lockFile))
  }
}
