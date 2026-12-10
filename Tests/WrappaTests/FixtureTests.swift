import Foundation
import Testing
import WrappaExtensionKit
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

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
  let wrappa = try Wrappa(configuration: configuration)
  let info = try? WrappaTestSupport.JSONValue(data: Data(contentsOf: fixture.file("case.json")))
  let seconds = info?["handler-time-limit"]?.numberValue
  return try seconds.map { try wrappa.withHandlerTimeLimit(.seconds($0)) }
    ?? wrappa.withHelloTimeLimit(.seconds(60))
}

/// The build a fixture case asks for, from its `case.json`'s `request`: its `app-id`,
/// `allow-paths`, `allow-net-reqs`, `inputs` (each text, as `--input` gives it) and
/// `target`, placeholders replaced, and `cache`. `given` is the request to read instead of
/// the case's, its placeholders replaced.
func fixtureRequest(_ fixture: FixtureCase, given: WrappaTestSupport.JSONValue? = nil)
  -> BuildRequest
{
  var request = BuildRequest(wrappfile: fixture.file("Wrappfile"))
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
  return request
}

extension WrappaTestSupport.JSONValue {
  subscript(key: String) -> WrappaTestSupport.JSONValue? {
    if case .object(let object) = self { object[key] } else { nil }
  }
}

/// A failure as fixtures' `error.json` states it.
func errorJSON(_ error: Error) -> WrappaTestSupport.JSONValue {
  guard let error = error as? WrappaError else {
    return .object(["code": .string("not-a-wrappa-error"), "message": .string("\(error)")])
  }
  var step: WrappaTestSupport.JSONValue = .null
  if let failed = error.step, let json = try? testJSON(failed.json) { step = json }
  return .object([
    "code": .string(error.code.rawValue),
    // The step that failed, for a build: its keyword and its line.
    "step": step,
    "failures": .array(
      error.failures.map { .object(["url": .string($0.url), "reason": .string($0.reason)]) }),
    "problems": .array(
      error.problems.map { problem in
        var at: [String: WrappaTestSupport.JSONValue] = [:]
        if let location = problem.location {
          at = [
            "file": .string(location.file), "line": .number(Double(location.line)),
            "column": .number(Double(location.column)),
          ]
        }
        return .object([
          "check": .string(problem.check), "message": .string(problem.message),
          "at": .object(at),
        ])
      }),
  ])
}

/// An error as `error.json` describes it: a subset of `errorJSON`, and with
/// `message-contains`, each text found in its message or one of its problems', and
/// `message-lacks`, each text found in none of them.
func expectError(_ error: Error, as expected: WrappaTestSupport.JSONValue) {
  var expected = expected
  var texts: [String] = []
  var lacks: [String] = []
  if case .object(var object) = expected {
    if case .array(let wanted)? = object.removeValue(forKey: "message-contains") {
      texts = wanted.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }
    if case .array(let unwanted)? = object.removeValue(forKey: "message-lacks") {
      lacks = unwanted.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }
    expected = .object(object)
  }
  let actual = errorJSON(error)
  let difference = JSONSubset.difference(expected: expected, actual: actual)
  #expect(difference == nil, "\(difference!)\nerror: \(actual)")
  let messages =
    [(error as? WrappaError)?.summary ?? "\(error)"]
    + ((error as? WrappaError)?.problems.map(\.message) ?? [])
  for text in texts {
    #expect(messages.contains { $0.contains(text) }, "no message has \(text): \(messages)")
  }
  for text in lacks {
    #expect(!messages.contains { $0.contains(text) }, "a message has \(text): \(messages)")
  }
}

/// The kit's JSON as the test support's, to compare.
func testJSON(_ value: WrappaExtensionKit.JSONValue) throws -> WrappaTestSupport.JSONValue {
  try WrappaTestSupport.JSONValue(text: value.jsonText)
}

func temporaryFolder(_ name: String) throws -> URL {
  let url = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

/// Spec-first cases for planning: a Wrappfile's plan, as JSON, or the problems that stop
/// it (Tests/Fixtures/plan; each case cites its requirement).
@Suite struct PlanFixtureTests {
  @Test(arguments: try readyFixtures(in: "plan"))
  func plansAsTheSpecSays(fixture original: FixtureCase) async throws {
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let caches = try temporaryFolder("caches")
    defer { try? FileManager.default.removeItem(at: caches) }
    // The handlers its Wrappfile registers (Tests/Fixtures/README.md, under "Handlers in a
    // Wrappfile"), checked once the plan is done and its handlers ended.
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
        // a recorded one: read back from its JSON, it has the same JSON, but for what a
        // step's programs resolved to, which a decoded plan leaves out.
        let decoded = try JSONDecoder().decode(Plan.self, from: plan.jsonData())
        let readBack = try testJSON(decoded.json).removingKey("programs")
        let written = actual.removingKey("programs")
        let changed = JSONSubset.difference(expected: written, actual: readBack)
        #expect(
          readBack == written,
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

/// Spec-first cases for building: the app a Wrappfile builds, checked file by file and
/// run, or the failure that stops it (Tests/Fixtures/build). Where the app goes, and
/// what's there, is the case's `destination` or `staged` (Tests/Fixtures/README.md, under
/// "Installing").
@Suite struct BuildFixtureTests {
  @Test(arguments: try readyFixtures(in: "build"))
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
    defer { install.stopRunning() }
    let caches = work.appending(path: "caches")
    try prepared.seedDownloadCache(caches: caches)
    try install.prepare()
    // The handlers its Wrappfile registers (Tests/Fixtures/README.md, under "Handlers in a
    // Wrappfile"), checked once the build is done and its handlers ended.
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
    }
    if install.info["staged"] != nil {
      if let app = try await install.runStaged(
        wrappa, request, caches: caches, events: events, expectsError: expectsError)
      {
        try checkApp(app, fixture: fixture, install: install, work: work)
      }
      install.stopRunning()
      await BackgroundRemoval.waitForAll()
      install.check(install.info["after"], when: "after")
      try prepared.checkAfter(caches: caches, placeholders: install.placeholders)
      return
    }
    let app = install.destination
    request.destination = .init(app, replacing: install.replacing)
    try await install.placeDestination()
    do {
      try await wrappa.build(request) { event in
        events.append(event)
        handlers.record(event)
      }
      #expect(!expectsError, "built, but the case expects it to fail")
      if !expectsError {
        try checkApp(app, fixture: fixture, install: install, work: work)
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
    install.stopRunning()
    await wrappa.endHandlers()
    if handlers.any { try handlers.check() }
    // What's removed in the background (abandoned staging, a dropped StagedApp) is gone
    // before what's left is checked.
    await BackgroundRemoval.waitForAll()
    install.check(install.info["after"], when: "after")
    try prepared.checkAfter(caches: caches, placeholders: install.placeholders)
  }

  /// The app as `app.json`, `expected-files/` and `expected-plists/` describe it.
  func checkApp(_ app: URL, fixture: FixtureCase, install: InstallCase, work: URL) throws {
    let described = fixture.file("app.json")
    if FileManager.default.fileExists(atPath: described.path(percentEncoded: false)) {
      try check(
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
  func check(_ app: URL, against expected: WrappaTestSupport.JSONValue, work: URL) throws {
    let contents = app.appending(path: "Contents")
    let actual = try describe(app, expected: expected, work: work)
    let difference = JSONSubset.difference(expected: expected, actual: actual)
    #expect(difference == nil, "\(difference!)\napp: \(actual)")
    _ = contents
  }

  func describe(_ app: URL, expected: WrappaTestSupport.JSONValue, work: URL) throws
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
        let result = try runProgram(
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
        description["signatures"] = try InstallCase.signaturesJSON(
          app, paths: signatures.keys.sorted())
      }
      if case .object(let run)? = expectedObject["run"] {
        description["run"] = try runApp(contents, run: run, work: work)
      }
    }
    return .object(description)
  }
}

/// A build's events, as `wrappa build --events json` prints them, gathered as they come.
final class EventLog: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [BuildEvent] = []

  func append(_ event: BuildEvent) { lock.withLock { events.append(event) } }

  var json: [WrappaTestSupport.JSONValue] {
    lock.withLock { events }.compactMap { try? testJSON($0.json) }
  }
}
