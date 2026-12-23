import Foundation
import Testing
import WrappaRuntime

// A plain import, not `@testable`: the example must compile against the public API alone.

/// docs/own-launcher.md § "WrappaRuntime"'s example, verbatim between the markers, so a change
/// to the public API that breaks it fails to compile. It's never called: it would reach the
/// real `~/Library`.
private func swiftAPIExample(bundleID: String, appURL: URL) async throws {
  // --- verbatim from docs/own-launcher.md § "WrappaRuntime" ---
  // by its key, retention, sharing and lock, which the program gives itself
  // (STORE saves --key=com.example.beneath-a-steel-sky.saves --exclusive)
  let saves = try StoreLocation(
    app: bundleID, key: "com.example.beneath-a-steel-sky.saves", retention: .keep,
    sharedBy: .appBundleID,
    lock: StoreLockKey(key: "com.example.beneath-a-steel-sky.saves", sharedBy: .appBundleID))
  // or by its name in the .wap file, looked up in what the app records
  let signIn = try StoreLocation(app: appURL, named: "platform::sign-in")
  try saves.prepare()  // checks its recorded declaration, and makes its folder ready for the lock
  let lock = try await StoreLock.take(for: saves, holder: .app(bundleID))
  defer { lock.release() }
  try saves.complete()  // holding the lock, makes or checks what's in the folder
  // --- end of the example ---
  _ = signIn
}

@Suite struct SwiftAPIExampleTests {
  /// @see docs/own-launcher.md § "WrappaRuntime"
  @Test func theDocumentedExampleCompiles() {
    // Compiling this file is the test; naming the function keeps it from being unused.
    let example: (String, URL) async throws -> Void = swiftAPIExample
    _ = example
  }
}
