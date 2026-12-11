import Darwin
import Foundation

/// What an app's shadow changes from its image, files and registry values
/// (docs/modules/wine.md § "Tools" - `audit`).
public enum WineAudit {
  public enum Change: String, Codable, Sendable {
    case added, changed, removed
  }

  public struct File: Codable, Sendable, Equatable {
    public var path: String
    public var change: Change
  }

  public struct Value: Codable, Sendable, Equatable {
    public var key: String
    /// The value's name (`@` the default); nil for a key added or removed whole.
    public var value: String?
    public var change: Change
  }

  public struct Report: Codable, Sendable, Equatable {
    public var files: [File]
    public var registry: [Value]
  }

  /// The volume's own files, and the registry's, which are compared by key and value.
  static let leftOut: Set<String> = [
    ".fseventsd", ".Spotlight-V100", ".Trashes", ".metadata_never_index",
    "system.reg", "user.reg", "userdef.reg",
  ]

  /// Audits the app's shadow: its image attached read-only without one, and again with a
  /// copy of it, both under `temp`, both detached however it ends. Holds the store's lock
  /// throughout, failing at once when it's held.
  public static func run(
    _ prefix: WineAppPrefix, imaging: any DiskImaging, temp: URL
  ) throws -> Report {
    guard let record = prefix.record else {
      throw WineError(
        "the app hasn't been opened with a prefix: it has no prefix image, so no shadow to audit")
    }
    let shadow = WineLaunchPlace.shadow(for: record, prefixData: prefix.contents)
    guard FileManager.default.fileExists(atPath: shadow.path(percentEncoded: false)) else {
      throw WineError(
        "the app has no shadow for its image on this Mac: it hasn't been opened since it "
          + "was built")
    }
    let descriptor = try prefix.takeLock()
    defer { close(descriptor) }
    let image = prefix.app.appending(path: "Contents/SharedSupport/\(PrefixImage.imageName)")
    let manager = FileManager.default
    let copy = temp.appending(path: shadow.lastPathComponent)
    try manager.copyItem(at: shadow, to: copy)
    let before = temp.appending(path: "image", directoryHint: .isDirectory)
    let after = temp.appending(path: "shadowed", directoryHint: .isDirectory)
    try imaging.attach(image, shadow: nil, at: before)
    defer { _ = try? imaging.detach(before, image: image) }
    try imaging.attach(image, shadow: copy, at: after)
    defer { _ = try? imaging.detach(after, image: image) }
    return Report(
      files: try compareFiles(before, after),
      registry: try compareRegistry(before, after))
  }

  /// Every file and folder that differs, by its path from the prefix's root.
  public static func compareFiles(_ before: URL, _ after: URL) throws -> [File] {
    let old = entries(before)
    let new = entries(after)
    var files: [File] = []
    for (path, entry) in new {
      guard let was = old[path] else {
        files.append(File(path: path, change: .added))
        continue
      }
      if was != entry || (entry.kind == "file" && !sameContents(before, after, path)) {
        files.append(File(path: path, change: .changed))
      }
    }
    for path in old.keys where new[path] == nil {
      files.append(File(path: path, change: .removed))
    }
    return files.sorted { $0.path < $1.path }
  }

  struct Entry: Equatable {
    var kind: String
    var size: Int
    var link: String?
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
          found[path] = Entry(kind: "file", size: Int(status.st_size), link: nil)
        }
      }
    }
    walk(root, "")
    return found
  }

  static func sameContents(_ before: URL, _ after: URL, _ path: String) -> Bool {
    FileManager.default.contentsEqual(
      atPath: before.appending(path: path).path(percentEncoded: false),
      andPath: after.appending(path: path).path(percentEncoded: false))
  }

  /// Every key and value that differs, by key and value name.
  public static func compareRegistry(_ before: URL, _ after: URL) throws -> [Value] {
    let old = keys(try PrefixRegistry(prefix: before))
    let new = keys(try PrefixRegistry(prefix: after))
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
