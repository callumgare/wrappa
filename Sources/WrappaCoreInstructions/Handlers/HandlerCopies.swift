import Foundation
import WrappaExtensionKit

/// A private folder pinned handlers are copied into, and run from: each copy is checked
/// against its checksum once made, so a file swapped at the registered path after it's
/// read is never run (docs/extensions/executable-handlers.md § "Registering one"). The
/// folder is the owner's alone (0700), each copy read-only; it's removed with this.
///
/// It's named with wrappa's pid (`wrappa-handlers-<pid>-<uuid>`), so one left by a wrappa
/// that crashed is found and removed by a later one: a folder of this account's, a day
/// old, whose pid is no process.
package final class HandlerCopies: Sendable {
  package let folder: URL
  private let parent: URL

  /// How old a folder left by a wrappa that's gone must be before it's removed.
  static let staleAge: TimeInterval = 24 * 60 * 60
  static let prefix = "wrappa-handlers-"

  /// A new folder in `parent`.
  package init(in parent: URL = FileManager.default.temporaryDirectory) {
    self.parent = parent
    folder = parent.appending(
      path: "\(Self.prefix)\(getpid())-\(UUID().uuidString)", directoryHint: .isDirectory)
  }

  deinit {
    Self.makeRemovable(folder)
    try? FileManager.default.removeItem(at: folder)
  }

  /// A copy of `source` (a file or a bundle's folder) matching `checksum`, and its
  /// checksum: made the first time, and kept by checksum and name after. Safe to call
  /// for one handler from several threads at once: each copies into a folder of its own,
  /// and the first to finish is kept.
  func copy(_ source: URL, shown: String, checksum expected: String)
    throws(HandlerFailure) -> (URL, Checksum)
  {
    let manager = FileManager.default
    let name = source.lastPathComponent
    let kept = folder.appending(
      path: expected.lowercased().replacingOccurrences(of: "sha256:", with: "")
    ).appending(path: name)
    do {
      if !manager.fileExists(atPath: folder.path(percentEncoded: false)) {
        Self.sweep(parent)
        try manager.createDirectory(
          at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      }
      if let pinned = Checksum(expected),
        manager.fileExists(atPath: kept.path(percentEncoded: false))
      {
        return (kept, pinned)
      }
      let making = folder.appending(path: "making-\(UUID().uuidString)")
      try manager.createDirectory(
        at: making, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      defer {
        Self.makeRemovable(making)
        try? manager.removeItem(at: making)
      }
      let copy = making.appending(path: name)
      try manager.copyItem(at: source.resolvingSymlinksInPath(), to: copy)
      if let link = Self.linkLeaving(copy) {
        throw HandlerFailure(
          "handler-unusable",
          "the handler \(shown) has a symlink, \(link), leading out of it, which a pinned "
            + "handler's copy can't keep")
      }
      let found = try Checksum.ofSynchronously(copy)
      guard found.description == expected.lowercased() else {
        throw HandlerFailure.mismatch(shown, expected: expected, found: found)
      }
      // Another name's copy, or a copy of this one made at the same time, may have made
      // its folder already.
      try manager.createDirectory(
        at: kept.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      // Moved while it can be (a folder needs write permission to be moved), and never over
      // a copy made at the same time: that one is kept.
      if renamex_np(
        copy.path(percentEncoded: false), kept.path(percentEncoded: false),
        UInt32(RENAME_EXCL)) != 0
      {
        guard errno == EEXIST else {
          throw HandlerFailure(
            "file-missing",
            "the handler \(shown) can't be copied: \(String(cString: strerror(errno)))")
        }
        return (kept, found)
      }
      Self.makeReadOnly(kept)
      return (kept, found)
    } catch let failure as HandlerFailure {
      throw failure
    } catch {
      throw HandlerFailure("file-missing", "the handler \(shown) can't be read: \(error)")
    }
  }

  /// The first symlink in a copy that leads out of it, as it's named in it: one whose
  /// target is absolute, or climbs out of the copy, following the copy's own links on the
  /// way. A link inside is kept as a link, as the folder checksum hashes it.
  static func linkLeaving(_ copy: URL) -> String? {
    let root = copy.path(percentEncoded: false)
    var info = stat()
    guard lstat(root, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
    guard let walker = FileManager.default.enumerator(atPath: root) else { return nil }
    while let relative = walker.nextObject() as? String {
      let path = root + "/" + relative
      guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK else { continue }
      let parent = relative.split(separator: "/").dropLast().map(String.init)
      if leaves(root: root, link: path, in: parent) { return relative }
    }
    return nil
  }

  /// Whether the link at `link`, in the folder `parent` of `root` (as components), leads
  /// out of `root`. Nothing can change in a copy, so a part that isn't there is read as
  /// a name.
  private static func leaves(root: String, link: String, in parent: [String]) -> Bool {
    guard let first = try? FileManager.default.destinationOfSymbolicLink(atPath: link),
      !first.hasPrefix("/")
    else { return true }
    var current = parent
    var pending = first.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    var hops = 0
    while !pending.isEmpty {
      let part = pending.removeFirst()
      if part.isEmpty || part == "." { continue }
      if part == ".." {
        if current.isEmpty { return true }
        current.removeLast()
        continue
      }
      let candidate = current + [part]
      let path = root + "/" + candidate.joined(separator: "/")
      var info = stat()
      if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK {
        hops += 1
        guard hops <= 40,
          let next = try? FileManager.default.destinationOfSymbolicLink(atPath: path),
          !next.hasPrefix("/")
        else { return true }
        pending =
          next.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
          + pending
      } else {
        current = candidate
      }
    }
    return false
  }

  /// Removes folders like this one left by a wrappa that's gone (it crashed, or was
  /// killed): this account's, real folders, older than `staleAge`, whose pid is no
  /// process. One whose pid is a process, even another's that reused it, is left.
  static func sweep(_ parent: URL, now: Date = Date()) {
    let manager = FileManager.default
    for name in (try? manager.contentsOfDirectory(atPath: parent.path(percentEncoded: false)))
      ?? []
    where name.hasPrefix(prefix) {
      let rest = name.dropFirst(prefix.count)
      guard let dash = rest.firstIndex(of: "-"), let pid = pid_t(rest[..<dash]), pid > 0
      else { continue }
      let path = parent.appending(path: name).path(percentEncoded: false)
      var info = stat()
      guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid()
      else { continue }
      let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
      guard now.timeIntervalSince(modified) > staleAge else { continue }
      guard kill(pid, 0) == -1 && errno == ESRCH else { continue }
      let url = URL(fileURLWithPath: path, isDirectory: true)
      makeRemovable(url)
      try? manager.removeItem(at: url)
    }
  }

  /// Takes write permission away from a copy: files 0500 or 0400 (as they were
  /// executable or not, which the folder checksum records), folders 0500.
  private static func makeReadOnly(_ url: URL) {
    let path = url.path(percentEncoded: false)
    var info = stat()
    guard lstat(path, &info) == 0 else { return }
    switch info.st_mode & S_IFMT {
    case S_IFDIR:
      for child in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
        makeReadOnly(url.appending(path: child))
      }
      chmod(path, 0o500)
    case S_IFREG:
      chmod(path, info.st_mode & S_IXUSR != 0 ? 0o500 : 0o400)
    default: break
    }
  }

  /// Gives folders write permission back, so they can be removed.
  private static func makeRemovable(_ url: URL) {
    let path = url.path(percentEncoded: false)
    var info = stat()
    guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
    chmod(path, 0o700)
    for child in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
      makeRemovable(url.appending(path: child))
    }
  }
}
