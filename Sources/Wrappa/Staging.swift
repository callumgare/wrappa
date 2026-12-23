import Foundation
import Synchronization
import WrappaCoreInstructions
import WrappaExecutor

/// Where a build's work and its staging go, in the caches folder
/// (docs/internals/building.md § "Staging"):
///
/// - `builds/<build id>/`, where the build's trees are built, beside the layer cache, so
///   restoring a layer is a clone;
/// - `staging/<build id>/`, the staging folder of a build with no destination;
/// - `staging-index/<build id>`, a file holding the path of the build's staging folder,
///   which is also its lock: `flock`ed while the build or its `StagedApp` lives.
struct StagingPlaces: Sendable {
  let caches: URL
  /// The roots' temporary folder, where builds' session folders are: an abandoned build's
  /// is looked in for what it left running. Nil, only the caches are.
  var temporary: URL?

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

  /// Where folders go to be removed in the background: renamed in, which is as quick as
  /// a rename, then removed.
  var removing: URL { caches.appending(path: "removing", directoryHint: .isDirectory) }

  /// How old an index entry must be before it can be taken as abandoned: one younger may
  /// be a build's that has made it but not locked it yet.
  static let youngestAbandonedEntry: TimeInterval = 5
  /// How old a folder in `staging/` or `builds/` with no index entry must be before it's
  /// removed.
  static let youngestUnindexedFolder: TimeInterval = 60

  /// Whether a name is a build id as wrappa makes them: a UUID, in lowercase.
  static func isBuildID(_ name: String) -> Bool {
    UUID(uuidString: name) != nil && name == name.lowercased()
  }

  /// Removes the staging and build folders a build that ended without removing them
  /// left: each whose index entry's lock is free, or that has no index entry
  /// (docs/swift-api.md § "Staging" - one a crash left is removed by the next
  /// `Wrappa.init`). An entry whose lock is held is a live build's, or a live
  /// `StagedApp`'s, and is left alone; so is one that's empty or only a few seconds
  /// old, which may be a build's not locked yet.
  ///
  /// Nothing is removed on the caller's thread (docs/swift-api.md - none blocks the main
  /// actor): the folders in the caches are renamed aside, into `removing/`, and removed
  /// in the background; a folder beside a destination is removed in the background with
  /// its entry's lock held, the entry unlinked after it, so a process that ends first
  /// leaves it for the next `Wrappa.init`.
  func removeAbandoned() {
    let manager = FileManager.default
    let now = Date()
    var beside: [Abandoned] = []
    let entries =
      (try? manager.contentsOfDirectory(atPath: index.path(percentEncoded: false))) ?? []
    for id in entries where !id.hasPrefix(".") {
      let entry = indexEntry(id)
      let descriptor = open(entry.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
      guard descriptor >= 0 else { continue }
      var info = stat()
      guard fstat(descriptor, &info) == 0, info.st_size > 0,
        now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) >= Self.youngestAbandonedEntry,
        flock(descriptor, LOCK_EX | LOCK_NB) == 0
      else {
        close(descriptor)
        continue
      }
      let recorded = (try? String(contentsOf: entry, encoding: .utf8))?
        .trimmingCharacters(in: .newlines)
      var folder: URL?
      if let recorded, !recorded.isEmpty {
        let named = URL(fileURLWithPath: recorded, isDirectory: true)
        // Only a folder that's a staging folder, so an index entry can't remove anything else.
        if named.lastPathComponent.contains(Self.besideMarker) { folder = named }
      }
      putAside(stagingFolder(id))
      beside.append(Abandoned(id: id, descriptor: descriptor, entry: entry, folder: folder))
    }
    // A folder with no index entry was never locked, or its entry is gone: its build has
    // ended. A live build writes its entry before it makes either folder; only a folder
    // named as wrappa names a build's, and a minute old, is taken.
    for parent in [staging, builds] {
      let names =
        (try? manager.contentsOfDirectory(atPath: parent.path(percentEncoded: false))) ?? []
      for name in names where Self.isBuildID(name) {
        let folder = parent.appending(path: name, directoryHint: .isDirectory)
        let modified =
          (try? manager.attributesOfItem(atPath: folder.path(percentEncoded: false)))?[
            .modificationDate] as? Date
        guard let modified, now.timeIntervalSince(modified) >= Self.youngestUnindexedFolder,
          !manager.fileExists(atPath: indexEntry(name).path(percentEncoded: false))
        else { continue }
        putAside(folder)
      }
    }
    let removing = self.removing
    let pending = beside
    guard
      !pending.isEmpty
        || !((try? manager.contentsOfDirectory(atPath: removing.path(percentEncoded: false)))?
          .isEmpty ?? true)
    else { return }
    let places = self
    BackgroundRemoval.start {
      for abandoned in pending {
        let (id, descriptor, entry) = (abandoned.id, abandoned.descriptor, abandoned.entry)
        let folder = abandoned.folder
        // docs/swift-api.md § "Staging" - what a build that ended mid-way left running is
        // stopped, and what it attached detached, before its work folder is moved: once
        // moved, its containers' markers aren't where its processes' sandboxes name them.
        await BuildWatch.stopAll(places.folders(of: id))
        places.putAside(places.work(id))
        if let folder { try? AppTree.removeTree(folder) }
        unlink(entry.path(percentEncoded: false))
        close(descriptor)
      }
      // Whatever is in removing/, this process's and what one that ended left.
      try? AppTree.removeTree(removing)
    }
  }

  /// A build found abandoned: its id, its index entry, open and locked, and the staging
  /// folder beside a destination it names, if any.
  struct Abandoned: Sendable {
    var id: String
    var descriptor: Int32
    var entry: URL
    var folder: URL?
  }

  /// Where a build kept what it started and attached.
  func folders(of id: String) -> BuildWatch.Folders {
    BuildWatch.Folders(
      work: work(id),
      session: temporary.map { BuildSession.folder(temporary: $0, build: id) }
        ?? work(id).appending(path: "no-session", directoryHint: .isDirectory))
  }

  /// Renames a folder into `removing/`, under a name of its own, to be removed there.
  func putAside(_ folder: URL) {
    let path = folder.path(percentEncoded: false).trimmingSlash
    var info = stat()
    guard lstat(path, &info) == 0 else { return }
    try? FileManager.default.createDirectory(at: removing, withIntermediateDirectories: true)
    let aside = removing.appending(path: UUID().uuidString.lowercased())
      .path(percentEncoded: false)
    if rename(path, aside) != 0 {
      // Not on the caches' volume, or not movable: removed where it is, in the background.
      BackgroundRemoval.start { try? AppTree.removeTree(folder) }
    }
  }
}

/// Removals that run in the background, off the caller's thread: abandoned staging, and a
/// `StagedApp` dropped without being installed or discarded. A process about to exit
/// waits for them with `wrappa.layers.waitForPruning()`; one that doesn't leaves the rest
/// for the next `Wrappa.init`.
enum BackgroundRemoval {
  private static let pending = Mutex<[UUID: Task<Void, Never>]>([:])

  static func start(_ work: @escaping @Sendable () async -> Void) {
    let id = UUID()
    pending.withLock { tasks in
      tasks[id] = Task.detached(priority: .utility) {
        await work()
        _ = pending.withLock { $0.removeValue(forKey: id) }
      }
    }
  }

  /// Waits until every removal started, and any started meanwhile, has finished.
  static func waitForAll() async {
    while let task = pending.withLock({ $0.values.first }) { await task.value }
  }
}

/// A build's staging lock: its index entry, held open and `flock`ed while the build or
/// its `StagedApp` lives, recording where its staging folder is
/// (docs/internals/building.md § "Staging" - each staging folder holds a lock while its build or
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
    self.descriptor = try Self.take(places.indexEntry(id).path(percentEncoded: false))
    try record(folder)
  }

  /// Opens the entry, making it, and locks it. Another process's `removeAbandoned` may
  /// have opened it, locked it and unlinked it between the open and the lock, so the file
  /// locked must still be the one at the path, as a layer's lock checks; otherwise it's
  /// opened again.
  private static func take(_ path: String) throws -> Int32 {
    while true {
      let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
      guard descriptor >= 0 else { throw POSIXError.current }
      if flock(descriptor, LOCK_EX) != 0 {
        let failure = errno
        close(descriptor)
        if failure == EINTR { continue }
        throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
      }
      var opened = stat()
      var atPath = stat()
      if fstat(descriptor, &opened) == 0, stat(path, &atPath) == 0,
        opened.st_dev == atPath.st_dev, opened.st_ino == atPath.st_ino
      {
        return descriptor
      }
      // Unlinked, or replaced, since it was opened: opened again.
      close(descriptor)
    }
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
