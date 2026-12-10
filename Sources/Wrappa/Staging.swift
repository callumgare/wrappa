import Foundation
import WrappaCoreInstructions

/// Where a build's work and its staging go, in the caches folder
/// (docs/swift-api.md § "Staging"):
///
/// - `builds/<build id>/`, where the build's trees are built, beside the layer cache, so
///   restoring a layer is a clone;
/// - `staging/<build id>/`, the staging folder of a build with no destination;
/// - `staging-index/<build id>`, a file holding the path of the build's staging folder,
///   which is also its lock: `flock`ed while the build or its `StagedApp` lives.
struct StagingPlaces: Sendable {
  let caches: URL

  var index: URL { caches.appending(path: "staging-index", directoryHint: .isDirectory) }
  var staging: URL { caches.appending(path: "staging", directoryHint: .isDirectory) }
  var builds: URL { caches.appending(path: "builds", directoryHint: .isDirectory) }

  func indexEntry(_ id: String) -> URL { index.appending(path: id) }
  func stagingFolder(_ id: String) -> URL {
    staging.appending(path: id, directoryHint: .isDirectory)
  }
  func work(_ id: String) -> URL { builds.appending(path: id, directoryHint: .isDirectory) }

  /// The staging folder beside a destination, hidden: `.<app name>.wrappa-staging-<id>`.
  static func beside(_ destination: URL, id: String) -> URL {
    destination.deletingLastPathComponent().appending(
      path: ".\(destination.lastPathComponent)\(besideMarker)\(id)", directoryHint: .isDirectory)
  }

  static let besideMarker = ".wrappa-staging-"

  /// Removes the staging and build folders a build that ended without removing them
  /// left: each whose index entry's lock is free, or that has no index entry
  /// (docs/swift-api.md § "Staging" - one a crash left is removed by the next
  /// `Wrappa.init`). An entry whose lock is held is a live build's, or a live
  /// `StagedApp`'s, and is left alone.
  func removeAbandoned() {
    let manager = FileManager.default
    let entries =
      (try? manager.contentsOfDirectory(atPath: index.path(percentEncoded: false))) ?? []
    for id in entries where !id.hasPrefix(".") {
      let entry = indexEntry(id)
      let descriptor = open(entry.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
      guard descriptor >= 0 else { continue }
      defer { close(descriptor) }
      guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { continue }
      let recorded = (try? String(contentsOf: entry, encoding: .utf8))?
        .trimmingCharacters(in: .newlines)
      if let recorded, !recorded.isEmpty {
        let folder = URL(fileURLWithPath: recorded, isDirectory: true)
        // Only a folder that's a staging folder, so an index entry can't remove anything else.
        if folder.lastPathComponent.contains(Self.besideMarker) {
          try? AppTree.removeTree(folder)
        }
      }
      try? AppTree.removeTree(stagingFolder(id))
      try? AppTree.removeTree(work(id))
      unlink(entry.path(percentEncoded: false))
    }
    // A folder with no index entry was never locked, or its entry is gone: its build has
    // ended. A live build writes its entry before it makes either folder.
    for parent in [staging, builds] {
      let names =
        (try? manager.contentsOfDirectory(atPath: parent.path(percentEncoded: false))) ?? []
      for name in names where !name.hasPrefix(".") {
        if !manager.fileExists(atPath: indexEntry(name).path(percentEncoded: false)) {
          try? AppTree.removeTree(parent.appending(path: name, directoryHint: .isDirectory))
        }
      }
    }
  }
}

/// A build's staging lock: its index entry, held open and `flock`ed while the build or
/// its `StagedApp` lives, recording where its staging folder is
/// (docs/swift-api.md § "Staging" - each staging folder holds a lock while its build or
/// `StagedApp` lives). The kernel releases it when the process ends, however it ends.
final class StagingLock: @unchecked Sendable {
  let id: String
  let places: StagingPlaces
  private let lock = NSLock()
  private var descriptor: Int32

  /// Takes the lock for a build, recording its staging folder.
  init(places: StagingPlaces, id: String, folder: URL) throws {
    self.id = id
    self.places = places
    try FileManager.default.createDirectory(at: places.index, withIntermediateDirectories: true)
    let path = places.indexEntry(id).path(percentEncoded: false)
    let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else { throw POSIXError.current }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      let error = POSIXError.current
      close(descriptor)
      throw error
    }
    self.descriptor = descriptor
    try record(folder)
  }

  /// Records where the staging folder is now, before it's made.
  func record(_ folder: URL) throws {
    try lock.withLock {
      let text = Array(folder.path(percentEncoded: false).utf8)
      guard descriptor >= 0, ftruncate(descriptor, 0) == 0,
        pwrite(descriptor, text, text.count, 0) == text.count
      else { throw POSIXError.current }
    }
  }

  /// Removes the index entry and lets go of the lock, once the folders it covers are gone.
  func release() {
    lock.withLock {
      guard descriptor >= 0 else { return }
      unlink(places.indexEntry(id).path(percentEncoded: false))
      close(descriptor)
      descriptor = -1
    }
  }

  deinit { release() }
}

extension FileManager {
  /// A clone of a file or folder, or a copy where it can't be cloned (across volumes).
  static func cloneOrCopy(_ source: URL, to target: URL) throws {
    let path = { (url: URL) in
      var text = url.path(percentEncoded: false)
      while text.count > 1, text.hasSuffix("/") { text.removeLast() }
      return text
    }
    if clonefile(path(source), path(target), 0) == 0 { return }
    let failure = errno
    guard [EXDEV, ENOTSUP, EINVAL, EPERM].contains(failure) else {
      throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
    }
    try? AppTree.removeTree(target)
    try FileManager.default.copyItem(at: source, to: target)
  }
}

extension POSIXError {
  /// The error `errno` names now.
  static var current: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
