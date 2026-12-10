import Foundation
import Synchronization
import Testing
import WrappaTestSupport

@testable import WrappaRuntime

/// Roots in a temporary folder of their own, so nothing reaches the real `~/Library`.
struct TemporaryRoots: ~Copyable {
  let base: URL
  let roots: Roots

  init() throws {
    base = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-runtime-\(UUID().uuidString)", directoryHint: .isDirectory)
    roots = Roots(
      home: base.appending(path: "home"), sharedDownloads: base.appending(path: "shared"),
      temporary: base.appending(path: "tmp"))
    for folder in [roots.home, roots.sharedDownloads, roots.temporary] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
  }

  deinit {
    try? FileManager.default.removeItem(at: base)
  }

  var home: String { roots.home.path(percentEncoded: false) }

  func location(
    app: String = "com.example.drift", key: String, retention: StoreRetention = .cache,
    sharedBy: StoreSharing = .appBundleID, lock: StoreLockKey? = nil, session: String? = nil
  ) throws -> StoreLocation {
    try StoreLocation(
      app: app, key: key, retention: retention, sharedBy: sharedBy, lock: lock, roots: roots,
      session: session.map(SessionOwner.build))
  }
}

func path(_ url: URL?) -> String? {
  url.map { $0.standardizedFileURL.path(percentEncoded: false) }
}

func exists(_ url: URL) -> Bool {
  var info = stat()
  return lstat(url.path(percentEncoded: false), &info) == 0
}

func linkText(_ url: URL) -> String? {
  try? FileManager.default.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false))
}

/// A store's lock's state once it's free, waiting up to ten seconds for it to be. A flock
/// can outlast its file's close by a few milliseconds while another thread starts a
/// process (the child has the open file until its exec closes it), and other tests start
/// processes alongside.
func stateOnceFree(_ location: StoreLocation) -> LockState? {
  let deadline = ContinuousClock.now + .seconds(10)
  var state = StoreLock.state(of: location)
  while state?.held == true, ContinuousClock.now < deadline {
    usleep(5_000)
    state = StoreLock.state(of: location)
  }
  return state
}

/// `wrappa-test-helper hold-lock`, holding a lock in another process until it's stopped.
final class HeldLock {
  let process = Process()

  init(_ file: URL, kind: String = "app", app: String, for duration: String? = nil) throws {
    let output = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-hold-\(UUID().uuidString)")
    FileManager.default.createFile(atPath: output.path(percentEncoded: false), contents: nil)
    defer { try? FileManager.default.removeItem(at: output) }
    process.executableURL = try testHelper()
    process.arguments =
      ["hold-lock", file.path(percentEncoded: false), "--kind=\(kind)", "--app=\(app)"]
      + (duration.map { ["--for=\($0)"] } ?? [])
    process.standardOutput = try FileHandle(forWritingTo: output)
    process.standardInput = FileHandle.nullDevice
    try process.run()
    // Only a backstop: a loaded Mac can take seconds to start it.
    let deadline = Date().addingTimeInterval(60)
    while Date() < deadline {
      if (try? String(contentsOf: output, encoding: .utf8))?.hasPrefix("held\n") == true {
        return
      }
      usleep(10_000)
    }
    stop()
    throw HelperFailed()
  }

  /// Kills the helper and waits for it, for at most 10 seconds: one still there fails the
  /// test rather than hanging it.
  func stop() {
    if process.isRunning {
      kill(process.processIdentifier, SIGKILL)
    }
    if waitForExit(process, timeout: .seconds(10)) == nil {
      Issue.record("wrappa-test-helper \(process.processIdentifier) didn't end when killed")
    }
  }

  deinit { stop() }

  struct HelperFailed: Error, CustomStringConvertible {
    var description: String { "wrappa-test-helper hold-lock never said it held the lock" }
  }
}
