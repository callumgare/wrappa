import Darwin
import Foundation

/// What an app's shadow changes from its image, files and registry values
/// (docs/modules/wine/prefix.md § "Tools" - `audit`).
public enum WineAudit {
  /// How the shadow differs from the image.
  public enum Change: String, Codable, Sendable {
    case added, changed, removed
  }

  /// A file the shadow changes.
  public struct File: Codable, Sendable, Equatable {
    /// Its path in the prefix.
    public var path: String
    /// How it differs.
    public var change: Change
  }

  /// A registry value, or a whole key, the shadow changes.
  public struct Value: Codable, Sendable, Equatable {
    /// The key's path.
    public var key: String
    /// The value's name (`@` the default); nil for a key added or removed whole.
    public var value: String?
    /// How it differs.
    public var change: Change
  }

  /// What the shadow changes, files and registry values.
  public struct Report: Codable, Sendable, Equatable {
    /// The files changed.
    public var files: [File]
    /// The registry's keys and values changed.
    public var registry: [Value]
  }

  /// The volume's own files, the registry's, which are compared by key and value, and
  /// the marker of the format a migration has reached, which is the library's own.
  static let leftOut: Set<String> = [
    ".fseventsd", ".Spotlight-V100", ".Trashes", ".metadata_never_index",
    "system.reg", "user.reg", "userdef.reg", PrefixMigration.markerName,
  ]

  /// What one attachment holds: its files and folders by path, and its registry's keys.
  struct Snapshot {
    var entries: [String: Entry]
    var keys: [String: [String: RegistryData]]
  }

  /// Audits the app's shadow: its image attached read-only without one, read and
  /// detached, then attached with a copy of the shadow, read and detached, one at a time,
  /// each under `temp`, each detached by its own mount point however it ends. The caller
  /// holds the `prefix-data` store's lock throughout. Fails at once when the image is
  /// attached at the app's mount point (a launch's).
  public static func run(
    _ prefix: WineAppPrefix, imaging: any DiskImaging, temp: URL
  ) throws -> Report {
    guard let shadow = prefix.shadow else {
      throw WineError(
        "the app hasn't been opened with a prefix: it has no prefix image, so no shadow to audit")
    }
    guard FileManager.default.fileExists(atPath: shadow.path(percentEncoded: false)) else {
      throw WineError(
        "the app has no shadow for its image on this Mac: it hasn't been opened since it "
          + "was built")
    }
    guard !imaging.isAttached(at: prefix.place.prefix) else {
      throw WineError(
        "the app's image is attached at \(prefix.place.prefix.path(percentEncoded: false)), by "
          + "a launch of the app (one that's open, or one that was killed): quit or open the "
          + "app, so it's detached, then try again")
    }
    let image = prefix.app.appending(path: "Contents/SharedSupport/\(PrefixImage.imageName)")
    let copy = temp.appending(path: shadow.lastPathComponent)
    try FileManager.default.copyItem(at: shadow, to: copy)
    let before = try snapshot(
      image, shadow: nil, at: temp.appending(path: "image", directoryHint: .isDirectory),
      imaging: imaging)
    let after = try snapshot(
      image, shadow: copy, at: temp.appending(path: "shadowed", directoryHint: .isDirectory),
      imaging: imaging)
    return Report(
      files: compareFiles(before.entries, after.entries),
      registry: compareRegistry(before.keys, after.keys))
  }

  /// The image attached at `mountPoint`, read, and detached by that mount point alone,
  /// so another attachment of the same image is never touched.
  static func snapshot(
    _ image: URL, shadow: URL?, at mountPoint: URL, imaging: any DiskImaging
  ) throws -> Snapshot {
    try imaging.attach(image, shadow: shadow, at: mountPoint)
    defer { _ = try? imaging.detach(mountPoint, image: nil) }
    return Snapshot(
      entries: entries(mountPoint), keys: keys(try PrefixRegistry(prefix: mountPoint)))
  }

  /// Every file and folder that differs, by its path from the prefix's root.
  static func compareFiles(_ old: [String: Entry], _ new: [String: Entry]) -> [File] {
    var files: [File] = []
    for (path, entry) in new {
      guard let was = old[path] else {
        files.append(File(path: path, change: .added))
        continue
      }
      if was != entry { files.append(File(path: path, change: .changed)) }
    }
    for path in old.keys where new[path] == nil {
      files.append(File(path: path, change: .removed))
    }
    return files.sorted { $0.path < $1.path }
  }

  /// A file or folder by its type, its size, and its contents' SHA-256 or a link's
  /// destination.
  struct Entry: Equatable {
    var kind: String
    var size: Int
    var link: String?
    var sha256: String?
  }

  static func entries(_ root: URL) -> [String: Entry] {
    var found: [String: Entry] = [:]
    let manager = FileManager.default
    func walk(_ folder: URL, _ relative: String) {
      let names =
        (try? manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
      for name in names {
        let path = relative.isEmpty ? name : relative + "/" + name
        if relative.isEmpty, leftOut.contains(name) { continue }
        let url = folder.appending(path: name)
        var status = stat()
        guard lstat(url.path(percentEncoded: false), &status) == 0 else { continue }
        switch status.st_mode & S_IFMT {
        case S_IFLNK:
          found[path] = Entry(
            kind: "link", size: 0,
            link: try? manager.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false)))
        case S_IFDIR:
          found[path] = Entry(kind: "folder", size: 0, link: nil)
          walk(url, path)
        default:
          found[path] = Entry(
            kind: "file", size: Int(status.st_size), link: nil,
            sha256: try? PrefixRecord.sha256(of: url))
        }
      }
    }
    walk(root, "")
    return found
  }

  /// Every key and value that differs, by key and value name.
  static func compareRegistry(
    _ old: [String: [String: RegistryData]], _ new: [String: [String: RegistryData]]
  ) -> [Value] {
    var changes: [Value] = []
    for (key, values) in new {
      guard let was = old[key] else {
        changes.append(Value(key: key, value: nil, change: .added))
        continue
      }
      for (name, data) in values {
        if let previous = was[name] {
          if previous != data { changes.append(Value(key: key, value: name, change: .changed)) }
        } else {
          changes.append(Value(key: key, value: name, change: .added))
        }
      }
      for name in was.keys where values[name] == nil {
        changes.append(Value(key: key, value: name, change: .removed))
      }
    }
    for key in old.keys where new[key] == nil {
      changes.append(Value(key: key, value: nil, change: .removed))
    }
    return changes.sorted { ($0.key, $0.value ?? "") < ($1.key, $1.value ?? "") }
  }

  /// Each key's values by name (`@` the default), keys and names matched as written.
  static func keys(_ registry: PrefixRegistry) -> [String: [String: RegistryData]] {
    var keys: [String: [String: RegistryData]] = [:]
    for (path, key) in registry.allKeys {
      var values = keys[path] ?? [:]
      for value in key.values { values[value.name ?? "@"] = value.data }
      keys[path] = values
    }
    return keys
  }
}
