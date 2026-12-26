import Foundation
import Testing
import WrappaTestSupport

@_spi(Testing) @testable import Wrappa

/// @see docs/extensions/protocol/messages.md § "Processes" - execute has no time limit,
/// and ends when the build is interrupted: wrappa ends a process when its step is
/// cancelled
@Suite struct CodeInstructionInterruptionTests {
  static let rules = """
    [{"when": {"action": "signature"},
      "answer": {"signature": {"options": {"type": "object", "properties": {}, "additionalProperties": false}, "arguments": {"type": "array", "maxItems": 0}, "used-in": ["build"], "events": {"WORKING": {"type": "object", "properties": {}}}}}},
     {"when": {"action": "describe", "phase": "plan"},
      "answer": {"statements": [{"execute": {}, "label": "work for ever", "needs": {}, "calls": []}]}},
     {"when": {"action": "execute", "phase": "build"},
      "do": [{"request": {"action": "trigger", "event": "WORKING", "data": {}}, "expect": {"ok": true}},
             {"hang": true}],
      "answer": {}}]
    """

  @Test func cancellingABuildEndsTheHandlerItsStepRuns() async throws {
    let folder = try temporaryFolder("code-interrupt")
    defer { FixtureTree.remove(folder) }
    try """
    REGISTER INSTRUCTION work bin/work
    APP --default-id=com.example.code-interrupt
    SIGNAL working ON MANUAL TRIGGER
    WORK WITH
      ON WORKING THEN TRIGGER working
    END
    LAUNCH /usr/bin/true
    """.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let rules = folder.appending(path: "rules.json")
    try Self.rules.write(to: rules, atomically: true, encoding: .utf8)
    try HandlerUses.writeRulesScript(
      at: folder.appending(path: "bin/work"), rules: rules, placeholders: [:])
    var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
    configuration.roots = try fixtureRoots(under: folder.appending(path: "roots"))
    let wrappa = try Wrappa(configuration: configuration).withHelloTimeLimit(testHelloTimeLimit)
    var request = BuildRequest(file: folder.appending(path: "app.wap"))
    request.access.paths = [folder]
    request.destination = .init(folder.appending(path: "Out/Built.app"))

    let build = wrappa.startBuild(request)
    var heard = false
    for try await event in build.events where event.kind == .signalTriggered {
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
