import Foundation
import Testing

/// Waits for `condition`, polling, and fails the test, by recording an issue and throwing,
/// if it hasn't held by `limit`. The limit is only a backstop, as long as a loaded Mac
/// may need (a freshly built program's first-run check alone can take many seconds): a
/// test never relies on it passing, and never carries on as if it had held.
public func waitUntil(
  _ what: String, within limit: Duration = .seconds(60),
  _ condition: () async throws -> Bool
) async throws {
  let deadline = ContinuousClock.now + limit
  while try await !condition() {
    guard ContinuousClock.now < deadline else {
      Issue.record("timed out waiting until \(what)")
      throw CancellationError()
    }
    try await Task.sleep(for: .milliseconds(20))
  }
}

/// Whether a file exists, for waiting until a process says it's ready by making one.
public func fileExists(_ file: URL) -> Bool {
  FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
}
