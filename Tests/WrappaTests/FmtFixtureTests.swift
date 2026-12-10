import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for `wrappa fmt`: a Wrappfile as written, and as fmt writes it
/// (Tests/Fixtures/fmt; each case cites its requirement).
@Suite struct FmtFixtureTests {
  @Test(arguments: try readyFixtures(in: "fmt"))
  func formatsAsTheSpecSays(fixture: FixtureCase) async throws {
    let wrappa = try isolatedWrappa()
    let expected = try fixture.text("expected.wrappfile")
    let formatted = try await wrappa.format(try fixture.text("input.wrappfile"))
    #expect(formatted.text == expected, "\n\(formatted.text)")
    #expect(formatted.notes.isEmpty, "\(formatted.notes)")
  }

  /// docs/cli.md § "The style" - a formatted file is left as it is.
  @Test(arguments: try readyFixtures(in: "fmt"))
  func leavesAFormattedFileAlone(fixture: FixtureCase) async throws {
    let expected = try fixture.text("expected.wrappfile")
    let formatted = try await isolatedWrappa().format(expected)
    #expect(formatted.text == expected, "\n\(formatted.text)")
  }
}

/// A `Wrappa` over caches of its own that are never made, as `init` removes abandoned
/// staging from the caches it's given: never the account's.
private func isolatedWrappa() throws -> Wrappa {
  let caches = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-fmt-\(UUID().uuidString)", directoryHint: .isDirectory)
  return try Wrappa(configuration: .init(caches: .isolated(at: caches)))
}
