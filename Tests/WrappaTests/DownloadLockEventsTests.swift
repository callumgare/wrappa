import Darwin
import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// A build waiting for another build's download of the same file reports the wait, naming
/// the lock by its checksum and its holder as the lock's file records it.
/// @see docs/swift-api.md § "Locks" - a lock is the lock's kind, store or download, and its key; a download's key is its checksum
/// @see docs/building/caching.md § "The download cache" - the build holding that lock writes its holder into the lock's file, so a build waiting for it can say who it's waiting for
@Suite struct DownloadLockEventsTests {
  static let body = "drift\n"
  static let sha256 = "deed8a1aab1c886650dae0a8062be6e79b777bc7abf12e319ea920750ffca1e3"

  /// The download's lock, held as another build holds it: its file locked with `flock`,
  /// its holder written in it. Let go, it first puts the file in the cache, as that build
  /// would once its download was done.
  final class OtherBuild: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptor: Int32
    let downloads: URL

    init(downloads: URL, holder: String) throws {
      self.downloads = downloads
      let locks = downloads.appending(path: ".locks", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
      descriptor = open(
        locks.appending(path: DownloadLockEventsTests.sha256).path(percentEncoded: false),
        O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
      guard descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
        throw CocoaError(.fileWriteUnknown)
      }
      let data = Data(holder.utf8)
      ftruncate(descriptor, 0)
      _ = data.withUnsafeBytes { write(descriptor, $0.baseAddress, data.count) }
    }

    func finish() {
      lock.withLock {
        guard descriptor >= 0 else { return }
        try? Data(DownloadLockEventsTests.body.utf8)
          .write(to: downloads.appending(path: DownloadLockEventsTests.sha256))
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
      }
    }

    deinit { finish() }
  }

  @Test(
    .disabled(
      "pending: the builder reports a wait for a download's lock (the build-output plan's M4b)"),
    .timeLimit(.minutes(1)))
  func aBuildWaitingForAnotherBuildsDownloadSaysWhoHoldsIt() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.events
      ADD --checksum=sha256:\(Self.sha256) http://127.0.0.1:9/drift.txt Resources/
      LAUNCH /usr/bin/true
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let since = Date().formatted(
      Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current))
    let other = try OtherBuild(
      downloads: folder.appending(path: "caches/downloads", directoryHint: .isDirectory),
      holder:
        #"{"pid": \#(getpid()), "kind": "build", "app": "com.example.other", "name": "Other", "since": "\#(since)"}"#
    )
    let events = EventLog()
    try await wrappa.build(request) { event in
      events.append(event)
      if (try? testJSON(event.json))?["kind"] == .string("lock-waiting") { other.finish() }
    }
    other.finish()
    let expected = try WrappaTestSupport.JSONValue(
      text: """
        [{"$inOrder": [
          {"kind": "download-started", "run": 2},
          {"kind": "lock-waiting", "run": 2, "lock": {"kind": "download", "key": "sha256:\(Self.sha256)"},
           "holder": {"pid": \(getpid()), "kind": "build", "app": "com.example.other", "name": "Other", "since": "\(since)"}},
          {"kind": "lock-taken", "run": 2, "lock": {"kind": "download", "key": "sha256:\(Self.sha256)"}},
          {"kind": "download-finished", "run": 2, "outcome": "succeeded", "from-cache": true},
          {"kind": "build-finished", "outcome": "succeeded"}
        ]}]
        """)
    let difference = JSONSubset.eventsDifference(expected: expected, events: events.json)
    #expect(difference == nil, "\(difference!)\nevents:\n\(events.json)")
  }
}
