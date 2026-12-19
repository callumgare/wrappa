import Foundation
import Testing

@testable import Wrappa

/// A `.wap` file of the given text in a folder of its own, and a `Wrappa` for a fixed Mac.
private func project(_ text: String) throws -> (Wrappa, BuildRequest, URL) {
  let folder = try temporaryFolder("places")
  let file = folder.appending(path: "app.wap")
  try withAStep(text).write(to: file, atomically: true, encoding: .utf8)
  var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
  configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
  var request = BuildRequest(file: file)
  request.access.paths = [folder]
  return (try Wrappa(configuration: configuration), request, folder)
}

/// A column wrappa reports counts Unicode scalars: `é` written as `e` and a combining
/// acute accent is two, and an emoji one.
///
/// @see docs/wrapp/syntax.md § "Places in a file"
@Suite struct PlaceColumnTests {
  @Test func aLintProblemsColumnCountsScalars() async throws {
    let (wrappa, request, folder) = try project("ADD e\u{301}🎮$x /a\nLAUNCH /usr/bin/true")
    defer { try? FileManager.default.removeItem(at: folder) }
    let report = try await wrappa.lint(request)
    let problem = report.problems.first { $0.check == "bad-dollar" }
    #expect(problem?.location?.line == 1)
    #expect(problem?.location?.column == 8)
  }

  @Test func aPlanProblemsColumnCountsScalars() async throws {
    let text = "CONST x = \"e\u{301}🎮\" + const.nope\nLAUNCH /usr/bin/true"
    let (wrappa, request, folder) = try project(text)
    defer { try? FileManager.default.removeItem(at: folder) }
    let error = await #expect(throws: WrappaError.self) {
      _ = try await wrappa.plan(request)
    }
    let problem = error?.problems.first
    #expect(problem?.location?.line == 1)
    #expect(problem?.location?.column == 19)
  }

}
