import Foundation
import Testing

// The protocol's messages and their lines, as the kit codes them. Written against what the
// M5 plan names for M5a (`HandlerMessage`, `HandlerRequest`, `HandlerResponse`,
// `LineReader`), which doesn't exist yet, so they're inside `#if M5A_PENDING`: take the
// `#if` off as M5a lands, adjusting a call to the API as built, never an expectation.
#if M5A_PENDING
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
#endif
