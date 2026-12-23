import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import Wrappa

/// An input of a kind a `REGISTER KIND` declares has its paths read as a top-level path
/// input's are, through the kind's fields: from the current directory, checked to be there,
/// and allowed.
/// @see docs/wrapp/instructions/input.md § "What it allows"
/// @see docs/wrapp/instructions/register.md § "REGISTER KIND" - a path in one of its fields is resolved
/// where the value is given
@Suite struct InputKindPathTests {
  static let fileText = """
    REGISTER KIND media
      FIELD disc --kind=host-relative-path
    END
    INPUT i --kind=media
    APP --default-id=a.b
    RUN echo ${input.i.disc}
    LAUNCH /usr/bin/true
    """

  /// A path to a folder written from the current directory, as `--input` takes one.
  static func relative(_ folder: URL) -> String {
    let current = FileManager.default.currentDirectoryPath.split(separator: "/").count
    return String(repeating: "../", count: current)
      + String(realPath(folder).dropFirst())
  }

  @Test func aRelativePathInAFieldIsResolvedFromTheCurrentDirectoryAndAllowed() async throws {
    var flow = try FlowCase(Self.fileText, files: ["disc/setup.txt": "s\n"])
    defer { flow.remove() }
    flow.request.access.paths = []
    let disc = flow.folder.appending(path: "disc")
    flow.request.inputs["i"] = .value(["disc": .string(Self.relative(disc))])
    let planned = try await flow.plan()
    let plan = try #require(planned.plan, "\(planned.problems)")
    // docs/wrapp/paths.md § "Paths given to wrappa" - its links followed: the flow's folder
    // is under `/var/folders`, a link to `/private/var/folders`.
    let full = Access.realPathText(disc)
    let inputs = plan.json["inputs"]
    #expect(inputs?["i"]?["disc"]?.stringValue == full, "\(String(describing: inputs))")
    #expect(plan.inputAccess.paths.contains(full), "\(plan.inputAccess.paths)")
  }

  /// @see docs/wrapp/instructions/input.md § "Its value"
  @Test func aMissingPathInAFieldIsFileMissing() async throws {
    var flow = try FlowCase(Self.fileText)
    defer { flow.remove() }
    let missing = flow.folder.appending(path: "no-such-disc").path(percentEncoded: false)
    flow.request.inputs["i"] = .text("{\"disc\": \"\(missing)\"}")
    let planned = try await flow.plan()
    #expect(planned.problems == ["file-missing@4"], "\(planned.problems)")
  }
}
