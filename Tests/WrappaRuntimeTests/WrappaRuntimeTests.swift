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

/// A path as text, `.` and `..` taken out by the text alone (`/private` kept), with no
/// trailing `/`.
func path(_ url: URL?) -> String? {
  url.map {
    let text = $0.standardized.path(percentEncoded: false)
    return text.count > 1 && text.hasSuffix("/") ? String(text.dropLast()) : text
  }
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
func stateOnceFree(_ location: StoreLocation) async -> LockState? {
  let deadline = ContinuousClock.now + .seconds(10)
  var state = StoreLock.state(of: location)
  while state?.held == true, ContinuousClock.now < deadline {
    try? await Task.sleep(for: .milliseconds(5))
    state = StoreLock.state(of: location)
  }
  return state
}

/// `wrappa-test-helper hold-lock`, holding a lock in another process until it's stopped.
final class HeldLock {
  let process = Process()
  private var stopped = false

  init(_ file: URL, kind: String = "app", app: String, for duration: String? = nil) async throws {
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
      try await Task.sleep(for: .milliseconds(10))
    }
    stop()
    throw HelperFailed()
  }

  /// Kills the helper, once: its lock is freed as it ends, and Foundation reaps it. Never
  /// a second time, when its process id may already name another process.
  func stop() {
    guard !stopped else { return }
    stopped = true
    if process.isRunning {
      kill(process.processIdentifier, SIGKILL)
    }
  }

  deinit { stop() }

  struct HelperFailed: Error, CustomStringConvertible {
    var description: String { "wrappa-test-helper hold-lock never said it held the lock" }
  }
}
