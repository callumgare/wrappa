import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa
@testable import WrappaPlanner

// M5b review: what a code instruction's plan keeps when it's read back, and how often a
// handler's signature is asked.
@Suite struct CodeInstructionReviewTests {
  /// Every step and its code steps and calls, in order.
  static func flattened(_ steps: [PlannedStatement]) -> [PlannedStatement] {
    steps.flatMap { step in
      [step] + flattened(step.codeSteps ?? []) + flattened(step.execute?.calls ?? [])
    }
  }

  /// @see docs/building/planning.md § "A step's run" - a code instruction's use has, on its
  /// run, handler: its implementation; the same naming is used in a layer's key
  @Test func anExecuteStepReadBackKeepsItsHandler() async throws {
    let original = try #require(
      try FixtureCase.all(in: "plan").first { $0.name == "code-plan-steps-under-use" })
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let handlers = HandlerUses(prepared: prepared)
    try handlers.place()
    let caches = try temporaryFolder("caches")
    defer { try? FileManager.default.removeItem(at: caches) }
    let wrappa = try fixtureWrappa(prepared.fixture, caches: caches)
    let plan = try await wrappa.plan(fixtureRequest(prepared.fixture))
    await wrappa.endHandlers()
    let decoded = try JSONDecoder().decode(Plan.self, from: plan.jsonData())
    let executes = Self.flattened(plan.steps).filter { $0.execute != nil }
    #expect(!executes.isEmpty)
    #expect(executes.allSatisfy { $0.handler != nil })
    // Read back, each run keeps its use's handler, and each execute step its work and its
    // key, as planned.
    let planned = plan.json["run-order"]?.arrayValue ?? []
    let read = decoded.json["run-order"]?.arrayValue ?? []
    #expect(planned.count == read.count)
    #expect(planned.contains { $0["handler"] != nil })
    for (before, after) in zip(planned, read) {
      #expect(after["handler"] == before["handler"])
      #expect(after["work"] == before["work"])
      #expect(after["key"] == before["key"])
    }
  }

  /// @see docs/extensions/executable-handlers.md § "When the build is planned" - wrappa plan
  /// shows the statements under the use's, and an execute step's calls under it
  @Test func thePlanAsTextShowsAnExecuteStepsCallsUnderIt() async throws {
    let original = try #require(
      try FixtureCase.all(in: "plan").first { $0.name == "code-plan-steps-under-use" })
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let handlers = HandlerUses(prepared: prepared)
    try handlers.place()
    let caches = try temporaryFolder("caches")
    defer { try? FileManager.default.removeItem(at: caches) }
    let wrappa = try fixtureWrappa(prepared.fixture, caches: caches)
    let plan = try await wrappa.plan(fixtureRequest(prepared.fixture))
    await wrappa.endHandlers()
    let text = plan.text
    let lines = text.split(separator: "\n").map(String.init)
    let use = try #require(lines.firstIndex { $0.hasPrefix("INSTALL-FONTS ") }, "\(text)")
    let execute = try #require(
      lines.firstIndex { $0.hasPrefix("  install-fonts: ") }, "\(text)")
    #expect(use < execute)
    // Its call, fully planned, under it, with no place.
    #expect(lines.count > execute + 1 && lines[execute + 1].hasPrefix("    "), "\(text)")
    #expect(!text.contains("    # app.wap:"), "\(text)")
    #expect(text.contains("\n    # needs {"), "\(text)")
  }

  /// @see docs/extensions/extension-protocol.md § "Signatures" - wrappa caches its answer
  /// against the implementation's checksum, so it's asked again only when the program
  /// changes: one given with no checksum can't say it hasn't, so it's asked each time
  @Test func aSignatureOfAnImplementationWithNoChecksumIsAskedEachTime() async throws {
    let folder = try temporaryFolder("signature-cache")
    defer { FixtureTree.remove(folder) }
    let script = folder.appending(path: "handler.sh")
    try
      (#"""
    #!/bin/sh
    read -r hello <&3
    printf '%s\n' '{"type":"hello","protocol":"wrappa-extension/1"}' >&3
    while read -r line <&3; do
      rest=${line#*\"id\"}; rest=${rest#*\"}; id=${rest%%\"*}
      printf 'signature asked\n' >&2
      printf '{"type":"response","id":"%s","signature":{}}\n' "$id" >&3
    done

    """#).write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: script.path(percentEncoded: false))
    let log = LogLines()
    let wrappa = try Wrappa(
      configuration: .init(
        caches: .isolated(at: folder.appending(path: "caches")), log: { log.append($0) }))
    for _ in 0..<2 {
      _ = try await wrappa.handlerAsking.ask(
        .executable(script), provider: "instruction", action: "signature", phase: "lint",
        name: "INSTALL-FONTS", properties: [:])
    }
    await wrappa.endHandlers()
    let asked = log.json.filter {
      if case .string(let text)? = $0["message"] {
        text.hasSuffix(": signature asked")
      } else {
        false
      }
    }
    #expect(asked.count == 2)
  }
}
