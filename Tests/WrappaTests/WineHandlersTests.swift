import Darwin
import Foundation
import Testing
import WineKit
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaWineHandlers

/// The wine module's handlers' own rules, which no fixture reaches: what a started
/// server is given, the sandbox's rules, a Windows path once the prefix is packed, and a
/// stop that never signals a process it didn't start.
@Suite struct WineHandlersTests {
  /// @see docs/modules/wine.md § "Sharing a Wine server" - the runner adds --foreground when the command doesn't have it
  @Test func aStartedServerIsKeptInTheForeground() {
    #expect(WineRunner.inForeground(["--persistent"]) == ["--foreground", "--persistent"])
    #expect(WineRunner.inForeground([]) == ["--foreground"])
    #expect(WineRunner.inForeground(["--foreground", "-p"]) == ["--foreground", "-p"])
    #expect(WineRunner.inForeground(["-f", "-p"]) == ["-f", "-p"])
    #expect(WineRunner.inForeground(["-pf"]) == ["--foreground", "-pf"])
    #expect(WineRunner.inForeground(["-vf"]) == ["-vf"])
  }

  /// @see docs/modules/wine.md § "Running programs" - with msync, Mach names starting wine-
  @Test func msyncsMachNamesAreAllowedOnlyForAVersionWithIt() {
    let rule = #"(global-name-prefix "wine-")"#
    #expect(WineAtBuild.rules(for: [.msync]).contains(rule))
    #expect(!WineAtBuild.rules(for: []).contains(rule))
    #expect(WineAtBuild.rules(for: []).contains("/tmp/.wine-\(getuid())/"))
  }

  /// A Windows path once the prefix is packed: one into the prefix fails, naming where it
  /// was packed; another letter's folder elsewhere in the app resolves as ever.
  /// @see docs/modules/wine.md § "Windows paths" - with the prefix packed, a path into C:\ fails the plan, naming the line whose WINE::PREFIX --pack (or the build's end) packed it
  @Test func onlyAPathIntoThePrefixIsRefusedOncePacked() async throws {
    let context = RequestContext(
      [
        "states": [
          "prefix": "packed", "packed-at": "the build's end",
          "drives": [
            "d": "SharedSupport/discs/disc-1", "e": "SharedSupport/wine-prefix/drive_c/disc",
          ],
        ]
      ] as WrappaExtensionKit.JSONValue)
    let scheme = WineScheme()
    #expect(
      try await scheme.resolve(#"D:\setup.exe"#, use: .source, context: context)
        == .path("SharedSupport/discs/disc-1/setup.exe"))
    for path in [#"C:\notes.txt"#, #"E:\setup.exe"#] {
      do {
        _ = try await scheme.resolve(path, use: .source, context: context)
        Issue.record("\(path) resolved once the prefix was packed")
      } catch let refusal as CoreRefusal {
        #expect(refusal.check == "prefix-not-created")
        #expect(refusal.message.contains("the build's end"), "\(refusal.message)")
      }
    }
  }

  /// A stop given a pid that isn't a `wineserver` (it ended, and the pid was used again)
  /// signals nothing: it fails, so wrappa ends its own process itself.
  /// @see docs/extensions/extension-protocol.md § "Stopping a started process" - wrappa ends what's left if it fails
  @Test func aStopNeverSignalsAProcessThatIsntTheServer() async throws {
    let other = Process()
    other.executableURL = URL(fileURLWithPath: "/bin/sleep")
    other.arguments = ["30"]
    try other.run()
    defer { other.terminate() }
    await #expect(throws: (any Error).self) {
      try await WineRunner().stop(["wine": "shut-down"], pid: other.processIdentifier)
    }
    #expect(other.isRunning)
  }

  /// The tools take the `prefix-data` store's lock themselves, as `WineKit` knows nothing
  /// of wrappa's stores: held by a launch, it fails at once naming the holder; a store never
  /// made has none to take.
  /// @see docs/modules/wine.md § "Tools" - try the prefix-data store's lock once, and fail at once when it's held, naming its holder
  @Test func theToolsLockFailsAtOnceNamingItsHolder() throws {
    let store = try temporaryFolder("wine-tools-lock")
    defer { try? FileManager.default.removeItem(at: store) }
    #expect(try WineTools.takeLock(store.appending(path: "never-made")) == -1)
    let lock = store.appending(path: "lock")
    try Data(#"{"pid": 42, "kind": "app", "app": "Drift"}"#.utf8).write(to: lock)
    let held = open(lock.path(percentEncoded: false), O_RDWR)
    defer { close(held) }
    #expect(flock(held, LOCK_EX) == 0)
    let error = #expect(throws: Refusal.self) { try WineTools.takeLock(store) }
    #expect(error?.message.contains("Drift (pid 42)") == true, "\(String(describing: error))")
    flock(held, LOCK_UN)
    let taken = try WineTools.takeLock(store)
    #expect(taken >= 0)
    close(taken)
    #expect(try Data(contentsOf: lock).isEmpty)
  }
}
