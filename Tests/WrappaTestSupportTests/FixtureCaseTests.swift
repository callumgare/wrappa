import Foundation
import Testing
import WrappaTestSupport

@Suite struct FixtureCaseTests {
  @Test func findsEveryCaseInAnAreaInNameOrder() throws {
    let cases = try FixtureCase.all(in: "_runner")
    #expect(cases.map(\.name) == ["first", "placeholders"])
    #expect(cases[0].info.cites == [])
    #expect(cases[0].info.about?.isEmpty == false)
  }

  @Test(arguments: try FixtureCase.all(in: "_runner"))
  func runsAsParameterisedArguments(fixture: FixtureCase) {
    #expect(fixture.area == "_runner")
  }

  @Test func failsOnAMissingArea() {
    #expect(throws: FixtureError.noSuchArea("no-such-area")) {
      try FixtureCase.all(in: "no-such-area")
    }
  }

  @Test func failsOnAnEmptyArea() throws {
    let fixtures = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: fixtures) }
    try FileManager.default.createDirectory(
      at: fixtures.appending(path: "empty"), withIntermediateDirectories: true)
    #expect(throws: FixtureError.emptyArea("empty")) {
      try FixtureCase.all(in: "empty", under: fixtures)
    }
  }

  @Test func failsOnACaseWithoutACaseFile() throws {
    let fixtures = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: fixtures) }
    try FileManager.default.createDirectory(
      at: fixtures.appending(path: "area/bare"), withIntermediateDirectories: true)
    #expect(throws: FixtureError.missingCaseFile("area/bare")) {
      try FixtureCase.all(in: "area", under: fixtures)
    }
  }

  @Test func replacesPlaceholdersInAnExpectedFile() throws {
    let fixture = try #require(
      try FixtureCase.all(in: "_runner").first { $0.name == "placeholders" })
    #expect(fixture.info.mac?.arch == "arm64")
    let expected = try fixture.expectedJSON("expected.json")
    let folder = fixture.folder.path(percentEncoded: false)
    let trimmed = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
    #expect(
      expected
        == .object([
          "wrappfile": .string(trimmed + "/Wrappfile"),
          "home": .string("/Users/someone/Library"),
        ]))
  }

  private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-fixtures-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }
}
