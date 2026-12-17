import Foundation
import RosettaKit
import Synchronization
import Testing
@_spi(Testing) import WineKit
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// A caller's own launcher, played by the test: an app built with `APP --executable`, then
/// opened through `WrappaRuntime`, `RosettaKit` and `WineKit` alone, never `WrappaLaunch`
/// (Tests/Fixtures/README.md, under "`own-launcher/`").
@Suite struct OwnLauncherTests {
  /// @see Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher"
  @Test(.timeLimit(.minutes(5)))
  func aCallersLauncherRunsWineThroughTheLibrariesAlone() async throws {
    let original = try FixtureCase(
      area: "own-launcher", folder: Repo.fixtures.appending(path: "own-launcher/fake-wine"))
    let run = try LaunchFixtureRun(
      original, server: try await LaunchFixtureRun.server(for: original))
    defer { run.cleanUp() }
    let roots = Roots(
      home: run.home, sharedDownloads: run.work.appending(path: "shared-downloads"),
      temporary: run.temporary)
    let app = try await Self.build(run, roots: roots)

    // The stores, found by their names in the `.wap` file, and the locks of those that
    // have one held for as long as Wine runs: docs/app-runtime.md § "Another executable".
    var locks: [StoreLock] = []
    defer { for lock in locks { lock.release() } }
    var folders: [String: URL] = [:]
    for name in ["wine::prefix-data", "wine::temp", "wine::gstreamer"] {
      let store = try StoreLocation(app: app, named: name, roots: roots)
      if store.lockFile != nil {
        try store.prepare()
        locks.append(try await StoreLock.take(for: store, holder: .app(store.appID)))
        try store.complete()
      } else {
        try store.make()
      }
      folders[name] = store.contents
    }
    #expect(locks.count == 1, "only prefix-data has a lock")

    // Rosetta, which WineKit leaves to its caller, stood in for.
    // docs/modules/rosetta.md § "A caller's own launcher"
    let rosetta = RosettaInstaller(isAppleSilicon: { true }, check: { true }, open: { _ in })
    #expect(await rosetta.isInstalled())

    let session = try WineLaunchSession(
      app: app, caches: run.home.appending(path: "Library/Caches/wrappa"),
      prefixData: try #require(folders["wine::prefix-data"]),
      temp: try #require(folders["wine::temp"]), imaging: FolderImaging())
    let environment = [
      "HOME": run.home.path(percentEncoded: false), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      "TMPDIR": run.temporary.path(percentEncoded: false),
    ]
    let log = Lines()
    try await session.open(inherited: environment, log: log.add)
    let attached = session.place.folder.appending(path: ".prefix.folder-imaging.json")
    #expect(FileManager.default.fileExists(atPath: attached.path(percentEncoded: false)))

    let programs = WinePrograms(
      session: session, gstreamer: folders["wine::gstreamer"], inherited: environment,
      outputFolder: run.temporary)
    try await programs.startDesktop()
    // Wine's server, alive until Wine is shut down, so the shutdown waits for the
    // programs that are left.
    let server = try await Self.startServer(programs)
    defer { if server.isRunning { server.terminate() } }

    // A leftover, which never ends by itself, then the game, its output streamed.
    let overlay = try await programs.start(#"C:\spawns.exe overlay.exe sleep 60s"#)
    #expect(await overlay.wait() == 0)
    // Lines 2 s apart, so the game outlives the search for it on a loaded Mac; it's
    // looked for before its output is read, as that's tailed from a file and can lag.
    let game = try await programs.start(#"C:\runs.exe game.exe lines 3 2s /dev/stdout"#)
    let found = await programs.waitForProcess(
      named: "GAME.EXE", until: Date().addingTimeInterval(30))
    #expect(found?.name == "game.exe")
    var output = game.output.makeAsyncIterator()
    #expect(await output.next() == "line 1")
    #expect(await game.wait() == 0)
    var rest: [String] = []
    while let line = await output.next() { rest.append(line) }
    #expect(rest == ["line 2", "line 3", "ran runs.exe"])
    #expect(programs.processes(named: "overlay.exe").count == 1)

    // Named as a leftover, the overlay doesn't hold Wine's shutdown for its grace period,
    // made long here so a wait for it would show.
    let started = Date()
    let report = try await programs.shutDown(
      leftovers: ["overlay.exe"], periods: WineServer.Periods(grace: 120))
    #expect(Date().timeIntervalSince(started) < 60)
    #expect(report.ending == .killed)
    #expect(report.killed == ["overlay.exe"])
    #expect(try await Self.noneLeft(programs))

    try await session.close(inherited: environment, log: log.add)
    #expect(!FileManager.default.fileExists(atPath: attached.path(percentEncoded: false)))
    let shadow = try WineAppPrefix(
      app: app, prefixData: try #require(folders["wine::prefix-data"]),
      caches: run.home.appending(path: "Library/Caches/wrappa"))
    #expect(shadow.shadow != nil, "the session's shadow is kept in prefix-data")
  }

  /// The case's app, built into `$WORK/Out/Own.app`.
  static func build(_ run: LaunchFixtureRun, roots: Roots) async throws -> URL {
    let app = run.work.appending(path: "Out/Own.app", directoryHint: .isDirectory)
    let wrappa = try fixtureWrappa(
      run.fixture, caches: run.work.appending(path: "caches"), roots: roots,
      request: run.info["request"])
    var request = fixtureRequest(run.fixture, given: run.info["request"])
    request.destination = .init(app, replacing: .anything)
    try await wrappa.build(request) { _ in }
    let launcher = app.appending(path: "Contents/MacOS/wrappa-launcher")
    #expect(!FileManager.default.fileExists(atPath: launcher.path(percentEncoded: false)))
    return app
  }

  /// `wineserver --foreground`, as a program's first start would leave it, once it's up
  /// (the fake's `wineserver -k0` succeeds).
  static func startServer(_ programs: WinePrograms) async throws -> Process {
    let server = try wineserver(["--foreground"], programs)
    for _ in 0..<200 {
      let check = try wineserver(["-k0"], programs)
      check.waitUntilExit()
      if check.terminationStatus == 0 { return server }
      try await Task.sleep(for: .milliseconds(50))
    }
    server.terminate()
    throw OwnLauncherError("the fake wineserver never started")
  }

  static func wineserver(_ arguments: [String], _ programs: WinePrograms) throws -> Process {
    let process = Process()
    process.executableURL = programs.installation.wineserver
    process.arguments = arguments
    process.environment = programs.environment()
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return process
  }

  /// Waits up to 10 s for none of Wine's processes to be left: those killed may take a
  /// moment to go.
  static func noneLeft(_ programs: WinePrograms) async throws -> Bool {
    for _ in 0..<100 {
      if programs.processes().isEmpty { return true }
      try await Task.sleep(for: .milliseconds(100))
    }
    return false
  }
}

private struct OwnLauncherError: Error, CustomStringConvertible {
  var description: String
  init(_ description: String) { self.description = description }
}

/// Log lines, gathered from any thread.
private final class Lines: Sendable {
  private let lines = Mutex<[String]>([])
  @Sendable func add(_ line: String) { lines.withLock { $0.append(line) } }
}
