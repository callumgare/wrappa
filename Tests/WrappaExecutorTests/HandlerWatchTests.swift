import Foundation
import Testing
import WrappaCoreInstructions

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExecutor

/// A watch's `unwatch`, decided as its `watch`'s id is given.
@Suite struct HandlerWatchTests {
  private func watch() -> HandlerWatch {
    HandlerWatch(
      WatchStart(
        implementation: HandlerImplementation(
          program: URL(fileURLWithPath: "/usr/bin/true"), shown: "/usr/bin/true", checksum: nil,
          reads: []),
        name: "PORT-OPEN", phase: .build, arguments: [], context: [:], process: nil,
        fields: [:], sandbox: nil, environment: [:],
        temporaryRoot: testTemporaryDirectory, helloLimit: .seconds(10),
        unwatchLimit: .seconds(60), output: { _ in }, warn: { _ in }, failed: { _ in }))
  }

  /// @see docs/extensions/extension-protocol.md § "Watching" - `unwatch` is sent to the
  /// process still handling the `watch`, and never once the `watch` has been answered
  @Test func anEarlyUnwatchIsntSentOnceTheWatchHasEnded() {
    let watch = watch()
    // Disarmed before its id is known, then answered at once, before the id is given.
    watch.unwatch()
    #expect(!watch.watchHasEnded())
    #expect(!watch.unwatchesOnAssignment("w1"))
  }

  /// @see docs/extensions/extension-protocol.md § "Watching" - always after its `watch`,
  /// never before it's written, however soon the signal is disarmed
  @Test func anEarlyUnwatchIsSentOnceTheWatchIsWritten() {
    let watch = watch()
    watch.unwatch()
    #expect(watch.unwatchesOnAssignment("w1"))
    #expect(watch.watchHasEnded())
  }
}
