import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// Spec-first cases for `wrappa fmt`: a `.wap` file as written, and as fmt writes it
/// (Tests/Fixtures/fmt; each case cites its requirement).
@Suite struct FmtFixtureTests {
  @Test(.timeLimit(.minutes(1)), arguments: try readyFixtures(in: "fmt"))
  func formatsAsTheSpecSays(fixture original: FixtureCase) async throws {
    try await Self.formatted(original, file: "input.wap", expecting: "notes.json")
  }

  /// docs/cli.md § "The style" - a formatted file is left as it is.
  @Test(.timeLimit(.minutes(1)), arguments: try readyFixtures(in: "fmt"))
  func leavesAFormattedFileAlone(fixture original: FixtureCase) async throws {
    try await Self.formatted(original, file: "expected.wap", expecting: "notes.json")
  }

  /// Formats one of the case's files and compares it with `expected.wap`. A case
  /// with a `request` (Tests/Fixtures/README.md, under "Handlers in a `.wap` file") runs in
  /// a copy, its handlers placed there, and is formatted as the file at its path, with the
  /// request's `allow-paths` as `--allow-path`, so a relative path in it reads from the
  /// copy. Its notes are `notes.json`'s, as a subset (`[{"check", "at": {"line"}}]`), or
  /// none, for the expected file as for the input, which give the same.
  static func formatted(_ original: FixtureCase, file: String, expecting notesFile: String)
    async throws
  {
    let prepared = try await prepared(original)
    defer { prepared.cleanUp() }
    let fixture = prepared.fixture
    let handlers = HandlerUses(prepared: prepared)
    let wrappa: Wrappa
    let formatted: FormatResult
    if prepared.info["request"] != nil {
      try handlers.place()
      wrappa = try isolatedWrappa(log: { handlers.log.append($0) })
      formatted = try await wrappa.format(
        try fixture.text(file), file: fixture.file(file).path(percentEncoded: false),
        access: fixtureRequest(fixture).access)
    } else {
      wrappa = try isolatedWrappa()
      formatted = try await wrappa.format(try fixture.text(file))
    }
    await wrappa.endHandlers()
    let expected = try fixture.text("expected.wap")
    #expect(formatted.text == expected, "\n\(formatted.text)")
    let notes = WrappaTestSupport.JSONValue.array(
      formatted.notes.map(LintFixtureTests.diagnostic))
    let wanted: WrappaTestSupport.JSONValue =
      if FileManager.default.fileExists(
        atPath: fixture.file(notesFile).path(percentEncoded: false))
      {
        try fixture.expectedJSON(notesFile)
      } else {
        .array([])
      }
    let difference = JSONSubset.difference(expected: wanted, actual: notes)
    #expect(difference == nil, "\(difference!)\nnotes: \(notes)")
    if prepared.info["request"] != nil, handlers.any { try handlers.check() }
  }
}

/// A `Wrappa` over caches of its own that are never made, as `init` removes abandoned
/// staging from the caches it's given: never the account's.
private func isolatedWrappa(log: (@Sendable (LogEntry) -> Void)? = nil) throws -> Wrappa {
  let caches = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-fmt-\(UUID().uuidString)", directoryHint: .isDirectory)
  return try Wrappa(configuration: .init(caches: .isolated(at: caches), log: log))
}
