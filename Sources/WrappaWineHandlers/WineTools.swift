import CoreServices
import Darwin
import Foundation
@_spi(Testing) import WineKit
import WrappaExtensionKit
import WrappaRuntime

/// The module's tools, `shadows` and `audit`, run outside any build; adapters over
/// `WineKit`, which is given the `prefix-data` store's folder and knows nothing of wrappa's
/// stores (docs/modules/wine/prefix.md § "Tools").
enum WineTools {
  /// The `prefix-data` store's key (docs/modules/wine.md § "Its stores").
  static let prefixDataKey = "cafe.cals.wrappa.wine.prefix-data"

  /// The home folder whose stores and caches are read: the process's own `HOME`, so a
  /// test's stays its own; one missing or relative is refused.
  static func home() throws(WineError) -> URL {
    try WineTree.home(ProcessInfo.processInfo.environment)
  }

  /// The app at `app`, its `prefix-data` store's folder found as `WrappaRuntime` finds it,
  /// and the home folder it's in.
  static func prefix(_ app: String) throws -> (prefix: WineAppPrefix, home: URL) {
    do {
      let home = try home()
      let bundle = HostPath.normalized(URL(fileURLWithPath: app, isDirectory: true))
      let appID = try WineLaunchSession.bundleID(
        of: bundle.appending(path: "Contents", directoryHint: .isDirectory))
      let store = try location(appID: appID, home: home)
      let prefix = try WineAppPrefix(
        app: bundle, prefixData: store.contents,
        caches: home.appending(path: "Library/Caches/wrappa", directoryHint: .isDirectory))
      return (prefix, home)
    } catch let error as WineError {
      throw Refusal(
        error.message.hasPrefix("the app's Info.plist")
          ? "\(app) isn't an app with a bundle id" : error.message)
    } catch let error as StoreError {
      throw Refusal(error.message)
    }
  }

  /// The `prefix-data` store as `WrappaRuntime` finds it: kept, shared by the app, locked
  /// by its own key (Modules/wine/wine.wap), in the home folder given.
  static func location(appID: String, home: URL) throws -> StoreLocation {
    let lock = StoreLockKey(key: prefixDataKey, sharedBy: .appBundleID)
    return try StoreLocation(
      app: appID, key: prefixDataKey, retention: .keep, sharedBy: .appBundleID, lock: lock,
      roots: Roots(home: home, sharedDownloads: home), session: nil)
  }

  /// Takes the store's lock for a moment, as stores.md says, through `WrappaRuntime`, or
  /// fails at once: naming its holder when it's held, and saying why when it can't be
  /// opened (its link missing or leading nowhere a file can be made) or isn't the lock's
  /// file. A store never made has nothing in it, and no lock to take: nil.
  ///
  /// docs/internals/building.md § "A store's lock file" - something that takes the lock only
  /// for a moment
  static func takeLock(appID: String, home: URL) throws -> StoreLock? {
    let location = try location(appID: appID, home: home)
    guard FileManager.default.fileExists(atPath: location.folder.path(percentEncoded: false))
    else { return nil }
    let result: StoreLock.TakeResult
    do {
      result = try StoreLock.tryTakeForAMoment(for: location)
    } catch let error as StoreError {
      throw Refusal("the prefix-data store's lock can't be taken: \(error.message)")
    }
    switch result {
    case .taken(let lock): return lock
    case .refused(let holder):
      let named =
        holder.map {
          $0.kind == .build ? "a build of \($0.app) (pid \($0.pid))" : "\($0.app) (pid \($0.pid))"
        }
        ?? "someone"
      throw Refusal(
        "the prefix-data store is in use by \(named): quit the app, or wait for the build, "
          + "then try again")
    }
  }

  /// The images' hashes of the app given and every other copy Launch Services knows by
  /// its bundle id.
  static func images(_ prefix: WineAppPrefix) -> Set<String> {
    var hashes: Set<String> = []
    if let record = prefix.record { hashes.insert(record.image.sha256) }
    let copies =
      LSCopyApplicationURLsForBundleIdentifier(prefix.appID as CFString, nil)?
      .takeRetainedValue() as? [URL] ?? []
    for copy in copies {
      let record = copy.appending(path: "Contents/SharedSupport/\(PrefixRecord.fileName)")
      if let read = try? PrefixRecord.read(from: record) { hashes.insert(read.image.sha256) }
    }
    return hashes
  }

  /// Disk images through `hdiutil`, or a test's stand-in, read from the process's own
  /// environment: docs/testing.md § "testcore and the modules' stand-ins"
  static func imaging() -> any DiskImaging {
    #if DEBUG
      if ProcessInfo.processInfo.environment["WRAPPA_TEST_WINE_IMAGES"] == "folder" {
        return FolderImaging()
      }
    #endif
    return HDIUtilImaging()
  }

  static func json<T: Encodable>(_ value: T) throws -> JSONValue {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try JSONDecoder().decode(JSONValue.self, from: encoder.encode(value))
  }
}

/// `shadows <app> [--remove=<hash>]`: the app's shadows, each with its image's hash, its
/// size, whether that image is in an app here, and whether it's attached; `--remove`
/// removes one first, holding the store's lock (docs/modules/wine/prefix.md § "Tools" - exactly).
struct ShadowsTool: WrappaTool {
  static let name = "shadows"

  @Argument(name: "app") var app: String
  @Option(name: "remove") var remove: String?

  init() {}

  func run(_ tool: ToolContext) async throws -> JSONValue {
    let (prefix, home) = try WineTools.prefix(app)
    if let remove {
      let lock = try WineTools.takeLock(appID: prefix.appID, home: home)
      defer { lock?.release() }
      do {
        try WineShadows.remove(remove, from: prefix, imaging: WineTools.imaging())
      } catch let error as WineError {
        throw Refusal(error.message)
      }
    }
    return try WineTools.json(WineShadows.list(prefix, images: WineTools.images(prefix)))
  }
}

/// `audit <app>`: what the app's shadow changes from its image, files and registry values,
/// holding the store's lock (docs/modules/wine/prefix.md § "Tools" - exactly).
struct AuditTool: WrappaTool {
  static let name = "audit"

  @Argument(name: "app") var app: String

  init() {}

  func run(_ tool: ToolContext) async throws -> JSONValue {
    let (prefix, home) = try WineTools.prefix(app)
    do {
      // Nothing to audit is said before a held lock is.
      if let shadow = prefix.shadow,
        FileManager.default.fileExists(atPath: shadow.path(percentEncoded: false))
      {
        let lock = try WineTools.takeLock(appID: prefix.appID, home: home)
        defer { lock?.release() }
        return try WineTools.json(
          WineAudit.run(prefix, imaging: WineTools.imaging(), temp: tool.temp))
      }
      return try WineTools.json(
        WineAudit.run(prefix, imaging: WineTools.imaging(), temp: tool.temp))
    } catch let error as WineError {
      throw Refusal(error.message)
    }
  }
}
