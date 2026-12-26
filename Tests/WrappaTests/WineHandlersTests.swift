import Darwin
import Foundation
import Testing
import WineKit
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@testable import WrappaWineHandlers

/// The wine module's handlers' own rules, which no fixture reaches: what a started
/// server is given, the sandbox's rules, a Windows path once the prefix is packed, and a
/// stop that never signals a process it didn't start.
@Suite struct WineHandlersTests {
  /// @see docs/modules/wine/running-programs.md § "Sharing a Wine server" - the runner adds --foreground when the command doesn't have it
  @Test func aStartedServerIsKeptInTheForeground() {
    #expect(WineRunner.inForeground(["--persistent"]) == ["--foreground", "--persistent"])
    #expect(WineRunner.inForeground([]) == ["--foreground"])
    #expect(WineRunner.inForeground(["--foreground", "-p"]) == ["--foreground", "-p"])
    #expect(WineRunner.inForeground(["-f", "-p"]) == ["-f", "-p"])
    #expect(WineRunner.inForeground(["-pf"]) == ["--foreground", "-pf"])
    #expect(WineRunner.inForeground(["-vf"]) == ["-vf"])
  }

  /// docs/modules/wine/running-programs.md § "Running programs" - it's one command
  @Test func aCommandOfSeveralLinesIsRefused() throws {
    #expect(throws: WineError.self) { try WineCommand.requireOneCommand("wine a.exe\necho b") }
    try WineCommand.requireOneCommand("wine cmd /c 'echo a\nb'\n")
  }

  /// @see docs/internals/wine.md § "The sandbox's rules" - with msync, Mach names starting wine-
  @Test func msyncsMachNamesAreAllowedOnlyForAVersionWithIt() {
    let rule = #"(global-name-prefix "wine-")"#
    #expect(WineAtBuild.rules(for: [.msync]).contains(rule))
    #expect(!WineAtBuild.rules(for: []).contains(rule))
    #expect(WineAtBuild.rules(for: []).contains("/tmp/.wine-\(getuid())/"))
  }

  /// What a registry save Wine never finished leaves in a prefix: `reg<pid><count>.tmp`,
  /// in hex, and nothing else.
  /// @see docs/internals/wine.md § "Shutting Wine down" - a save cut short fails the step
  @Test func aRegistrySaveCutShortIsFound() throws {
    let prefix = testTemporaryDirectory.appending(
      path: "wine-saves-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: prefix, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: prefix) }
    for name in ["system.reg", "user.reg", "reg27b20000.tmp", "regedit.tmp", "reg12.tmp.bak"] {
      try Data().write(to: prefix.appending(path: name))
    }
    #expect(WineAtBuild.unfinishedRegistrySaves(in: prefix) == ["reg27b20000.tmp"])
  }

  /// @see docs/modules/wine/drives-and-links.md § "Windows paths" - a trailing \ or / is kept, as a / on the path it resolves to
  @Test func aTrailingSeparatorIsKept() throws {
    let states: [String: WrappaExtensionKit.JSONValue] = [
      "drives": ["d": "SharedSupport/discs/disc-1"]
    ]
    #expect(
      try WineScheme.inTree(#"C:\Tools\"#, states: states)
        == "SharedSupport/wine-prefix/drive_c/Tools/")
    #expect(
      try WineScheme.inTree("C:/Tools/", states: states)
        == "SharedSupport/wine-prefix/drive_c/Tools/")
    #expect(try WineScheme.inTree(#"C:\"#, states: states) == "SharedSupport/wine-prefix/drive_c/")
    #expect(try WineScheme.inTree(#"D:\"#, states: states) == "SharedSupport/discs/disc-1/")
    #expect(
      try WineScheme.inTree(#"C:\Tools\a.exe"#, states: states)
        == "SharedSupport/wine-prefix/drive_c/Tools/a.exe")
  }

  /// A Windows path once the prefix is packed: one into the prefix fails, naming where it
  /// was packed; another letter's folder elsewhere in the app resolves as ever.
  /// @see docs/modules/wine/drives-and-links.md § "Windows paths" - with the prefix packed, a path into C:\ fails the plan, naming the line whose WINE::PREFIX --pack (or the build's end) packed it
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
      try await scheme.resolve(#"D:\setup.exe"#, use: .app, context: context)
        == .path("SharedSupport/discs/disc-1/setup.exe"))
    for path in [#"C:\notes.txt"#, #"E:\setup.exe"#] {
      do {
        _ = try await scheme.resolve(path, use: .app, context: context)
        Issue.record("\(path) resolved once the prefix was packed")
      } catch let refusal as CoreRefusal {
        #expect(refusal.check == "prefix-not-created")
        #expect(refusal.message.contains("the build's end"), "\(refusal.message)")
      }
    }
  }

  /// A Windows path where something is read from: one in the app is refused, never
  /// answered as a plain path that wrappa would read in the `.wap` file's folder; one on a
  /// drive at a folder of the Mac's is read from that folder.
  /// @see docs/modules/wine/drives-and-links.md § "Windows paths" - it's a path in the app, so taken only where one is
  @Test func aWindowsPathInTheAppIsRefusedWhereSomethingIsReadFrom() async throws {
    let context = RequestContext(
      [
        "states": [
          "prefix": "created",
          "drives": ["d": "SharedSupport/discs/disc-1", "e": "/Volumes/Installer"],
        ]
      ] as WrappaExtensionKit.JSONValue)
    let scheme = WineScheme()
    for path in [#"wine://C:\setup.exe"#, #"D:\setup.exe"#] {
      do {
        _ = try await scheme.resolve(path, use: .source, context: context)
        Issue.record("\(path) resolved where something is read from")
      } catch let refusal as CoreRefusal {
        #expect(refusal.check == "wrong-kind")
        #expect(refusal.message.contains("a path in the app"), "\(refusal.message)")
      }
    }
    #expect(
      try await scheme.resolve(#"E:\setup.exe"#, use: .source, context: context)
        == .path("/Volumes/Installer/setup.exe"))
    #expect(
      try await scheme.resolve(#"wine://C:\setup.exe"#, use: .app, context: context)
        == .path("SharedSupport/wine-prefix/drive_c/setup.exe"))
  }

  /// A stop given a pid that isn't a `wineserver` (it ended, and the pid was used again)
  /// signals nothing: it fails, so wrappa ends its own process itself.
  /// @see docs/extensions/protocol/actions.md § "Stopping a started process" - wrappa ends what's left if it fails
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

  /// The tools take the `prefix-data` store's lock themselves, through `WrappaRuntime`, as
  /// `WineKit` knows nothing of wrappa's stores: held by a launch, it fails at once naming
  /// the holder; taken, its holder is emptied; a store never made has none to take.
  /// @see docs/modules/wine/prefix.md § "Tools" - try the prefix-data store's lock once, and fail at once when it's held, naming its holder
  @Test func theToolsLockFailsAtOnceNamingItsHolder() throws {
    let home = try temporaryFolder("wine-tools-lock")
    defer { try? FileManager.default.removeItem(at: home) }
    #expect(try WineTools.takeLock(appID: "com.example.drift", home: home) == nil)
    let store = try Self.makeStore(home)
    let lockFile = try #require(store.lockFile)
    try Data(#"{"pid": 42, "kind": "app", "app": "Drift"}"#.utf8).write(to: lockFile)
    let held = open(lockFile.path(percentEncoded: false), O_RDWR)
    defer { close(held) }
    #expect(flock(held, LOCK_EX) == 0)
    let error = #expect(throws: Refusal.self) {
      try WineTools.takeLock(appID: "com.example.drift", home: home)
    }
    #expect(error?.message.contains("Drift (pid 42)") == true, "\(String(describing: error))")
    flock(held, LOCK_UN)
    let taken = try #require(try WineTools.takeLock(appID: "com.example.drift", home: home))
    #expect(taken.isHeld)
    taken.release()
    #expect(try Data(contentsOf: lockFile).isEmpty)
  }

  /// A store whose lock can't be opened, or whose link leads elsewhere, is never gone ahead
  /// with: the tool fails, saying why.
  /// @see docs/internals/building.md § "A store's lock file" - its `fstat` device and inode must match a `stat` of the lock's file
  @Test func theToolsLockFailsWhenItCantBeOpenedOrIsntTheLocksFile() throws {
    let home = try temporaryFolder("wine-tools-lock-broken")
    defer { try? FileManager.default.removeItem(at: home) }
    let store = try Self.makeStore(home)
    let link = store.lockLink.path(percentEncoded: false)
    let lockFile = try #require(store.lockFile)

    // The link gone: nothing is made, and the tool fails.
    try FileManager.default.removeItem(atPath: link)
    var error = #expect(throws: Refusal.self) {
      try WineTools.takeLock(appID: "com.example.drift", home: home)
    }
    #expect(error?.message.contains("lock") == true)
    #expect(!FileManager.default.fileExists(atPath: link))

    // The link leading where no file can be made: the lock's folder gone.
    try FileManager.default.createSymbolicLink(
      atPath: link, withDestinationPath: try #require(store.lockLinkText))
    try FileManager.default.removeItem(at: lockFile.deletingLastPathComponent())
    error = #expect(throws: Refusal.self) {
      try WineTools.takeLock(appID: "com.example.drift", home: home)
    }
    #expect(error?.message.contains("can't be opened") == true, "\(String(describing: error))")

    // The link leading to another file: the device and inode don't match.
    let elsewhere = home.appending(path: "elsewhere")
    try Data().write(to: elsewhere)
    try FileManager.default.removeItem(atPath: link)
    try FileManager.default.createSymbolicLink(
      atPath: link, withDestinationPath: elsewhere.path(percentEncoded: false))
    try FileManager.default.createDirectory(
      at: lockFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: lockFile)
    error = #expect(throws: Refusal.self) {
      try WineTools.takeLock(appID: "com.example.drift", home: home)
    }
    #expect(error?.message.contains("doesn't lead to its lock's file") == true)
  }

  /// The app's `prefix-data` store, made in `home` as a launch makes it.
  static func makeStore(_ home: URL) throws -> StoreLocation {
    let store = try WineTools.location(appID: "com.example.drift", home: home)
    try store.prepare()
    try store.complete()
    return store
  }
}
