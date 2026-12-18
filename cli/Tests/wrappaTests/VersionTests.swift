import Foundation
import Testing
import Wrappa

/// @see docs/cli.md § "The version"
@Suite struct VersionTests {
  @Test func versionPrintsTheVersionAndTheBuildersRevision() async throws {
    let ran = try await runWrappa(["--version"], in: nil)
    #expect(ran.status == 0)
    #expect(ran.output == "wrappa \(Wrappa.version) (builder revision \(Wrappa.builderRevision))\n")
    #expect(Wrappa.builderRevision.wholeMatch(of: /[0-9a-f]{16}/) != nil)
  }
}
