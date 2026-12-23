import DiskImages
import Foundation

/// The prefix in a disk image: packing it at the build's end, and turning it back into a
/// folder.
///
/// docs/modules/wine/prefix.md § "Packing"
public struct PrefixImage: Sendable {
  /// The prefix's folder in the tree, at build.
  public static let folderName = "wine-prefix"
  /// The image, in `SharedSupport`.
  public static let imageName = "wine-prefix.dmg"

  /// The scratch folders packing empties, each left there, in the prefix.
  public static let scratchFolders = [
    "drive_c/windows/temp", "drive_c/users/\(WinePrefix.user)/Temp",
    "drive_c/users/\(WinePrefix.user)/AppData/Local/Temp",
  ]

  /// `SharedSupport`, which holds the prefix's folder, or its image and record.
  public var sharedSupport: URL
  /// What makes and attaches the image.
  public var imaging: any DiskImaging

  /// The prefix in `sharedSupport`.
  public init(sharedSupport: URL, imaging: any DiskImaging) {
    self.sharedSupport = sharedSupport
    self.imaging = imaging
  }

  /// The prefix's folder, `SharedSupport/wine-prefix`.
  public var folder: URL {
    sharedSupport.appending(path: Self.folderName, directoryHint: .isDirectory)
  }
  /// The image, `SharedSupport/wine-prefix.dmg`.
  public var image: URL { sharedSupport.appending(path: Self.imageName) }
  /// The record beside the image, `SharedSupport/wine-prefix.json`.
  public var record: URL { sharedSupport.appending(path: PrefixRecord.fileName) }

  /// Packs the prefix's folder into the image, removes the folder, and writes the record
  /// beside the image.
  ///
  /// - Parameters:
  ///   - version: the Wine version installed, which the record names.
  ///   - home: the home folder of the Mac that packs, whose paths are removed from the
  ///     registry (`/Users/<name>`).
  ///   - drives: the drives at a path of the Mac's, which each session places.
  @discardableResult
  public func pack(
    version: WineVersion, home: String, drives: [PrefixRecord.Drive] = []
  ) throws -> PrefixRecord {
    let manager = FileManager.default
    guard manager.fileExists(atPath: folder.path(percentEncoded: false)) else {
      throw WineError("there's no prefix to pack: SharedSupport/\(Self.folderName) isn't there")
    }
    try Self.clean(folder, home: home)
    try imaging.makeImage(of: folder, at: image)
    try manager.removeItem(at: folder)
    let made = try PrefixRecord(version: version, image: image, drives: drives)
    try made.write(to: record)
    return made
  }

  /// Packing's first two steps, on the folder: the registry's per-session and per-Mac
  /// keys removed, the scratch folders emptied, and the files that keep Spotlight and
  /// `fseventsd` off the volume written.
  public static func clean(_ prefix: URL, home: String) throws {
    var registry = try PrefixRegistry(prefix: prefix)
    PerSessionKeys.removeForPacking(from: &registry, home: home)
    try registry.write(to: prefix)
    let manager = FileManager.default
    for scratch in scratchFolders {
      let folder = prefix.appending(path: scratch, directoryHint: .isDirectory)
      guard
        let contents = try? manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
      else {
        continue
      }
      for name in contents { try manager.removeItem(at: folder.appending(path: name)) }
    }
    try Data().write(to: prefix.appending(path: ".metadata_never_index"))
    let events = prefix.appending(path: ".fseventsd", directoryHint: .isDirectory)
    try manager.createDirectory(at: events, withIntermediateDirectories: true)
    try Data().write(to: events.appending(path: "no_log"))
  }

  /// Turns a packed prefix back into a folder, for a build from an older app: the record
  /// checked against the version now installed, the image copied out read-only, then the
  /// image and record removed.
  ///
  /// - Parameters:
  ///   - version: the Wine version now installed, which the record is checked against.
  ///   - mountPoint: an empty folder to attach the image at while it's copied.
  ///   - migrations: the steps a prefix of an older format is migrated by.
  public func unpack(
    installed version: WineVersion, mountPoint: URL,
    migrations: [PrefixMigration] = PrefixRecord.migrations
  ) throws {
    let packed = try PrefixRecord.read(from: record, migrations: migrations)
    try version.checkUnpacking(packedWith: packed.wine.version)
    let manager = FileManager.default
    try imaging.attach(image, shadow: nil, at: mountPoint)
    defer { imaging.detach(mountPoint) }
    try? manager.removeItem(at: folder)
    try manager.copyItem(at: mountPoint, to: folder)
    for made in [".metadata_never_index", ".fseventsd", ".Trashes", ".Spotlight-V100"] {
      try? manager.removeItem(at: folder.appending(path: made))
    }
    // docs/modules/wine/prefix.md § "The prefix" - a prefix of an older format is migrated; the
    // end packs it again in this format, so no marker is kept.
    if let older = packed.migratedFrom {
      try PrefixMigration.migrate(prefix: folder, from: older, migrations: migrations)
      try? manager.removeItem(at: folder.appending(path: PrefixMigration.markerName))
    }
    try manager.removeItem(at: image)
    try manager.removeItem(at: record)
  }
}

/// Where a launch puts the prefix: its image attached at a fixed path for the app, so the
/// Mac paths Wine writes stay the same between launches, and the `app` link beside it.
///
/// docs/modules/wine/prefix.md § "At launch"
public struct WineLaunchPlace: Sendable, Equatable {
  /// The folder for the app: `<caches>/wine/<app id>`.
  public var folder: URL

  /// The place for an app under `caches`, wrappa's caches folder.
  public init(appID: String, caches: URL) {
    folder = caches.appending(path: "wine/\(appID)", directoryHint: .isDirectory)
  }

  /// The place for an app under wrappa's caches folder in the home folder `environment`'s
  /// `HOME` names (``caches(environment:)``); refused when `HOME` is missing or relative.
  public init(
    appID: String, environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws {
    self.init(appID: appID, caches: try Self.caches(environment: environment))
  }

  /// wrappa's caches folder, `$HOME/Library/Caches/wrappa`, in the home folder
  /// `environment`'s `HOME` names, as the wine module and its tools find it: never the
  /// account's own home when `HOME` says otherwise, so a test's stays its own. A `HOME`
  /// that's missing or not an absolute path is refused, rather than taken for the
  /// account's home.
  public static func caches(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) throws -> URL {
    guard let home = environment["HOME"], home.hasPrefix("/") else {
      let given = environment["HOME"].map { "\"\($0)\"" } ?? "not set"
      throw WineError(
        "HOME isn't an absolute path (it's \(given)), so where the app's Wine session is "
          + "kept isn't known")
    }
    return URL(fileURLWithPath: home, isDirectory: true)
      .appending(path: "Library/Caches/wrappa", directoryHint: .isDirectory)
  }

  /// The image's mount point.
  public var prefix: URL { folder.appending(path: "prefix", directoryHint: .isDirectory) }
  /// The link to the app's `Contents/`, through which the image's drives reach the app.
  public var appLink: URL { folder.appending(path: "app") }

  /// The shadow for an image, in the `prefix-data` store's folder, named by the image's
  /// hash (docs/modules/wine/prefix.md § "Shadows").
  public static func shadow(for record: PrefixRecord, prefixData: URL) -> URL {
    prefixData.appending(path: "shadow/\(record.shadowName)")
  }

  /// Remakes the `app` link to the app's `Contents/`.
  public func placeAppLink(to contents: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    try? manager.removeItem(at: appLink)
    try manager.createSymbolicLink(
      atPath: appLink.path(percentEncoded: false),
      withDestinationPath: MacPath.text(contents))
  }

  /// Removes the `app` link, once the session has closed.
  public func removeAppLink() {
    try? FileManager.default.removeItem(at: appLink)
  }
}
