import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaLaunch

private func decode(_ text: String) throws -> LaunchDocument {
  try LaunchDocument.decode(Data(text.utf8))
}

/// The launcher reads `launch.json`, the parts of the plan it needs, itself.
///
/// @see docs/building/planning.md § "Its schema"
@Suite struct LaunchDocumentTests {
  @Test func oneProgramIsItsPathAndTaggedArguments() throws {
    let document = try decode(
      """
      {"format": "wrappa-plan/1",
       "launch": {"program": {"path": "MacOS/tool", "arguments": [{"value": "a"},
         {"expression": {"read": "platform.arch"}}]}},
       "stores": [], "app": {"id": "com.example.x", "name": "X"}}
      """)
    #expect(
      document.launch
        == .program(
          path: "MacOS/tool",
          arguments: [["value": "a"], ["expression": ["read": "platform.arch"]]]))
    #expect(document.app == .init(id: "com.example.x", name: "X"))
  }

  @Test func aBlockIsItsNodesStatesAndSignals() throws {
    let document = try decode(
      """
      {"format": "wrappa-plan/1",
       "launch": {"statements": [{"keyword": "RUN"}], "states": {"n": 1}, "signals": []},
       "stores": [], "app": {}}
      """)
    #expect(document.launch == .steps([["keyword": "RUN"]], states: ["n": 1], signals: []))
  }

  /// An app built with `APP --executable` records no launch.
  @Test func aNullLaunchIsNone() throws {
    let document = try decode(
      #"{"format": "wrappa-plan/1", "launch": null, "stores": [], "app": {}}"#)
    #expect(document.launch == nil)
  }

  /// A store without `launch` is one only the build uses.
  @Test func storesAreReadWithTheirLocksAndWhetherTheLaunchReadsThem() throws {
    let document = try decode(
      """
      {"format": "wrappa-plan/1", "launch": null, "app": {}, "stores": [
        {"names": ["saves"], "key": "com.example.saves", "retention": "keep",
         "shared-by": "app-bundle-id",
         "lock": {"key": "com.example.saves", "shared-by": "app-bundle-id"}, "launch": true},
        {"names": ["cache"], "key": "cache", "retention": "cache", "shared-by": "key",
         "lock": null}]}
      """)
    #expect(document.stores.count == 2)
    #expect(document.stores[0].launch)
    #expect(document.stores[0].lock?.key == "com.example.saves")
    #expect(!document.stores[1].launch)
    #expect(document.stores[1].lock == nil)
  }

  /// The launcher refuses a launch of a major it doesn't know, naming it.
  @Test func anotherMajorIsRefusedNamingIt() {
    #expect {
      try decode(#"{"format": "wrappa-plan/2", "launch": null, "stores": [], "app": {}}"#)
    } throws: { error in
      (error as? LaunchFailure)?.message.contains("wrappa-plan/2") == true
    }
  }

  @Test func whatIsntJSONIsRefused() {
    #expect(throws: LaunchFailure.self) { try decode(#"{"format": "#) }
    #expect(throws: LaunchFailure.self) { try decode("[]") }
    #expect(throws: LaunchFailure.self) { try decode(#"{"launch": null}"#) }
  }
}
