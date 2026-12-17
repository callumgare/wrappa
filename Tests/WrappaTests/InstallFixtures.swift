import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// What a build case says about where the app goes, and what's there before and after
/// (Tests/Fixtures/README.md, under "Installing"): `$WORK`, `destination`, `prepare`,
/// `staged`, and `after`'s `listing` and `contents`.
final class InstallCase: @unchecked Sendable {
  let prepared: PreparedFixture
  /// The test's temporary folder, `$WORK`.
  let work: URL
  /// The case's placeholders, `$WORK` among them.
  let placeholders: [String: String]
  /// `case.json`, placeholders replaced.
  let info: WrappaTestSupport.JSONValue
  /// The test helpers started from inside an app, killed once the case has run.
  private var running: [Process] = []
  /// The helpers' tag: the case's name and an id of this run's, so two checkouts testing
  /// at once never kill each other's.
  let tag: String

  init(prepared: PreparedFixture, work: URL) {
    self.prepared = prepared
    self.work = work
    tag = "\(prepared.fixture.name)-\(UUID().uuidString.prefix(8).lowercased())"
    var placeholders = prepared.fixture.placeholders
    placeholders["$WORK"] = work.path(percentEncoded: false).trimmingSlashes
    self.placeholders = placeholders
    info = prepared.info.replacing(placeholders)
  }

  var fixture: FixtureCase { prepared.fixture }

  /// A path from `$WORK`, or an absolute one as it is.
  func place(_ path: String) -> URL {
    path.hasPrefix("/") ? URL(fileURLWithPath: path) : work.appending(path: path)
  }

  /// Where the app is installed: `destination.path`, or `Out/Built.app`.
  var destination: URL {
    if case .string(let path)? = info["destination"]?["path"] {
      return place(path)
    }
    return work.appending(path: "Out/Built.app", directoryHint: .isDirectory)
  }

  var replacing: BuildRequest.Destination.Replacing {
    Self.replacing(info["destination"]?["replacing"])
  }

  static func replacing(_ value: WrappaTestSupport.JSONValue?) -> BuildRequest.Destination.Replacing
  {
    switch value {
    case .string("anything")?: .anything
    case .string("never")?: .never
    default: .sameBundleID
    }
  }

  /// `prepare`'s `copy`, `write` and `age`, done before the `Wrappa` is made.
  func prepare() throws {
    let manager = FileManager.default
    if case .object(let copies)? = info["prepare"]?["copy"] {
      for case (let path, .string(let from)) in copies {
        let target = place(path)
        try manager.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: fixture.file(from), to: target)
      }
    }
    if case .object(let writes)? = info["prepare"]?["write"] {
      for case (let path, .string(let text)) in writes {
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

  /// `destination`'s `existing`, copied to the destination, and its `running`, started.
  func placeDestination() async throws {
    if case .string(let existing)? = info["destination"]?["existing"] {
      try copy(fixture.file(existing), to: destination)
    }
    if case .string(let path)? = info["destination"]?["running"] {
      try await startRunning(at: destination.appending(path: path))
    }
  }

  func copy(_ source: URL, to target: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    if manager.fileExists(atPath: target.path(percentEncoded: false)) {
      try manager.removeItem(at: target)
    }
    try manager.copyItem(at: source, to: target)
  }

  /// The test helper copied to a path and started from there, as a process running from
  /// inside an app: `<path> --tag=<case name>-<run id> sleep 300`.
  func startRunning(at path: URL) async throws {
    try copy(try testHelper(), to: path)
    let process = Process()
    process.executableURL = path
    process.arguments = ["--tag=\(tag)", "sleep", "300"]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    running.append(process)
    // Until it's running from there, proc_pidpath can't find it. The deadline is only a
    // backstop: a case that carried on without it would test nothing.
    let deadline = ContinuousClock.now + .seconds(60)
    while Installing.processes(inside: path.deletingLastPathComponent()).isEmpty {
      guard ContinuousClock.now < deadline else {
        Issue.record("the helper never ran from \(path.path(percentEncoded: false))")
        throw CancellationError()
      }
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  /// Kills the helpers started, and waits for each to end.
  func stopRunning() async {
    let stopping = running
    killRunning()
    for process in stopping {
      _ = await waitForExit(process, timeout: .seconds(10))
    }
  }

  /// Kills the helpers started, without waiting: a case's cleanup.
  func killRunning() {
    for process in running where process.isRunning {
      kill(process.processIdentifier, SIGKILL)
    }
    running = []
    killTagged(tag)
  }

  /// `after`'s, or a `check`'s, `listing` and `contents`.
  func check(_ checks: WrappaTestSupport.JSONValue?, when: String) {
    guard let checks else { return }
    let manager = FileManager.default
    if case .object(let listings)? = checks["listing"] {
      for (path, expected) in listings {
        let names =
          ((try? manager.contentsOfDirectory(atPath: path)) ?? []).sorted()
        let actual = WrappaTestSupport.JSONValue.array(names.map { .string($0) })
        let difference = JSONSubset.difference(expected: expected, actual: actual)
        #expect(
          difference == nil, "\(when): \(path) holds \(names): \(difference.map { "\($0)" } ?? "")")
      }
    }
    if case .object(let contents)? = checks["contents"] {
      for case (let path, .string(let text)) in contents {
        let found = try? String(contentsOfFile: path, encoding: .utf8)
        #expect(found == text, "\(when): \(path) holds \(found ?? "nothing"), not \(text)")
      }
    }
  }

  /// A build with no destination, started with `startBuild`, its staged app given
  /// `staged`'s operations in order. Returns the app the last `install` put in place.
  func runStaged(
    _ wrappa: Wrappa, _ request: BuildRequest, caches: URL, events: EventLog,
    expectsError: Bool
  ) async throws -> URL? {
    var request = request
    request.destination = nil
    let build = wrappa.startBuild(request)
    for try await event in build.events { events.append(event) }
    let staged: StagedApp
    do {
      staged = try await build.result
    } catch {
      #expect(expectsError, "failed: \(error)")
      if expectsError { expectError(error, as: try fixture.expectedJSON("error.json")) }
      return nil
    }
    guard case .array(let operations)? = info["staged"] else { return nil }
    var installed: URL?
    for (index, operation) in operations.enumerated() {
      let when = "staged[\(index)]"
      if case .string(let path)? = operation["install"] {
        let target = place(path)
        let succeeded = await expectOutcome(operation, when: when) {
          try await staged.install(at: target, replacing: Self.replacing(operation["replacing"]))
        }
        if succeeded { installed = target }
      } else if operation["discard"] != nil {
        await expectOutcome(operation, when: when) { try await staged.discard() }
      } else {
        try await perform(operation, when: when, caches: caches)
      }
    }
    return installed
  }

  /// An `install` or `discard`: it fails as its `error` says, or succeeds without one.
  @discardableResult
  func expectOutcome(
    _ operation: WrappaTestSupport.JSONValue, when: String, _ body: () async throws -> Void
  ) async -> Bool {
    do {
      try await body()
      #expect(operation["error"] == nil, "\(when): it succeeded, but it should have failed")
      return true
    } catch {
      #expect(operation["error"] != nil, "\(when) failed: \(error)")
      if let expected = operation["error"] { expectError(error, as: expected) }
      return false
    }
  }

  /// `staged`'s other operations: `place`, `start-running`, `stop-running`, `new-wrappa`
  /// and `check`.
  func perform(_ operation: WrappaTestSupport.JSONValue, when: String, caches: URL)
    async throws
  {
    if case .object(let places)? = operation["place"] {
      for case (let path, .string(let from)) in places {
        try copy(fixture.file(from), to: place(path))
      }
    } else if case .string(let path)? = operation["start-running"] {
      try await startRunning(at: place(path))
    } else if operation["stop-running"] != nil {
      await stopRunning()
    } else if operation["new-wrappa"] != nil {
      _ = try fixtureWrappa(fixture, caches: caches)
      // What it found abandoned is removed in the background.
      await BackgroundRemoval.waitForAll()
    } else if let checks = operation["check"] {
      check(checks, when: when)
    } else {
      Issue.record("\(when): no operation the runner knows: \(operation)")
    }
  }

  /// What `AppInfo(at:)` reads, as `app.json`'s `app-info`.
  static func appInfoJSON(_ app: URL) -> WrappaTestSupport.JSONValue {
    guard let info = try? AppInfo(at: app) else { return .string("not an app") }
    let executable: WrappaTestSupport.JSONValue =
      switch info.executable {
      case .launcher(let revision): .object(["launcher": .string(revision)])
      case .program(let path): .object(["program": .string(path)])
      }
    return .object([
      "id": info.id.map { .string($0) } ?? .null,
      "name": info.name.map { .string($0) } ?? .null,
      "entitlements": .array(info.entitlements.map { .string($0) }),
      "executable": executable,
      "plan-format": info.planFormat.map { .string($0) } ?? .null,
    ])
  }

  /// Each signature `signatures` names, as `codesign --display` reads it.
  static func signaturesJSON(_ app: URL, paths: [String]) async throws
    -> WrappaTestSupport.JSONValue
  {
    var found: [String: WrappaTestSupport.JSONValue] = [:]
    for path in paths {
      let file = path == "." ? app : app.appending(path: "Contents/\(path)")
      let shown = try await runProgram(
        "/usr/bin/codesign", ["--display", "--verbose=4", file.path(percentEncoded: false)])
      guard shown.status == 0 else {
        found[path] = .string("not signed: \(shown.errorOutput)")
        continue
      }
      let lines = (shown.output + shown.errorOutput).split(separator: "\n").map(String.init)
      let identifier = lines.first { $0.hasPrefix("Identifier=") }.map {
        String($0.dropFirst("Identifier=".count))
      }
      let flags = lines.first { $0.hasPrefix("CodeDirectory ") } ?? ""
      let entitled = try await runProgram(
        "/usr/bin/codesign",
        ["--display", "--entitlements", "-", "--xml", file.path(percentEncoded: false)])
      var keys: [String] = []
      if let start = entitled.output.range(of: "<?xml"),
        let plist = try? PropertyListSerialization.propertyList(
          from: Data(entitled.output[start.lowerBound...].utf8), format: nil) as? [String: Any]
      {
        keys = plist.keys.sorted()
      }
      found[path] = .object([
        "ad-hoc": .bool(flags.contains("adhoc")),
        "identifier": identifier.map { .string($0) } ?? .null,
        "entitlements": .array(keys.map { .string($0) }),
        "runtime": .bool(flags.contains("runtime")),
      ])
    }
    return .object(found)
  }

  /// The format of the app's `Info.plist`: `xml` or `binary`.
  static func infoPlistFormat(_ app: URL) throws -> WrappaTestSupport.JSONValue {
    let data = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
    var format = PropertyListSerialization.PropertyListFormat.xml
    _ = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
    return .string(format == .binary ? "binary" : format == .xml ? "xml" : "openstep")
  }
}

extension String {
  fileprivate var trimmingSlashes: String {
    var text = self
    while text.count > 1, text.hasSuffix("/") { text.removeLast() }
    return text
  }
}

extension BuildFixtureTests {
  /// The files the case's `expected-files/` holds, byte for byte, and its
  /// `expected-plists/`, as property lists: the same format and typed contents. Each at
  /// its path from `Contents/`.
  func checkFiles(_ app: URL, in caseFolder: URL) throws {
    let contents = app.appending(path: "Contents")
    for (folder, asPlist) in [("expected-files", false), ("expected-plists", true)] {
      for path in try filesIn(caseFolder.appending(path: folder)) {
        let expected = try Data(contentsOf: caseFolder.appending(path: "\(folder)/\(path)"))
        guard let actual = try? Data(contentsOf: contents.appending(path: path)) else {
          Issue.record("\(path) isn't in the app")
          continue
        }
        if asPlist {
          let difference = PlistComparison.difference(expected: expected, actual: actual)
          #expect(difference == nil, "\(path): \(difference ?? "")")
        } else {
          let shown = String(decoding: actual, as: UTF8.self)
          #expect(
            actual == expected,
            "\(path) differs:\nexpected \(Array(expected))\nactual   \(Array(actual))\n\(shown)")
        }
      }
    }
  }

  /// The files under a folder, each by its path from it; none when it isn't there.
  func filesIn(_ folder: URL) throws -> [String] {
    guard
      let enumerator = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.isRegularFileKey])
    else { return [] }
    let base = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    var paths: [String] = []
    for case let url as URL in enumerator
    where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
      let parts = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
      paths.append(parts.dropFirst(base.count).joined(separator: "/"))
    }
    return paths.sorted()
  }
}
