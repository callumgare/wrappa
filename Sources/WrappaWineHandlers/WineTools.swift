import CoreServices
import Darwin
import Foundation
@_spi(Testing) import WineKit
import WrappaExtensionKit

/// The module's tools, `shadows` and `audit`, run outside any build; adapters over
/// `WineKit`, which is given the `prefix-data` store's folder and knows nothing of wrappa's
/// stores (docs/modules/wine.md § "Tools").
enum WineTools {
  /// The `prefix-data` store's key (docs/modules/wine.md § "Its stores").
  static let prefixDataKey = "cafe.cals.wrappa.wine.prefix-data"

  /// The home folder whose stores and caches are read: the process's own `HOME`, so a
  /// test's stays its own; one missing or relative is refused.
  static func home() throws(WineError) -> URL {
    try WineTree.home(ProcessInfo.processInfo.environment)
  }

  /// The `prefix-data` store's own folder for an app (its `contents/`, its `lock` and the
  /// rest): a kept store shared by the app, by its fixed key
  /// (docs/wrappfile/stores.md § "Where each lives").
  static func store(appID: String, home: URL) -> URL {
    home.appending(
      path: "Library/Application Support/\(appID)/stores/\(prefixDataKey)",
      directoryHint: .isDirectory)
  }

  /// The app at `app`, and its store's own folder.
  static func prefix(_ app: String) throws -> (prefix: WineAppPrefix, store: URL) {
    do {
      let home = try home()
      let bundle = URL(fileURLWithPath: app, isDirectory: true).standardizedFileURL
      let appID = try WineLaunchSession.bundleID(
        of: bundle.appending(path: "Contents", directoryHint: .isDirectory))
      let store = store(appID: appID, home: home)
      let prefix = try WineAppPrefix(
        app: bundle, prefixData: store.appending(path: "contents", directoryHint: .isDirectory),
        caches: home.appending(path: "Library/Caches/wrappa", directoryHint: .isDirectory))
      return (prefix, store)
    } catch let error as WineError {
      throw Refusal(
        error.message.hasPrefix("the app's Info.plist")
          ? "\(app) isn't an app with a bundle id" : error.message)
    }
  }

  /// Takes the store's lock for a moment, or fails at once naming its holder; the file
  /// emptied rather than a holder written, as a moment's taker isn't one. Released when
  /// the returned descriptor is closed. A store never made has no lock to take, and
  /// nothing in it: -1.
  ///
  /// docs/wrappfile/stores.md § "How a lock is held" - something that takes the lock only
  /// for a moment
  static func takeLock(_ store: URL) throws -> Int32 {
    let lock = store.appending(path: "lock").path(percentEncoded: false)
    let descriptor = open(lock, O_RDWR | O_CLOEXEC)
    guard descriptor >= 0 else { return -1 }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      var holder = "someone"
      if let data = FileManager.default.contents(atPath: lock),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        let pid = (json["pid"] as? NSNumber)?.intValue.description ?? "?"
        let kind = json["kind"] as? String ?? "?"
        let app = json["app"] as? String ?? "?"
        holder = kind == "build" ? "a build of \(app) (pid \(pid))" : "\(app) (pid \(pid))"
      }
      close(descriptor)
      throw Refusal(
        "the prefix-data store is in use by \(holder): quit the app, or wait for the build, "
          + "then try again")
    }
    ftruncate(descriptor, 0)
    return descriptor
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
  /// environment: docs/implementation-notes.md § "Testing core modules"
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
/// removes one first, holding the store's lock (docs/modules/wine.md § "Tools" - exactly).
struct ShadowsTool: WrappaTool {
  static let name = "shadows"

  @Argument(name: "app") var app: String
  @Option(name: "remove") var remove: String?

  init() {}

  func run(_ tool: ToolContext) async throws -> JSONValue {
    let (prefix, store) = try WineTools.prefix(app)
    if let remove {
      let descriptor = try WineTools.takeLock(store)
      defer { if descriptor >= 0 { close(descriptor) } }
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
/// holding the store's lock (docs/modules/wine.md § "Tools" - exactly).
struct AuditTool: WrappaTool {
  static let name = "audit"

  @Argument(name: "app") var app: String

  init() {}

  func run(_ tool: ToolContext) async throws -> JSONValue {
    let (prefix, store) = try WineTools.prefix(app)
    do {
      // Nothing to audit is said before a held lock is.
      if let shadow = prefix.shadow,
        FileManager.default.fileExists(atPath: shadow.path(percentEncoded: false))
      {
        let descriptor = try WineTools.takeLock(store)
        defer { if descriptor >= 0 { close(descriptor) } }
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
