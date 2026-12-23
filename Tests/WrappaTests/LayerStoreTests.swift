import Darwin
import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// A layer store in a folder of its own, and an app folder to keep in it.
private func store(_ name: String) throws -> (LayerStore, URL) {
  let folder = try temporaryFolder("layers-\(name)")
  let app = folder.appending(path: "work/Built.app", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(
    at: app.appending(path: "Contents/Resources"), withIntermediateDirectories: true)
  try Data("hello\n".utf8).write(to: app.appending(path: "Contents/Resources/a.txt"))
  return (LayerStore(root: folder.appending(path: "layers", directoryHint: .isDirectory)), folder)
}

/// Sets when a layer was last used.
private func used(_ store: LayerStore, _ key: String, at date: Date) throws {
  try FileManager.default.setAttributes(
    [.modificationDate: date],
    ofItemAtPath: store.folder(key).appending(path: "used").path(percentEncoded: false))
}

/// Keeps a layer whose record says it's `size` bytes.
private func keep(_ store: LayerStore, _ app: URL, _ key: String, size: Int64? = nil) throws {
  try store.keep(app, key: key, record: ["inputs": ["n": .string(key)]])
  if let size {
    let file = store.folder(key).appending(path: "layer.json")
    var record = store.record(key)?.objectValue ?? [:]
    record["size"] = .number(Double(size))
    try Data(JSONValue.object(record).jsonText.utf8).write(to: file)
  }
}

/// The layer cache's store on disk: keeping, restoring, locks and pruning.
@Suite struct LayerStoreTests {
  /// @see docs/building/what-builds-keep.md § "Layers" - pruned by use: layers unused for 30
  /// days, then the least recently used beyond 40 GB, are removed
  @Test func prunesThoseUnusedForLongerThanTheAge() throws {
    let (store, folder) = try store("age")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "work/Built.app")
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    for key in ["old", "recent"] { try keep(store, app, key) }
    try used(store, "old", at: now.addingTimeInterval(-31 * 86_400))
    try used(store, "recent", at: now.addingTimeInterval(-29 * 86_400))
    let removed = try store.prune(maxAge: 30 * 86_400, maxSize: nil, now: now)
    #expect(removed == ["old"])
    #expect(!store.has("old"))
    #expect(store.has("recent"))
  }

  /// @see docs/building/what-builds-keep.md § "Layers" - pruned by use: layers unused for 30
  /// days, then the least recently used beyond 40 GB, are removed
  @Test func prunesTheLeastRecentlyUsedBeyondTheSize() throws {
    let (store, folder) = try store("size")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "work/Built.app")
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    for (offset, key) in ["a", "b", "c"].enumerated() {
      try keep(store, app, key, size: 100)
      try used(store, key, at: now.addingTimeInterval(Double(offset - 10) * 60))
    }
    // 300 bytes in all, 150 allowed: the two least recently used go.
    let removed = try store.prune(maxAge: nil, maxSize: 150, now: now)
    #expect(removed == ["a", "b"])
    #expect(store.entries().map(\.key) == ["c"])
  }

  /// @see docs/building/what-builds-keep.md § "Layers" - never one a build is using
  @Test func neverPrunesOrRemovesALayerInUse() throws {
    let (store, folder) = try store("in-use")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "work/Built.app")
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    try keep(store, app, "held")
    try used(store, "held", at: now.addingTimeInterval(-365 * 86_400))
    let lease = try #require(try store.lock("held", exclusive: false))
    #expect(try store.prune(maxAge: 1, maxSize: 0, now: now).isEmpty)
    #expect(try store.remove("held") == false)
    #expect(try store.removeAll() == ["held"])
    #expect(store.has("held"))
    // Two builds may use one layer at once.
    let another = try store.lock("held", exclusive: false, wait: false)
    #expect(another != nil)
    another?.release()
    lease.release()
    #expect(try store.remove("held"))
    #expect(!store.has("held"))
  }

  /// @see docs/building/what-builds-keep.md § "Layers" - a layer is put in place whole, under
  /// a lock on its key, so none is ever taken half made
  @Test func aLayerIsPutInPlaceWhole() async throws {
    let (store, folder) = try store("whole")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "work/Built.app")
    // While another holds the key's lock, putting one in place, this copy is thrown away
    // rather than waited with, and nothing is there to find, half made or not.
    let held = try #require(try store.lock("k", exclusive: true))
    #expect(try store.keep(app, key: "k", record: [:]) == nil)
    #expect(!store.has("k"))
    #expect(
      !FileManager.default.fileExists(atPath: store.folder("k").path(percentEncoded: false)))
    held.release()
    #expect(try store.keep(app, key: "k", record: [:]) != nil)
    #expect(store.has("k"))
    // A clone that fails partway leaves nothing behind, not even its scratch folder.
    var failing = store
    failing.clone = { _, _ in
      errno = EIO
      return -1
    }
    #expect(throws: LayerError.self) { try failing.keep(app, key: "broken", record: [:]) }
    #expect(!store.has("broken"))
    let names = try FileManager.default.contentsOfDirectory(
      atPath: store.root.path(percentEncoded: false))
    #expect(!names.contains { $0.hasPrefix(".tmp-") || $0 == "broken" })
  }

  /// @see docs/building/what-builds-keep.md § "Layers" - restoring clones (clonefile); across
  /// volumes the layer is copied
  @Test func copiesWhereItCantClone() throws {
    let (store, folder) = try store("volumes")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "work/Built.app")
    var across = store
    across.clone = { _, _ in
      errno = EXDEV
      return -1
    }
    #expect(try across.keep(app, key: "k", record: [:]) == .copied)
    let restored = folder.appending(path: "restored/Built.app")
    try FileManager.default.createDirectory(
      at: restored.deletingLastPathComponent(), withIntermediateDirectories: true)
    #expect(try across.restore("k", to: restored) == .copied)
    #expect(
      try String(contentsOf: restored.appending(path: "Contents/Resources/a.txt"), encoding: .utf8)
        == "hello\n")
    // Where it can, it clones.
    let cloned = folder.appending(path: "cloned/Built.app")
    try FileManager.default.createDirectory(
      at: cloned.deletingLastPathComponent(), withIntermediateDirectories: true)
    #expect(try store.restore("k", to: cloned) == .cloned)
  }

  /// A build restoring a key holds it shared for its whole run; another keeping a layer
  /// for that key never waits for it, as the layer is there.
  /// @see docs/internals/building.md § "A layer's folder" - a layer is renamed into place
  /// under an exclusive lock on its key
  @Test(.timeLimit(.minutes(1)))
  func keepingNeverWaitsForABuildUsingTheKey() throws {
    let (store, folder) = try store("leased")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "work/Built.app")
    let lease = try #require(try store.lock("k", exclusive: false))
    defer { lease.release() }
    #expect(try store.keep(app, key: "k", record: [:]) == nil)
    let names = try FileManager.default.contentsOfDirectory(
      atPath: store.root.path(percentEncoded: false))
    #expect(!names.contains { $0.hasPrefix(".tmp-") })
  }

  /// A layer half made is cleared once the process making it has gone, never while it
  /// runs, however long its copy takes; one half removed is cleared at once.
  @Test func leftoversAreClearedOnlyOnceTheirMakerIsGone() async throws {
    let (store, folder) = try store("leftovers")
    defer { FixtureTree.remove(folder) }
    let manager = FileManager.default
    // A pid that's gone: a child that has exited and been reaped.
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    try child.run()
    #expect(await waitForExit(child, timeout: .seconds(30)) != nil)
    let gone = child.processIdentifier
    let old = Date(timeIntervalSinceNow: -7200)
    for name in [".tmp-\(getpid())-live", ".tmp-\(gone)-dead", ".trash-x", ".tmp-legacy"] {
      let made = store.root.appending(path: name)
      try manager.createDirectory(at: made, withIntermediateDirectories: true)
      try manager.setAttributes(
        [.modificationDate: old], ofItemAtPath: made.path(percentEncoded: false))
    }
    try store.prune(maxAge: nil, maxSize: nil)
    let names = Set(try manager.contentsOfDirectory(atPath: store.root.path(percentEncoded: false)))
    #expect(names.contains(".tmp-\(getpid())-live"))
    #expect(!names.contains(".tmp-\(gone)-dead"))
    #expect(!names.contains(".trash-x"))
    #expect(!names.contains(".tmp-legacy"))
  }

  /// docs/cli/clean.md § "wrappa clean layers"
  @Test func removingAllClearsTheLocksFiles() throws {
    let (store, folder) = try store("remove-all")
    defer { FixtureTree.remove(folder) }
    let app = folder.appending(path: "work/Built.app")
    try keep(store, app, "a")
    store.recordStep(["file": "/a.wap"], stage: nil, before: "k", ["key": "a"])
    store.noteRun("r")
    // An older cache's records, in a folder of their own.
    let slots = store.root.appending(path: "slots/a")
    try FileManager.default.createDirectory(at: slots, withIntermediateDirectories: true)
    let locks = store.root.appending(path: ".locks")
    #expect(
      FileManager.default.fileExists(atPath: locks.appending(path: "a").path(percentEncoded: false))
    )
    #expect(try store.removeAll().isEmpty)
    #expect(!store.has("a"))
    #expect(
      !FileManager.default.fileExists(
        atPath: locks.appending(path: "a").path(percentEncoded: false)))
    #expect(store.stepRecord(["file": "/a.wap"], stage: nil, before: "k") == nil)
    #expect(!store.hasStepRecords(["file": "/a.wap"]))
    #expect(!store.reachedRun("r"))
    #expect(store.reachedRuns().isEmpty)
    #expect(
      !FileManager.default.fileExists(
        atPath: store.root.appending(path: "slots").path(percentEncoded: false)))
  }

  /// docs/internals/building.md § "The record of run keys" - a run key no build has reached for
  /// as long as an unused layer is kept (30 days) is removed, and wrappa clean layers removes
  /// every one
  /// docs/internals/building.md § "The record of the step after each key" - the record is kept
  /// beside the layer cache, and pruned with it
  @Test func recordsOfEarlierBuildsArePrunedWhenUnreachedFor30Days() throws {
    let (store, folder) = try store("records")
    defer { FixtureTree.remove(folder) }
    let now = Date()
    let build: JSONValue = ["file": "/a.wap", "target": .null]
    store.noteRun("old")
    store.noteRun("recent")
    store.recordStep(build, stage: "game", before: "old", ["key": "x"])
    store.recordStep(build, stage: "game", before: "recent", ["key": "y"])
    let other: JSONValue = ["file": "/b.wap", "target": .null]
    store.recordStep(other, stage: nil, before: "old", ["key": "z"])
    func age(_ relative: String) throws {
      try FileManager.default.setAttributes(
        [.modificationDate: now.addingTimeInterval(-31 * 86_400)],
        ofItemAtPath: store.root.appending(path: relative).path(percentEncoded: false))
    }
    try age("runs/old")
    let steps = store.root.appending(path: "steps")
    for name in try FileManager.default.subpathsOfDirectory(
      atPath: steps.path(percentEncoded: false)) where name.hasSuffix(".json")
    {
      let record = try JSONDecoder().decode(
        JSONValue.self, from: Data(contentsOf: steps.appending(path: name)))
      if record["key"] != "y" { try age("steps/\(name)") }
    }
    // Noting a run key again, or touching a step's record, marks it reached now.
    store.noteRun("recent")
    store.touchStep(build, stage: "game", before: "recent")
    try store.prune(maxAge: 30 * 86_400, maxSize: nil, now: now)
    #expect(!store.reachedRun("old"))
    #expect(store.reachedRun("recent"))
    #expect(store.reachedRuns() == ["recent"])
    #expect(store.stepRecord(build, stage: "game", before: "old") == nil)
    #expect(store.stepRecord(build, stage: "game", before: "recent")?["key"] == "y")
    // A build whose every record is pruned has nothing left to compare with.
    #expect(!store.hasStepRecords(other))
    #expect(store.hasStepRecords(build))
  }

  /// Clearing the cache removes every lock's file no one holds, a layer's or not, and
  /// leaves one that's held.
  /// docs/cli/clean.md § "wrappa clean layers"
  @Test func removingAllClearsEveryFreeLocksFile() throws {
    let (store, folder) = try store("remove-all-locks")
    defer { FixtureTree.remove(folder) }
    let locks = store.root.appending(path: ".locks")
    func exists(_ name: String) -> Bool {
      FileManager.default.fileExists(
        atPath: locks.appending(path: name).path(percentEncoded: false))
    }
    // A lock taken for a layer never kept, and one still held.
    try #require(try store.lock("never-kept", exclusive: true)).release()
    let held = try #require(try store.lock("held", exclusive: false))
    #expect(exists("never-kept") && exists("held"))
    #expect(try store.removeAll().isEmpty)
    #expect(!exists("never-kept"))
    #expect(exists("held"))
    held.release()
  }

  /// A lock taken on a file that was removed while it waited is taken again on the file
  /// now at the path, so two never each hold "the" key's lock.
  @Test(.timeLimit(.minutes(1)))
  func aLockWhoseFileWasRemovedIsTakenAgain() async throws {
    let (store, folder) = try store("lock-unlinked")
    defer { FixtureTree.remove(folder) }
    let path = store.root.appending(path: ".locks/k").path(percentEncoded: false)
    let first = try #require(try store.lock("k", exclusive: true))
    // The second waits on a thread of its own: a lock's wait blocks its thread, and a
    // task's would hold one of the cooperative pool's few, which the rest of this test
    // (and every test running beside it) needs.
    let waiting = Task {
      try await withCheckedThrowingContinuation { continuation in
        Thread { continuation.resume(with: Result { try store.lock("k", exclusive: true) }) }
          .start()
      }
    }
    // Once the second has opened the file (two descriptors on it, the first's and its
    // own) and waits on it, remove the file while it's held.
    var info = stat()
    #expect(stat(path, &info) == 0)
    let inode = info.st_ino
    try await waitUntil("the second lock has opened the file") {
      Self.descriptors(on: inode) >= 2
    }
    unlink(path)
    first.release()
    let second = try #require(try await waiting.value)
    // Held on the file at the path: a third can't take it.
    #expect(try store.lock("k", exclusive: true, wait: false) == nil)
    second.release()
  }

  /// How many of this process's descriptors are open on the file with `inode`.
  static func descriptors(on inode: UInt64) -> Int {
    let me = getpid()
    let size = proc_pidinfo(me, PROC_PIDLISTFDS, 0, nil, 0)
    guard size > 0 else { return 0 }
    var fds = [proc_fdinfo](
      repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 16)
    let filled = fds.withUnsafeMutableBytes {
      proc_pidinfo(me, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
    }
    var count = 0
    for fd in fds.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.stride)
    where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
      var vnode = vnode_fdinfowithpath()
      let wanted = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
      if proc_pidfdinfo(me, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &vnode, wanted) == wanted,
        vnode.pvip.vip_vi.vi_stat.vst_ino == inode
      {
        count += 1
      }
    }
    return count
  }
}
