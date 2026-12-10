import Foundation
import Testing
import WrappaRuntime
import WrappaTestSupport

@testable import WrappaLaunch

@Suite struct LaunchStoresTests {
  /// @see docs/building/planning.md § "Its schema" - a read finds its store by name: `{"read": "<modules>::store.<name>"}` finds the entry whose `names` hold `<modules>::<name>`
  @Test func aReadNamesItsStoreAsLaunchJSONRecordsIt() {
    #expect(LaunchStores.storeName(read: "store.saves") == "saves")
    #expect(LaunchStores.storeName(read: "platform::store.sign-in") == "platform::sign-in")
    #expect(LaunchStores.storeName(read: "a::b::store.x") == "a::b::x")
    #expect(LaunchStores.storeName(read: "state.mode") == nil)
  }

  /// @see docs/wrappfile/stores.md § "How a lock is held" - the locks a step takes at once are taken in their keys' order, as are a launch's before its first step (by key, then sharing, `app-bundle-id` first)
  @Test func locksAreTakenOnceEachByKeyThenSharing() throws {
    let folder = try testFolder("launch-stores")
    defer { try? FileManager.default.removeItem(at: folder) }
    let roots = Roots(
      home: folder.appending(path: "home"), sharedDownloads: folder.appending(path: "shared"),
      temporary: folder.appending(path: "tmp"))
    func store(_ key: String, _ sharing: StoreSharing, lock: StoreLockKey) throws
      -> StoreLocation
    {
      try StoreLocation(
        app: "com.example.order", key: key, retention: .keep, sharedBy: sharing, lock: lock,
        roots: roots, session: nil)
    }
    let zeta = try store(
      "zeta", .appBundleID, lock: StoreLockKey(key: "zeta", sharedBy: .appBundleID))
    let alphaByKey = try store("alpha", .key, lock: StoreLockKey(key: "alpha", sharedBy: .key))
    let alpha = try store(
      "alpha", .appBundleID, lock: StoreLockKey(key: "alpha", sharedBy: .appBundleID))
    // Another store with zeta's lock shares the one open file.
    let alsoZeta = try store(
      "more", .appBundleID, lock: StoreLockKey(key: "zeta", sharedBy: .appBundleID))
    let order = LaunchStores.lockOrder([zeta, alphaByKey, alsoZeta, alpha])
    #expect(order.map(\.folder) == [alpha.folder, alphaByKey.folder, zeta.folder])
  }

  /// @see docs/app-runtime.md § "Quitting" - a quit isn't a failure: no error window
  @Test(.timeLimit(.minutes(1)))
  func aQuitWhileALockIsWaitedForEndsTheLaunch() async throws {
    let app = try SessionApp(
      launchJSON: """
        {"format": "wrappa-plan/1", "launch": {"program": {"path": "/usr/bin/true",
         "arguments": []}}, "stores": [{"names": ["saves"], "key": "com.example.session.saves",
         "retention": "keep", "shared-by": "app-bundle-id", "lock": {"key":
         "com.example.session.saves", "shared-by": "app-bundle-id"}, "launch": true}],
         "app": {}}
        """)
    defer { app.remove() }
    let settings = app.settings
    let location = try StoreLocation(
      app: settings.app.id, key: "com.example.session.saves", retention: .keep,
      sharedBy: .appBundleID,
      lock: StoreLockKey(key: "com.example.session.saves", sharedBy: .appBundleID),
      roots: settings.roots, session: nil)
    try location.prepare()
    // Held through an open file of its own, so the launch's is refused.
    guard
      case .taken(let held) = try StoreLock.tryTake(
        for: location, holder: .app("com.example.holder"))
    else {
      Issue.record("the test couldn't take the lock")
      return
    }
    defer { held.release() }
    let session = LaunchSession(settings, ui: app.ui)
    let running = Task { await session.run() }
    var waiting = false
    for _ in 0..<200 where !waiting {
      try await Task.sleep(for: .milliseconds(25))
      if let log = await session.logFile,
        let text = try? String(contentsOf: log, encoding: .utf8)
      {
        waiting = text.contains("held by app com.example.holder")
      }
    }
    #expect(waiting)
    await session.quit(signal: SIGTERM)
    let outcome = await running.value
    #expect(outcome == LaunchOutcome(exitStatus: 0, wasQuit: true))
    let kinds = app.ui.recorded.compactMap { $0["kind"]?.stringValue }
    #expect(kinds == ["loading-shown", "finished"])
    // docs/wrappfile/stores.md § "Where each lives" - its session folder is removed
    // however it ends.
    let sessions = settings.roots.temporary.appending(path: "com.example.session/sessions")
    let left =
      (try? FileManager.default.contentsOfDirectory(
        atPath: sessions.path(percentEncoded: false))) ?? []
    #expect(left.isEmpty)
  }

  /// @see docs/app-runtime.md § "When a launch ends" - a launch that shows the error
  /// window keeps its locks and its session's folder until the window is dismissed,
  /// however it failed
  @Test(.timeLimit(.minutes(1)))
  func aFailedLaunchHoldsItsLocksAndSessionWhileTheErrorWindowIsUp() async throws {
    let app = try SessionApp(
      launchJSON: #"""
        {"format": "wrappa-plan/1", "launch": {"program": {"path": "no-such-program",
         "arguments": []}}, "stores": [{"names": ["saves"], "key": "com.example.session.saves",
         "retention": "keep", "shared-by": "app-bundle-id", "lock": {"key":
         "com.example.session.saves", "shared-by": "app-bundle-id"}, "launch": true}],
         "app": {}}
        """#)
    defer { app.remove() }
    let settings = app.settings
    let location = try StoreLocation(
      app: settings.app.id, key: "com.example.session.saves", retention: .keep,
      sharedBy: .appBundleID,
      lock: StoreLockKey(key: "com.example.session.saves", sharedBy: .appBundleID),
      roots: settings.roots, session: nil)
    let sessions = settings.roots.temporary.appending(path: "com.example.session/sessions")
    let ui = LookingUI {
      let held: Bool
      switch try? StoreLock.tryTake(for: location, holder: .app("com.example.other")) {
      case .taken(let lock):
        lock.release()
        held = false
      default:
        held = true
      }
      let left =
        (try? FileManager.default.contentsOfDirectory(
          atPath: sessions.path(percentEncoded: false))) ?? []
      return held && !left.isEmpty
    }
    let outcome = await LaunchSession(settings, ui: ui).run()
    #expect(outcome.exitStatus == 1)
    #expect(ui.sawWhileShown == true)
    // Let go of once it's dismissed. Tried for up to a second: a `posix_spawn` by another
    // test in this process copies the descriptor table for a moment, so the lock's file
    // can stay open, and the `flock` held, briefly after the launch closes it.
    var released: StoreLock?
    for _ in 0..<50 {
      if case .taken(let lock) = try StoreLock.tryTake(
        for: location, holder: .app("com.example.other"))
      {
        released = lock
        break
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    guard let released else {
      Issue.record("the launch's lock wasn't released")
      return
    }
    released.release()
    let left =
      (try? FileManager.default.contentsOfDirectory(
        atPath: sessions.path(percentEncoded: false))) ?? []
    #expect(left.isEmpty)
  }
}

/// A UI that looks at something while its error window is up, then dismisses it.
final class LookingUI: LaunchUI, @unchecked Sendable {
  private let look: @Sendable () -> Bool
  private let lock = NSLock()
  private var seen: Bool?

  init(_ look: @escaping @Sendable () -> Bool) {
    self.look = look
  }

  var sawWhileShown: Bool? { lock.withLock { seen } }

  func showLoading() async {}
  func windowAppeared(owner: pid_t) async {}
  func showError(_ failure: LaunchFailure, log: URL?) async -> Bool {
    let saw = look()
    lock.withLock { seen = saw }
    return true
  }
  func finished(_ outcome: LaunchOutcome) async {}
}
