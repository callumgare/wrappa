import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// The builder's revision, which every layer key holds, follows wrappa's sources.
///
/// @see docs/implementation-notes.md § "The package's layers" - the builder's revision is
/// separate
@Suite struct BuilderRevisionTests {
  /// Catches wrappa's sources changed without the revision written again, which would let
  /// a build restore layers an older wrappa made.
  @Test func theSourcesHashToTheRecordedRevision() async throws {
    let script = Repo.root.appending(path: "Scripts/rebuild-revision")
    let result = try await runProgram("/bin/zsh", [script.path(percentEncoded: false), "--hash"])
    #expect(result.status == 0, "\(result.errorOutput)")
    let hash = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(
      hash == BuilderRevision.value,
      "wrappa's sources changed: run Scripts/rebuild-revision (Scripts/format runs it)")
  }
}
