import CWrappaSystem
import Foundation
import WrappaExtensionKit

/// Paths in an archive.
enum ArchivePath {
  /// An entry's path as its parts, `.` and empty parts taken out. Fails for an absolute
  /// path or one with `..` in it, naming the entry
  /// (docs/wrapp/instructions/add.md § "ADD" - an entry is never put outside `<dest>`).
  static func parts(_ path: String, entry: String) throws -> [String] {
    if path.hasPrefix("/") {
      throw Refusal(
        "the archive's entry \(entry) has an absolute path: nothing is unpacked outside <dest>")
    }
    let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    if parts.contains("..") {
      throw Refusal(
        "the archive's entry \(entry) has .. in its path: nothing is unpacked outside <dest>")
    }
    return parts.filter { $0 != "." }
  }
}

/// Writes an archive's entries under a folder, never outside it and never through a link,
/// as libarchive's `SECURE_NODOTDOT`, `SECURE_NOABSOLUTEPATHS` and `SECURE_SYMLINKS` would.
final class EntryWriter {
  let root: URL
  private var folders: [(path: String, perm: mode_t)] = []

  init(root: URL) throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    self.root = Access.realPath(root)
  }

  func write(_ entry: Unpacker.Entry, from reader: ArchiveReader) throws {
    let parts = try ArchivePath.parts(entry.path, entry: entry.path)
    guard !parts.isEmpty else { return }  // the archive's own top, `./`
    let parent = try folder(Array(parts.dropLast()), entry: entry.path)
    let target = parent + "/" + parts.last!
    if let hardlink = entry.hardlink {
      let source = try linkSource(hardlink, entry: entry.path)
      try clear(target, entry: entry.path)
      // Flags 0: a link at the source is linked itself, never followed.
      guard linkat(AT_FDCWD, source, AT_FDCWD, target, 0) == 0 else {
        throw Refusal("the archive's entry \(entry.path) can't be linked: \(Self.errnoText)")
      }
      if entry.size > 0 {
        // Data kept with a later name (cpio's): written through the new name.
        let descriptor = open(target, O_WRONLY | O_TRUNC | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
          throw Refusal("the archive's entry \(entry.path) can't be written: \(Self.errnoText)")
        }
        defer { close(descriptor) }
        do {
          try reader.data(into: descriptor)
        } catch {
          throw Refusal("the archive's entry \(entry.path) can't be read: \(error)")
        }
      }
      return
    }
    switch entry.type {
    case WRAPPA_AE_IFDIR:
      var info = stat()
      if lstat(target, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFDIR else {
          throw Refusal("the archive's entry \(entry.path) is a folder where something else is")
        }
      } else if mkdir(target, 0o755) != 0 {
        throw Refusal("the archive's entry \(entry.path) can't be made: \(Self.errnoText)")
      }
      folders.append((target, entry.perm))
    case WRAPPA_AE_IFREG:
      try clear(target, entry: entry.path)
      try Self.writeFile(
        at: URL(fileURLWithPath: target), perm: entry.perm, from: reader, entry: entry.path)
    case WRAPPA_AE_IFLNK:
      try clear(target, entry: entry.path)
      // Kept as it is; one leading out of the app fails the build as any does.
      guard symlink(entry.symlink ?? "", target) == 0 else {
        throw Refusal("the archive's entry \(entry.path) can't be made: \(Self.errnoText)")
      }
    default:
      throw Refusal(
        "the archive's entry \(entry.path) is a special file (a FIFO, a socket or a device), which an app can't hold"
      )
    }
  }

  /// Folders' own permissions, set last, deepest first, so a read-only folder doesn't stop
  /// its contents being written.
  func finish() throws {
    for folder in folders.reversed() {
      chmod(folder.path, folder.perm | S_IRWXU)
    }
  }

  /// The folder at parts under the root, made where it's missing; fails if any part is a
  /// link or a file.
  private func folder(_ parts: [String], entry: String) throws -> String {
    var path = root.path(percentEncoded: false)
    if path.hasSuffix("/") { path.removeLast() }
    for part in parts {
      path += "/" + part
      var info = stat()
      if lstat(path, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFDIR else {
          throw Refusal(
            "the archive's entry \(entry) would be written through a link or a file (\(part)): nothing is unpacked outside <dest>"
          )
        }
      } else if mkdir(path, 0o755) != 0 {
        throw Refusal("the archive's entry \(entry) can't be made: \(Self.errnoText)")
      }
    }
    return path
  }

  /// The file a hard link entry names: one already unpacked under the root, reached
  /// through folders only, and a file itself, not a link, so a link never reaches a file
  /// outside the root.
  private func linkSource(_ hardlink: String, entry: String) throws -> String {
    let parts = try ArchivePath.parts(hardlink, entry: entry)
    let refusal = Refusal(
      "the archive's entry \(entry) is a hard link to \(hardlink), which isn't a file unpacked before it: nothing is linked from outside <dest>"
    )
    guard !parts.isEmpty else { throw refusal }
    var path = root.path(percentEncoded: false)
    if path.hasSuffix("/") { path.removeLast() }
    for (index, part) in parts.enumerated() {
      path += "/" + part
      var info = stat()
      guard lstat(path, &info) == 0 else { throw refusal }
      let wanted = index == parts.count - 1 ? S_IFREG : S_IFDIR
      guard info.st_mode & S_IFMT == wanted else { throw refusal }
    }
    return path
  }

  /// Removes a file or link where an entry goes, as a later entry replaces an earlier one;
  /// never a folder.
  private func clear(_ path: String, entry: String) throws {
    var info = stat()
    guard lstat(path, &info) == 0 else { return }
    guard info.st_mode & S_IFMT != S_IFDIR else {
      throw Refusal("the archive's entry \(entry) is a file where a folder is")
    }
    unlink(path)
  }

  /// Writes the reader's current entry to a new file, with its permissions.
  static func writeFile(at url: URL, perm: mode_t, from reader: ArchiveReader, entry: String)
    throws
  {
    let descriptor = open(
      url.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else {
      throw Refusal("the archive's entry \(entry) can't be written: \(errnoText)")
    }
    defer { close(descriptor) }
    do {
      try reader.data(into: descriptor)
    } catch {
      throw Refusal("the archive's entry \(entry) can't be read: \(error)")
    }
    fchmod(descriptor, perm & 0o777)
  }

  static var errnoText: String { String(cString: strerror(errno)) }
}
