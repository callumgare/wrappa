import Foundation
import Testing
import WrappaTestSupport

@testable import WrappaWineHandlers

/// A count shared with the tasks a test starts.
private final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var value = 0
  func add() { lock.withLock { value += 1 } }
  var count: Int { lock.withLock { value } }
}

/// @see docs/modules/wine/prefix.md § "Tools" - in the home folder `HOME` names, which must be an absolute path
@Test func aHomeMissingOrRelativeIsRefusedNotTakenForTheAccounts() throws {
  #expect(throws: (any Error).self) { try WineTree.home([:]) }
  #expect(throws: (any Error).self) { try WineTree.home(["HOME": "home/someone"]) }
  #expect(try WineTree.home(["HOME": "/tmp/home"]).path == "/tmp/home")
}

/// The sessions a launch holds open, by their bookkeeping alone: opened once however many
/// hold it together, and closed once nothing holds it.
/// @see docs/modules/wine/prefix.md § "At launch" - opened by the first of the module's steps that needs the prefix
@Suite struct WineLaunchSessionsTests {
  @Test func twoHoldersArrivingTogetherOpenItOnce() async throws {
    let sessions = WineLaunchSessions()
    let opens = Counter()
    let open: @Sendable () async throws -> Void = {
      opens.add()
      try await Task.sleep(for: .milliseconds(100))
    }
    async let one = sessions.hold("one", key: "k", opening: open, watcher: { Task {} })
    async let two = sessions.hold("two", key: "k", opening: open, watcher: { Task {} })
    let installed = try await [one, two]
    #expect(opens.count == 1)
    #expect(installed.filter { $0 }.count == 1)
    #expect(await sessions.holders(key: "k") == ["one", "two"])
  }

  @Test func aFailedCloseLeavesItClosedSoTheNextHoldOpensAfresh() async throws {
    let sessions = WineLaunchSessions()
    let opens = Counter()
    let open: @Sendable () async throws -> Void = { opens.add() }
    _ = try await sessions.hold("one", key: "k", opening: open, watcher: { Task {} })
    await #expect(throws: (any Error).self) {
      try await sessions.release("one", key: "k") { throw CocoaError(.fileWriteUnknown) }
    }
    #expect(await !sessions.isOpen(key: "k"))
    #expect(try await sessions.hold("two", key: "k", opening: open, watcher: { Task {} }))
    #expect(opens.count == 2)
  }

  @Test func closingWaitsForTheWatcherToEnd() async throws {
    let sessions = WineLaunchSessions()
    let ended = Counter()
    _ = try await sessions.hold(
      "one", key: "k", opening: {},
      watcher: {
        Task.detached {
          while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
          try? await Task.sleep(for: .milliseconds(100))
          ended.add()
        }
      })
    try await sessions.close(key: "k") {
      #expect(ended.count == 1, "the watcher was still running when the close began")
    }
  }
}
