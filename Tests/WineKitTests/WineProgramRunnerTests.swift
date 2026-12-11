import Darwin
import Foundation
import Testing

@testable import WineKit

/// Waiting for a Wine program, as a cancelled step does.
@Suite struct WineProgramRunnerTests {
  /// A wait that's cancelled ends its program and returns at once, rather than going on
  /// waiting, or spinning, while it runs.
  /// @see docs/extensions/extension-protocol.md § "Processes" - wrappa ends a process when its step is cancelled, and what it started ends with it
  @Test func aCancelledWaitEndsItsProgram() async throws {
    let program = try PlainWineProgramRunner().start(
      WineProgramLaunch(
        executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], environment: [:]))
    let waiting = Task { await program.wait(until: .distantFuture) }
    try await Task.sleep(for: .milliseconds(200))
    let cancelled = ContinuousClock.now
    waiting.cancel()
    _ = await waiting.value
    #expect(ContinuousClock.now - cancelled < .seconds(10))
    #expect(program.exitStatus != nil)
    #expect(kill(program.processIdentifier, 0) != 0)
  }
}
