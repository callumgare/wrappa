import Darwin
import Foundation

extension LayerStore {
  /// Whether an open file is still the one at a path: the same device and inode.
  static func isStillAt(_ path: String, _ descriptor: Int32) -> Bool {
    var opened = stat()
    var there = stat()
    return fstat(descriptor, &opened) == 0 && stat(path, &there) == 0
      && opened.st_dev == there.st_dev && opened.st_ino == there.st_ino
  }

  /// Removes every lock's file in `.locks` no one holds: each is taken exclusively,
  /// without waiting, and unlinked while held, so one a build holds, or is waiting on, stays.
  func removeFreeLocks() {
    let locks = root.appending(path: ".locks", directoryHint: .isDirectory)
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: locks.path(percentEncoded: false)))
      ?? []
    for name in names {
      let path = locks.appending(path: name).path(percentEncoded: false)
      let descriptor = open(path, O_RDWR | O_CLOEXEC)
      guard descriptor >= 0 else { continue }
      defer { close(descriptor) }
      guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { continue }
      if Self.isStillAt(path, descriptor) { unlink(path) }
    }
  }
}
