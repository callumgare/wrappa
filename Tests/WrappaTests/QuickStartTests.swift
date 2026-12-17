import Foundation
import Testing
import Wrappa
import WrappaTestSupport

// The Swift API's quick start is QuickStart.swift, a file of its own so it compiles with a
// caller's imports alone; docs/swift-api.md quotes it whole.

@Suite struct QuickStartTests {
  /// The quick start builds Stay Awake from the gallery, with caches of its own.
  @Test func theQuickStartBuildsStayAwake() async throws {
    let folder = try temporaryFolder("quick-start")
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = folder.appending(path: "Stay Awake.app", directoryHint: .isDirectory)
    try await buildStayAwake(
      from: Repo.root.appending(path: "examples/stay-awake"), to: app,
      configuration: Configuration(
        caches: .isolated(at: folder.appending(path: "caches")),
        resourceFolder: try builtProductsFolder()))
    #expect(FileManager.default.fileExists(atPath: app.appending(path: "Contents/Info.plist").path))
  }

  /// docs/swift-api.md's block marked `<!-- quick-start -->` is QuickStart.swift, whole.
  @Test func theQuickStartOnThePageIsThisCode() throws {
    let code = try String(
      contentsOf: Repo.root.appending(path: "Tests/WrappaTests/QuickStart.swift"),
      encoding: .utf8
    ).trimmingCharacters(in: .newlines)
    let page = try String(
      contentsOf: Repo.root.appending(path: "docs/swift-api.md"), encoding: .utf8)
    let marker = try #require(page.range(of: "<!-- quick-start -->\n"))
    let rest = page[marker.upperBound...]
    let open = try #require(rest.range(of: "```swift\n"))
    #expect(rest[..<open.lowerBound].allSatisfy { $0.isWhitespace })
    let close = try #require(rest[open.upperBound...].range(of: "\n```"))
    let block = String(rest[open.upperBound..<close.lowerBound])
    #expect(block == code)
  }
}
