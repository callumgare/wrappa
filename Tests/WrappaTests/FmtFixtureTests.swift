import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for `wrappa fmt`: a Wrappfile as written, and as fmt writes it
/// (Tests/Fixtures/fmt; each case cites its requirement).
@Suite struct FmtFixtureTests {
  @Test(arguments: try readyFixtures(in: "fmt"))
  func formatsAsTheSpecSays(fixture: FixtureCase) async throws {
    let wrappa = try Wrappa()
    let expected = try fixture.text("expected.wrappfile")
    let formatted = try await wrappa.format(try fixture.text("input.wrappfile"))
    #expect(formatted.text == expected, "\n\(formatted.text)")
    #expect(formatted.notes.isEmpty, "\(formatted.notes)")
  }

  /// docs/cli.md § "The style" - a formatted file is left as it is.
  @Test(arguments: try readyFixtures(in: "fmt"))
  func leavesAFormattedFileAlone(fixture: FixtureCase) async throws {
    let expected = try fixture.text("expected.wrappfile")
    let formatted = try await Wrappa().format(expected)
    #expect(formatted.text == expected, "\n\(formatted.text)")
  }
}
