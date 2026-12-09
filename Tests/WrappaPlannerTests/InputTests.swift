import Foundation
import Testing
import WrappaExtensionKit

@testable import WrappaPlanner

/// @see docs/wrappfile/input.md § "Its value" - a relative one given on the command line is
/// from the current directory
@Suite struct RelativeInputPathTests {
  @Test func aRelativePathGivenAsTextIsFromTheCurrentDirectory() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-inputs-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let here = root.appending(path: "here", directoryHint: .isDirectory)
    let project = root.appending(path: "project", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: here.appending(path: "disc"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let wrappfile = project.appending(path: "Wrappfile")
    try
      "INPUT disc --kind=host-relative-path\nAPP --default-id=a.b --name=${input.disc}\nRUN true\nLAUNCH /usr/bin/true"
      .write(to: wrappfile, atomically: true, encoding: .utf8)
    let request = PlanningRequest(
      wrappfile: wrappfile, mac: Mac(arch: "arm64", macos: "15.4", home: "/Users/someone"),
      launcherRevision: "test", wrappaRevision: "test", inputs: ["disc": .text("disc")],
      currentDirectory: here.path(percentEncoded: false))
    let plan = try await Planner.plan(request)
    let disc = here.path(percentEncoded: false) + "disc"
    #expect(plan.inputs == ["disc": .string(disc)])
  }
}
