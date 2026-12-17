import Foundation
import Testing
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// An unpinned handler changed between planning and the step that runs it, or the copy
/// a launch uses: the build fails rather than run, or put in the app, what wasn't
/// planned. Each build's first step waits until the test, told it's started, has changed
/// the handler.
@Suite struct HandlerChangedTests {
  static let rules = """
    [{"when": {"action": "signature", "name": "LATER"},
      "answer": {"signature": {"options": {"type": "object", "properties": {}, "additionalProperties": false}, "arguments": {"type": "array", "maxItems": 0}, "used-in": ["build", "launch"]}}},
     {"when": {"action": "describe", "phase": "plan", "name": "LATER"},
      "answer": {"statements": [{"execute": {}, "label": "later", "needs": {}, "calls": []}]}},
     {"when": {"action": "execute", "phase": "build", "name": "LATER"}, "answer": {}},
     {"when": {"provider": "watchable", "action": "signature", "name": "PORT-OPEN"},
      "answer": {"signature": {"arguments": {"type": "array", "maxItems": 0}, "fields": {"type": "object", "properties": {}}, "needs": {}}}},
     {"when": {"provider": "watchable", "action": "watch"},
      "do": [{"await": {"action": "unwatch", "watch": "${REQUEST_ID}"}}], "answer": {}},
     {"when": {"provider": "watchable", "action": "unwatch"}, "answer": {}}]
    """

  /// Builds a `.wap` file, appending a line to `changed` (a handler of the case's) once its
  /// first step, `RUN UNTIL-EDITED`, has started, that step waiting until it has, and gives
  /// the build's error.
  static func build(_ wapFile: String, changing changed: String, in name: String)
    async throws -> WrappaError?
  {
    let folder = try temporaryFolder(name)
    defer {
      killLeftovers(of: folder)
      FixtureTree.remove(folder)
    }
    try wapFile.write(
      to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let rules = folder.appending(path: "rules.json")
    try Self.rules.write(to: rules, atomically: true, encoding: .utf8)
    for handler in ["bin/later", "bin/watch"] {
      try HandlerUses.writeRulesScript(
        at: folder.appending(path: handler), rules: rules, placeholders: [:])
    }
    // The first step, `RUN UNTIL-EDITED`, waits until the handler's been changed (for at
    // most a minute), rather than for a fixed time the change might miss on a loaded Mac.
    let edited = folder.appending(path: "edited")
    var configuration = Configuration(
      caches: .isolated(at: folder.appending(path: "caches")),
      resourceFolder: try builtProductsFolder())
    configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
    let wrappa = try Wrappa(configuration: configuration).withHelloTimeLimit(testHelloTimeLimit)
    try String(contentsOf: folder.appending(path: "app.wap"), encoding: .utf8)
      .replacingOccurrences(
        of: "UNTIL-EDITED",
        with: "i=0; until [ -e '\(edited.path(percentEncoded: false))' ]; do i=$((i+1)); "
          + "if [ $i -gt 1200 ]; then exit 1; fi; sleep 0.05; done"
      )
      .write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    var request = BuildRequest(file: folder.appending(path: "app.wap"))
    request.access.paths = [folder]
    request.destination = .init(folder.appending(path: "Out/Built.app"))
    let build = wrappa.startBuild(request)
    for try await event in build.events where event.kind == .statementStarted {
      if event.statement?.isStep == true, !fileExists(edited) {
        let handle = try FileHandle(forWritingTo: folder.appending(path: changed))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()
        FileManager.default.createFile(atPath: edited.path(percentEncoded: false), contents: nil)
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
      REGISTER INSTRUCTION later bin/later
      APP --default-id=com.example.handler-changed
      RUN UNTIL-EDITED
      LATER
      LAUNCH /usr/bin/true
      """, changing: "bin/later", in: "handler-changed")
    #expect(error?.code == .stepFailed, "\(String(describing: error))")
    #expect(error?.statement?.at.line == 4)
    #expect(
      "\(error.map { "\($0)" } ?? "")".contains("changed since the build was planned") == true)
  }

  /// @see docs/extensions/executable-handlers.md § "Registering one" - the copy a launch
  /// uses is checked as it's put in the app
  @Test func aLaunchHandlerChangedSincePlanningFailsTheBuild() async throws {
    let error = try await Self.build(
      """
      REGISTER INSTRUCTION later bin/later
      APP --default-id=com.example.handler-changed-launch
      RUN UNTIL-EDITED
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
      REGISTER WATCHABLE port-open bin/watch
      APP --default-id=com.example.handler-changed-watch
      RUN UNTIL-EDITED
      SIGNAL up
        PARAM server --kind=process
        ON PORT-OPEN
      END
      RUN --done-when=up /bin/sleep 30
      LAUNCH /usr/bin/true
      """, changing: "bin/watch", in: "handler-changed-watch")
    #expect(error?.code == .stepFailed)
    #expect(error?.statement?.at.line == 8)
    #expect(
      "\(error.map { "\($0)" } ?? "")".contains("changed since the build was planned") == true)
  }
}
