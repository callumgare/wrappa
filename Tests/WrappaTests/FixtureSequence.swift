import Foundation
import Synchronization
import Testing
import WrappaCoreInstructions
import WrappaRuntime
import WrappaTestSupport

@testable import Wrappa

/// Roots under a folder of the test's: never the real home, `/Library` or `$TMPDIR`.
func fixtureRoots(under folder: URL) throws -> Roots {
  let roots = Roots(
    home: folder.appending(path: "home", directoryHint: .isDirectory),
    sharedDownloads: folder.appending(path: "shared-downloads", directoryHint: .isDirectory),
    temporary: folder.appending(path: "tmp", directoryHint: .isDirectory))
  for made in [roots.home, roots.sharedDownloads, roots.temporary] {
    try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
  }
  return roots
}

/// A case that builds more than once against one cache: `case.json`'s `builds`, each
/// checked against `build-<n>/` (Tests/Fixtures/README.md, under "Builds in sequence").
struct FixtureSequence {
  let prepared: PreparedFixture

  var fixture: FixtureCase { prepared.fixture }

  func run() async throws {
    let work = try temporaryFolder("sequence")
    defer { FixtureTree.remove(work) }
    let caches = work.appending(path: "caches", directoryHint: .isDirectory)
    try prepared.seedDownloadCache(caches: caches)
    let roots = try fixtureRoots(under: work)
    let placeholders = fixture.placeholders.merging([
      "$HOME": roots.home.path(percentEncoded: false).trimmingTrailingSlash,
      "$TMPDIR": roots.temporary.path(percentEncoded: false).trimmingTrailingSlash,
    ]) { _, new in new }
    guard case .array(let builds)? = prepared.info["builds"] else {
      Issue.record("builds is a list")
      return
    }
    let caseRequest = prepared.info["request"]?.replacing(placeholders)
    // The handlers its `.wap` file registers, placed once for every build, and checked once
    // the last has run (a rule's `times` counts across every build).
    let handlers = HandlerUses(prepared: prepared)
    try handlers.place()
    for (index, entry) in builds.enumerated() {
      let number = index + 1
      let before = entry["before"]?.replacing(placeholders)
      try await doBefore(before, caches: caches, roots: roots, placeholders: placeholders)
      var given = caseRequest ?? .object([:])
      if case .object(let replacing)? = entry["request"]?.replacing(placeholders),
        case .object(var object) = given
      {
        object.merge(replacing) { _, new in new }
        given = .object(object)
      }
      let checks = fixture.folder.appending(path: "build-\(number)", directoryHint: .isDirectory)
      let entries = Mutex<[LogEntry]>([])
      let wrappa = try fixtureWrappa(
        fixture, caches: caches, downloadProviders: prepared.downloadProviders, roots: roots,
        request: given,
        log: { entry in
          entries.withLock { $0.append(entry) }
          handlers.log.append(entry)
        })
      let request = fixtureRequest(fixture, given: given)
      let requestsBefore = prepared.server?.requests.count ?? 0
      // What the build logged, for a failing expectation's message.
      let logText = {
        "log:\n"
          + entries.withLock { $0 }.map { "\($0.category): \($0.message)" }.joined(separator: "\n")
      }
      if entry["do"] == .string("plan") {
        await plan(wrappa, request, checks: checks, placeholders: placeholders, number: number)
      } else {
        await build(
          wrappa, request, checks: checks, placeholders: placeholders, number: number,
          work: work, log: logText, handlers: handlers,
          cancelAt: entry["cancel-at"]?.replacing(placeholders))
      }
      await wrappa.endHandlers()
      await wrappa.layers.waitForPruning()
      let logged = entries.withLock { $0 }.map { entry in
        WrappaTestSupport.JSONValue.object([
          "level": .string(entry.level.rawValue), "category": .string(entry.category),
          "message": .string(entry.message),
        ])
      }
      BuildFixtureTests().checkEvents(
        logged, file: checks.appending(path: "log.json"), placeholders: placeholders)
      if let server = prepared.server,
        let expected = try read(checks.appending(path: "requests.json"), placeholders)
      {
        let made = WrappaTestSupport.JSONValue.array(
          server.requests.dropFirst(requestsBefore).map(\.json))
        let difference = JSONSubset.difference(expected: expected, actual: made)
        #expect(
          difference == nil,
          "build \(number)'s requests: \(difference.map { "\($0)" } ?? "")\nmade: \(made)")
      }
    }
    if handlers.any { try handlers.check() }
    try await prepared.checkAfter(caches: caches)
  }

  /// `before`'s `layers`.
  func doLayers(_ layers: String, caches: URL, roots: Roots) async throws {
    let wrappa = try fixtureWrappa(fixture, caches: caches, roots: roots)
    switch layers {
    case "prune": _ = try await wrappa.layers.prune(.standard)
    case "remove-all": try await wrappa.layers.removeAll()
    case "unrestorable":
      // Each layer's tree removed, its record kept, so restoring it fails; and the
      // interpreter record, so a script's interpreter is found as the build reaches it.
      let store = wrappa.layerStore
      for entry in store.entries() {
        try AppTree.removeTree(store.folder(entry.key).appending(path: "tree"))
      }
      try? AppTree.removeTree(caches.appending(path: "layers-interpreters"))
    case "pruned":
      // Every layer removed, as pruning removes one, what's recorded of earlier builds
      // kept.
      let store = wrappa.layerStore
      for entry in store.entries() { try store.remove(entry.key) }
    default:
      Issue.record("before.layers is prune, remove-all, unrestorable or pruned, not \(layers)")
    }
  }

  /// `before`'s `layers`, `copy`, `write` and `touch`, in that order.
  func doBefore(
    _ before: WrappaTestSupport.JSONValue?, caches: URL, roots: Roots,
    placeholders: [String: String]
  ) async throws {
    guard let before else { return }
    if case .string(let layers)? = before["layers"] {
      try await doLayers(layers, caches: caches, roots: roots)
    }
    let manager = FileManager.default
    if case .object(let copies)? = before["copy"] {
      for case (let path, .string(let from)) in copies {
        let target = place(path)
        let text = try String(contentsOf: fixture.file(from), encoding: .utf8)
        try text.write(to: target, atomically: false, encoding: .utf8)
      }
    }
    if case .object(let writes)? = before["write"] {
      for case (let path, .string(let text)) in writes {
        let target = place(path)
        try manager.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written in place, so a file already there keeps its mode.
        if manager.fileExists(atPath: target.path(percentEncoded: false)) {
          let handle = try FileHandle(forWritingTo: target)
          try handle.truncate(atOffset: 0)
          try handle.write(contentsOf: Data(text.utf8))
          try handle.close()
        } else {
          try Data(text.utf8).write(to: target)
        }
        // Moved on, so a change made within the same second as the build before is seen.
        try moveOn(target)
      }
    }
    if case .array(let touches)? = before["touch"] {
      for case .string(let path) in touches { try moveOn(place(path)) }
    }
  }

  /// A path `before` gives: relative ones in the case's folder (its copy).
  func place(_ path: String) -> URL {
    path.hasPrefix("/") ? URL(fileURLWithPath: path) : fixture.file(path)
  }

  /// Moves a file's modification time 10 seconds on from what it was.
  func moveOn(_ file: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(
      atPath: file.path(percentEncoded: false))
    let modified = (attributes[.modificationDate] as? Date) ?? Date()
    try FileManager.default.setAttributes(
      [.modificationDate: max(modified, Date()).addingTimeInterval(10)],
      ofItemAtPath: file.path(percentEncoded: false))
  }

  func read(_ file: URL, _ placeholders: [String: String]) throws
    -> WrappaTestSupport.JSONValue?
  {
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      return nil
    }
    return try WrappaTestSupport.JSONValue(data: Data(contentsOf: file)).replacing(placeholders)
  }

  func plan(
    _ wrappa: Wrappa, _ request: BuildRequest, checks: URL, placeholders: [String: String],
    number: Int
  ) async {
    let expectedError = try? read(checks.appending(path: "error.json"), placeholders)
    do {
      let plan = try await wrappa.plan(request)
      #expect(expectedError == nil, "build \(number) planned, but the case expects it to fail")
      if let expected = try read(checks.appending(path: "plan.json"), placeholders) {
        let actual = try testJSON(plan.json)
        let difference = JSONSubset.difference(expected: expected, actual: actual)
        #expect(difference == nil, "build \(number): \(difference!)\nplan: \(actual)")
      }
    } catch {
      #expect(expectedError != nil, "build \(number) failed: \(error)")
      if let expectedError { expectError(error, as: expectedError) }
    }
  }

  func build(
    _ wrappa: Wrappa, _ request: BuildRequest, checks: URL, placeholders: [String: String],
    number: Int, work: URL, log: () -> String, handlers: HandlerUses,
    cancelAt: WrappaTestSupport.JSONValue? = nil
  ) async {
    var request = request
    let app = work.appending(path: "Out/Built-\(number).app", directoryHint: .isDirectory)
    request.destination = .init(app)
    let expectedError = try? read(checks.appending(path: "error.json"), placeholders)
    let events = EventLog()
    let tests = BuildFixtureTests()
    do {
      if let cancelAt {
        await buildCancelling(wrappa, request, at: cancelAt) { event in
          events.append(event)
          handlers.record(event)
        }
      } else {
        try await wrappa.build(request) { event in
          events.append(event)
          handlers.record(event)
        }
        #expect(
          expectedError == nil,
          "build \(number) built, but the case expects it to fail\n\(log())")
        if expectedError == nil {
          if let described = try read(checks.appending(path: "app.json"), placeholders) {
            try await tests.check(app, against: described, work: work)
          }
          try tests.checkFiles(app, in: checks)
        }
      }
    } catch {
      #expect(expectedError != nil, "build \(number) failed: \(error)\n\(log())")
      if let expectedError { expectError(error, as: expectedError) }
    }
    tests.checkEvents(
      events.json, file: checks.appending(path: "events.json"), placeholders: placeholders,
      context: log())
    checkEventsSchema(events.kitJSON, of: fixture)
    checkRunsEnd(events.kitJSON)
  }
}

extension String {
  fileprivate var trimmingTrailingSlash: String {
    count > 1 && hasSuffix("/") ? String(dropLast()) : self
  }
}
