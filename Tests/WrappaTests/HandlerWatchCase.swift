import Foundation
import Testing
import WrappaCoreInstructions
import WrappaExecutor
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// A `"do": "watch"` case (Tests/Fixtures/README.md, under "Watching"): its handler read
/// as a `REGISTER` line reads it, sent one `watch` as a build arming a signal sends it,
/// its triggers checked against the case's `fields`, and the signal disarmed after
/// `unwatch-after-triggers` of them, or once a trigger fails.
struct HandlerWatchCase {
  let original: FixtureCase

  func run() async throws {
    let prepared = try await prepared(original, copying: true)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let copy = fixture.folder
    let info = prepared.info
    let placeholders = fixture.placeholders
    let asking = HandlerAskCase(original: original)
    try asking.placeReplays(info, in: copy)
    defer { killLeftovers(of: copy) }

    let log = LogLines()
    let caches = try temporaryFolder("handler-caches")
    defer { FixtureTree.remove(caches) }
    let roots = try fixtureRoots(under: caches.appending(path: "roots"))
    var wrappa = try fixtureWrappa(fixture, caches: caches, roots: roots, log: { log.append($0) })
    if let seconds = info["handler-time-limit"]?.numberValue {
      wrappa = try wrappa.withHandlerTimeLimit(.seconds(seconds), hello: testHelloTimeLimit)
    }
    let request = fixtureRequest(fixture)
    let registered = try asking.registration(info, in: copy)
    let implementation = try await wrappa.handlerImplementation(
      path: registered.path, checksum: registered.checksum, folder: registered.folder,
      access: request.access)

    func kit(_ value: WrappaTestSupport.JSONValue?) throws -> WrappaExtensionKit.JSONValue {
      try WrappaExtensionKit.JSONValue(json: (value ?? .null).replacing(placeholders).description)
    }
    let sent = try kit(info["watch"])
    let fields = try kit(info["fields"])
    let needs = try kit(info["needs"] ?? .object([:]))
    let after = info["unwatch-after-triggers"]?.numberValue.map { Int($0) }
    let failure = Locked<String?>(nil)
    let limits = wrappa.handlers.limits
    // The sandbox its needs make, and the transcript the test handler plays beside it,
    // which a handler's own file would hold.
    var sandbox = try SignalBus.watchSandbox(
      needs, implementation, access: try wrappa.planningRequest(request).access,
      searchPath: ProgramResolver.macOSFolders
    ).sandbox
    sandbox.readOnly.append(
      URL(fileURLWithPath: implementation.program.path(percentEncoded: false) + ".replay.jsonl"))
    let watch = HandlerWatch(
      WatchStart(
        implementation: implementation, name: sent["name"]?.stringValue ?? "",
        phase: ProtocolPhase(rawValue: sent["phase"]?.stringValue ?? "build"),
        arguments: sent["arguments"]?.arrayValue ?? [], context: sent["context"] ?? [:],
        process: sent["process"], fields: fields,
        sandbox: sandbox, environment: ["LANG": "en_US.UTF-8"],
        temporaryRoot: caches, helloLimit: limits.hello, unwatchLimit: limits.unwatch,
        output: { line in
          log.append(LogEntry(build: nil, level: .info, category: "handlers", message: line))
        },
        warn: { line in
          log.append(LogEntry(build: nil, level: .warning, category: "handlers", message: line))
        },
        failed: { message in failure.update { $0 = $0 ?? message } }))
    watch.begin()
    // As a build's bus reads its watchers: each trigger read, until the signal is
    // disarmed.
    var triggers: [WrappaExtensionKit.JSONValue] = []
    let deadline = ContinuousClock.now + .seconds(30)
    while ContinuousClock.now < deadline {
      triggers += watch.take()
      if let after, triggers.count >= after { break }
      if failure.get() != nil { break }
      try await Task.sleep(for: .milliseconds(20))
    }
    watch.unwatch()
    await watch.ended()
    triggers += watch.take()
    await wrappa.endHandlers()

    let result: WrappaTestSupport.JSONValue = .object([
      "triggers": .array(try triggers.map { try testJSON($0) }),
      "error": failure.get().map { .object(["message": .string($0)]) } ?? .null,
    ])
    try check(result, fixture: fixture, placeholders: placeholders)
    try asking.checkLog(log.json, fixture: fixture, placeholders: placeholders, replay: true)
    #expect(leftovers(of: copy).isEmpty, "processes left running from \(copy.path)")
  }

  /// `watch-result.json`: the triggers, exactly, in order; the error, as `error.json`
  /// states one, with `message-contains`.
  func check(
    _ result: WrappaTestSupport.JSONValue, fixture: FixtureCase, placeholders: [String: String]
  ) throws {
    let expected = try fixture.expectedJSON("watch-result.json").replacing(placeholders)
    #expect(
      result["triggers"] == expected["triggers"],
      "triggers: \(result["triggers"] ?? .null), expected \(expected["triggers"] ?? .null)")
    switch expected["error"] {
    case .null?, nil:
      #expect(result["error"] == .null, "the watch failed: \(result["error"] ?? .null)")
    case let wanted?:
      guard let error = result["error"], error != .null else {
        Issue.record("the watch didn't fail, but the case expects \(wanted)")
        return
      }
      HandlerAskCase(original: original).expectFailure(error, as: wanted, ask: 1)
    }
  }
}
