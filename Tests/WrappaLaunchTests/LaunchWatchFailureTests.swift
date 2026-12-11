import Foundation
import Testing
import WrappaExtensionKit
import WrappaValues

@testable import WrappaLaunch

extension LaunchSession {
  /// A watch the step armed fails, and the step is cancelled, before its command's end
  /// is heard.
  fileprivate func watchFailsAsItsCancelled(_ step: Int, _ task: Task<Void, Never>) {
    watchFailed(
      "its watch failed", step: step, at: PlanLocation(file: "Wrappfile", line: 4, column: 3))
    task.cancel()
  }
}

/// What a watch's failure leaves of a launch's `RUN`.
@Suite struct LaunchWatchFailureTests {
  /// @see docs/extensions/extension-protocol.md § "Watching" - a watch that fails while
  /// the step that armed its signal is still running fails that step
  @Test(.timeLimit(.minutes(1)))
  func aCancelledRunsWatchFailureEndsWithIt() async throws {
    let app = try SessionApp(launchJSON: nil)
    defer { app.remove() }
    let session = LaunchSession(app.settings, ui: app.ui)
    let json = try JSONDecoder().decode(
      JSONValue.self, from: Data(runNode(#""sleep 30""#, line: 4).utf8))
    let task = Task { _ = try? await session.runCommand(LaunchNode(json)) }
    let deadline = Date().addingTimeInterval(30)
    while await session.running.isEmpty, Date() < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    let step = try #require(await session.running.keys.first)
    await session.watchFailsAsItsCancelled(step, task)
    await task.value
    #expect(await session.signals.watchFailures.isEmpty)
  }
}
