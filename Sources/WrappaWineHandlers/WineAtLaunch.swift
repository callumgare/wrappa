import Foundation
@_spi(Testing) import WineKit
import WrappaExtensionKit
import WrappaRosettaHandlers

/// Wine's session at launch, as the module's steps share it: opened by the first that
/// needs the prefix, held by each that does while it does, and closed once nothing holds
/// it, or at the launch's end (docs/modules/wine.md § "At launch").
enum WineLaunch {
  /// The stores a step that may open the session needs, as its `stores` need declares
  /// them; the runner's needs `gstreamer` beside them (docs/modules/wine.md § "Its stores").
  static let prefixDataStore = "store://prefix-data"
  static let tempStore = "store://temp"
  static let gstreamerStore = "store://gstreamer"

  /// Declares the stores the session needs, when the step is planned.
  static func declareNeeds(_ step: any StepContext, runner: Bool = false) async throws {
    for store in [prefixDataStore, tempStore] + (runner ? [gstreamerStore] : []) {
      _ = try await step.store(store, write: true, rebuildOnContentsChange: false)
    }
  }

  /// The session for the step's app: its `Contents/`, its bundle id, the stores as
  /// granted, and `HOME` from the launch's environment.
  static func session(_ step: any StepContext) async throws -> WineLaunchSession {
    let contents = try step.tree()
    let info = contents.appending(path: "Info.plist")
    guard let data = try? Data(contentsOf: info),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let appID = plist["CFBundleIdentifier"] as? String
    else {
      throw step.refuse("the app's Info.plist has no bundle id, which Wine's session is kept by")
    }
    let home =
      (step as? any CoreModuleStepContext)?.environment["HOME"]
      ?? FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
    let caches = URL(fileURLWithPath: home, isDirectory: true)
      .appending(path: "Library/Caches/wrappa", directoryHint: .isDirectory)
    let prefixData = try await step.store(
      prefixDataStore, write: true, rebuildOnContentsChange: false)
    let temp = try await step.store(tempStore, write: true, rebuildOnContentsChange: false)
    do {
      return try WineLaunchSession(
        contents: contents, place: WineLaunchPlace(appID: appID, caches: caches),
        prefixData: prefixData, temp: temp, imaging: PrefixPack.imaging(step))
    } catch let error as WineError {
      throw step.refuse(error.message)
    }
  }

  /// The launch's environment for Wine's processes, without a test's hooks.
  static func inherited(_ step: any StepContext) -> [String: String] {
    var inherited = (step as? any CoreModuleStepContext)?.environment ?? [:]
    for name in inherited.keys where name.hasPrefix("WRAPPA_TEST_") { inherited[name] = nil }
    return inherited
  }

  /// Wine at the session's mount point, for clearing and shutting it down.
  static func server(_ session: WineLaunchSession, _ step: any StepContext) -> WineServer {
    WineServer(
      installation: session.installation, runner: PlainWineProgramRunner(),
      environment: WineEnvironment.make(for: session.installation, inherited: inherited(step)))
  }

  /// Holds the session open for `holder` (a `RUN`, a started server, a mount, a drive),
  /// opening it first if no step has.
  @discardableResult
  static func hold(_ holder: String, _ step: any StepContext) async throws -> WineLaunchSession {
    let session = try await session(step)
    do {
      try await WineLaunchSessions.shared.hold(holder, session, step)
    } catch let error as WineError {
      throw step.refuse("Wine's session couldn't be opened: \(error.message)")
    }
    return session
  }

  /// Lets go of the session for `holder`, closing it once nothing holds it.
  static func release(_ holder: String, _ session: WineLaunchSession, _ step: any StepContext)
    async throws
  {
    do {
      try await WineLaunchSessions.shared.release(holder, session, step)
    } catch let error as WineError {
      throw step.refuse("Wine's session couldn't be closed: \(error.message)")
    }
  }
}

/// The sessions open in this process, by their place's folder, each with what holds it.
actor WineLaunchSessions {
  static let shared = WineLaunchSessions()

  struct Open {
    var holders: Set<String>
    var watcher: Task<Void, Never>
  }

  private var open: [String: Open] = [:]
  private var opening: [String: Task<Void, any Error>] = [:]

  func isOpen(_ session: WineLaunchSession) -> Bool {
    open[Self.key(session)] != nil
  }

  static func key(_ session: WineLaunchSession) -> String {
    session.place.folder.path(percentEncoded: false)
  }

  func hold(_ holder: String, _ session: WineLaunchSession, _ step: any StepContext) async throws {
    let key = Self.key(session)
    if let pending = opening[key] { try await pending.value }
    if open[key] != nil {
      open[key]?.holders.insert(holder)
      return
    }
    let task = Task { try await Self.open(session, step) }
    opening[key] = task
    defer { opening[key] = nil }
    try await task.value
    let core = step as? any CoreModuleStepContext
    // docs/modules/wine.md § "At launch" - Wine's saves are watched every two seconds.
    let watcher = Task.detached {
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        do {
          try session.splitIfSaved()
        } catch {
          core?.log("Wine's registry couldn't be split into its layers: \(error)")
        }
      }
    }
    open[key] = Open(holders: [holder], watcher: watcher)
    // docs/modules/wine.md § "At launch" - whatever is still open at the launch's end is
    // closed.
    let server = WineLaunch.server(session, step)
    await core?.atLaunchEnd("wine-session \(key)") {
      await WineLaunchSessions.shared.closeAtEnd(session, server: server) { core?.log($0) }
    }
  }

  /// Opens it: Rosetta required, as a launch's `ROSETTA::REQUIRE` requires it, then
  /// `WineLaunchSession.open`.
  private static func open(_ session: WineLaunchSession, _ step: any StepContext) async throws {
    try await Require.requireAtLaunch(step)
    let core = step as? any CoreModuleStepContext
    core?.log(
      "opening Wine's session: the prefix attached at "
        + session.place.prefix.path(percentEncoded: false))
    try await session.open(server: WineLaunch.server(session, step)) { core?.log($0) }
    if WineTree.hook("WRAPPA_TEST_WINE_GRAPHICS", step) == "null" {
      try PrefixSetup.seedNullDriver(session.place.prefix)
    }
  }

  func release(_ holder: String, _ session: WineLaunchSession, _ step: any StepContext)
    async throws
  {
    let key = Self.key(session)
    guard var entry = open[key] else { return }
    entry.holders.remove(holder)
    guard entry.holders.isEmpty else {
      open[key] = entry
      return
    }
    try await close(session, server: WineLaunch.server(session, step)) {
      (step as? any CoreModuleStepContext)?.log($0)
    }
  }

  /// Closes it, whatever holds it.
  private func close(
    _ session: WineLaunchSession, server: WineServer, log: @escaping @Sendable (String) -> Void
  ) async throws {
    let key = Self.key(session)
    guard let entry = open.removeValue(forKey: key) else { return }
    entry.watcher.cancel()
    log("closing Wine's session")
    do {
      try await session.close(server: server, log: log)
    } catch {
      // Left for the next launch to recover; this one may try again at its end.
      open[key] = Open(holders: [], watcher: Task {})
      throw error
    }
  }

  /// At the launch's end: closed if it's still open, a failure logged.
  func closeAtEnd(
    _ session: WineLaunchSession, server: WineServer, log: @escaping @Sendable (String) -> Void
  ) async {
    do {
      try await close(session, server: server, log: log)
    } catch {
      log("Wine's session couldn't be closed at the launch's end: \(error)")
      open[Self.key(session)] = nil
    }
  }
}
