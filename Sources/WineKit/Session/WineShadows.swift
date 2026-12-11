import Darwin
import Foundation

/// An app's prefix on this Mac, as the module's tools find it: its bundle id, its record,
/// its `prefix-data` store and its launch place (docs/modules/wine.md § "Tools" - exactly).
public struct WineAppPrefix: Sendable {
  public static let prefixDataKey = "cafe.cals.wrappa.wine.prefix-data"

  /// The app's bundle.
  public var app: URL
  public var appID: String
  /// The prefix's record, when the app has one.
  public var record: PrefixRecord?
  /// The `prefix-data` store's own folder (its `contents/`, `lock` and the rest).
  public var store: URL
  /// The launch place, which holds the session's record.
  public var place: WineLaunchPlace

  /// The app at `app`, for the home folder `home`; fails when it has no bundle id.
  public init(app: URL, home: URL) throws {
    self.app = app
    let info = app.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: info),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let id = plist["CFBundleIdentifier"] as? String
    else {
      throw WineError("\(app.path(percentEncoded: false)) isn't an app with a bundle id")
    }
    appID = id
    let recordFile = app.appending(path: "Contents/SharedSupport/\(PrefixRecord.fileName)")
    record =
      FileManager.default.fileExists(atPath: recordFile.path(percentEncoded: false))
      ? try PrefixRecord.read(from: recordFile) : nil
    // docs/wrappfile/stores.md § "Where each lives" - a kept store shared by the app.
    store = home.appending(
      path: "Library/Application Support/\(id)/stores/\(Self.prefixDataKey)",
      directoryHint: .isDirectory)
    place = WineLaunchPlace(
      appID: id,
      caches: home.appending(path: "Library/Caches/wrappa", directoryHint: .isDirectory))
  }

  /// The store's folder, `contents/`.
  public var contents: URL { store.appending(path: "contents", directoryHint: .isDirectory) }
  public var shadows: URL { contents.appending(path: "shadow", directoryHint: .isDirectory) }

  /// The shadow the session's record says is attached now, if any: read without its lock,
  /// making nothing, as listing only reads.
  public var attachedShadow: String? {
    WineSession(folder: place.folder.appending(path: "session")).peek().attached?.shadow
  }

  // MARK: The lock

  /// Takes the store's lock for a moment, or fails at once naming its holder; the file
  /// emptied rather than a holder written, as a moment's taker isn't one. Released when
  /// the returned descriptor is closed.
  ///
  /// docs/wrappfile/stores.md § "How a lock is held" - something that takes the lock only
  /// for a moment
  public func takeLock() throws -> Int32 {
    let lock = store.appending(path: "lock").path(percentEncoded: false)
    let descriptor = open(lock, O_RDWR | O_CLOEXEC)
    guard descriptor >= 0 else {
      throw WineError("the prefix-data store's lock \(lock) can't be opened: it was never made")
    }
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
      throw WineError(
        "the prefix-data store is in use by \(holder): quit the app, or wait for the build, "
          + "then try again")
    }
    ftruncate(descriptor, 0)
    return descriptor
  }
}

/// The app's shadows on this Mac: listing them, and removing one
/// (docs/modules/wine.md § "Tools" - `shadows`).
public enum WineShadows {
  public struct Shadow: Codable, Sendable, Equatable {
    public var hash: String
    public var size: Int
    public var path: String
    public var inApp: Bool
    public var attached: Bool

    private enum CodingKeys: String, CodingKey {
      case hash, size, path
      case inApp = "in-app"
      case attached
    }
  }

  /// The shadows, sorted by hash; `images` are the hashes of the images in the app given
  /// and its other copies.
  public static func list(_ prefix: WineAppPrefix, images: Set<String>) -> [Shadow] {
    let manager = FileManager.default
    let names =
      (try? manager.contentsOfDirectory(atPath: prefix.shadows.path(percentEncoded: false))) ?? []
    let attached = prefix.attachedShadow.map { URL(fileURLWithPath: $0).standardizedFileURL }
    return names.filter { $0.hasSuffix(".shadow") }.sorted().map { name in
      let url = prefix.shadows.appending(path: name)
      let hash = String(name.dropLast(".shadow".count))
      return Shadow(
        hash: hash, size: size(of: url), path: url.path(percentEncoded: false),
        inApp: images.contains(hash), attached: attached == url.standardizedFileURL)
    }
  }

  /// Removes one, holding the store's lock: fails for a hash with no shadow, and for one
  /// that's attached, as the session's record says or as `imaging` finds an image at the
  /// app's mount point (one a killed launch left, whose shadow `hdiutil` may still have
  /// open), which refuses every removal until the next launch has detached it.
  public static func remove(
    _ hash: String, from prefix: WineAppPrefix, imaging: any DiskImaging
  ) throws {
    let descriptor = try prefix.takeLock()
    defer { close(descriptor) }
    guard let shadow = list(prefix, images: []).first(where: { $0.hash == hash }) else {
      throw WineError("the app has no shadow \(hash)")
    }
    guard !shadow.attached else {
      throw WineError(
        "the shadow \(hash) is attached now, in the app's open session: quit it first")
    }
    guard !imaging.isAttached(at: prefix.place.prefix) else {
      throw WineError(
        "the app's image is attached at \(prefix.place.prefix.path(percentEncoded: false)), "
          + "left by a launch that was killed, so its shadow may be in use: open the app and "
          + "quit it, which detaches it, then try again")
    }
    try FileManager.default.removeItem(atPath: shadow.path)
  }

  /// A file's size, or a folder's, all it holds, in bytes.
  static func size(of url: URL) -> Int {
    let manager = FileManager.default
    var isFolder: ObjCBool = false
    guard manager.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isFolder)
    else { return 0 }
    guard isFolder.boolValue else {
      return
        (try? manager.attributesOfItem(atPath: url.path(percentEncoded: false))[.size]
        as? Int) ?? 0
    }
    var total = 0
    let walker = manager.enumerator(
      at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
    while let file = walker?.nextObject() as? URL {
      let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
      if values?.isRegularFile == true { total += values?.fileSize ?? 0 }
    }
    return total
  }
}
