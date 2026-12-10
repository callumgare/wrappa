// M5c: a code instruction built, compiled only with `-Xswiftc -DM5C_PENDING` until M5c
// lands (Tests/WrappaTests/PendingFixtures.swift).
#if M5C_PENDING
  import Foundation
  import Testing
  import WrappaTestSupport

  @testable import Wrappa

  /// @see docs/extensions/extension-protocol.md § "Processes" - execute has no time limit,
  /// and ends when the build is interrupted: wrappa ends a process when its step is
  /// cancelled
  @Suite struct CodeInstructionInterruptionTests {
    static let rules = """
      [{"when": {"action": "signature"},
        "answer": {"signature": {"options": {"type": "object", "properties": {}, "additionalProperties": false}, "arguments": {"type": "array", "maxItems": 0}, "used-in": ["build"]}}},
       {"when": {"action": "describe", "phase": "plan"},
        "answer": {"steps": [{"execute": {}, "label": "work for ever", "needs": {}, "calls": []}],
                   "signals": {"working": {"type": "object", "properties": {}}}}},
       {"when": {"action": "execute", "phase": "build"},
        "do": [{"request": {"action": "trigger", "signal": "working", "data": {}}, "expect": {"ok": true}},
               {"hang": true}],
        "answer": {}}]
      """

    @Test func cancellingABuildEndsTheHandlerItsStepRuns() async throws {
      let folder = try temporaryFolder("code-interrupt")
      defer { FixtureTree.remove(folder) }
      try """
      REGISTER INSTRUCTION work bin/work
      APP --default-id=com.example.code-interrupt
      WORK
      LAUNCH /usr/bin/true
      """.write(to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
      let rules = folder.appending(path: "rules.json")
      try Self.rules.write(to: rules, atomically: true, encoding: .utf8)
      try HandlerUses.writeRulesScript(
        at: folder.appending(path: "bin/work"), rules: rules, placeholders: [:])
      var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
      configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
      let wrappa = try Wrappa(configuration: configuration)
      var request = BuildRequest(wrappfile: folder.appending(path: "Wrappfile"))
      request.access.paths = [folder]
      request.destination = .init(folder.appending(path: "Out/Built.app"))

      let build = wrappa.startBuild(request)
      var heard = false
      for try await event in build.events where event.kind == .trigger {
        // The handler is at work, and waits for nothing but its end.
        if event.signal == "working" {
          heard = true
          build.cancel()
        }
      }
      #expect(heard, "the handler's work never triggered working")
      await #expect(throws: CancellationError.self) { try await build.result }
      // Ended by wrappa, not left: closing its end ends this one at once, and a process
      // that ignored that would be sent SIGTERM, then SIGKILL, within 12 s. Polled, with a
      // backstop, and without ending the Wrappa's handlers first, which would hide one left.
      let deadline = Date().addingTimeInterval(30)
      while !leftovers(of: folder).isEmpty, Date() < deadline {
        try await Task.sleep(for: .milliseconds(50))
      }
      let left = leftovers(of: folder)
      killLeftovers(of: folder)
      #expect(left.isEmpty, "the handler was still running once the build was cancelled: \(left)")
      #expect(
        !FileManager.default.fileExists(
          atPath: folder.appending(path: "Out/Built.app").path(percentEncoded: false)))
    }
  }
#endif
