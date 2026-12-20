import Foundation
import Testing
import WrappaExtensionKit

@testable import Wrappa

/// A launch's value known only when reached, of a kind that holds a path, is tagged with
/// the folder of the `.wap` file whose line gives it, which the launcher resolves its paths
/// against; one known when planned is resolved by the plan, and one of a kind with no path
/// has no folder.
/// @see docs/building/planning.md § "A launch's nodes" - `folder`, with a value known only when
/// reached of a kind that holds a path
@Suite struct LaunchGivenPathTests {
  /// The folder, links followed, as the planner reads the `.wap` file.
  static func real(_ folder: URL) -> String {
    guard let real = realpath(folder.path(percentEncoded: false), nil) else { return "" }
    defer { free(real) }
    return String(cString: real)
  }

  @Test func aReachedValueOfAPathKindCarriesItsFolder() async throws {
    let flow = try FlowCase(
      """
      REGISTER KIND media
        FIELD disc --kind=host-relative-path
      END
      APP --default-id=a.b
      RUN /usr/bin/true
      LAUNCH
        CONST q --kind=host-relative-path = "rel/${platform.arch}"
        STATE m --kind=media = {disc: "d/${platform.arch}"}
        CONST t = "rel/${platform.arch}"
        CONST k --kind=host-relative-path = "rel/k"
        SIGNAL got
          ON MANUAL TRIGGER
          FIELD p --kind=host-relative-path
        END
        TRIGGER got --p="t/${platform.arch}"
      END
      """)
    defer { flow.remove() }
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    let steps = plan.json["launch"]?["statements"]?.arrayValue ?? []
    let folder = JSONValue.string(Self.real(flow.folder))
    let values: [JSONValue?] = steps.map { $0["value"] }
    #expect(values[0]?["folder"] == folder, "\(String(describing: values[0]))")
    #expect(values[0]?["expression"] != nil)
    #expect(values[1]?["folder"] == folder, "\(String(describing: values[1]))")
    #expect(values[2]?["folder"] == nil, "\(String(describing: values[2]))")
    #expect(values[3] == ["value": .string(Self.real(flow.folder) + "/rel/k")])
    let trigger = try #require(steps.last { $0["keyword"] == "TRIGGER" })
    let option: JSONValue? = trigger["options"]?.arrayValue?.first?["value"]
    #expect(option?["folder"] == folder, "\(String(describing: option))")
  }
}
