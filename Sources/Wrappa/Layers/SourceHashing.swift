import CryptoKit
import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// What a step's key holds of what it reads outside the tree: a hash, kept in a cache so a
/// big file or folder isn't hashed again while it's unchanged, or a fingerprint
/// (docs/building/what-builds-keep.md § "What a source adds to a key").
package struct SourceHashing: Sendable {
  /// The hash cache: `<caches>/hashes/`.
  package let cache: URL
  /// Whether what's hashed is written to the cache: a build that keeps layers does; a plan,
  /// or a build with the cache off, only reads it (docs/building/what-builds-keep.md § "Layers"
  /// - what is cached is a policy).
  package var writes: Bool

  package init(cache: URL, writes: Bool = true) {
    self.cache = cache
    self.writes = writes
  }

  /// A file's SHA-256, or a folder's folder checksum, as `sha256:<hex>`, from the cache
  /// while it's as it was hashed: for a file, its device, inode, size, mode, and
  /// modification and change times; for a folder, the same of every entry beneath it.
  package func hash(_ url: URL) throws -> String {
    let real = Access.realPath(url)
    let path = Self.trimmed(real.path(percentEncoded: false))
    var info = stat()
    guard stat(path, &info) == 0 else {
      throw LayerError("can't read \(path): \(errnoText())")
    }
    let identity =
      (info.st_mode & S_IFMT) == S_IFDIR
      ? "folder-" + Self.statPrint(path) : "file-" + Self.statLine(info)
    return try cached(identity) { try Checksum.ofSynchronously(real).description }
  }

  /// An allowed path's hash, for a `RUN`'s or `START`'s key, as `sha256:<hex>`: never
  /// fails, so one entry it can't read never hides a change to the rest
  /// (docs/building/what-builds-keep.md § "What a source adds to a key" - every allowed path, for a
  /// `RUN` or `START`). Each entry beneath it, sorted, by its path and kind: a file by
  /// its hash and the owner's executable bit, a link by its target; a file it can't read
  /// by its size, mode and modification time; a folder it can't list by the same; a
  /// special file (a FIFO, a socket, a device) by its kind alone. What
  /// ``isLeftOut(_:name:info:leavingOut:)`` says is left out, wherever it is. It's
  /// wrappa's own, internal to keys, not the published folder checksum: it's cached by
  /// what it walked, and each file's hash by the file.
  package func allowedHash(_ url: URL, leavingOut: Set<String>) -> String {
    let path = Self.trimmed(Access.realPath(url).path(percentEncoded: false))
    let leavingOut = Set(leavingOut.map(Self.trimmed))
    enum Kind {
      case folder, unlisted, link(String), file, special(String), missing
    }
    struct Item {
      let path: String
      let relative: String
      let info: stat
      let kind: Kind
    }
    var items: [Item] = []
    func walk(_ path: String, relative: String) {
      var info = stat()
      func note(_ kind: Kind) {
        items.append(Item(path: path, relative: relative, info: info, kind: kind))
      }
      // The path itself is followed, as a source's own link is.
      guard (relative.isEmpty ? stat(path, &info) : lstat(path, &info)) == 0 else {
        note(.missing)
        return
      }
      let name = (path as NSString).lastPathComponent
      if Self.isLeftOut(path, name: name, info: info, leavingOut: leavingOut) { return }
      switch info.st_mode & S_IFMT {
      case S_IFDIR:
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else {
          note(.unlisted)
          return
        }
        note(.folder)
        for name in names.sorted() {
          walk(path + "/" + name, relative: relative.isEmpty ? name : relative + "/" + name)
        }
      case S_IFLNK:
        let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? ""
        note(.link(target))
      case S_IFREG:
        note(.file)
      case S_IFIFO: note(.special("fifo"))
      case S_IFSOCK: note(.special("socket"))
      case S_IFCHR: note(.special("character-device"))
      case S_IFBLK: note(.special("block-device"))
      default: note(.special("other"))
      }
    }
    walk(path, relative: "")
    var walked = SHA256()
    for item in items {
      var line = "\(item.relative) \(Self.statLine(item.info))"
      if case .link(let target) = item.kind { line += " -> " + target }
      if case .missing = item.kind { line = "missing \(item.relative)" }
      walked.update(data: Data((line + "\u{0}").utf8))
    }
    let identity = "allowed-1-" + walked.finalize().map { String(format: "%02x", $0) }.joined()
    return cached(identity) {
      var hasher = SHA256()
      func add(_ text: String) { hasher.update(data: Data((text + "\u{0}").utf8)) }
      for item in items {
        let (path, relative, info, kind) = (item.path, item.relative, item.info, item.kind)
        let mode = String(info.st_mode & 0o7777, radix: 8)
        let unread =
          "\(info.st_size) \(mode) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        switch kind {
        case .folder: add("folder \(relative)")
        case .unlisted: add("unlisted-folder \(relative) \(unread)")
        case .link(let target): add("link \(relative) \(target)")
        case .special(let kind): add("special \(relative) \(kind)")
        case .missing: add("missing \(relative)")
        case .file:
          if let hash = try? hash(URL(fileURLWithPath: path)) {
            let executable = info.st_mode & S_IXUSR != 0 ? "executable" : "regular"
            add("\(executable) \(relative) \(hash)")
          } else {
            add("unreadable-file \(relative) \(unread)")
          }
        }
      }
      return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
  }

  /// Whether an entry beneath an allowed path is left out of its hash: a path given (the
  /// `.wap` files, the destination, the caches, inputs' paths), an app wrappa built (a
  /// folder ending `.app` holding `Contents/Resources/wrappa/launch.json`), or an app
  /// being staged beside its destination (`.<name>.wrappa-staging-<id>`)
  /// (docs/building/what-builds-keep.md § "What a source adds to a key").
  static func isLeftOut(_ path: String, name: String, info: stat, leavingOut: Set<String>)
    -> Bool
  {
    if leavingOut.contains(path) { return true }
    if name.hasPrefix(".") && name.contains(".wrappa-staging-") { return true }
    guard (info.st_mode & S_IFMT) == S_IFDIR, name.hasSuffix(".app") else { return false }
    var launch = stat()
    return lstat(path + "/Contents/Resources/wrappa/launch.json", &launch) == 0
      && (launch.st_mode & S_IFMT) == S_IFREG
  }

  /// A hash from the cache by what identifies it, or worked out and cached.
  private func cached(_ identity: String, _ work: () throws -> String) rethrows -> String {
    let entry = cache.appending(path: Self.hex(Data(identity.utf8)))
    if let cached = try? String(contentsOf: entry, encoding: .utf8), cached.hasPrefix("sha256:") {
      return cached
    }
    let checksum = try work()
    guard writes else { return checksum }
    try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let temporary = cache.appending(path: ".\(UUID().uuidString)")
    if (try? Data(checksum.utf8).write(to: temporary)) != nil {
      if rename(temporary.path(percentEncoded: false), entry.path(percentEncoded: false)) != 0 {
        try? FileManager.default.removeItem(at: temporary)
      }
    }
    return checksum
  }

  /// What a file's hash is cached by: its device, inode, size, mode, and modification and
  /// change times. A change of contents or mode changes its change time, even with its
  /// modification time put back.
  static func statLine(_ info: stat) -> String {
    "\(info.st_dev)-\(info.st_ino)-\(info.st_size)-\(info.st_mode)-"
      + "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)-"
      + "\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
  }

  /// What a folder's hash is cached by: every entry beneath it, at every depth, by its
  /// path and ``statLine(_:)``, and each link's target. Returned as a hash, in hex.
  static func statPrint(_ path: String) -> String {
    var hasher = SHA256()
    func add(_ text: String) { hasher.update(data: Data((text + "\u{0}").utf8)) }
    func entry(_ path: String, relative: String) {
      var info = stat()
      guard lstat(path, &info) == 0 else {
        add("missing \(relative)")
        return
      }
      add("\(relative) \(statLine(info))")
      switch info.st_mode & S_IFMT {
      case S_IFDIR:
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
        for name in names {
          entry(path + "/" + name, relative: relative.isEmpty ? name : relative + "/" + name)
        }
      case S_IFLNK:
        add("-> " + ((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? ""))
      default:
        break
      }
    }
    entry(path, relative: "")
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// The permission bits a file or folder's files are added with when `ADD` keeps their
  /// modes: a file's, in octal, or for a folder a hash of each entry's path and bits
  /// (docs/building/what-builds-keep.md § "What a source adds to a key").
  package func modes(_ url: URL) throws -> String {
    let path = Access.realPath(url).path(percentEncoded: false)
    var info = stat()
    guard stat(path, &info) == 0 else {
      throw LayerError("can't read \(path): \(errnoText())")
    }
    guard (info.st_mode & S_IFMT) == S_IFDIR else {
      return String(info.st_mode & 0o7777, radix: 8)
    }
    var hasher = SHA256()
    func entry(_ path: String, relative: String) {
      var info = stat()
      guard lstat(path, &info) == 0 else { return }
      hasher.update(data: Data("\(relative) \(String(info.st_mode & 0o7777, radix: 8))\u{0}".utf8))
      guard (info.st_mode & S_IFMT) == S_IFDIR else { return }
      for name in ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() {
        entry(path + "/" + name, relative: relative.isEmpty ? name : relative + "/" + name)
      }
    }
    entry(path, relative: "")
    return "modes:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// A fingerprint, quick to read, that stands for the contents: for a file, its size, mode
  /// and modification time; for a folder, each entry beneath it, at every depth: a file by
  /// its path, size, mode and modification time, a folder by its path and mode, a link by
  /// its path and target.
  /// A path that isn't there has one too, saying so. Returned as a hash, in hex.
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
      let mode = String(info.st_mode & 0o7777, radix: 8)
      switch info.st_mode & S_IFMT {
      case S_IFDIR:
        add("folder \(relative) \(mode)")
        let names =
          ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
        for name in names {
          entry(path + "/" + name, relative: relative.isEmpty ? name : relative + "/" + name)
        }
      case S_IFLNK:
        let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? ""
        add("link \(relative) \(target)")
      default:
        add("file \(relative) \(info.st_size) \(mode) \(mtime)")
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

  /// A path without a trailing slash, as a folder's URL gives one.
  static func trimmed(_ path: String) -> String {
    var path = path
    while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    return path
  }

  /// A hash of bytes, in hex.
  static func hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

/// The interpreter record, beside the layer cache: what a script's shebang names, by the
/// key before the step that runs it and its path in the tree, so the next build with the
/// same key before finds it without running anything
/// (docs/building/what-builds-keep.md § "A script's interpreter").
package struct InterpreterRecord: Sendable {
  package let folder: URL

  /// Whether what's found is recorded: only by a build that keeps layers.
  package var writes: Bool

  package init(folder: URL, writes: Bool = true) {
    self.folder = folder
    self.writes = writes
  }

  /// What's recorded: the shebang's line, or "" for a file with none (a Mach-O); nil
  /// when nothing is.
  package func shebang(before key: String, path: String) -> String? {
    try? String(contentsOf: file(key, path), encoding: .utf8)
  }

  package func record(before key: String, path: String, shebang: String) {
    guard writes else { return }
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
