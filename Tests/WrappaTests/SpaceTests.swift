import Foundation
import Testing
import WrappaTestSupport

@testable import Wrappa

/// @see docs/building/planning.md § "The space it needs"
@Suite struct SpaceTests {
  /// docs/building/planning.md § "The space it needs" - counted: what an ADD copies from
  /// another volume, and what an archive unpacks to by its listing; a copy within one
  /// volume costs nothing; a RUN's writes are listed, not counted.
  @Test func countsWhatItCanByVolumeAndListsTheRest() async throws {
    let (wrappa, request, folder) = try building(
      """
      APP --default-id=com.example.space
      ADD /bin/echo Resources/echo
      RUN true
      ADD here.txt Resources/here.txt
      ADD --unpack bundle.tar Resources/unpacked
      LAUNCH /usr/bin/true
      """)
    defer { FixtureTree.remove(folder) }
    try Data(repeating: 65, count: 1000).write(to: folder.appending(path: "here.txt"))
    let made = try runProgram(
      "/usr/bin/tar", ["-cf", "bundle.tar", "here.txt"], currentDirectory: folder)
    #expect(made.status == 0, "\(made.errorOutput)")
    var allowed = request
    allowed.access.paths = [folder, URL(filePath: "/bin")]
    let plan = try await wrappa.plan(allowed)
    let space = try #require(plan.space)
    #expect(space.unknown == [2])
    let build = try #require(space.volumes.first)
    #expect(build.purpose == "build")
    let echo = SpaceEstimate.size(of: URL(filePath: "/bin/echo"))
    // /bin is on the system volume, the caches on the data volume, where here.txt is.
    let systemIsElsewhere =
      SpaceEstimate.volume(of: URL(filePath: "/bin")) != SpaceEstimate.volume(of: folder)
    #expect(build.atLeast == (systemIsElsewhere ? echo : 0) + 1000)
    // The destination is on the build's volume, so staging needs nothing of its own.
    #expect(space.volumes.count == 1)
    let json = try testJSON(plan.json)
    #expect(
      JSONSubset.difference(
        expected: .object([
          "space": .object([
            "volumes": .array([
              .object(["for": .string("build"), "at-least": .number(Double(build.atLeast))])
            ]),
            "unknown": .array([.object(["number": .number(2), "keyword": .string("RUN")])]),
          ])
        ]), actual: json) == nil, "\(json)")
    #expect(plan.text.contains("and what 1 step writes"), "\(plan.text)")
  }
}
