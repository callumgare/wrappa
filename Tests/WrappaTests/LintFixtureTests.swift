import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for `wrappa lint`: the errors and warnings a Wrappfile gives, by
/// check id and line (Tests/Fixtures/lint; each case cites its requirement).
@Suite struct LintFixtureTests {
  @Test(arguments: try readyFixtures(in: "lint"))
  func lintsAsTheSpecSays(fixture original: FixtureCase) async throws {
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let caches = try temporaryFolder("caches")
    defer { try? FileManager.default.removeItem(at: caches) }
    let wrappa = try fixtureWrappa(fixture, caches: caches)
    let report = try await wrappa.lint(fixtureRequest(fixture))
    let actual = WrappaTestSupport.JSONValue.object([
      "errors": .array(report.problems.map(Self.diagnostic)),
      "warnings": .array(report.warnings.map(Self.diagnostic)),
    ])
    let difference = JSONSubset.difference(
      expected: try fixture.expectedJSON("diagnostics.json"), actual: actual)
    #expect(difference == nil, "\(difference!)\nlint: \(actual)")
  }

  /// A problem as `diagnostics.json` states it: its check, and where.
  static func diagnostic(_ problem: Problem) -> WrappaTestSupport.JSONValue {
    var at: [String: WrappaTestSupport.JSONValue] = [:]
    if let location = problem.location {
      at = [
        "file": .string(location.file), "line": .number(Double(location.line)),
        "column": .number(Double(location.column)),
      ]
    }
    return .object([
      "check": .string(problem.check), "message": .string(problem.message), "at": .object(at),
    ])
  }
}
