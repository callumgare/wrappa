import Foundation
import Testing

// The protocol's messages and their lines, as the kit codes them (`HandlerMessage`,
// `HandlerRequest`, `HandlerResponse`, `LineReader`).
@testable import WrappaExtensionKit

@Suite struct HandlerMessageTests {
  /// @see docs/extensions/extension-protocol.md § "Requests and responses" - an action's
  /// properties sit beside the reserved names
  @Test func aRequestKeepsItsActionsPropertiesBesideTheReservedOnes() throws {
    let line = #"""
      {"type":"request","id":"r1","provider":"path-scheme","action":"resolve","phase":"plan","name":"wine","path":"wine://D:\\patch.exe","use":"app","context":{"used-in":"build"}}
      """#
    guard case .request(let request) = try HandlerMessage(line: line) else {
      Issue.record("not read as a request")
      return
    }
    #expect(request.id == "r1")
    #expect(request.provider == .pathScheme)
    #expect(request.action == "resolve")
    #expect(request.phase == .plan)
    #expect(request.name == "wine")
    #expect(request.properties["path"] == "wine://D:\\patch.exe")
    #expect(request.properties["use"] == "app")
    #expect(request.properties["type"] == nil)
    #expect(request.properties["id"] == nil)
  }

  /// @see docs/extensions/extension-protocol.md § "Requests and responses" - only a
  /// registration with a name has one
  @Test func aRequestToAnUnnamedRegistrationHasNoName() throws {
    let request = HandlerRequest(
      id: "e1", provider: .editor, action: "describe", phase: .plan, name: nil,
      properties: ["target": "Resources/drift.cfg"])
    let json = try JSONValue(json: HandlerMessage.request(request).line)
    #expect(json["name"] == nil)
    #expect(json["provider"] == "editor")
    #expect(json["target"] == "Resources/drift.cfg")
  }

  /// @see docs/extensions/extension-protocol.md § "Messages" - one message a line
  @Test func aMessageIsOneLineWhateverItHolds() throws {
    let response = HandlerResponse(
      id: "r1", properties: ["error": "line one\nline two"])
    let line = HandlerMessage.response(response).line
    #expect(!line.contains("\n"))
    guard case .response(let read) = try HandlerMessage(line: line) else {
      Issue.record("not read as a response")
      return
    }
    #expect(read.properties["error"] == "line one\nline two")
  }

  /// @see docs/extensions/extension-protocol.md § "The handshake"
  @Test func helloOffersVersionsBestFirstAndItsReplyMayCarryARevision() throws {
    let offer = try JSONValue(
      json: HandlerMessage.hello(.offer(["wrappa-extension/1"])).line)
    #expect(offer == ["type": "hello", "protocols": ["wrappa-extension/1"]])
    let reply = try HandlerMessage(
      line: #"{"type":"hello","protocol":"wrappa-extension/1","revision":"1.4.2"}"#)
    #expect(reply == .hello(.reply(protocol: "wrappa-extension/1", revision: "1.4.2")))
    let refusal = try HandlerMessage(line: #"{"type":"hello","error":"needs /3"}"#)
    #expect(refusal == .hello(.refusal("needs /3")))
  }

  /// @see docs/extensions/extension-protocol.md § "The handshake" - `serves`
  @Test func helloReplyListsTheKitTypesItServes() throws {
    let reply = try HandlerMessage(
      line: #"{"type":"hello","protocol":"wrappa-extension/1","revision":"1","#
        + #""serves":[{"provider":"instruction","name":"MARK","type":"Kit.Mark"},"#
        + #"{"provider":"command-runner","type":"Kit.Runner"}]}"#)
    let serves: [HandlerMessage.Served] = [
      .init(provider: .instruction, name: "MARK", type: "Kit.Mark"),
      .init(provider: .commandRunner, name: nil, type: "Kit.Runner"),
    ]
    #expect(reply == .hello(.reply(protocol: "wrappa-extension/1", revision: "1", serves: serves)))
    #expect(try HandlerMessage(line: reply.line) == reply)
  }

  /// @see docs/extensions/extension-protocol.md § "The handshake" - `serves`
  @Test func aKitProgramsHelloListsEachTypeByItsIdentity() {
    struct Runner: WrappaCommandRunner {
      func resolve(_ command: JSONValue, context: RequestContext) async throws
        -> CommandResolution
      { .notMine }
      func body(_ step: any StepContext, running run: CommandUse) async throws {}
      func stop(_ input: JSONValue, pid: Int32) async throws {}
    }
    struct OtherRunner: WrappaCommandRunner {
      func resolve(_ command: JSONValue, context: RequestContext) async throws
        -> CommandResolution
      { .notMine }
      func body(_ step: any StepContext, running run: CommandUse) async throws {}
      func stop(_ input: JSONValue, pid: Int32) async throws {}
    }
    let program = HandlerServer(handlers: [Runner.self, OtherRunner.self], revision: "1")
    // Only the first of a provider with no names answers, so only it is listed.
    #expect(
      program.serves == [
        .init(provider: .commandRunner, name: nil, type: String(reflecting: Runner.self))
      ])
    #expect(program.serves.first?.type.hasSuffix(".Runner") == true)
  }

  /// @see docs/extensions/extension-protocol.md § "The handshake" - `serves`
  @Test func ofTwoTypesWithOneNameOnlyTheOneThatAnswersIsListed() {
    struct Lower: WrappaTool {
      static let name = "echo"
      init() {}
      func run(_ tool: ToolContext) async throws -> JSONValue { .null }
    }
    struct Upper: WrappaTool {
      static let name = "ECHO"
      init() {}
      func run(_ tool: ToolContext) async throws -> JSONValue { .null }
    }
    let program = HandlerServer(handlers: [Lower.self, Upper.self], revision: "1")
    #expect(program.serves.map(\.type) == [String(reflecting: Lower.self)])
  }

  /// @see docs/extensions/extension-protocol.md § "The handshake" - `serves`
  @Test func aServesEntryWhoseNameIsntTextIsIgnored() throws {
    let reply = try HandlerMessage(
      line: #"{"type":"hello","protocol":"wrappa-extension/1","revision":"1","#
        + #""serves":[{"provider":"instruction","name":5,"type":"X"}]}"#)
    #expect(reply == .hello(.reply(protocol: "wrappa-extension/1", revision: "1", serves: [])))
  }

  /// @see docs/extensions/extension-protocol.md § "Requests and responses" - a message
  /// wrappa doesn't understand fails, naming it
  @Test(arguments: [#"{"type":"gossip"}"#, "this is not json", #"{"id":"r1"}"#])
  func aMessageItDoesntUnderstandIsAnError(line: String) {
    #expect(throws: HandlerProtocolError.self) { _ = try HandlerMessage(line: line) }
  }

  @Test func linesAreReadAcrossChunks() throws {
    var reader = LineReader(limit: 64 << 20)
    #expect(try reader.append(Array(#"{"type":"res"#.utf8)) == [])
    #expect(
      try reader.append(Array("ponse\",\"id\":\"r1\"}\n{\"type\"".utf8))
        == [#"{"type":"response","id":"r1"}"#])
    #expect(try reader.append(Array(":\"hello\"}\n".utf8)) == [#"{"type":"hello"}"#])
  }

  @Test func aLineOverItsLimitIsAProtocolError() throws {
    var reader = LineReader(limit: 16)
    #expect(throws: HandlerProtocolError.self) {
      _ = try reader.append(Array(repeating: UInt8(ascii: "a"), count: 17))
    }
  }
}
