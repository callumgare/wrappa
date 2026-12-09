import CryptoKit
import Foundation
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

  /// A file already in place is never replaced: the partial one is thrown away.
  @Test func putNeverReplaces() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let file = try seed("first\n", as: sum)
    let cache = cache()
    let downloads = root.appending(path: "downloads")
    let partial = cache.partial(sum, in: downloads)
    try "second\n".write(to: partial, atomically: true, encoding: .utf8)
    #expect(try cache.put(partial, as: sum, in: downloads) == file)
    #expect(try String(contentsOf: file, encoding: .utf8) == "first\n")
    #expect(!FileManager.default.fileExists(atPath: partial.path(percentEncoded: false)))
  }

  /// A second build that needs the same file waits for the first's lock.
  @Test func aHashsLockIsWaitedFor() async throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let sum = checksum(of: "drift\n")
    let cache = cache()
    let downloads = cache.writableRoot(for: sum)!
    var first: HeldLock? = try await cache.lock(sum, in: downloads)
    let waited = Task { () -> Date in
      _ = try await cache.lock(sum, in: downloads)
      return Date()
    }
    try await Task.sleep(for: .milliseconds(300))
    let released = Date()
    first = nil
    _ = first
    #expect(try await waited.value >= released)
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
    #expect(requests.last?.headers["range"] == "bytes=1000000-")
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
