import Foundation
import Synchronization

/// A launch's session folder, `$TMPDIR/<app id>/sessions/<id>/`: what lasts only as long
/// as the launch (its session stores, under `stores/`), and `session.lock`, held with
/// `flock` while the launch runs. Making it first removes the app's earlier sessions
/// whose lock no one holds, a launch a crash ended
/// (docs/wrappfile/stores.md § "Where each lives" - a launch's session).
package final class LaunchSessionFolder: Sendable {
  /// The session's id, a UUID.
  package let id: String
  /// The session's folder.
  package let folder: URL
  /// The open `session.lock`, `flock`ed; -1 once removed.
  private let descriptor: Mutex<Int32>

  /// The name of the lock in a session's folder.
  package static let lockName = "session.lock"

  /// Sweeps the app's abandoned sessions, then makes this launch's, named `id`, its lock
  /// held from before the folder has its name, so no sweep ever finds it without one.
  package init(app: String, roots: Roots, id: String = UUID().uuidString) throws {
    if let problem = StoreAppID.problem(app) {
      throw StoreError(.invalid, problem)
    }
    guard let folder = SessionOwner.launch(id).folder(app: app, roots: roots) else {
      throw StoreError(.invalid, "the launch's session id \(id) can't name a folder")
    }
    let sessions = folder.deletingLastPathComponent()
    Self.sweep(sessions)
    // Made under a hidden name, its lock taken, then renamed to its own: a sweep passes
    // over a hidden folder whose lock isn't there, or is held.
    try StoreLocation.makeFolder(sessions, key: id)
    let making = sessions.appending(path: ".making-\(id)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: making, withIntermediateDirectories: false)
    let lock = making.appending(path: Self.lockName).path(percentEncoded: false)
    let descriptor = open(lock, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else { throw StoreError.posix("couldn't make", lock) }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      let error = StoreError.posix("couldn't lock", lock)
      close(descriptor)
      throw error
    }
    guard rename(making.path(percentEncoded: false), folder.path(percentEncoded: false)) == 0
    else {
      let error = StoreError.posix("couldn't make", folder.path(percentEncoded: false))
      close(descriptor)
      try? FileManager.default.removeItem(at: making)
      throw error
    }
    self.id = id
    self.folder = folder
    self.descriptor = Mutex(descriptor)
  }

  deinit {
    remove()
  }

  /// Removes the folder, its session stores with it, then lets its lock go. Removing it
  /// again does nothing.
  package func remove() {
    descriptor.withLock { descriptor in
      guard descriptor >= 0 else { return }
      Self.removeAside(folder)
      close(descriptor)
      descriptor = -1
    }
  }

  /// Removes each session folder in `sessions` whose `session.lock` no one holds, one
  /// without a lock included, taking its lock while it's removed so another launch's
  /// sweep leaves it; a held one is a launch still running, and is left. A hidden one is
  /// one being made or removed: it's removed only if its lock is there and free.
  static func sweep(_ sessions: URL) {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: sessions.path(percentEncoded: false)))
      ?? []
    for name in names {
      let folder = sessions.appending(path: name, directoryHint: .isDirectory)
      let hidden = name.hasPrefix(".")
      if hidden && name.hasPrefix(".removing-") {
        // One a remove that was ended midway left.
        try? FileManager.default.removeItem(at: folder)
        continue
      }
      let lock = folder.appending(path: lockName).path(percentEncoded: false)
      let descriptor = open(lock, O_RDONLY | O_CLOEXEC)
      if descriptor < 0 {
        // No lock: nothing can hold it. A folder being made has a hidden name until
        // its lock is held.
        if !hidden, errno == ENOENT { removeAside(folder) }
        continue
      }
      defer { close(descriptor) }
      guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { continue }
      removeAside(folder)
    }
  }

  /// Renames a folder aside to a hidden sibling, which is atomic, then deletes it.
  static func removeAside(_ folder: URL) {
    let aside = folder.deletingLastPathComponent().appending(
      path: ".removing-\(folder.lastPathComponent)-\(UUID().uuidString)",
      directoryHint: .isDirectory)
    let moved = rename(folder.path(percentEncoded: false), aside.path(percentEncoded: false)) == 0
    try? FileManager.default.removeItem(at: moved ? aside : folder)
  }
}
