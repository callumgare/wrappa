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
      session: session)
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
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
      if (try? String(contentsOf: output, encoding: .utf8))?.hasPrefix("held\n") == true {
        return
      }
      usleep(10_000)
    }
    stop()
    throw HelperFailed()
  }

  func stop() {
    if process.isRunning {
      kill(process.processIdentifier, SIGKILL)
    }
    process.waitUntilExit()
  }

  deinit { stop() }

  struct HelperFailed: Error, CustomStringConvertible {
    var description: String { "wrappa-test-helper hold-lock never said it held the lock" }
  }
}
