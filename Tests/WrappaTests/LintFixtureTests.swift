import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for `wrappa lint`: the errors and warnings a `.wap` file gives, by
/// check id and line (Tests/Fixtures/lint; each case cites its requirement).
@Suite struct LintFixtureTests {
  @Test(.timeLimit(.minutes(5)), arguments: try readyFixtures(in: "lint"))
  func lintsAsTheSpecSays(fixture original: FixtureCase) async throws {
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let caches = try temporaryFolder("caches")
    defer { try? FileManager.default.removeItem(at: caches) }
    // The handlers its `.wap` file registers (Tests/Fixtures/README.md, under "Handlers in a
    // `.wap` file"), checked once lint is done and its handlers ended.
    let handlers = HandlerUses(prepared: prepared)
    try handlers.place()
    let wrappa = try fixtureWrappa(fixture, caches: caches, log: { handlers.log.append($0) })
    let report = try await wrappa.lint(fixtureRequest(fixture))
    await wrappa.endHandlers()
    let actual = WrappaTestSupport.JSONValue.object([
      "errors": .array(report.problems.map(Self.diagnostic)),
      "warnings": .array(report.warnings.map(Self.diagnostic)),
      "unchecked": .array(report.unchecked.map(Self.diagnostic)),
    ])
    // A list left out is empty: a clean case gives no warning, and each case lists what
    // lint couldn't check (Tests/Fixtures/README.md, under "`lint/`").
    guard case .object(var expected) = try fixture.expectedJSON("diagnostics.json") else {
      Issue.record("diagnostics.json isn't an object")
      return
    }
    for key in ["errors", "warnings", "unchecked"] where expected[key] == nil {
      expected[key] = .array([])
    }
    let difference = JSONSubset.difference(expected: .object(expected), actual: actual)
    #expect(difference == nil, "\(difference!)\nlint: \(actual)")
    if handlers.any { try handlers.check() }
  }

  /// A use lint couldn't check, as `diagnostics.json`'s `unchecked` states it: its
  /// keyword, why, and where.
  static func diagnostic(_ use: UncheckedUse) -> WrappaTestSupport.JSONValue {
    .object([
      "keyword": .string(use.keyword), "reason": .string(use.reason),
      "at": .object([
        "file": .string(use.location.file), "line": .number(Double(use.location.line)),
        "column": .number(Double(use.location.column)),
      ]),
    ])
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
