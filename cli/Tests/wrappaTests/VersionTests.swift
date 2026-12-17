import Foundation
import Testing

/// @see docs/cli.md § "The version"
@Suite struct VersionTests {
  @Test func versionPrintsTheVersionAndTheBuildersRevision() async throws {
    let ran = try await runWrappa(["--version"], in: nil)
    #expect(ran.status == 0)
    #expect(
      ran.output.wholeMatch(of: /wrappa 0\.0\.0-dev \(builder revision [0-9a-f]{16}\)\n/) != nil)
  }
}
