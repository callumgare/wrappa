import Foundation

/// Where a store is on the Mac, worked out from its declaration as the builder and the app
/// both do: its folder, `contents/`, its lock link and its lock's file
/// (docs/wrapp/stores.md § "Where each lives",
/// docs/internals/building.md § "A store's lock file").
public struct StoreLocation: Sendable, Hashable {
  /// What's recorded in its `store.json`.
  public let declaration: StoreDeclaration
  /// The app the store is worked out for: its folders, and a lock shared by its app.
  public let appID: String
  /// The store's own folder, `<key>/`.
  public let folder: URL
  /// The lock's file, or nil for a store without `--exclusive`, and for a session store
  /// whose lock is its own (only its own build or launch reaches it).
  public let lockFile: URL?
  /// The roots the folders are found from.
  package let roots: Roots

  /// The store's key, lower-cased.
  public var key: String { declaration.key }
  /// The store's folder as everything that reaches the store sees it.
  public var contents: URL { folder.appending(path: "contents", directoryHint: .isDirectory) }
  /// `<store>/lock`, the link to the lock's file.
  public var lockLink: URL { folder.appending(path: "lock") }
  /// `<store>/store.json`, the recorded declaration.
  public var declarationFile: URL { folder.appending(path: "store.json") }
  /// `<store>/set-asides/`, what a launch's mount set aside in the store and hasn't yet
  /// put back (docs/internals/building.md § "Set-asides").
  package var setAsidesFolder: URL {
    folder.appending(path: "set-asides", directoryHint: .isDirectory)
  }

  /// The text of the lock link, or nil when the store has none: relative for a kept or
  /// cache store, so it survives the home folder moving; absolute for a session store.
  public var lockLinkText: String? {
    guard let lockFile else { return nil }
    if declaration.retention == .session {
      return lockFile.path(percentEncoded: false)
    }
    return Self.relativePath(from: folder, to: lockFile)
  }

  /// A store by its app, key, retention and sharing, in the real home folder. A session
  /// store belongs to one launch or build, so it isn't found this way.
  public init(
    app: String, key: String, retention: StoreRetention, sharedBy: StoreSharing,
    lock: StoreLockKey? = nil
  ) throws {
    guard retention != .session else {
      throw StoreError(
        .invalid, "the session store \(key) is its build's or launch's own", key: key)
    }
    try self.init(
      app: app, key: key, retention: retention, sharedBy: sharedBy, lock: lock,
      roots: .standard, session: nil)
  }

  /// A store found from given roots; a session store is in its `session`'s folder, a
  /// build's in wrappa's, a launch's in the app's.
  package init(
    app: String, key: String, retention: StoreRetention, sharedBy: StoreSharing,
    lock: StoreLockKey?, roots: Roots, session: SessionOwner?
  ) throws {
    if let problem = StoreKey.problem(key) {
      throw StoreError(.invalid, problem, key: key)
    }
    if let lock, let problem = StoreKey.problem(lock.key) {
      throw StoreError(.invalid, problem, key: key)
    }
    if let problem = StoreAppID.problem(app) {
      throw StoreError(.invalid, problem, key: key)
    }
    let key = StoreKey.onDisk(key)
    let support = roots.applicationSupport
    let folder: URL
    switch (retention, sharedBy) {
    case (.keep, .appBundleID):
      folder = support.appending(path: app).appending(path: "stores").appending(path: key)
    case (.keep, .key):
      folder = support.appending(path: "wrappa/stores").appending(path: key)
    case (.cache, .appBundleID):
      folder = roots.caches.appending(path: app).appending(path: "stores").appending(path: key)
    case (.cache, .key):
      folder = roots.caches.appending(path: "wrappa/stores").appending(path: key)
    case (.session, .appBundleID):
      guard let session, let sessionFolder = session.folder(app: app, roots: roots) else {
        throw StoreError(.invalid, "the session store \(key) needs its session", key: key)
      }
      folder = sessionFolder.appending(path: "stores").appending(path: key)
    case (.session, .key):
      throw StoreError(.invalid, "the session store \(key) can't be shared by key", key: key)
    }
    if sharedBy == .key, lock?.sharedBy == .appBundleID {
      // A store every app shares has one link, so its lock can't be each app's own.
      throw StoreError(
        .invalid, "the store \(key) is shared by key, so its lock must be shared by key too",
        key: key)
    }
    let ownLock = lock.map { $0.key == key && $0.sharedBy == sharedBy } ?? false
    if let lock, !(retention == .session && ownLock) {
      self.lockFile = Self.lockFile(for: lock, app: app, roots: roots)
    } else {
      self.lockFile = nil
    }
    self.declaration = StoreDeclaration(
      key: key, retention: retention, sharedBy: sharedBy,
      app: Self.recordedApp(app, sharedBy: sharedBy, retention: retention, session: session),
      lock: lock)
    self.appID = app
    self.folder = folder
    self.roots = roots
  }

  /// A store by its name in an app's `.wap` file (`saves`, `platform::sign-in`), as the
  /// build recorded it in the app's `launch.json`, with the app's id from its
  /// `Info.plist`. A name the build didn't record fails, saying so.
  public init(app: URL, named name: String) throws {
    try self.init(app: app, named: name, roots: .standard)
  }

  package init(app: URL, named name: String, roots: Roots) throws {
    let contents = app.appending(path: "Contents")
    let plistData = try Data(contentsOf: contents.appending(path: "Info.plist"))
    guard
      let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil)
        as? [String: Any],
      let id = plist["CFBundleIdentifier"] as? String
    else {
      throw StoreError(.unrecorded, "\(app.path(percentEncoded: false)) has no bundle id")
    }
    let launchData = try Data(
      contentsOf: contents.appending(path: "Resources/wrappa/launch.json"))
    let launch = try JSONDecoder().decode(RecordedStores.self, from: launchData)
    guard let store = launch.stores?.first(where: { $0.names.contains(name) }) else {
      throw StoreError(
        .unrecorded,
        "the app records no store named \(name): only a store its build uses, or one APP --store names, is recorded"
      )
    }
    try self.init(
      app: id, key: store.key, retention: store.retention, sharedBy: store.sharedBy,
      lock: store.lock, roots: roots, session: nil)
  }

  /// A lock's file: in Application Support for every retention, the app's own for a lock
  /// shared by its app, wrappa's for one shared by key.
  package static func lockFile(for lock: StoreLockKey, app: String?, roots: Roots) -> URL? {
    switch lock.sharedBy {
    case .appBundleID:
      guard let app else { return nil }
      return roots.applicationSupport.appending(path: app).appending(path: "locks")
        .appending(path: lock.key)
    case .key:
      return roots.applicationSupport.appending(path: "wrappa/locks").appending(path: lock.key)
    }
  }

  /// The path from a folder to a file, through their nearest common folder. Both are
  /// read as written, `.` and `..` resolved by their text alone: `standardizedFileURL`
  /// drops a leading `/private` only from a path that exists, so a store's folder made
  /// before its lock's file would lose it and the file wouldn't, and the link from a
  /// `/private/var/…` home would climb one folder short. Where a folder on either path is
  /// itself a symlink (a home or `$TMPDIR` reached through a link), the `..`s climb the
  /// link's own parent, not its target's, and the link points at the wrong file: taking
  /// the lock then fails loudly, as the lock's file is checked by its device and inode.
  package static func relativePath(from folder: URL, to file: URL) -> String {
    let from = lexicalComponents(folder)
    let to = lexicalComponents(file)
    var common = 0
    while common < from.count, common < to.count, from[common] == to[common] {
      common += 1
    }
    return (Array(repeating: "..", count: from.count - common) + to[common...])
      .joined(separator: "/")
  }

  /// A path's components with `.` and `..` resolved by their text, never by the disk.
  static func lexicalComponents(_ url: URL) -> [String] {
    var components: [String] = []
    for component in url.pathComponents {
      switch component {
      case ".": continue
      case "..": if components.count > 1 { components.removeLast() }
      default: components.append(component)
      }
    }
    return components
  }

  /// The app id a store's `store.json` records: the app's, for a store shared by it that
  /// isn't a build's session store, which has no app id
  /// (docs/internals/building.md § "A store's folder").
  static func recordedApp(
    _ app: String, sharedBy: StoreSharing, retention: StoreRetention, session: SessionOwner?
  ) -> String? {
    guard sharedBy == .appBundleID else { return nil }
    if retention == .session, case .launch? = session { return app }
    return retention == .session ? nil : app
  }
}

/// Whose session a session store belongs to: a build's, in wrappa's own temporary folder,
/// or a launch's, in the app's (docs/wrapp/stores.md § "Where each lives").
package enum SessionOwner: Sendable, Hashable {
  /// A build, by its id.
  case build(String)
  /// A launch, by its session's id, a UUID.
  case launch(String)

  /// The session's id.
  package var id: String {
    switch self {
    case .build(let id), .launch(let id): id
    }
  }

  /// The session's folder, `$TMPDIR/wrappa/sessions/<id>/` for a build's and
  /// `$TMPDIR/<app id>/sessions/<id>/` for a launch's; nil for an id that can't name a
  /// folder.
  package func folder(app: String, roots: Roots) -> URL? {
    guard !id.isEmpty, !id.contains("/"), !id.hasPrefix(".") else { return nil }
    let owner =
      switch self {
      case .build: "wrappa"
      case .launch: app
      }
    return roots.temporary.appending(path: owner).appending(path: "sessions")
      .appending(path: id, directoryHint: .isDirectory)
  }
}

/// The stores an app's `launch.json` records
/// (docs/formats/plan.md § "Its schema", docs/own-launcher.md § "WrappaRuntime").
private struct RecordedStores: Decodable {
  var stores: [RecordedStore]?
}

/// One store `launch.json` records: its names in the `.wap` file, and its declaration.
private struct RecordedStore: Decodable {
  var names: [String]
  var key: String
  var retention: StoreRetention
  var sharedBy: StoreSharing
  var lock: StoreLockKey?

  enum CodingKeys: String, CodingKey {
    case names, key, retention, lock
    case sharedBy = "shared-by"
  }
}
