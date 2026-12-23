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
    let made = try await runProgram(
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
            "unknown": .array([.object(["run": .number(3), "keyword": .string("RUN")])]),
          ])
        ]), actual: json) == nil, "\(json)")
    #expect(plan.text.contains("and what 1 step writes"), "\(plan.text)")
  }

  /// docs/building/planning.md § "The space it needs" - staging on another volume needs
  /// the whole app: what's counted of the stages its tree is built from, never a stage
  /// only copied from.
  @Test func stagingCountsOnlyWhatReachesTheApp() async throws {
    let (wrappa, given, folder) = try building(
      """
      APP --default-id=com.example.space
      LAUNCH /usr/bin/true

      STAGE base
        ADD /bin/echo Resources/echo
      END

      STAGE other
        ADD /bin/cat Resources/cat
      END

      STAGE app FROM base
        ADD stage://other/Resources/cat Resources/cat
      END
      """)
    defer { FixtureTree.remove(folder) }
    // Only planned, never built: a destination on the system volume, where /bin is, so
    // staging is on another volume than the caches' (a temporary folder's, on the data
    // volume), as long as this Mac keeps them apart.
    guard SpaceEstimate.volume(of: URL(filePath: "/bin")) != SpaceEstimate.volume(of: folder)
    else { return }
    var request = given
    request.access.paths = [folder, URL(filePath: "/bin")]
    request.target = "app"
    request.destination = .init(URL(filePath: "/bin/Never.app"))
    let plan = try await wrappa.plan(request)
    let space = try #require(plan.space)
    let echo = SpaceEstimate.size(of: URL(filePath: "/bin/echo"))
    let cat = SpaceEstimate.size(of: URL(filePath: "/bin/cat"))
    #expect(space.volumes.first { $0.purpose == "build" }?.atLeast == echo + cat)
    #expect(space.volumes.first { $0.purpose == "staging" }?.atLeast == echo)
  }

  /// docs/building/planning.md § "The space it needs" - an ON BUILD END's steps are
  /// steps of the build too, numbered on from the run order's last, and an archive a stage
  /// makes is listed.
  @Test func aBuildEndsStepsAndAStagesArchiveAreListed() async throws {
    let (wrappa, given, folder) = try building(
      """
      APP --default-id=com.example.space
      LAUNCH /usr/bin/true

      STAGE made
        RUN tar -cf made.tar .
      END

      STAGE app
        ON BUILD END
          RUN true
        END
        ADD --unpack stage://made/made.tar Resources
      END
      """)
    defer { FixtureTree.remove(folder) }
    var request = given
    request.target = "app"
    let plan = try await wrappa.plan(request)
    #expect(try #require(plan.space).unknown == [1, 2, 3])
    #expect(plan.text.contains("what 3 steps write"), "\(plan.text)")
    let json = try testJSON(plan.json)
    #expect(
      JSONSubset.difference(
        expected: .object([
          "space": .object([
            "unknown": .array(["RUN", "ADD", "RUN"].map { .object(["keyword": .string($0)]) })
          ])
        ]), actual: json) == nil, "\(json)")
  }
}
