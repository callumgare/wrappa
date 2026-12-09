import CryptoKit
import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What a step's key holds of what it reads outside the tree: a hash, kept in a cache so a
/// big file isn't hashed again while it's unchanged, or a fingerprint
/// (docs/building/layers.md § "What a source adds to a key").
package struct SourceHashing: Sendable {
  /// The hash cache: `<caches>/hashes/`.
  package let cache: URL

  package init(cache: URL) {
    self.cache = cache
  }

  /// A file's SHA-256, or a folder's folder checksum, as `sha256:<hex>`, from the cache
  /// while the file is as it was hashed: its device, inode, size, modification and change
  /// times. A folder's is cached by its fingerprint.
  package func hash(_ url: URL) throws -> String {
    let real = Access.realPath(url)
    let path = real.path(percentEncoded: false)
    var info = stat()
    guard stat(path, &info) == 0 else {
      throw LayerError("can't read \(path): \(errnoText())")
    }
    let isFolder = (info.st_mode & S_IFMT) == S_IFDIR
    let identity: String
    if isFolder {
      identity = "folder-" + (try fingerprint(real))
    } else {
      identity =
        "file-\(info.st_dev)-\(info.st_ino)-\(info.st_size)-"
        + "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)-"
        + "\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
    }
    let entry = cache.appending(path: Self.hex(Data(identity.utf8)))
    if let cached = try? String(contentsOf: entry, encoding: .utf8), cached.hasPrefix("sha256:") {
      return cached
    }
    let checksum = try Checksum.ofSynchronously(real).description
    try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let temporary = cache.appending(path: ".\(UUID().uuidString)")
    if (try? Data(checksum.utf8).write(to: temporary)) != nil {
      if rename(temporary.path(percentEncoded: false), entry.path(percentEncoded: false)) != 0 {
        try? FileManager.default.removeItem(at: temporary)
      }
    }
    return checksum
  }

  /// A fingerprint, quick to read, that changes when the contents do: for a file, its
  /// size and modification time; for a folder, each entry beneath it, at every depth, by
  /// its path, kind, size and modification time, and each link's target. A path that
  /// isn't there has one too, saying so. Returned as a hash, in hex.
  package func fingerprint(_ url: URL) throws -> String {
    var hasher = SHA256()
    func add(_ text: String) { hasher.update(data: Data((text + "\n").utf8)) }
    func entry(_ path: String, relative: String) {
      var info = stat()
      guard lstat(path, &info) == 0 else {
        add("missing \(relative)")
        return
      }
      let mtime = "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
      switch info.st_mode & S_IFMT {
      case S_IFDIR:
        add("folder \(relative)")
        let names =
          ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
        for name in names {
          entry(path + "/" + name, relative: relative.isEmpty ? name : relative + "/" + name)
        }
      case S_IFLNK:
        let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? ""
        add("link \(relative) \(target)")
      default:
        add("file \(relative) \(info.st_size) \(mtime)")
      }
    }
    // The path itself is followed, as a source's own link is.
    let real = Access.realPath(url).path(percentEncoded: false)
    var info = stat()
    if stat(real, &info) != 0 {
      add("missing")
    } else {
      entry(real, relative: "")
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// A hash of bytes, in hex.
  static func hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

/// The interpreter record, beside the layer cache: what a script's shebang names, by the
/// key before the step that runs it and its path in the tree, so the next build with the
/// same key before finds it without running anything
/// (docs/building/layers.md § "A script's interpreter").
package struct InterpreterRecord: Sendable {
  package let folder: URL

  package init(folder: URL) {
    self.folder = folder
  }

  /// What's recorded: the shebang's line, or "" for a file with none (a Mach-O); nil
  /// when nothing is.
  package func shebang(before key: String, path: String) -> String? {
    try? String(contentsOf: file(key, path), encoding: .utf8)
  }

  package func record(before key: String, path: String, shebang: String) {
    let file = file(key, path)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let temporary = folder.appending(path: ".\(UUID().uuidString)")
    guard (try? Data(shebang.utf8).write(to: temporary)) != nil else { return }
    if rename(temporary.path(percentEncoded: false), file.path(percentEncoded: false)) != 0 {
      try? FileManager.default.removeItem(at: temporary)
    }
  }

  private func file(_ key: String, _ path: String) -> URL {
    folder.appending(path: SourceHashing.hex(Data("\(key)\u{0}\(path)".utf8)))
  }
}
