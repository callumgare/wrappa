import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExtensionKit

/// `step.set(_:to:)` in each phase: answered as `sets` in `plan`, ignored in `lint`, and
/// refused when the step is built or launched.
/// @see docs/extensions/swift-handlers.md § "Writing a handler in Swift" - a set is ignored when it's linted, and refused outside the plan when it's built or launched
@Suite struct KitStatesTests {
  /// Sets `mode` before its work.
  struct SetsMode: WrappaInstruction {
    static let keyword = "SETS-MODE"
    static let usableIn: Set<Use> = [.build, .launch]
    func body(_ step: any StepContext) async throws {
      try await step.set("mode", to: "planned")
      try await step.work("work") {}
    }
  }

  /// Sets `mode` from its work.
  struct SetsModeInWork: WrappaInstruction {
    static let keyword = "SETS-MODE-IN-WORK"
    static let usableIn: Set<Use> = [.build, .launch]
    func body(_ step: any StepContext) async throws {
      try await step.work("work") { try await step.set("mode", to: "worked") }
    }
  }

  /// Answers every request of the handler's with nothing.
  struct QuietPeer: HandlerPeer {
    func request(_ action: String, _ properties: [String: JSONValue]) async throws
      -> [String: JSONValue]
    { [:] }
  }

  static func describe(_ keyword: String, phase: ProtocolPhase, usedIn: Use) async
    -> HandlerResponse
  {
    let server = HandlerServer(handlers: [SetsMode.self, SetsModeInWork.self], revision: nil)
    var context: [String: JSONValue] = ["used-in": .string(usedIn.rawValue)]
    if phase == .plan { context["states"] = ["mode": "none"] }
    return await server.answer(
      HandlerRequest(
        id: "d1", provider: .instruction, action: "describe", phase: phase, name: keyword,
        properties: [
          "instruction": .string(keyword), "options": [], "arguments": [],
          "context": .object(context),
        ]), peer: QuietPeer())
  }

  @Test(arguments: [Use.build, .launch])
  func aSetIsAnsweredWhenPlanned(usedIn: Use) async {
    let response = await Self.describe("SETS-MODE", phase: .plan, usedIn: usedIn)
    #expect(response.error == nil)
    #expect(response.properties["sets"] == ["mode": "planned"])
  }

  @Test(arguments: [Use.build, .launch])
  func aSetIsIgnoredWhenLinted(usedIn: Use) async {
    let response = await Self.describe("SETS-MODE", phase: .lint, usedIn: usedIn)
    #expect(response.error == nil)
    #expect(response.properties["sets"] == nil)
    #expect(response.properties["unchecked"] == nil)
  }

  @Test(arguments: ["SETS-MODE", "SETS-MODE-IN-WORK"], [Use.build, .launch])
  func aSetIsRefusedWhenBuiltOrLaunched(keyword: String, usedIn: Use) async throws {
    let server = HandlerServer(handlers: [SetsMode.self, SetsModeInWork.self], revision: nil)
    let tree = testTemporaryDirectory
    let response = await server.answer(
      HandlerRequest(
        id: "e1", provider: .instruction, action: "execute",
        phase: usedIn == .launch ? .launch : .build, name: keyword,
        properties: [
          "input": ["options": [], "arguments": [], "used-in": .string(usedIn.rawValue)],
          "tree": .string(tree.path(percentEncoded: false)), "granted": [:],
        ]), peer: QuietPeer())
    let error = try #require(response.error)
    #expect(error.contains("a state is set only when the use is planned"))
  }
}
