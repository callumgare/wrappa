import Foundation
import Testing
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for opening an app: its launcher run headless, as a test runs it, and
/// what it showed, wrote and left (Tests/Fixtures/README.md, under "`launch/`"; each case
/// cites its requirement).
@Suite struct LaunchFixtureTests {
  static let launches = RunLimiter(ProcessInfo.processInfo.activeProcessorCount)

  @Test(.timeLimit(.minutes(10)), arguments: try readyFixtures(in: "launch"))
  func launchesAsTheSpecSays(fixture original: FixtureCase) async throws {
    let run = try LaunchFixtureRun(
      original, server: try await LaunchFixtureRun.server(for: original))
    defer { run.cleanUp() }
    guard let app = try await run.makeApp() else { return }
    try run.prepare()
    // As many launchers at once as the Mac has cores: run all at once, a loaded Mac
    // took more than the time a case gives a step to get ready.
    // The time limit counts the wait for a turn too.
    await Self.launches.enter()
    let result: LaunchResult
    do {
      result = try await run.launch(app)
    } catch {
      await Self.launches.leave()
      throw error
    }
    await Self.launches.leave()
    try run.check(result, app: app)
  }
}

/// One `launch/` case's run: its folder (`$WORK`), the app, and what the launcher did.
struct LaunchFixtureRun {
  /// The case, copied into `$WORK/case` with its placeholders replaced.
  let fixture: FixtureCase
  let work: URL
  let home: URL
  let temporary: URL
  /// This run's id, `$RUN`.
  let runID: String
  let placeholders: [String: String]
  /// `case.json`, placeholders replaced.
  let info: WrappaTestSupport.JSONValue
  /// The case's `server`, serving its folder, as a `build/` case's does.
  let server: FixtureHTTPServer?

  /// The local server a case with `server` has (Tests/Fixtures/README.md, under
  /// "Downloads and archives"), serving the case's own folder, its routes scripted.
  static func server(for original: FixtureCase) async throws -> FixtureHTTPServer? {
    let info = try WrappaTestSupport.JSONValue(data: Data(contentsOf: original.file("case.json")))
    guard let wanted = info["server"] else { return nil }
    let server = try await FixtureHTTPServer(serving: original.folder)
    if case .object(let routes)? = wanted["routes"] {
      server.setRoutes(
        routes.mapValues { list in
          guard case .array(let responses) = list else { return [] }
          return responses.map(FixtureHTTPServer.Response.init(json:))
        })
    }
    return server
  }

  init(_ original: FixtureCase, server: FixtureHTTPServer? = nil) throws {
    self.server = server
    // The real path, so a program's `pwd -P` and a path the launcher names compare. A
    // store case's home is `/private/var/…` too, as a lock link from one must still lead
    // to its lock.
    let made = try temporaryFolder("launch")
    let real = try #require(realpath(made.path(percentEncoded: false), nil))
    defer { free(real) }
    work = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    home = work.appending(path: "home", directoryHint: .isDirectory)
    temporary = work.appending(path: "tmp", directoryHint: .isDirectory)
    for folder in [home, temporary] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    runID = String(UUID().uuidString.prefix(8)).lowercased()
    let copy = work.appending(path: "case", directoryHint: .isDirectory)
    try FileManager.default.copyItem(at: original.folder, to: copy)
    placeholders = [
      "$WORK": work.path(percentEncoded: false).trimmingSuffixSlash,
      "$HOME": home.path(percentEncoded: false).trimmingSuffixSlash,
      "$TMPDIR": temporary.path(percentEncoded: false).trimmingSuffixSlash,
      "$CASE_DIR": copy.path(percentEncoded: false).trimmingSuffixSlash,
      "$HELPER": try builtProductsFolder().appending(path: "wrappa-test-helper")
        .path(percentEncoded: false),
      "$RUN": runID,
      "$MAC_ARCH": Self.macArch, "$MAC_MACOS": Self.macOSVersion,
      "$HANDLER": try testHandlerProgram().path(percentEncoded: false),
    ].merging(
      server.map { ["$SERVER": $0.origin, "$LOCALHOST_SERVER": $0.localhostOrigin] } ?? [:]
    ) { $1 }
    try Self.replace(placeholders, in: copy)
    fixture = try FixtureCase(area: original.area, folder: copy)
    info = try WrappaTestSupport.JSONValue(
      data: Data(contentsOf: copy.appending(path: "case.json")))
  }

  /// Every placeholder replaced in the case's `.wap` file, `launch.json` and JSON files.
  static func replace(_ placeholders: [String: String], in folder: URL) throws {
    let ordered = placeholders.sorted { $0.key.count > $1.key.count }
    let names = try FileManager.default.contentsOfDirectory(
      atPath: folder.path(percentEncoded: false))
    for name in names where name == "app.wap" || name.hasSuffix(".json") {
      let file = folder.appending(path: name)
      let text = try String(contentsOf: file, encoding: .utf8)
      try ordered.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        .write(to: file, atomically: true, encoding: .utf8)
    }
  }

  /// The Mac's own architecture, not the test process's: docs/wrapp/value-expressions.md
  /// § "The Mac".
  static var macArch: String {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    let found = sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0
    return found && value == 1 ? "arm64" : "x86_64"
  }

  static var macOSVersion: String {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return "\(version.majorVersion).\(version.minorVersion)"
  }

  func cleanUp() {
    server?.stop()
    killProcesses { $0.contains { $0.hasPrefix("--tag=") && $0.contains(runID) } }
    killLeftovers(of: work)
    FixtureTree.remove(work)
  }

  /// `rules-script`'s handlers, each a rules script in the case's copy
  /// (Tests/Fixtures/README.md, under "Handlers in a `.wap` file").
  func placeHandlers() throws {
    guard case .object(let scripts)? = info["rules-script"] else { return }
    for case (let path, .string(let file)) in scripts {
      try HandlerUses.writeRulesScript(
        at: fixture.file(path), rules: fixture.file(file), placeholders: placeholders)
    }
  }

  /// `$WORK/Out/Built.app`: built from the case's `.wap` file, or made from its hand-written
  /// `launch.json` and `app/`, then given the debug-built launcher. Nil when the build
  /// failed, which is recorded.
  func makeApp() async throws -> URL? {
    let app = work.appending(path: "Out/Built.app", directoryHint: .isDirectory)
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    let manager = FileManager.default
    if manager.fileExists(atPath: fixture.file("app.wap").path(percentEncoded: false)) {
      try placeHandlers()
      let roots = Roots(
        home: home, sharedDownloads: work.appending(path: "shared-downloads"),
        temporary: temporary)
      let wrappa = try fixtureWrappa(
        fixture, caches: work.appending(path: "caches"), roots: roots, request: info["request"])
      var request = fixtureRequest(fixture, given: info["request"])
      request.destination = .init(app, replacing: .anything)
      do {
        try await wrappa.build(request) { _ in }
      } catch {
        Issue.record("the case's app couldn't be built: \(error)")
        return nil
      }
    } else {
      try makeWrittenApp(contents)
    }
    let launcher = contents.appending(path: "MacOS/wrappa-launcher")
    try manager.createDirectory(
      at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
    if manager.fileExists(atPath: launcher.path(percentEncoded: false)) {
      try manager.removeItem(at: launcher)
    }
    try placeExecutable(
      try builtProductsFolder().appending(path: "wrappa-launcher"), at: launcher)
    return app
  }

  /// An app from the case's own `launch.json`, its `app/` as `Contents/`, and an
  /// `Info.plist` naming `app-id`.
  func makeWrittenApp(_ contents: URL) throws {
    let manager = FileManager.default
    let own = fixture.file("app")
    if manager.fileExists(atPath: own.path(percentEncoded: false)) {
      try manager.createDirectory(
        at: contents.deletingLastPathComponent(), withIntermediateDirectories: true)
      try manager.copyItem(at: own, to: contents)
    }
    let wrappa = contents.appending(path: "Resources/wrappa", directoryHint: .isDirectory)
    try manager.createDirectory(at: wrappa, withIntermediateDirectories: true)
    try manager.copyItem(at: fixture.file("launch.json"), to: wrappa.appending(path: "launch.json"))
    var id = "com.example.launch"
    if case .string(let given)? = info["app-id"] { id = given }
    let plist: [String: Any] = [
      "CFBundleIdentifier": id, "CFBundleName": "Built", "CFBundleExecutable": "wrappa-launcher",
      "CFBundlePackageType": "APPL",
    ]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
      .write(to: contents.appending(path: "Info.plist"))
  }

  /// A path from `$WORK`, or an absolute one as it is.
  func place(_ path: String) -> URL {
    path.hasPrefix("/") ? URL(fileURLWithPath: path) : work.appending(path: path)
  }

  /// `prepare`'s `write`, then `age`.
  func prepare() throws {
    let manager = FileManager.default
    if case .object(let writes)? = info["prepare"]?["write"] {
      for case (let path, .string(let text)) in writes.sorted(by: { $0.key < $1.key }) {
        let target = place(path)
        try manager.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target)
      }
    }
    if case .object(let ages)? = info["prepare"]?["age"] {
      for case (let path, .number(let seconds)) in ages {
        try manager.setAttributes(
          [.modificationDate: Date().addingTimeInterval(-seconds)],
          ofItemAtPath: place(path).path(percentEncoded: false))
      }
    }
  }
}

/// What one run of the launcher did.
struct LaunchResult {
  /// Its exit status, or `"signal <n>"` when a signal ended it.
  var exitStatus: WrappaTestSupport.JSONValue
  var ui: [WrappaTestSupport.JSONValue]
  var output: String
  var errorOutput: String
}

extension LaunchFixtureRun {
  /// The app's folder for the person's files and its logs are named by its bundle id.
  func bundleID(_ app: URL) -> String {
    let plist = app.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: plist),
      let read = try? PropertyListSerialization.propertyList(from: data, format: nil),
      let dictionary = read as? [String: Any], let id = dictionary["CFBundleIdentifier"] as? String
    else { return "" }
    return id
  }

  /// The folder the app's logs are kept in.
  func logFolder(_ app: URL) -> URL {
    home.appending(path: "Library/Logs/wrappa/\(bundleID(app))", directoryHint: .isDirectory)
  }

  /// Runs the app's launcher headless, recording what its UI would have shown, with the
  /// environment launchd gives an app, `HOME` and `TMPDIR` the case's own. `quit` sends
  /// it a signal once a file exists.
  func launch(_ app: URL) async throws -> LaunchResult {
    let record = work.appending(path: "ui.jsonl")
    let output = work.appending(path: "launcher.out")
    let errors = work.appending(path: "launcher.err")
    for file in [output, errors] {
      FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
    }
    let process = Process()
    process.executableURL = app.appending(path: "Contents/MacOS/wrappa-launcher")
    process.arguments = ["--headless", "--record-ui=\(record.path(percentEncoded: false))"]
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = try FileHandle(forWritingTo: output)
    process.standardError = try FileHandle(forWritingTo: errors)
    try process.run()
    try await waitUntilStarted(process, record: record)
    try await quitWhenAsked(process)
    var ended = await awaitTermination(process, timeout: .seconds(120))
    if ended == nil {
      kill(process.processIdentifier, SIGKILL)
      ended = await awaitTermination(process, timeout: .seconds(10))
      Issue.record("the launcher was still running after 120 s, and was killed")
    }
    // How it ended, as the wait saw it, not `Process`'s fields, which can say "signal 0"
    // for an exit the wait reaped first.
    let exitStatus: WrappaTestSupport.JSONValue =
      switch ended {
      case .signal(let signal)?: .string("signal \(signal)")
      case .exit(let code)?: .number(Double(code))
      case nil: .number(-1)
      }
    let lines = String(decoding: (try? Data(contentsOf: record)) ?? Data(), as: UTF8.self)
      .split(separator: "\n").map {
        (try? WrappaTestSupport.JSONValue(text: String($0))) ?? .string(String($0))
      }
    return LaunchResult(
      exitStatus: exitStatus, ui: lines,
      output: String(decoding: (try? Data(contentsOf: output)) ?? Data(), as: UTF8.self),
      errorOutput: String(decoding: (try? Data(contentsOf: errors)) ?? Data(), as: UTF8.self))
  }

  var environment: [String: String] {
    var environment = [
      "HOME": home.path(percentEncoded: false).trimmingSuffixSlash,
      "TMPDIR": temporary.path(percentEncoded: false).trimmingSuffixSlash + "/",
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      // The Mac's download cache, which a debug launcher reads in place of
      // /Library/Caches/wrappa/downloads, so a launch never reaches the real one.
      "WRAPPA_TEST_SHARED_DOWNLOADS": work.appending(path: "shared-downloads")
        .path(percentEncoded: false),
      // A handler's time to answer `hello`, as long as the build's: a full run starts so
      // many new programs that one can take over wrappa's minute to start.
      "WRAPPA_TEST_HELLO_LIMIT": testHelloTimeLimitSeconds,
    ]
    if case .object(let given)? = info["environment"] {
      for case (let name, .string(let value)) in given { environment[name] = value }
    }
    if case .number(let seconds)? = info["quit-grace"] {
      environment["WRAPPA_TEST_QUIT_GRACE"] = String(seconds)
    }
    return environment
  }

  /// Waits for the launcher's first record, `started`, so the time macOS takes to check a
  /// new launcher before it runs isn't counted against the case's time limits.
  ///
  /// @see docs/testing.md § "Running the launcher headless" - `started` is
  /// written first thing in the launcher's `main`
  func waitUntilStarted(_ process: Process, record: URL) async throws {
    // Only a backstop: a check is seconds, or a minute or two with many at once.
    let deadline = Date().addingTimeInterval(5 * 60)
    while true {
      // Asked before the record is read: a launch that ends at once can record and exit
      // between the two.
      let running = process.isRunning
      let text = (try? String(contentsOf: record, encoding: .utf8)) ?? ""
      if let first = text.split(separator: "\n").first {
        let line = try WrappaTestSupport.JSONValue(text: String(first))
        #expect(line == .object(["kind": .string("started")]), "its first record is started")
        return
      }
      guard running else {
        Issue.record("the launcher exited without recording started")
        return
      }
      guard Date() < deadline else {
        Issue.record("the launcher didn't record started within 5 minutes")
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  /// `quit`: `{"signal": "TERM", "when-file": "<path>"}`, the signal sent to the launcher
  /// once the file exists.
  func quitWhenAsked(_ process: Process) async throws {
    guard case .string(let name)? = info["quit"]?["signal"],
      case .string(let path)? = info["quit"]?["when-file"]
    else { return }
    let signals = ["TERM": SIGTERM, "INT": SIGINT, "HUP": SIGHUP, "KILL": SIGKILL]
    let signal = try #require(signals[name], "quit's signal is TERM, INT, HUP or KILL")
    // Only a backstop: the case's step makes the file as soon as it can.
    let deadline = Date().addingTimeInterval(60)
    while !FileManager.default.fileExists(atPath: place(path).path(percentEncoded: false)) {
      guard process.isRunning else {
        Issue.record("the launcher exited before \(path) appeared, so wasn't sent SIG\(name)")
        return
      }
      guard Date() < deadline else {
        Issue.record("\(path) never appeared, so the launcher wasn't sent SIG\(name)")
        return
      }
      try await Task.sleep(for: .milliseconds(20))
    }
    kill(process.processIdentifier, signal)
  }
}

extension String {
  var trimmingSuffixSlash: String {
    hasSuffix("/") && count > 1 ? String(dropLast()) : self
  }
}
