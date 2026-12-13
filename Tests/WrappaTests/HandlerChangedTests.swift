import Foundation
import Testing
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// An unpinned handler changed between planning and the step that runs it, or the copy
/// a launch uses: the build fails rather than run, or put in the app, what wasn't
/// planned. Each build's first use triggers a signal and waits, and the test changes the
/// handler when it hears it.
@Suite struct HandlerChangedTests {
  static let rules = """
    [{"when": {"action": "signature", "name": "WORK"},
      "answer": {"signature": {"options": {"type": "object", "properties": {}, "additionalProperties": false}, "arguments": {"type": "array", "maxItems": 0}, "used-in": ["build"]}}},
     {"when": {"action": "signature", "name": "LATER"},
      "answer": {"signature": {"options": {"type": "object", "properties": {}, "additionalProperties": false}, "arguments": {"type": "array", "maxItems": 0}, "used-in": ["build", "launch"]}}},
     {"when": {"action": "describe", "phase": "plan", "name": "WORK"},
      "answer": {"statements": [{"execute": {}, "label": "work", "needs": {}, "calls": []}],
                 "signals": {"working": {"type": "object", "properties": {}}}}},
     {"when": {"action": "describe", "phase": "plan", "name": "LATER"},
      "answer": {"statements": [{"execute": {}, "label": "later", "needs": {}, "calls": []}]}},
     {"when": {"action": "execute", "phase": "build", "name": "WORK"},
      "do": [{"request": {"action": "trigger", "signal": "working", "data": {}}, "expect": {"ok": true}},
             {"sh": "sleep 2"}],
      "answer": {}},
     {"when": {"action": "execute", "phase": "build", "name": "LATER"}, "answer": {}},
     {"when": {"provider": "watchable", "action": "signature", "name": "PORT-OPEN"},
      "answer": {"signature": {"arguments": {"type": "array", "maxItems": 0}, "fields": {"type": "object", "properties": {}}, "needs": {}}}},
     {"when": {"provider": "watchable", "action": "watch"},
      "do": [{"await": {"action": "unwatch", "watch": "${REQUEST_ID}"}}], "answer": {}},
     {"when": {"provider": "watchable", "action": "unwatch"}, "answer": {}}]
    """

  /// Builds a Wrappfile whose `WORK` uses `bin/work`, appending a line to `changed` (a
  /// handler of the case's) once `WORK` triggers `working`, and gives the build's error.
  static func build(_ wrappfile: String, changing changed: String, in name: String)
    async throws -> WrappaError?
  {
    let folder = try temporaryFolder(name)
    defer {
      killLeftovers(of: folder)
      FixtureTree.remove(folder)
    }
    try wrappfile.write(
      to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
    let rules = folder.appending(path: "rules.json")
    try Self.rules.write(to: rules, atomically: true, encoding: .utf8)
    for handler in ["bin/work", "bin/later", "bin/watch"] {
      try HandlerUses.writeRulesScript(
        at: folder.appending(path: handler), rules: rules, placeholders: [:])
    }
    var configuration = Configuration(
      caches: .isolated(at: folder.appending(path: "caches")),
      resourceFolder: try builtProductsFolder())
    configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
    let wrappa = try Wrappa(configuration: configuration).withHelloTimeLimit(.seconds(60))
    var request = BuildRequest(wrappfile: folder.appending(path: "Wrappfile"))
    request.access.paths = [folder]
    request.destination = .init(folder.appending(path: "Out/Built.app"))
    let build = wrappa.startBuild(request)
    for try await event in build.events where event.kind == .trigger {
      if event.signal == "working" {
        let handle = try FileHandle(forWritingTo: folder.appending(path: changed))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()
      }
    }
    do {
      _ = try await build.result
      return nil
    } catch let error as WrappaError {
      return error
    }
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - an unpinned
  /// handler changed after the build was planned fails the step that would run it
  @Test func aHandlerChangedSincePlanningFailsItsStep() async throws {
    let error = try await Self.build(
      """
      REGISTER INSTRUCTION work bin/work
      REGISTER INSTRUCTION later bin/later
      APP --default-id=com.example.handler-changed
      WORK
      LATER
      LAUNCH /usr/bin/true
      """, changing: "bin/later", in: "handler-changed")
    #expect(error?.code == .stepFailed)
    #expect(error?.statement?.at.line == 5)
    #expect(
      "\(error.map { "\($0)" } ?? "")".contains("changed since the build was planned") == true)
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - the copy a launch
  /// uses is checked as it's put in the app
  @Test func aLaunchHandlerChangedSincePlanningFailsTheBuild() async throws {
    let error = try await Self.build(
      """
      REGISTER INSTRUCTION work bin/work
      REGISTER INSTRUCTION later bin/later
      APP --default-id=com.example.handler-changed-launch
      WORK
      LAUNCH
        LATER
      END
      """, changing: "bin/later", in: "handler-changed-launch")
    #expect(error != nil)
    #expect(
      "\(error.map { "\($0)" } ?? "")".contains("changed since the build was planned") == true)
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - an unpinned
  /// handler changed after the build was planned fails what would run it: a watchable's
  /// watch is never started, and the step that armed its signal fails
  @Test func aWatchableChangedSincePlanningFailsTheStepArmingIt() async throws {
    let error = try await Self.build(
      """
      REGISTER INSTRUCTION work bin/work
      REGISTER WATCHABLE port-open bin/watch
      APP --default-id=com.example.handler-changed-watch
      WORK
      SIGNAL up
        PARAM server --kind=process
        ON PORT-OPEN
      END
      RUN --done-when=up /bin/sleep 30
      LAUNCH /usr/bin/true
      """, changing: "bin/watch", in: "handler-changed-watch")
    #expect(error?.code == .stepFailed)
    #expect(error?.statement?.at.line == 9)
    #expect(
      "\(error.map { "\($0)" } ?? "")".contains("changed since the build was planned") == true)
  }
}
