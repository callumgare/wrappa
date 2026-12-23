import Darwin
import Foundation
import Synchronization
import Testing
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@testable import WrappaExecutor

/// A download in progress holds its hash's lock, and writes its holder into the lock's
/// file in a store's lock's form, so a build waiting for it can say who it waits for.
/// @see docs/building/what-builds-keep.md § "The download cache" - the build holding that lock writes its holder into the lock's file, in the form a store's lock's holder takes: pid, kind "build", app, name and since
@Suite struct DownloadLockHolderTests {
  let root: URL

  init() throws {
    root =
      testTemporaryDirectory
      .appending(path: "wrappa-dl-lock-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  /// The lock's file, as JSON.
  func holderRecorded(at file: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: file)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  /// @see docs/internals/building.md § "A store's lock file" - the holder is a JSON object written over the file's contents once it's locked: pid, kind, app, name, since, written as RFC 3339 does
  @Test func aHashsLockFileRecordsItsHolder() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let cache = DownloadCache.isolated(at: root)
    let downloads = try #require(cache.writableRoot(for: sum))
    let held = try await cache.lock(
      sum, in: downloads, holder: .build("com.example.drift", name: "Drift"))
    let recorded = try holderRecorded(at: downloads.appending(path: ".locks/\(sum.sha256)"))
    #expect((recorded["pid"] as? NSNumber)?.int32Value == getpid())
    #expect(recorded["kind"] as? String == "build")
    #expect(recorded["app"] as? String == "com.example.drift")
    #expect(recorded["name"] as? String == "Drift")
    let since = try #require(recorded["since"] as? String)
    #expect(since.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?([+-]\d\d:\d\d|Z)/) != nil)
    withExtendedLifetime(held) {}
  }

  /// A second build that needs the same file is told who holds its lock, as the file
  /// records it, then takes the lock once it's let go.
  /// @see docs/formats/events.md § "Locks" - a holder is the holder the lock's file records, {pid, kind, app, name?, since}
  @Test(.timeLimit(.minutes(1)))
  func aWaiterIsToldWhoHoldsTheLock() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let cache = DownloadCache.isolated(at: root)
    let downloads = try #require(cache.writableRoot(for: sum))
    let first = LockHolder.build("com.example.first", name: "First")
    var held: HeldLock? = try await cache.lock(sum, in: downloads, holder: first)
    let told = Mutex<[LockHolder?]>([])
    let waiting = Task {
      _ = try await cache.lock(
        sum, in: downloads, holder: .build("com.example.second"),
        onWaiting: { holder in told.withLock { $0.append(holder) } })
    }
    while told.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(20)) }
    held = nil
    _ = held
    try await waiting.value
    let holders = told.withLock { $0 }
    #expect(holders.count == 1, "told of the wait once: \(holders)")
    let holder = try #require(holders.first.flatMap { $0 })
    #expect(holder.pid == getpid())
    #expect(holder.kind == .build)
    #expect(holder.app == "com.example.first")
    #expect(holder.name == "First")
    #expect(holder.since == first.since)
  }

  /// A lock whose file records no holder (another account's, or one taken for a moment)
  /// is waited for all the same; the waiter is told of no holder.
  /// @see docs/formats/events.md § "Locks" - it's absent when the file records none
  @Test(.timeLimit(.minutes(1)))
  func aWaiterIsToldOfNoHolderWhenTheFileRecordsNone() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let cache = DownloadCache.isolated(at: root)
    let downloads = try #require(cache.writableRoot(for: sum))
    let file = downloads.appending(path: ".locks/\(sum.sha256)")
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Held as another program would, writing nothing in it.
    let descriptor = open(file.path(percentEncoded: false), O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
    try #require(descriptor >= 0)
    #expect(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
    let told = Mutex<[LockHolder?]>([])
    let waiting = Task {
      _ = try await cache.lock(
        sum, in: downloads, holder: .build("com.example.second"),
        onWaiting: { holder in told.withLock { $0.append(holder) } })
    }
    while told.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(20)) }
    flock(descriptor, LOCK_UN)
    close(descriptor)
    try await waiting.value
    #expect(told.withLock { $0 }.count == 1)
    #expect(told.withLock { $0 }.first == .some(nil))
  }

  /// The downloader reports the wait for another build's download of the same file, with
  /// its checksum and holder, then that it took the lock; finding the file in the cache
  /// once the other build is done, it uses it.
  /// @see docs/formats/events.md § "The builder's events" - lock-waiting: a lock another holds: a store's, or a download another build is making
  @Test(.timeLimit(.minutes(1)))
  func theDownloaderReportsAWaitForAnotherBuildsDownload() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let body = "drift\n"
    let sum = checksum(of: body)
    let caches = root.appending(path: "caches")
    let cache = DownloadCache.isolated(at: caches)
    let downloads = try #require(cache.writableRoot(for: sum))
    let other = LockHolder.build("com.example.other", name: "Other")
    var held: HeldLock? = try await cache.lock(sum, in: downloads, holder: other)
    let waits = Mutex<[(Checksum, LockHolder?)]>([])
    let taken = Mutex<[Checksum]>([])
    var downloader = Downloader(
      cache: .isolated(at: caches), access: Access(), userAgent: "wrappa/test")
    downloader.holder = .build("com.example.drift", name: "Drift")
    downloader.onLockWaiting = { sum, holder in waits.withLock { $0.append((sum, holder)) } }
    downloader.onLockTaken = { sum in taken.withLock { $0.append(sum) } }
    let target = root.appending(path: "out/drift.txt")
    let downloading = Task {
      // Never fetched: the other build puts the file in the cache before letting go.
      try await downloader.download(
        "http://127.0.0.1:9/drift.txt", checksum: sum, mirrors: [], to: target,
        scratch: root.appending(path: "scratch"))
    }
    while waits.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(20)) }
    try Data(body.utf8).write(to: downloads.appending(path: sum.sha256))
    held = nil
    _ = held
    #expect(try await downloading.value == sum)
    let wait = try #require(waits.withLock { $0 }.first)
    #expect(wait.0 == sum)
    #expect(wait.1?.app == "com.example.other")
    #expect(wait.1?.name == "Other")
    #expect(taken.withLock { $0 } == [sum])
    #expect(try String(contentsOf: target, encoding: .utf8) == body)
  }
}
