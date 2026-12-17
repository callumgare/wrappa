import Foundation
import Synchronization
import Testing
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for stores and locks: what a build, or `wrappa store`, leaves on disk,
/// run against a temporary home (Tests/Fixtures/stores/README.md; each case cites its
/// requirement).
@Suite struct StoreFixtureTests {
  @Test(.timeLimit(.minutes(5)), arguments: try readyFixtures(in: "stores"))
  func storesAsTheSpecSays(fixture original: FixtureCase) async throws {
    if try Self.opensApp(original) {
      try await storeLaunch(original)
      return
    }
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let work = try temporaryFolder("stores")
    defer { FixtureTree.remove(work) }
    let run = try StoreFixtureRun(fixture: fixture, work: work)
    try run.makeBefore()
    let holders = try await run.startHolders()
    defer {
      // Our own holders are killed without a wait, so they may still be there: anything
      // else tagged is a hold-lock that outlived the test.
      let ours = Set(holders.map(\.process.processIdentifier))
      for holder in holders { holder.stop() }
      let left = tagged(run.tag).filter { !ours.contains($0) }
      for pid in left { kill(pid, SIGKILL) }
      #expect(left.isEmpty, "a hold-lock tagged \(run.tag) was still running: \(left)")
    }
    let start = ContinuousClock.now
    if case .object(let command)? = run.info["command"],
      case .array(let words)? = command["store"]
    {
      let arguments = words.compactMap { if case .string(let word) = $0 { word } else { nil } }
      let (exit, output) = await run.storeCommand(arguments)
      let elapsed = ContinuousClock.now - start
      try run.checkCommand(exit: exit, output: output, elapsed: elapsed)
    } else {
      try await run.build()
    }
    try run.checkStores()
  }
}

/// One case's run: its roots, placeholders and checks.
struct StoreFixtureRun {
  let fixture: FixtureCase
  let work: URL
  let roots: Roots
  let placeholders: [String: String]
  /// `case.json`, placeholders replaced.
  let info: WrappaTestSupport.JSONValue
  /// What the hold-locks are tagged with, so they're found and killed: the case's name
  /// and a run's id, so two runs at once (two checkouts) never kill each other's.
  let tag: String

  init(fixture: FixtureCase, work: URL, tag: String? = nil) throws {
    self.fixture = fixture
    self.work = work
    self.tag = tag ?? "\(fixture.name)-\(UUID().uuidString)"
    roots = Roots(
      home: work.appending(path: "home"), sharedDownloads: work.appending(path: "shared-downloads"),
      temporary: work.appending(path: "tmp"))
    for folder in [roots.home, roots.sharedDownloads, roots.temporary] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    placeholders = [
      "$HOME": roots.home.path(percentEncoded: false).trimmingTrailingSlash,
      "$TMPDIR": roots.temporary.path(percentEncoded: false).trimmingTrailingSlash,
      "$CASE_DIR": fixture.folder.path(percentEncoded: false).trimmingTrailingSlash,
      "$HELPER": try builtProductsFolder().appending(path: "wrappa-test-helper")
        .path(percentEncoded: false),
    ]
    info = try Self.read(fixture.file("case.json")).replacing(placeholders)
  }

  static func read(_ file: URL) throws -> WrappaTestSupport.JSONValue {
    try WrappaTestSupport.JSONValue(data: Data(contentsOf: file))
  }

  /// A file of the case's, placeholders replaced, or nil when it has none.
  func expected(_ name: String) throws -> WrappaTestSupport.JSONValue? {
    let file = fixture.file(name)
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      return nil
    }
    return try Self.read(file).replacing(placeholders)
  }

  /// `before.json`'s `files`: contents, links written as given, and folders.
  func makeBefore() throws {
    guard case .object(let files)? = try expected("before.json")?["files"] else { return }
    let manager = FileManager.default
    for (path, made) in files.sorted(by: { $0.key < $1.key }) {
      let url = URL(fileURLWithPath: path)
      try manager.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      if case .string(let text)? = made["contents"] {
        try Data(text.utf8).write(to: url)
      } else if case .string(let target)? = made["link"] {
        try manager.createSymbolicLink(atPath: path, withDestinationPath: target)
      } else if made["folder"] == .bool(true) {
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
      } else {
        Issue.record("before.json: \(path) is none of contents, link and folder")
      }
    }
  }

  /// `before.json`'s `hold-locks`, each held by the test helper once it's said `held`.
  func startHolders() async throws -> [FixtureLockHolder] {
    guard case .array(let holds)? = try expected("before.json")?["hold-locks"] else { return [] }
    var holders: [FixtureLockHolder] = []
    do {
      for (index, hold) in holds.enumerated() {
        guard case .string(let file)? = hold["file"], case .string(let kind)? = hold["kind"],
          case .string(let app)? = hold["app"]
        else {
          Issue.record("before.json: a hold-lock needs file, kind and app")
          continue
        }
        var arguments = [
          "--tag=\(tag)", "hold-lock", file, "--kind=\(kind)", "--app=\(app)",
        ]
        if case .string(let duration)? = hold["for"] { arguments.append("--for=\(duration)") }
        if case .string(let event)? = hold["until"] {
          switch event {
          case "lock-waiting":
            arguments.append("--until=\(releaseFile.path(percentEncoded: false))")
          case "log-names-holder":
            arguments.append("--until=\(logReleaseFile(index).path(percentEncoded: false))")
          default:
            Issue.record("before.json: a hold-lock's until is lock-waiting or log-names-holder")
            continue
          }
        }
        holders.append(
          try await FixtureLockHolder(
            helper: placeholders["$HELPER"]!, arguments: arguments, work: work)
        )
      }
    } catch {
      for holder in holders { holder.stop() }
      throw error
    }
    return holders
  }

  /// The file whose creation lets go the hold-locks held `until` `lock-waiting`: the build
  /// makes it at its first `lock-waiting` event, so the wait is seen whatever the load.
  var releaseFile: URL { work.appending(path: "release-on-lock-waiting") }

  /// `wrappa store <arguments>`, through the library calls the CLI makes, parsed as the
  /// CLI parses them: its exit code (0, 1 a failure, 2 a wrong command line) and output.
  func storeCommand(_ arguments: [String]) async -> (Int32, String) {
    var configuration = Configuration(caches: .isolated(at: work.appending(path: "caches")))
    configuration.roots = roots
    guard let wrappa = try? Wrappa(configuration: configuration) else {
      return (1, "error: no Wrappa")
    }
    let usage: (Int32, String) = (2, "error: the command line is wrong: \(arguments)")
    let rest = Array(arguments.dropFirst())
    switch arguments.first {
    case "list":
      var format = "plain"
      if rest.count == 2, rest[0] == "--format", ["plain", "json"].contains(rest[1]) {
        format = rest[1]
      } else if !rest.isEmpty {
        return usage
      }
      do {
        let stores = try await wrappa.stores.list()
        guard format == "json" else {
          return (0, stores.map { "\($0.key) \($0.retention.rawValue)" }.joined(separator: "\n"))
        }
        return (0, Stores.json(stores).jsonText + "\n")
      } catch {
        return (1, "error: \(error)\n")
      }
    case "remove":
      guard let (key, whose, retention) = Self.removal(rest) else { return usage }
      do {
        try await wrappa.stores.remove(key: key, sharing: whose, retention: retention)
        return (0, "")
      } catch let error as WrappaError where error.code == .invalidRequest {
        return (2, "error: \(error.summary)\n")
      } catch {
        return (1, "error: \(error)\n")
      }
    default:
      return usage
    }
  }

  /// `remove`'s arguments, as the CLI reads them, or nil when they're wrong: its key,
  /// exactly one of `--app <id>`, `--all-apps` and `--shared`, and maybe `--retention`.
  static func removal(_ arguments: [String]) -> (String, Stores.Sharing, StoreRetention?)? {
    var rest = arguments
    var key: String?
    var whose: [Stores.Sharing] = []
    var retention: StoreRetention?
    while !rest.isEmpty {
      let word = rest.removeFirst()
      switch word {
      case "--all-apps": whose.append(.allApps)
      case "--shared": whose.append(.shared)
      case "--app":
        guard !rest.isEmpty else { return nil }
        whose.append(.app(rest.removeFirst()))
      case "--retention":
        guard !rest.isEmpty, let given = StoreRetention(rawValue: rest.removeFirst()),
          given != .session
        else { return nil }
        retention = given
      default:
        guard key == nil, !word.hasPrefix("-") else { return nil }
        key = word
      }
    }
    guard let key, whose.count == 1 else { return nil }
    return (key, whose[0], retention)
  }

  /// `output.json` and `result.json`.
  func checkCommand(exit: Int32, output: String, elapsed: Duration) throws {
    if let expected = try expected("output.json") {
      let actual = try? WrappaTestSupport.JSONValue(text: output)
      #expect(actual != nil, "the output isn't JSON: \(output)")
      if let actual {
        let difference = JSONSubset.difference(expected: expected, actual: actual)
        #expect(difference == nil, "\(difference!)\noutput: \(output)")
      }
    }
    guard let result = try expected("result.json") else { return }
    if case .number(let code)? = result["exit"] {
      #expect(exit == Int32(code), "exited \(exit): \(output)")
    }
    if case .array(let texts)? = result["output-contains"] {
      for case .string(let text) in texts {
        #expect(output.contains(text), "the output hasn't \(text): \(output)")
      }
    }
    if case .string(let within)? = result["within"] {
      let limit = try #require(Self.duration(within))
      #expect(elapsed <= limit, "took \(elapsed), more than \(within)")
    }
  }

  /// Builds the case's request with the case's roots, checking `app.json`,
  /// `error.json` and `events.json`.
  func build() async throws {
    var configuration = Configuration(
      caches: .isolated(at: work.appending(path: "caches")),
      resourceFolder: try builtProductsFolder())
    let mac = fixture.info.mac
    configuration.mac = Mac(
      arch: mac?.arch ?? "arm64", macos: mac?.macos ?? "15.0",
      home: roots.home.path(percentEncoded: false).trimmingTrailingSlash)
    configuration.searchPath = .explicit(["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
    if case .array(let folders)? = info["request"]?["search-path"] {
      configuration.searchPath = .explicit(
        folders.compactMap { if case .string(let folder) = $0 { folder } else { nil } })
    }
    configuration.roots = roots
    let wrappa = try Wrappa(configuration: configuration)
    var request = fixtureRequest(fixture)
    if case .string(let wait)? = info["request"]?["lock-wait"] {
      let lockWait = try #require(Self.duration(wait), "lock-wait \(wait) isn't a duration")
      request.lockWait = lockWait
    }
    let app = work.appending(path: "Out/Built.app", directoryHint: .isDirectory)
    request.destination = .init(app)
    let events = Mutex<[BuildEvent]>([])
    let expectedError = try expected("error.json")
    do {
      let release = releaseFile.path(percentEncoded: false)
      try await wrappa.build(request) { event in
        events.withLock { $0.append(event) }
        if (try? testJSON(event.json))?["kind"] == .string("lock-waiting") {
          FileManager.default.createFile(atPath: release, contents: nil)
        }
      }
      #expect(expectedError == nil, "built, but the case expects it to fail")
      if expectedError == nil, let described = try expected("app.json") {
        try await BuildFixtureTests().check(app, against: described, work: work)
      }
    } catch {
      #expect(expectedError != nil, "failed: \(error)")
      if let expectedError {
        expectError(error, as: expectedError)
      }
    }
    try checkEvents(events.withLock { $0 })
  }

  /// `events.json`: each a subset of one of the build's events, found in this order.
  func checkEvents(_ events: [BuildEvent]) throws {
    guard case .array(let wanted)? = try expected("events.json") else { return }
    let actual = try events.map { try testJSON($0.json) }
    var next = 0
    for expected in wanted {
      guard
        let found = actual[next...].firstIndex(where: {
          JSONSubset.difference(expected: expected, actual: $0) == nil
        })
      else {
        Issue.record("no event \(expected) after event \(next) of: \(actual)")
        return
      }
      next = found + 1
    }
  }
}

/// The test helper's `hold-lock`, started and waited for until it says `held`.
final class FixtureLockHolder: @unchecked Sendable {
  let process = Process()
  private var stopped = false

  init(helper: String, arguments: [String], work: URL) async throws {
    let output = work.appending(path: "hold-lock-\(UUID().uuidString)")
    FileManager.default.createFile(atPath: output.path(percentEncoded: false), contents: nil)
    process.executableURL = URL(fileURLWithPath: helper)
    process.arguments = arguments
    process.standardOutput = try FileHandle(forWritingTo: output)
    process.standardInput = FileHandle.nullDevice
    try process.run()
    // Only a backstop: a loaded Mac can take seconds to start it.
    let deadline = Date().addingTimeInterval(60)
    while Date() < deadline {
      if (try? String(contentsOf: output, encoding: .utf8))?.hasPrefix("held\n") == true {
        return
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    stop()
    Issue.record("hold-lock never said held: \(arguments)")
    throw CancellationError()
  }

  /// Kills the helper, once: its lock is freed as it ends, and Foundation reaps it. Never
  /// a second time, when its process id may already name another process.
  func stop() {
    guard !stopped else { return }
    stopped = true
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
  }
}

extension String {
  fileprivate var trimmingTrailingSlash: String {
    count > 1 && hasSuffix("/") ? String(dropLast()) : self
  }
}
