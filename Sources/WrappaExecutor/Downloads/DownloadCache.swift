import Darwin
import Foundation
import WrappaCoreInstructions

/// The download cache: files pinned by their SHA-256, kept by it, shared by every account
/// where it can be (docs/building/caching.md § "The download cache").
///
/// - Files are `<root>/<sha256>`, put in place from `<root>/.partial-<sha>-<random>` with
///   no replacing (`renamex_np(RENAME_EXCL)`), so a build never finds one half written and
///   one already there is never replaced.
/// - A download in progress holds `flock` on `<root>/.locks/<sha>`, so a second build
///   that needs the same file waits for it.
/// - A file the account added itself is taken to be what its name says. One another
///   account added is cloned, and the clone hashed and used; each account records what it
///   has checked (`<record>/<sha>`: the device, inode and modification time it checked),
///   so a file is hashed once for each account.
package struct DownloadCache: Sendable {
  /// The folders looked in, in order: the shared one, then the account's own.
  package var roots: [URL]
  /// Where the account records the files of other accounts it has checked.
  package var checkedRecord: URL
  /// The account using it; given in tests, to stand for another account's files.
  package var uid: uid_t

  package init(roots: [URL], checkedRecord: URL, uid: uid_t = getuid()) {
    self.roots = roots
    self.checkedRecord = checkedRecord
    self.uid = uid
  }

  /// The places caching.md names: the shared folder, made writable by everyone with the
  /// sticky bit set if it's missing, and the account's own as the fallback.
  package static func standard(shared: URL, accountCaches: URL) -> DownloadCache {
    let own = accountCaches.appending(path: "downloads", directoryHint: .isDirectory)
    var roots = [own]
    if prepareShared(shared) { roots.insert(shared, at: 0) }
    return DownloadCache(
      roots: roots,
      checkedRecord: accountCaches.appending(path: "downloads-checked", directoryHint: .isDirectory)
    )
  }

  /// One folder of the caller's, shared with nothing.
  package static func isolated(at folder: URL) -> DownloadCache {
    DownloadCache(
      roots: [folder.appending(path: "downloads", directoryHint: .isDirectory)],
      checkedRecord: folder.appending(path: "downloads-checked", directoryHint: .isDirectory))
  }

  /// Makes the shared folder (1777) if it's missing; whether it can be written. Making it
  /// usually fails for an account that isn't an admin, as `/Library/Caches` is
  /// `root:admin 1775`.
  static func prepareShared(_ folder: URL) -> Bool {
    let path = folder.path(percentEncoded: false)
    var info = stat()
    if lstat(path, &info) != 0 {
      let parent = folder.deletingLastPathComponent()
      try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
      guard mkdir(path, 0o777) == 0 || errno == EEXIST else { return false }
      chmod(path, 0o1777)
    }
    let locks = path + "/.locks"
    if lstat(locks, &info) != 0, mkdir(locks, 0o777) == 0 {
      chmod(locks, 0o1777)
    }
    return access(path, W_OK) == 0 && access(locks, W_OK) == 0
  }

  /// A cached file to use for a checksum, or nil: one of the account's own where it is,
  /// another account's as a clone in `scratch`, hashed unless the account has checked it
  /// as it is. One that doesn't match is passed over.
  package func find(_ checksum: Checksum, scratch: URL) throws -> URL? {
    for root in roots {
      let file = root.appending(path: checksum.sha256)
      var info = stat()
      // A file only: a link is never followed out of the cache.
      guard lstat(file.path(percentEncoded: false), &info) == 0,
        info.st_mode & S_IFMT == S_IFREG
      else { continue }
      if info.st_uid == uid { return file }
      try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
      let clone = scratch.appending(path: "cached-\(UUID().uuidString)")
      guard
        copyfile(
          file.path(percentEncoded: false), clone.path(percentEncoded: false), nil,
          copyfile_flags_t(COPYFILE_CLONE | COPYFILE_DATA)) == 0
      else { continue }
      let stamp = Self.stamp(info)
      let record = checkedRecord.appending(path: checksum.sha256)
      let recorded = try? String(contentsOf: record, encoding: .utf8)
      if recorded == stamp { return clone }
      if (try? Checksum.ofFile(clone)) == checksum {
        try? FileManager.default.createDirectory(
          at: checkedRecord, withIntermediateDirectories: true)
        try? stamp.write(to: record, atomically: true, encoding: .utf8)
        return clone
      }
      // Set aside: another account's change, or a copy cut short, never reaches the build.
      try? FileManager.default.removeItem(at: clone)
    }
    return nil
  }

  /// What a record holds of a file: its device, inode and modification time.
  static func stamp(_ info: stat) -> String {
    "\(info.st_dev) \(info.st_ino) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
  }

  /// The root a new file goes in: the first that can be written, and in which no file
  /// with its name failed its check (that's set aside, and the account's own used).
  package func writableRoot(for checksum: Checksum) -> URL? {
    for root in roots {
      try? FileManager.default.createDirectory(
        at: root.appending(path: ".locks"), withIntermediateDirectories: true)
      let file = root.appending(path: checksum.sha256).path(percentEncoded: false)
      var info = stat()
      if lstat(file, &info) == 0 && info.st_uid != uid { continue }
      if access(root.path(percentEncoded: false), W_OK) == 0 { return root }
    }
    return nil
  }

  /// Holds a hash's lock in a root until it's released, waiting while another holds it.
  package func lock(_ checksum: Checksum, in root: URL) async throws -> HeldLock {
    let path = root.appending(path: ".locks/\(checksum.sha256)").path(percentEncoded: false)
    var descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
    if descriptor < 0 {
      // Another account's lock file: it's opened read-only to take the lock.
      descriptor = open(path, O_RDONLY | O_CLOEXEC)
    }
    guard descriptor >= 0 else {
      throw CacheError(
        "can't open the download cache's lock \(path): \(String(cString: strerror(errno)))")
    }
    fchmod(descriptor, 0o644)
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      guard errno == EWOULDBLOCK || errno == EINTR else {
        close(descriptor)
        throw CacheError("can't lock \(path): \(String(cString: strerror(errno)))")
      }
      do {
        try await Task.sleep(for: .milliseconds(100))
      } catch {
        close(descriptor)
        throw error
      }
    }
    return HeldLock(descriptor: descriptor)
  }

  /// A new partial file's name in a root.
  package func partial(_ checksum: Checksum, in root: URL) -> URL {
    root.appending(path: ".partial-\(checksum.sha256)-\(UUID().uuidString)")
  }

  /// Moves a checked partial file into place, never replacing one there: a file that
  /// appeared meanwhile is kept, and the partial thrown away. Returns the file in place.
  package func put(_ partial: URL, as checksum: Checksum, in root: URL) throws -> URL {
    let file = root.appending(path: checksum.sha256)
    chmod(partial.path(percentEncoded: false), 0o644)
    if renamex_np(
      partial.path(percentEncoded: false), file.path(percentEncoded: false),
      UInt32(RENAME_EXCL)) != 0
    {
      let failure = errno
      try? FileManager.default.removeItem(at: partial)
      guard failure == EEXIST else {
        throw CacheError(
          "can't put \(checksum) in the download cache: \(String(cString: strerror(failure)))")
      }
    }
    return file
  }
}

/// A hash's lock, held until released.
package final class HeldLock: Sendable {
  let descriptor: Int32

  init(descriptor: Int32) {
    self.descriptor = descriptor
  }

  deinit {
    flock(descriptor, LOCK_UN)
    close(descriptor)
  }
}

/// The download cache couldn't be used.
package struct CacheError: Error, CustomStringConvertible {
  package var description: String
  init(_ description: String) { self.description = description }
}
