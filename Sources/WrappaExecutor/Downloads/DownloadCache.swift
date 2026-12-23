import Darwin
import Foundation
import WrappaCoreInstructions
import WrappaRuntime

/// The download cache: files pinned by their SHA-256, kept by it, shared by every account
/// where it can be (docs/building/what-builds-keep.md § "The download cache").
///
/// - Files are `<root>/<sha256>`, put in place from `<root>/.partial-<sha>-<random>` with
///   no replacing (`renamex_np(RENAME_EXCL)`), so a build never finds one half written and
///   one already there is never replaced.
/// - A download in progress holds `flock` on `<root>/.locks/<sha>`, so a second build
///   that needs the same file waits for it.
/// - A file the account added itself, with no other name, in a folder no other account
///   can rename files in, is taken to be what its name says. Any other is cloned, and the
///   clone hashed and used; each account records what it has checked (`<record>/<sha>`:
///   the device, inode, modification and change times it checked), so a file is hashed
///   once for each account.
package struct DownloadCache: Sendable {
  /// The shared folder, made and checked on first use, once in a process.
  private var shared: URL?
  /// The account's own folder, the fallback, or an isolated cache's one folder.
  private var own: URL
  /// Where the account records the files of other accounts it has checked.
  package var checkedRecord: URL
  /// The account using it; given in tests, to stand for another account's files.
  package var uid: uid_t
  /// How long a hash's lock is waited for: another build's download of it.
  package var lockTimeout: Duration = .seconds(60 * 60)

  package init(shared: URL? = nil, own: URL, checkedRecord: URL, uid: uid_t = getuid()) {
    self.shared = shared
    self.own = own
    self.checkedRecord = checkedRecord
    self.uid = uid
  }

  /// The folders looked in, in order: the shared one, if it can be used, then the
  /// account's own.
  package var roots: [URL] {
    guard let shared, SharedFolders.prepared(shared, uid: uid) else { return [own] }
    return [shared, own]
  }

  /// The places what-builds-keep.md names: the shared folder and the account's own as the
  /// fallback. Nothing is made or checked until the cache is first used.
  package static func standard(shared: URL, accountCaches: URL) -> DownloadCache {
    DownloadCache(
      shared: shared,
      own: accountCaches.appending(path: "downloads", directoryHint: .isDirectory),
      checkedRecord: accountCaches.appending(path: "downloads-checked", directoryHint: .isDirectory)
    )
  }

  /// One folder of the caller's, shared with nothing.
  package static func isolated(at folder: URL) -> DownloadCache {
    DownloadCache(
      own: folder.appending(path: "downloads", directoryHint: .isDirectory),
      checkedRecord: folder.appending(path: "downloads-checked", directoryHint: .isDirectory))
  }

  /// How far a folder of the cache can be trusted.
  enum Trust: Comparable {
    /// Not used: a link, not a folder, or one others can write to without the sticky bit.
    case refused
    /// Used, but another account may rename files in it: every file is checked.
    case othersCanRename
    /// Only the account or root can rename files in it.
    case own
  }

  /// A path without the trailing `/` that would have `lstat` follow a link.
  static func plain(_ url: URL) -> String {
    var path = url.path(percentEncoded: false)
    while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    return path
  }

  /// How far a folder of the cache, and the folder holding it, can be trusted: each a
  /// folder (not a link), never writable by others without the sticky bit, and owned by
  /// the account or root for its own files to be taken as they are.
  static func trust(_ folder: URL, uid: uid_t) -> Trust {
    var result = Trust.own
    for url in [folder, folder.deletingLastPathComponent()] {
      var info = stat()
      guard lstat(plain(url), &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
        return .refused
      }
      if info.st_mode & (S_IWGRP | S_IWOTH) != 0 && info.st_mode & S_ISVTX == 0 {
        return .refused
      }
      if info.st_uid != uid && info.st_uid != 0 { result = min(result, .othersCanRename) }
    }
    return result
  }

  /// Makes the shared folder (1777, as `/tmp` is) if it's missing; whether it can be used:
  /// it's a folder, not a link, with the sticky bit where others can write to it, its
  /// `.locks` a folder too, and the account can write to both. (`/Library/Caches` is
  /// `root:admin 1777` on recent macOS; on older ones `1775`, where an account that isn't
  /// an admin can't make it.)
  static func prepareShared(_ folder: URL, uid: uid_t) -> Bool {
    let path = plain(folder)
    var info = stat()
    if lstat(path, &info) != 0 {
      let parent = folder.deletingLastPathComponent()
      try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
      guard mkdir(path, 0o777) == 0 || errno == EEXIST else { return false }
      if lstat(path, &info) == 0, info.st_uid == geteuid() { chmod(path, 0o1777) }
    }
    guard trust(folder, uid: uid) != .refused else { return false }
    let locks = path + "/.locks"
    if lstat(locks, &info) != 0, mkdir(locks, 0o777) == 0 {
      chmod(locks, 0o1777)
    }
    guard lstat(locks, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
      info.st_mode & (S_IWGRP | S_IWOTH) == 0 || info.st_mode & S_ISVTX != 0
    else { return false }
    return access(path, W_OK) == 0 && access(locks, W_OK) == 0
  }

  /// A cached file to use for a checksum, or nil: one of the account's own where it is,
  /// when it can be trusted, and otherwise a clone in `scratch`, hashed unless the account
  /// has checked it as it is. One that doesn't match is passed over.
  package func find(_ checksum: Checksum, scratch: URL) throws -> URL? {
    for root in roots {
      let trust = Self.trust(root, uid: uid)
      guard trust != .refused else { continue }
      let file = root.appending(path: checksum.sha256)
      var info = stat()
      // A file only: a link is never followed out of the cache.
      guard lstat(file.path(percentEncoded: false), &info) == 0,
        info.st_mode & S_IFMT == S_IFREG
      else { continue }
      // Another name for the file (a hard link another account made), or a folder
      // where another account can rename it, and it's checked as theirs would be.
      if info.st_uid == uid && info.st_nlink == 1 && trust == .own { return file }
      try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
      let clone = scratch.appending(path: "cached-\(UUID().uuidString)")
      guard
        copyfile(
          file.path(percentEncoded: false), clone.path(percentEncoded: false), nil,
          copyfile_flags_t(COPYFILE_CLONE | COPYFILE_DATA | COPYFILE_NOFOLLOW_SRC)) == 0
      else { continue }
      var cloned = stat()
      guard lstat(clone.path(percentEncoded: false), &cloned) == 0,
        cloned.st_mode & S_IFMT == S_IFREG
      else {
        try? FileManager.default.removeItem(at: clone)
        continue
      }
      let stamp = Self.stamp(info)
      let record = checkedRecord.appending(path: checksum.sha256)
      let recorded = try? String(contentsOf: record, encoding: .utf8)
      // The record stands only while the file is as it was then; the clone is of it now.
      var now = stat()
      if recorded == stamp, lstat(file.path(percentEncoded: false), &now) == 0,
        Self.stamp(now) == stamp
      {
        return clone
      }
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

  /// What a record holds of a file: its device, inode, and modification and change
  /// times (a change of owner, mode or links changes the latter).
  static func stamp(_ info: stat) -> String {
    "\(info.st_dev) \(info.st_ino) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
      + " \(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
  }

  /// The root a new file goes in: the first that can be written, and in which no file
  /// with its name failed its check (that's set aside, and the account's own used).
  package func writableRoot(for checksum: Checksum) -> URL? {
    for root in roots where Self.trust(root, uid: uid) != .refused || root == own {
      try? FileManager.default.createDirectory(
        at: root.appending(path: ".locks"), withIntermediateDirectories: true)
      let file = root.appending(path: checksum.sha256).path(percentEncoded: false)
      var info = stat()
      if lstat(file, &info) == 0 && info.st_uid != uid { continue }
      if access(root.path(percentEncoded: false), W_OK) == 0 { return root }
    }
    return nil
  }

  /// Holds a hash's lock in a root until it's released, waiting while another holds it,
  /// for `lockTimeout` at most. Taken, it writes `holder` into the lock's file, as a
  /// store's lock does, unless the file can only be read (another account's); refused, it
  /// tells `onWaiting` once who holds it, as the file records it, naming a holder only
  /// while its process is running.
  /// docs/building/what-builds-keep.md § "The download cache" - the build holding that lock writes
  /// its holder into the lock's file
  package func lock(
    _ checksum: Checksum, in root: URL, holder: LockHolder? = nil,
    onWaiting: @escaping @Sendable (LockHolder?) -> Void = { _ in }
  ) async throws -> HeldLock {
    let path = root.appending(path: ".locks/\(checksum.sha256)").path(percentEncoded: false)
    // Never through a link: one planted in `.locks` mustn't have a file elsewhere made or
    // its mode changed.
    var descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
    let writable = descriptor >= 0
    if descriptor < 0 && errno != ELOOP {
      // Another account's lock file: it's opened read-only to take the lock.
      descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    }
    guard descriptor >= 0 else {
      throw CacheError(
        "can't open the download cache's lock \(path): \(String(cString: strerror(errno)))")
    }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
      close(descriptor)
      throw CacheError("the download cache's lock \(path) isn't a file")
    }
    // Readable by every account, so theirs can take it; only the owner may say so.
    if info.st_uid == geteuid() { fchmod(descriptor, 0o644) }
    let deadline = ContinuousClock.now + lockTimeout
    var told = false
    // A holder writes itself into the file just after it takes the lock, so a waiter that
    // finds none reads it again a few times before it tells without one.
    var unnamed = 0
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      guard errno == EWOULDBLOCK || errno == EINTR else {
        close(descriptor)
        throw CacheError("can't lock \(path): \(String(cString: strerror(errno)))")
      }
      guard ContinuousClock.now < deadline else {
        close(descriptor)
        throw CacheError(
          "another build has been downloading \(checksum) for over \(lockTimeout.components.seconds / 60) minutes (it holds \(path)): gave up waiting for it"
        )
      }
      if !told {
        let holder = Self.runningHolder(descriptor)
        if holder != nil || unnamed >= Self.holderReads {
          told = true
          onWaiting(holder)
        }
        unnamed += 1
      }
      do {
        try await Task.sleep(for: .milliseconds(100))
      } catch {
        close(descriptor)
        throw error
      }
    }
    if writable, let holder {
      StoreLock.write(holder: holder, to: descriptor)
      return HeldLock(descriptor: descriptor, wroteHolder: true)
    }
    return HeldLock(descriptor: descriptor)
  }

  /// How many times a waiter reads a lock's file for its holder, 100 ms apart, before it
  /// tells its wait without one.
  static let holderReads = 3

  /// The holder a lock's file records, while its process is running; nil otherwise.
  static func runningHolder(_ descriptor: Int32) -> LockHolder? {
    guard let holder = StoreLock.readHolder(descriptor) else { return nil }
    if kill(holder.pid, 0) != 0 && errno == ESRCH { return nil }
    return holder
  }

  /// A new partial file's name in a root.
  package func partial(_ checksum: Checksum, in root: URL) -> URL {
    root.appending(path: ".partial-\(checksum.sha256)-\(UUID().uuidString)")
  }

  /// Moves a checked partial file into place, never replacing one there. Returns the file
  /// in place, or nil when one appeared meanwhile: that one is kept in the cache, and the
  /// partial left where it is for the caller, who checked it, to use and throw away.
  package func put(_ partial: URL, as checksum: Checksum, in root: URL) throws -> URL? {
    let file = root.appending(path: checksum.sha256)
    chmod(partial.path(percentEncoded: false), 0o644)
    if renamex_np(
      partial.path(percentEncoded: false), file.path(percentEncoded: false),
      UInt32(RENAME_EXCL)) != 0
    {
      let failure = errno
      guard failure == EEXIST else {
        try? FileManager.default.removeItem(at: partial)
        throw CacheError(
          "can't put \(checksum) in the download cache: \(String(cString: strerror(failure)))")
      }
      return nil
    }
    return file
  }
}

/// Which shared folders have been made and checked in this process, and whether each
/// can be used: done once, on first use.
enum SharedFolders {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var results: [String: Bool] = [:]

  static func prepared(_ folder: URL, uid: uid_t) -> Bool {
    lock.withLock {
      let key = "\(uid) \(DownloadCache.plain(folder))"
      if let known = results[key] { return known }
      let usable = DownloadCache.prepareShared(folder, uid: uid)
      results[key] = usable
      return usable
    }
  }
}

/// A hash's lock, held until released.
package final class HeldLock: Sendable {
  let descriptor: Int32
  /// Whether it wrote its holder, which it empties as it lets go.
  let wroteHolder: Bool

  init(descriptor: Int32, wroteHolder: Bool = false) {
    self.descriptor = descriptor
    self.wroteHolder = wroteHolder
  }

  deinit {
    if wroteHolder { ftruncate(descriptor, 0) }
    flock(descriptor, LOCK_UN)
    close(descriptor)
  }
}

/// The download cache couldn't be used.
package struct CacheError: Error, CustomStringConvertible {
  package var description: String
  init(_ description: String) { self.description = description }
}
