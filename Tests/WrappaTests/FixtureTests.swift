import Foundation
import Testing
import WrappaExtensionKit
import WrappaRosetta
import WrappaRuntime
import WrappaTestSupport
import WrappaWine

@_spi(Testing) @testable import Wrappa

/// A `Wrappa` for a fixture case: caches of its own, roots (home, shared downloads,
/// temporary folder) beside them unless given, the Mac the case gives, and the resource
/// bundle the build made. `request` is the case's `request`, placeholders replaced, when
/// the caller has replaced them itself. `case.json`'s `handler-time-limit` (seconds)
/// shortens its handlers' limits (Tests/Fixtures/README.md); without it, `hello` is given
/// a minute, as a handler can take over 10 s to start in a full run.
func fixtureWrappa(
  _ fixture: FixtureCase, caches: URL, downloadProviders: [any DownloadProvider] = [],
  roots: Roots? = nil, request: WrappaTestSupport.JSONValue? = nil,
  log: (@Sendable (LogEntry) -> Void)? = nil
) throws -> Wrappa {
  var configuration = Configuration(
    caches: .isolated(at: caches), downloadProviders: downloadProviders,
    resourceFolder: try builtProductsFolder(), log: log)
  configuration.roots = try roots ?? fixtureRoots(under: caches.appending(path: "roots"))
  if let mac = fixture.info.mac {
    configuration.mac = Mac(
      arch: mac.arch ?? "arm64", macos: mac.macos ?? "15.0",
      home: mac.home ?? configuration.roots.home.path(percentEncoded: false))
  }
  // The case's `search-path`, or macOS's own folders, so a case plans the same on every Mac
  // whatever the test's PATH holds.
  configuration.searchPath = .explicit(["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
  // Watchers looked at more often than a build's once a second, so the cases run quickly.
  configuration.watchInterval = 0.25
  if case .object(let request)? = request ?? fixture.info.request?.replacing(fixture.placeholders),
    case .array(let folders)? = request["search-path"]
  {
    configuration.searchPath = .explicit(
      folders.compactMap { if case .string(let folder) = $0 { folder } else { nil } })
  }
  // The case's `core-modules`, by name, or testcore (Tests/Fixtures/README.md, under
  // "Core modules").
  configuration.coreModules = [Testcore.self]
  if case .object(let request)? = request ?? fixture.info.request?.replacing(fixture.placeholders),
    case .array(let names)? = request["core-modules"]
  {
    let known: [String: any CoreModule.Type] = [
      "testcore": Testcore.self, "rosetta": Rosetta.self, "wine": Wine.self,
    ]
    configuration.coreModules = names.compactMap {
      if case .string(let name) = $0 { known[name] } else { nil }
    }
  }
  // The case's `core-environment`: tests' stand-ins a core module's work reads at build
  // (Tests/Fixtures/README.md, under "The rosetta module").
  if case .object(let request)? = request ?? fixture.info.request?.replacing(fixture.placeholders),
    case .object(let environment)? = request["core-environment"]
  {
    for case (let name, .string(let value)) in environment {
      configuration.coreModuleEnvironment[name] = value
    }
  }
  let wrappa = try Wrappa(configuration: configuration)
  let info = try? WrappaTestSupport.JSONValue(data: Data(contentsOf: fixture.file("case.json")))
  let seconds = info?["handler-time-limit"]?.numberValue
  return try seconds.map {
    try wrappa.withHandlerTimeLimit(.seconds($0), hello: testHelloTimeLimit)
  }
    ?? wrappa.withHelloTimeLimit(testHelloTimeLimit)
}

/// The build a fixture case asks for, from its `case.json`'s `request`: its `app-id`,
/// `allow-paths`, `allow-net-reqs`, `inputs` (each text, as `--input` gives it) and
/// `target`, placeholders replaced, and `cache`. `given` is the request to read instead of
/// the case's, its placeholders replaced.
func fixtureRequest(_ fixture: FixtureCase, given: WrappaTestSupport.JSONValue? = nil)
  -> BuildRequest
{
  var request = BuildRequest(file: fixture.file("app.wap"))
  let given = given ?? fixture.info.request?.replacing(fixture.placeholders)
  if case .string(let cache)? = given?["cache"], let policy = BuildRequest.Cache(rawValue: cache) {
    request.cache = policy
  }
  if case .string(let id)? = given?["app-id"] { request.app.id = id }
  if case .string(let target)? = given?["target"] { request.target = target }
  if case .string(let icon)? = given?["icon"] { request.app.icon = URL(fileURLWithPath: icon) }
  if case .object(let inputs)? = given?["inputs"] {
    for case (let name, .string(let value)) in inputs { request.inputs[name] = .text(value) }
  }
  if case .array(let paths)? = given?["allow-paths"] {
    for case .string(let path) in paths {
      if path == "*" {
        request.access.anyPath = true
      } else {
        request.access.paths.append(URL(fileURLWithPath: path))
      }
    }
  }
  if case .array(let requests)? = given?["allow-net-reqs"] {
    for case .string(let url) in requests { request.access.requests.append(url) }
  }
  // `"ad-hoc"` or `{"identity": "<name>"}`, as BuildRequest.signing takes it.
  if case .string(let identity)? = given?["signing"]?["identity"] {
    request.signing = .identity(identity)
  } else if given?["signing"] == .string("ad-hoc") {
    request.signing = .adHoc
  }
  return request
}

extension WrappaTestSupport.JSONValue {
  subscript(key: String) -> WrappaTestSupport.JSONValue? {
    if case .object(let object) = self { object[key] } else { nil }
  }
}

/// Spec-first cases for planning: a `.wap` file's plan, as JSON, or the problems that stop
/// it (Tests/Fixtures/plan; each case cites its requirement).
@Suite struct PlanFixtureTests {
  @Test(.timeLimit(.minutes(5)), arguments: try readyFixtures(in: "plan"))
  func plansAsTheSpecSays(fixture original: FixtureCase) async throws {
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let caches = try temporaryFolder("caches")
    defer { try? FileManager.default.removeItem(at: caches) }
    // The handlers its `.wap` file registers (Tests/Fixtures/README.md, under "Handlers in a
    // `.wap` file"), checked once the plan is done and its handlers ended.
    let handlers = HandlerUses(prepared: prepared)
    try handlers.place()
    let wrappa = try fixtureWrappa(fixture, caches: caches, log: { handlers.log.append($0) })
    let expectsError = FileManager.default.fileExists(
      atPath: fixture.file("error.json").path(percentEncoded: false))
    do {
      let plan = try await wrappa.plan(fixtureRequest(fixture))
      #expect(!expectsError, "planned, but the case expects it to fail")
      if !expectsError {
        let actual = try testJSON(plan.json)
        let difference = JSONSubset.difference(
          expected: try fixture.expectedJSON("plan.json"), actual: actual)
        #expect(difference == nil, "\(difference!)\nplan: \(actual)")
        // docs/swift-api.md § "Checking and planning" - `Plan` is `Decodable`, for reading
        // a recorded one: read back from its JSON, it has the same JSON, a step's fields
        // (its programs among them) kept on its run as read.
        let decoded = try JSONDecoder().decode(Plan.self, from: plan.jsonData())
        let readBack = try testJSON(decoded.json)
        let changed = JSONSubset.difference(expected: actual, actual: readBack)
        #expect(
          readBack == actual,
          "a plan read back from its JSON differs: \(changed.map { "\($0)" } ?? "")")
        try expectLaunchReadersAgree(plan, fixture.name)
      }
    } catch {
      #expect(expectsError, "failed: \(error)")
      if expectsError {
        try expectError(error, as: fixture.expectedJSON("error.json"))
      }
    }
    await wrappa.endHandlers()
    if handlers.any { try handlers.check() }
  }
}

/// Spec-first cases for building: the app a `.wap` file builds, checked file by file and
/// run, or the failure that stops it (Tests/Fixtures/build). Where the app goes, and
/// what's there, is the case's `destination` or `staged` (Tests/Fixtures/README.md, under
/// "Installing").
@Suite struct BuildFixtureTests {
  @Test(.timeLimit(.minutes(10)), arguments: try readyFixtures(in: "build"))
  func buildsAsTheSpecSays(fixture original: FixtureCase) async throws {
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    if prepared.info["builds"] != nil {
      try await FixtureSequence(prepared: prepared).run()
      return
    }
    let fixture = prepared.fixture
    let work = try temporaryFolder("build")
    defer { FixtureTree.remove(work) }
    let install = InstallCase(prepared: prepared, work: work)
    defer { install.killRunning() }
    let caches = work.appending(path: "caches")
    try prepared.seedDownloadCache(caches: caches)
    try install.prepare()
    // The handlers its `.wap` file registers (Tests/Fixtures/README.md, under "Handlers in a
    // `.wap` file"), checked once the build is done and its handlers ended.
    let handlers = HandlerUses(prepared: prepared)
    try handlers.place()
    let wrappa = try fixtureWrappa(
      fixture, caches: caches, downloadProviders: prepared.downloadProviders,
      log: { handlers.log.append($0) })
    var request = fixtureRequest(fixture, given: install.info["request"])
    let expectsError = FileManager.default.fileExists(
      atPath: fixture.file("error.json").path(percentEncoded: false))
    let events = EventLog()
    defer {
      checkEvents(
        events.json, file: fixture.file("events.json"), placeholders: install.placeholders)
      checkEventsSchema(events.kitJSON, of: fixture)
    }
    if install.info["staged"] != nil {
      if let app = try await install.runStaged(
        wrappa, request, caches: caches, events: events, expectsError: expectsError)
      {
        try await checkApp(app, fixture: fixture, install: install, work: work)
      }
      await install.stopRunning()
      await BackgroundRemoval.waitForAll()
      install.check(install.info["after"], when: "after")
      try await prepared.checkAfter(caches: caches, placeholders: install.placeholders)
      return
    }
    let app = install.destination
    request.destination = .init(app, replacing: install.replacing)
    try await install.placeDestination()
    do {
      if let cancelAt = install.info["cancel-at"] {
        await buildCancelling(wrappa, request, at: cancelAt) { event in
          events.append(event)
          handlers.record(event)
        }
      } else {
        try await wrappa.build(request) { event in
          events.append(event)
          handlers.record(event)
        }
        #expect(!expectsError, "built, but the case expects it to fail")
        if !expectsError {
          try await checkApp(app, fixture: fixture, install: install, work: work)
        }
      }
    } catch {
      if fixture.name == "unpack-dmg", "\(error)".contains("couldn't be attached") {
        try Test.cancel("skipped: this Mac can't attach disk images: \(error)")
      }
      #expect(expectsError, "failed: \(error)")
      if expectsError {
        try expectError(error, as: fixture.expectedJSON("error.json"))
      }
    }
    await install.stopRunning()
    await wrappa.endHandlers()
    if handlers.any { try handlers.check() }
    // What's removed in the background (abandoned staging, a dropped StagedApp) is gone
    // before what's left is checked.
    await BackgroundRemoval.waitForAll()
    install.check(install.info["after"], when: "after")
    try await prepared.checkAfter(caches: caches, placeholders: install.placeholders)
  }

  /// The app as `app.json`, `expected-files/` and `expected-plists/` describe it.
  func checkApp(_ app: URL, fixture: FixtureCase, install: InstallCase, work: URL) async throws {
    let described = fixture.file("app.json")
    if FileManager.default.fileExists(atPath: described.path(percentEncoded: false)) {
      try await check(
        app,
        against: WrappaTestSupport.JSONValue(data: Data(contentsOf: described))
          .replacing(install.placeholders), work: work)
    }
    try checkFiles(app, in: fixture.folder)
  }

  /// The build's events as an `events.json` expects them, when the case has one
  /// (Tests/Fixtures/README.md, under "Events"); a `log.json` is checked the same way.
  /// `context`, such as what the build logged, is added to a failure's message.
  func checkEvents(
    _ events: [WrappaTestSupport.JSONValue], file: URL, placeholders: [String: String],
    context: String = ""
  ) {
    // For moving a case's events.json to a new shape: each case's events, written where
    // WRAPPA_DUMP_EVENTS names.
    if let dump = ProcessInfo.processInfo.environment["WRAPPA_DUMP_EVENTS"] {
      let name = file.deletingLastPathComponent().lastPathComponent
      let text = events.map { "\($0)" }.joined(separator: "\n")
      try? FileManager.default.createDirectory(
        atPath: dump, withIntermediateDirectories: true)
      try? text.write(
        toFile: "\(dump)/\(name)\(context.isEmpty ? "" : "-" + String(context.hashValue)).jsonl",
        atomically: true, encoding: .utf8)
    }
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)),
      let expected = try? WrappaTestSupport.JSONValue(data: Data(contentsOf: file))
        .replacing(placeholders)
    else { return }
    let difference = JSONSubset.eventsDifference(expected: expected, events: events)
    #expect(
      difference == nil,
      "\(difference!)\nevents:\n\(events.map { "\($0)" }.joined(separator: "\n"))\n\(context)")
  }

  /// The built app as `app.json` describes it: `files` (each with its `mode`),
  /// `info-plist`, `launch-json`, and `run`, which runs the app's launcher directly.
  func check(_ app: URL, against expected: WrappaTestSupport.JSONValue, work: URL) async throws {
    let contents = app.appending(path: "Contents")
    let actual = try await describe(app, expected: expected, work: work)
    let difference = JSONSubset.difference(expected: expected, actual: actual)
    #expect(difference == nil, "\(difference!)\napp: \(actual)")
    _ = contents
  }

  func describe(_ app: URL, expected: WrappaTestSupport.JSONValue, work: URL) async throws
    -> WrappaTestSupport.JSONValue
  {
    let contents = app.appending(path: "Contents")
    var description: [String: WrappaTestSupport.JSONValue] = [:]
    if case .object(let expectedObject) = expected {
      if case .object(let files)? = expectedObject["files"] {
        var found: [String: WrappaTestSupport.JSONValue] = [:]
        for path in files.keys {
          let url = contents.appending(path: path)
          let filePath = url.path(percentEncoded: false)
          guard
            let attributes = try? FileManager.default.attributesOfItem(atPath: filePath),
            let mode = attributes[.posixPermissions] as? Int
          else { continue }
          var file: [String: WrappaTestSupport.JSONValue] = [
            "mode": .string(String(mode, radix: 8))
          ]
          // A link's target, as it's written; a file's contents, as text.
          if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: filePath) {
            file["link"] = .string(target)
          } else if attributes[.type] as? FileAttributeType == .typeRegular,
            let data = FileManager.default.contents(atPath: filePath)
          {
            file["contents"] = .string(String(decoding: data, as: UTF8.self))
          }
          found[path] = .object(file)
        }
        description["files"] = .object(found)
      }
      if expectedObject["info-plist"] != nil {
        let data = try Data(contentsOf: contents.appending(path: "Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let json = try JSONSerialization.data(withJSONObject: plist)
        description["info-plist"] = try WrappaTestSupport.JSONValue(data: json)
      }
      if expectedObject["launch-json"] != nil {
        description["launch-json"] = try WrappaTestSupport.JSONValue(
          data: Data(contentsOf: contents.appending(path: "Resources/wrappa/launch.json")))
      }
      if expectedObject["codesign-verify"] != nil {
        // The app as macOS checks it, nested code included.
        let result = try await runProgram(
          "/usr/bin/codesign",
          ["--verify", "--deep", "--strict", app.path(percentEncoded: false)])
        description["codesign-verify"] = .string(
          result.status == 0 ? "valid" : "invalid: \(result.errorOutput)")
      }
      if expectedObject["info-plist-format"] != nil {
        description["info-plist-format"] = try InstallCase.infoPlistFormat(app)
      }
      if expectedObject["app-info"] != nil {
        description["app-info"] = InstallCase.appInfoJSON(app)
      }
      if case .object(let signatures)? = expectedObject["signatures"] {
        description["signatures"] = try await InstallCase.signaturesJSON(
          app, paths: signatures.keys.sorted())
      }
      if case .object(let run)? = expectedObject["run"] {
        description["run"] = try await runApp(contents, run: run, work: work)
      }
    }
    return .object(description)
  }
}
