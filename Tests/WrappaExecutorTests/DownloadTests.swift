import CryptoKit
import Foundation
import Synchronization
import Testing
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaExecutor

func checksum(of text: String) -> Checksum {
  Checksum(sha256: SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined())!
}

/// @see docs/building/caching.md § "The download cache"
@Suite struct DownloadCacheTests {
  let root: URL
  let scratch: URL

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    scratch = root.appending(path: "scratch", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  func cache(uid: uid_t = getuid()) -> DownloadCache {
    var cache = DownloadCache.isolated(at: root)
    cache.uid = uid
    return cache
  }

  func seed(_ text: String, as sum: Checksum) throws -> URL {
    let folder = root.appending(path: "downloads", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: sum.sha256)
    try text.write(to: file, atomically: true, encoding: .utf8)
    return file
  }

  /// A file the account added itself is taken to be what its name says.
  @Test func anAccountsOwnFileIsUsedWhereItIsUnhashed() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let file = try seed("changed\n", as: sum)
    #expect(try cache().find(sum, scratch: scratch) == file)
  }

  /// Another account's file is cloned, and the clone hashed and used; one that doesn't
  /// match is set aside, and a new one goes in the account's own folder. (Another account
  /// is stood for by giving the cache another uid.)
  @Test func anotherAccountsFileIsClonedAndHashed() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let file = try seed("drift\n", as: sum)
    let other = cache(uid: getuid() + 1)
    let found = try #require(try other.find(sum, scratch: scratch))
    #expect(found != file)
    #expect(found.path.hasPrefix(scratch.path))
    // It's recorded as checked: the record holds the file's device, inode and time.
    let record = root.appending(path: "downloads-checked/\(sum.sha256)")
    #expect(FileManager.default.fileExists(atPath: record.path(percentEncoded: false)))

    let wrong = checksum(of: "something else\n")
    _ = try seed("not it\n", as: wrong)
    #expect(try other.find(wrong, scratch: scratch) == nil)
    #expect(other.writableRoot(for: wrong) == nil, "the only folder holds another's bad file")
  }

  /// A file already in place is never replaced; the partial one is left to the caller,
  /// who checked it, rather than the one there being used unchecked.
  @Test func putNeverReplaces() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let file = try seed("first\n", as: sum)
    let cache = cache()
    let downloads = root.appending(path: "downloads")
    let partial = cache.partial(sum, in: downloads)
    try "second\n".write(to: partial, atomically: true, encoding: .utf8)
    #expect(try cache.put(partial, as: sum, in: downloads) == nil)
    #expect(try String(contentsOf: file, encoding: .utf8) == "first\n")
    #expect(FileManager.default.fileExists(atPath: partial.path(percentEncoded: false)))
  }

  /// The account's own file with another name (a hard link another account could make)
  /// is hashed, not taken as it is.
  @Test func anOwnFileWithAnotherNameIsHashed() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let file = try seed("changed\n", as: sum)
    #expect(link(file.path, root.appending(path: "downloads/elsewhere").path) == 0)
    #expect(try cache().find(sum, scratch: scratch) == nil)
  }

  /// A file checked before is hashed again once its change time moves, though its
  /// modification time was put back.
  @Test func aCheckedFileChangedSinceIsHashedAgain() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let file = try seed("drift\n", as: sum)
    let other = cache(uid: getuid() + 1)
    #expect(try other.find(sum, scratch: scratch) != nil)
    var before = stat()
    #expect(lstat(file.path, &before) == 0)
    let handle = try FileHandle(forWritingTo: file)
    try handle.write(contentsOf: Data("dRIFT\n".utf8))
    try handle.close()
    var times = [before.st_atimespec, before.st_mtimespec]
    #expect(utimensat(AT_FDCWD, file.path, &times, 0) == 0)
    #expect(try other.find(sum, scratch: scratch) == nil)
  }

  /// A lock is never opened through a link planted in `.locks`, nor its target's mode
  /// changed.
  @Test func aLockIsNeverOpenedThroughALink() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let cache = cache()
    let downloads = try #require(cache.writableRoot(for: sum))
    let target = root.appending(path: "private.txt")
    try "mine\n".write(to: target, atomically: true, encoding: .utf8)
    chmod(target.path, 0o600)
    try FileManager.default.createSymbolicLink(
      at: downloads.appending(path: ".locks/\(sum.sha256)"), withDestinationURL: target)
    await #expect(throws: CacheError.self) { _ = try await cache.lock(sum, in: downloads) }
    let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions]
    #expect(mode as? Int == 0o600)
  }

  /// Waiting for another build's lock has a deadline.
  @Test func aLockIsWaitedForUntilADeadline() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    var cache = cache()
    cache.lockTimeout = .milliseconds(300)
    let downloads = try #require(cache.writableRoot(for: sum))
    let held = try await cache.lock(sum, in: downloads)
    await #expect(throws: CacheError.self) { _ = try await cache.lock(sum, in: downloads) }
    withExtendedLifetime(held) {}
  }

  /// The shared folder isn't used when it's a link, or others can write to it without
  /// the sticky bit; one another account made is used, its files all checked.
  @Test func theSharedFolderIsCheckedBeforeItsUsed() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let manager = FileManager.default
    let real = root.appending(path: "real", directoryHint: .isDirectory)
    try manager.createDirectory(at: real, withIntermediateDirectories: true)
    let linked = root.appending(path: "linked", directoryHint: .isDirectory)
    try manager.createSymbolicLink(at: linked, withDestinationURL: real)
    #expect(DownloadCache.trust(linked, uid: getuid()) == .refused)
    chmod(real.path, 0o777)
    #expect(DownloadCache.trust(real, uid: getuid()) == .refused)
    chmod(real.path, 0o1777)
    #expect(DownloadCache.trust(real, uid: getuid()) == .own)
    #expect(DownloadCache.trust(real, uid: getuid() + 1) == .othersCanRename)

    let account = root.appending(path: "account", directoryHint: .isDirectory)
    #expect(DownloadCache.standard(shared: linked, accountCaches: account).roots.count == 1)
    #expect(DownloadCache.standard(shared: real, accountCaches: account).roots.first == real)
  }

  /// A second build that needs the same file waits for the first's lock, and takes it
  /// once it's let go. That a held lock isn't taken is `aLockIsWaitedForUntilADeadline`'s,
  /// which no load can fake.
  @Test(.timeLimit(.minutes(1)))
  func aHashsLockIsWaitedFor() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let cache = cache()
    let downloads = try #require(cache.writableRoot(for: sum))
    var first: HeldLock? = try await cache.lock(sum, in: downloads)
    let released = Mutex(false)
    let waited = Task {
      _ = try await cache.lock(sum, in: downloads)
      return released.withLock { $0 }
    }
    try await Task.sleep(for: .milliseconds(300))
    released.withLock { $0 = true }
    first = nil
    _ = first
    #expect(try await waited.value, "the second lock was taken while the first was held")
  }
}

/// @see docs/building/caching.md § "The download cache" - downloading is polite.
@Suite struct DownloaderTests {
  let root: URL

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-dl-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: root.appending(path: "server"), withIntermediateDirectories: true)
  }

  func downloader(_ access: Access = Access()) -> Downloader {
    Downloader(
      cache: .isolated(at: root.appending(path: "caches")), access: access, userAgent: "wrappa/test"
    )
  }

  /// An interrupted download is resumed with `Range` where the server allows it.
  @Test func resumesWithRange() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let body = String(repeating: "0123456789", count: 200_000)
    try body.write(to: root.appending(path: "server/big.txt"), atomically: true, encoding: .utf8)
    let server = try await FixtureHTTPServer(serving: root)
    defer { server.stop() }
    server.setRoutes([
      "/big.txt": [
        .init(file: "server/big.txt", truncateAfter: 1_000_000), .init(file: "server/big.txt"),
      ]
    ])
    let target = root.appending(path: "out/big.txt")
    let got = try await downloader().download(
      "\(server.origin)/big.txt", checksum: checksum(of: body), mirrors: [], to: target,
      scratch: root.appending(path: "scratch"))
    #expect(got == checksum(of: body))
    #expect(try String(contentsOf: target, encoding: .utf8) == body)
    let requests = server.requests
    #expect(requests.count == 2)
    let resumedAt = Self.rangeStart(requests.last?.headers["range"])
    #expect(resumedAt.map { 0 < $0 && $0 <= 1_000_000 } == true)
    // The same file, as the first response named it, and its bytes as stored.
    #expect(requests.last?.headers["if-range"] == "\"2000000\"")
    #expect(requests.allSatisfy { $0.headers["accept-encoding"] == "identity" })
  }

  /// A 206 that doesn't start where the file ended isn't spliced on: the file is fetched
  /// again from the start.
  @Test func aPartFromElsewhereStartsAgain() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let body = String(repeating: "0123456789", count: 200_000)
    try body.write(to: root.appending(path: "server/big.txt"), atomically: true, encoding: .utf8)
    let server = try await FixtureHTTPServer(serving: root)
    defer { server.stop() }
    server.setRoutes([
      "/big.txt": [
        .init(file: "server/big.txt", truncateAfter: 1_000_000),
        .init(file: "server/big.txt", wrongRange: true), .init(file: "server/big.txt"),
      ]
    ])
    let target = root.appending(path: "out/big.txt")
    try await downloader().download(
      "\(server.origin)/big.txt", checksum: checksum(of: body), mirrors: [], to: target,
      scratch: root.appending(path: "scratch"))
    #expect(try String(contentsOf: target, encoding: .utf8) == body)
    let ranges = server.requests.map { $0.headers["range"] }
    #expect(ranges.count == 3 && ranges[0] == nil && ranges[2] == nil)
    #expect(Self.rangeStart(ranges[1]).map { 0 < $0 && $0 <= 1_000_000 } == true)
  }

  /// Whether a file can be resumed is what the response that began it said: a 206
  /// without `Accept-Ranges` doesn't stop a second resume.
  @Test func resumesTwice() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let body = String(repeating: "0123456789", count: 200_000)
    try body.write(to: root.appending(path: "server/big.txt"), atomically: true, encoding: .utf8)
    let server = try await FixtureHTTPServer(serving: root)
    defer { server.stop() }
    server.setRoutes([
      "/big.txt": [
        .init(file: "server/big.txt", truncateAfter: 1_000_000),
        .init(file: "server/big.txt", truncateAfter: 500_000), .init(file: "server/big.txt"),
      ]
    ])
    let target = root.appending(path: "out/big.txt")
    try await downloader().download(
      "\(server.origin)/big.txt", checksum: checksum(of: body), mirrors: [], to: target,
      scratch: root.appending(path: "scratch"))
    #expect(try String(contentsOf: target, encoding: .utf8) == body)
    let starts = server.requests.map { Self.rangeStart($0.headers["range"]) }
    #expect(starts.count == 3 && starts[0] == nil)
    if starts.count == 3, let first = starts[1], let second = starts[2] {
      #expect(0 < first && first <= 1_000_000)
      #expect(first < second && second <= first + 500_000)
    } else {
      Issue.record("expected two resumes: \(starts)")
    }
  }

  /// Unpinned, a download is resumed only when the server named the file (an ETag or
  /// Last-Modified), as no checksum would catch two files spliced together; otherwise
  /// it starts again.
  @Test(arguments: [true, false])
  func anUnpinnedDownloadIsResumedOnlyWithAValidator(sendsETag: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let body = String(repeating: "0123456789", count: 200_000)
    try body.write(to: root.appending(path: "server/big.txt"), atomically: true, encoding: .utf8)
    let server = try await FixtureHTTPServer(serving: root)
    defer { server.stop() }
    server.setRoutes([
      "/big.txt": [
        .init(file: "server/big.txt", truncateAfter: 1_000_000, sendsETag: sendsETag),
        .init(file: "server/big.txt", sendsETag: sendsETag),
      ]
    ])
    let target = root.appending(path: "out/big.txt")
    let download = {
      try await downloader(Access(requests: ["127.0.0.1"])).download(
        "\(server.origin)/big.txt", checksum: nil, mirrors: [], to: target,
        scratch: root.appending(path: "scratch"))
    }
    _ = try await download()
    #expect(try String(contentsOf: target, encoding: .utf8) == body)
    let requests = server.requests
    #expect(requests.count == 2)
    if sendsETag {
      #expect(Self.rangeStart(requests.last?.headers["range"]).map { $0 > 0 } == true)
    } else {
      #expect(requests.last?.headers["range"] == nil)
    }
  }

  /// The User-Agent names wrappa.
  @Test func sendsAUserAgentNamingWrappa() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try "x".write(to: root.appending(path: "server/x.txt"), atomically: true, encoding: .utf8)
    let server = try await FixtureHTTPServer(serving: root)
    defer { server.stop() }
    try await downloader(Access(requests: ["127.0.0.1"])).download(
      "\(server.origin)/x.txt", checksum: nil, mirrors: [], to: root.appending(path: "out/x.txt"),
      scratch: root.appending(path: "scratch"))
    #expect(server.requests.first?.headers["user-agent"] == "wrappa/test")
  }

  /// One download at a time from each host, in a process.
  @Test func oneAtATimePerHost() async throws {
    let queue = HostQueue()
    let running = Counter()
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<4 {
        group.addTask {
          try await queue.run("example.com") {
            let now = running.change(1)
            #expect(now == 1)
            try await Task.sleep(for: .milliseconds(20))
            running.change(-1)
          }
        }
      }
      try await group.waitForAll()
    }
  }
}

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0

  @discardableResult
  func change(_ by: Int) -> Int {
    lock.withLock {
      value += by
      return value
    }
  }
}

extension DownloaderTests {
  /// Where a `Range: bytes=<start>-` header resumes. A cut-off response can reach the
  /// client shorter than the server sent it (URLSession, under load, gives up a little
  /// of what it had), and the download rightly resumes from what it got, so the tests
  /// check where a resume starts by bounds rather than by exact offsets.
  static func rangeStart(_ header: String?) -> Int? {
    guard let header, header.hasPrefix("bytes="), header.hasSuffix("-") else { return nil }
    return Int(header.dropFirst("bytes=".count).dropLast())
  }
}
