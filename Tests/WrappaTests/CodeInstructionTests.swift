// M5b's tests of code instructions beyond the fixtures, written before the code: pending
// until M5b lands (Tests/WrappaTests/PendingFixtures.swift says how to take them off).
#if M5B_PENDING
  import Foundation
  import Testing
  import WrappaTestSupport

  @testable import Wrappa

  /// @see docs/swift-api.md § "Checking and planning" - inspect parses and binds a
  /// Wrappfile, asking code instructions for their signatures, so it takes access; its
  /// signals are each target's, planned as lint plans
  @Suite struct CodeInstructionInspectTests {
    /// A folder holding a Wrappfile and the test handler in rules mode at `bin/fonts`.
    static func folder(wrappfile: String, rules: String) throws -> URL {
      let folder = try temporaryFolder("inspect-code")
      try wrappfile.write(
        to: folder.appending(path: "Wrappfile"), atomically: true, encoding: .utf8)
      let handler = folder.appending(path: "bin/fonts")
      try FileManager.default.createDirectory(
        at: handler.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.linkItem(at: try testHandlerProgram(), to: handler)
      try rules.write(
        to: folder.appending(path: "bin/fonts.rules.json"), atomically: true, encoding: .utf8)
      return folder
    }

    static let rules = """
      [{"when": {"action": "signature", "name": "INSTALL-FONTS"},
        "answer": {"signature": {"options": {"type": "object", "properties": {"edition": {"type": "string"}}, "additionalProperties": false}, "arguments": {"type": "array", "maxItems": 0}, "used-in": ["build"]}}},
       {"when": {"action": "describe"},
        "answer": {"steps": [{"execute": {"fonts": []}, "label": "install fonts", "needs": {}, "calls": []}],
                   "signals": {"installed": {"type": "object", "properties": {"count": {"type": "integer"}}}}}}]
      """

    /// docs/wrappfile/states-and-signals.md § "A code instruction's signals" - its
    /// describe answer lists the signals it may trigger, so a caller can follow them
    @Test func listsACodeInstructionsSignalsAndTheInputsItsUseReads() async throws {
      let folder = try Self.folder(
        wrappfile: """
          INPUT edition --default=cd
          REGISTER INSTRUCTION install-fonts bin/fonts
          APP --default-id=com.example.inspect-code
          LAUNCH /usr/bin/true
          STAGE game
            INSTALL-FONTS --edition=${input.edition}
          END
          """, rules: Self.rules)
      defer { FixtureTree.remove(folder) }
      let wrappa = try Wrappa(
        configuration: .init(caches: .isolated(at: folder.appending(path: "caches"))))
      var access = BuildRequest.Access()
      access.paths = [folder]
      let found = try await wrappa.inspect(folder.appending(path: "Wrappfile"), access: access)
      await wrappa.endHandlers()
      #expect(found.unplanned.isEmpty, "\(found.unplanned)")
      #expect(found.inputs.first { $0.name == "edition" }?.readBy == ["game"])
      let installed = try #require(found.signals.first { $0.name == "installed" })
      let schema = try testJSON(try #require(installed.schema))
      #expect(
        JSONSubset.difference(
          expected: .object([
            "properties": .object(["count": .object(["type": .string("integer")])])
          ]),
          actual: schema) == nil, "\(schema)")
      #expect(leftovers(of: folder).isEmpty)
    }
  }
#endif
