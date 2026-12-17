import Darwin
import Foundation

/// A tree of files a fixture describes in a `tree.json`, made at test time (git can't
/// hold empty folders, modes other than 644 and 755, or times):
///
/// ```json
/// {"entries": [{"path": "bin/tool", "type": "file", "contents": "…", "executable": true},
///              {"path": "to-a", "type": "link", "target": "a.txt"},
///              {"path": "empty", "type": "folder", "mode": "0700"}]}
/// ```
///
/// Entries are made in order, their folders made as needed. A file is 644, or 755 when
/// `executable`; `mode` (octal text) overrides either, and a folder's is set last.
/// `mtime` (ISO 8601) and `xattrs` (name to text) are set too. Names are written as
/// their bytes, so NFC and NFD forms stay apart.
public enum FixtureTree {
  public static func make(_ description: JSONValue, in root: URL) throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    guard case .object(let tree) = description, case .array(let entries)? = tree["entries"] else {
      throw FixtureTreeError("a tree.json holds {\"entries\": […]}")
    }
    var folderModes: [(String, mode_t)] = []
    let base =
      root.path(percentEncoded: false).hasSuffix("/")
      ? String(root.path(percentEncoded: false).dropLast()) : root.path(percentEncoded: false)
    for case .object(let entry) in entries {
      guard case .string(let path)? = entry["path"], case .string(let type)? = entry["type"]
      else { throw FixtureTreeError("an entry has a path and a type") }
      let full = base + "/" + path
      try makeParents(of: full, under: base)
      var mode: mode_t?
      if case .string(let text)? = entry["mode"] { mode = mode_t(text, radix: 8) }
      switch type {
      case "file":
        var contents = ""
        if case .string(let text)? = entry["contents"] { contents = text }
        let descriptor = open(full, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard descriptor >= 0 else { throw FixtureTreeError("can't make \(path)") }
        let bytes = Array(contents.utf8)
        _ = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        close(descriptor)
        let executable = entry["executable"] == .bool(true)
        chmod(full, mode ?? (executable ? 0o755 : 0o644))
      case "folder":
        if mkdir(full, 0o755) != 0 && errno != EEXIST {
          throw FixtureTreeError("can't make \(path)")
        }
        if let mode { folderModes.append((full, mode)) }
      case "link":
        guard case .string(let target)? = entry["target"], symlink(target, full) == 0 else {
          throw FixtureTreeError("can't make the link \(path)")
        }
      default:
        throw FixtureTreeError("an entry's type is file, folder or link, not \(type)")
      }
      setMetadata(entry, at: full)
    }
    for (path, mode) in folderModes.reversed() { chmod(path, mode) }
  }

  /// An entry's extended attributes and modification time.
  private static func setMetadata(_ entry: [String: JSONValue], at full: String) {
    if case .object(let xattrs)? = entry["xattrs"] {
      for case (let name, .string(let value)) in xattrs {
        let bytes = Array(value.utf8)
        _ = bytes.withUnsafeBytes {
          setxattr(full, name, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
      }
    }
    if case .string(let text)? = entry["mtime"],
      let date = ISO8601DateFormatter().date(from: text)
    {
      let seconds = Int(date.timeIntervalSince1970)
      var times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
      lutimes(full, &times)
    }
  }

  /// Removes a tree a test made, its folders made writable first, but for the built
  /// executables ``placeExecutable(_:at:)`` linked into it, and the folders on their paths,
  /// which are kept until the test process has ended (a later one removes them): one
  /// deleted while a process of the same file starts can have syspolicyd kill that
  /// process (docs/implementation-notes.md § "Hard-linked executables in tests").
  public static func remove(_ root: URL) {
    let rootPath = root.path(percentEncoded: false)
    var keep: Set<String> = []
    var entries: [String] = []
    if let enumerator = FileManager.default.enumerator(atPath: rootPath) {
      chmod(rootPath, 0o755)
      for case let relative as String in enumerator {
        let path = root.appending(path: relative).path(percentEncoded: false)
        var info = stat()
        guard lstat(path, &info) == 0 else { continue }
        if info.st_mode & S_IFMT == S_IFDIR { chmod(path, 0o755) }
        entries.append(relative)
        if PlacedExecutables.isPlaced(info) {
          // The link and every folder on its path.
          var kept = relative
          while !kept.isEmpty {
            keep.insert(kept)
            kept = (kept as NSString).deletingLastPathComponent
          }
        }
      }
    }
    guard !keep.isEmpty else {
      try? FileManager.default.removeItem(at: root)
      return
    }
    // Everything else: each entry not kept whose folder is (or is the root), with all in it.
    for relative in entries where !keep.contains(relative) {
      let parent = (relative as NSString).deletingLastPathComponent
      if parent.isEmpty || keep.contains(parent) {
        try? FileManager.default.removeItem(at: root.appending(path: relative))
      }
    }
    PlacedExecutables.kept(root)
  }

  /// Removes a tree whole, its folders made writable first, placed links and all: only
  /// for what a test process that has ended kept.
  static func removeAll(_ root: URL) {
    if let enumerator = FileManager.default.enumerator(atPath: root.path(percentEncoded: false)) {
      chmod(root.path(percentEncoded: false), 0o755)
      for case let relative as String in enumerator {
        let path = root.appending(path: relative).path(percentEncoded: false)
        var info = stat()
        if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { chmod(path, 0o755) }
      }
    }
    try? FileManager.default.removeItem(at: root)
  }

  private static func makeParents(of path: String, under base: String) throws {
    let parts = path.dropFirst(base.count + 1).split(separator: "/").dropLast()
    var current = base
    for part in parts {
      current += "/" + part
      if mkdir(current, 0o755) != 0 && errno != EEXIST {
        throw FixtureTreeError("can't make \(current)")
      }
    }
  }
}

public struct FixtureTreeError: Error, CustomStringConvertible {
  public var description: String
  public init(_ description: String) { self.description = description }
}
