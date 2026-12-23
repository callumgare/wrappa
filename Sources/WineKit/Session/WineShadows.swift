import Darwin
import DiskImages
import Foundation

/// An app's prefix on this Mac, as the module's tools, and a caller's own, find it: its
/// bundle id, its record, its `prefix-data` store's folder, which the caller gives, and its
/// launch place (docs/modules/wine/prefix.md § "Tools" - exactly).
public struct WineAppPrefix: Sendable {
  /// The app's bundle.
  public var app: URL
  /// The app's bundle id.
  public var appID: String
  /// The prefix's record, when the app has one.
  public var record: PrefixRecord?
  /// The `prefix-data` store's folder, which holds `shadow/` and `identity.reg`.
  public var prefixData: URL
  /// The launch place, which holds the session's record.
  public var place: WineLaunchPlace

  /// The app at `app`, its `prefix-data` store's folder `prefixData` (whether or not it
  /// has been made), its place under `caches`, wrappa's caches folder; fails when it has no
  /// bundle id.
  ///
  /// With no `caches`, it's `$HOME/Library/Caches/wrappa`, from the process's own `HOME`
  /// (``WineLaunchPlace/caches(environment:)``): a `HOME` that's missing or relative is
  /// refused, never taken for the account's home.
  public init(app: URL, prefixData: URL, caches: URL? = nil) throws {
    self.app = app
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    do {
      appID = try WineLaunchSession.bundleID(of: contents)
    } catch {
      throw WineError("\(app.path(percentEncoded: false)) isn't an app with a bundle id")
    }
    let recordFile = contents.appending(path: "SharedSupport/\(PrefixRecord.fileName)")
    record =
      FileManager.default.fileExists(atPath: recordFile.path(percentEncoded: false))
      ? try PrefixRecord.read(from: recordFile) : nil
    self.prefixData = prefixData
    place = WineLaunchPlace(appID: appID, caches: try caches ?? WineLaunchPlace.caches())
  }

  /// The folder the shadows are kept in.
  public var shadows: URL { prefixData.appending(path: "shadow", directoryHint: .isDirectory) }

  /// The shadow for the app's image, where it is or would be; nil when the app has no
  /// prefix image.
  ///
  /// docs/modules/wine/prefix.md § "Shadows"
  public var shadow: URL? {
    record.map { WineLaunchPlace.shadow(for: $0, prefixData: prefixData) }
  }

  /// The shadow the session's record says is attached now, if any: read without its lock,
  /// making nothing, as listing only reads.
  public var attachedShadow: String? {
    WineSession(folder: place.folder.appending(path: "session")).peek().attached?.shadow
  }
}

/// The app's shadows on this Mac: listing them, and removing one
/// (docs/modules/wine/prefix.md § "Tools" - `shadows`).
public enum WineShadows {
  /// One shadow, as listed.
  public struct Shadow: Codable, Sendable, Equatable {
    /// The SHA-256 of the image it's a shadow of, which names it.
    public var hash: String
    /// Its size on disk, in bytes.
    public var size: Int
    /// Its path.
    public var path: String
    /// Whether its image is the app's, or one of its other copies'.
    public var inApp: Bool
    /// Whether it's attached now, in the app's open session.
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
    let attached = prefix.attachedShadow.map { MacPath.realText(URL(fileURLWithPath: $0)) }
    return names.filter { $0.hasSuffix(".shadow") }.sorted().map { name in
      let url = prefix.shadows.appending(path: name)
      let hash = String(name.dropLast(".shadow".count))
      return Shadow(
        hash: hash, size: size(of: url), path: url.path(percentEncoded: false),
        inApp: images.contains(hash), attached: attached == MacPath.realText(url))
    }
  }

  /// Removes one, the caller holding the `prefix-data` store's lock: fails for a hash with
  /// no shadow, and for one that's attached, as the session's record says or as `imaging`
  /// finds an image at the app's mount point (one a killed launch left, whose shadow
  /// `hdiutil` may still have open), which refuses every removal until the next launch has
  /// detached it.
  public static func remove(
    _ hash: String, from prefix: WineAppPrefix, imaging: any DiskImaging
  ) throws {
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
