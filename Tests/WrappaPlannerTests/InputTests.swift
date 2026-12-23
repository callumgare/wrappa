import Foundation
import Testing
import WrappaExtensionKit

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaPlanner

/// @see docs/wrapp/instructions/input.md § "Its value" - a relative one given on the command line is
/// from the current directory
@Suite struct RelativeInputPathTests {
  @Test func aRelativePathGivenAsTextIsFromTheCurrentDirectory() async throws {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-inputs-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let here = root.appending(path: "here", directoryHint: .isDirectory)
    let project = root.appending(path: "project", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: here.appending(path: "disc"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let wapFile = project.appending(path: "app.wap")
    try
      "INPUT disc --kind=host-relative-path\nAPP --default-id=a.b --name=${input.disc}\nRUN true\nLAUNCH /usr/bin/true"
      .write(to: wapFile, atomically: true, encoding: .utf8)
    let request = PlanningRequest(
      file: wapFile, mac: Mac(arch: "arm64", macos: "15.4", home: "/Users/someone"),
      launcherRevision: "test", wrappaVersion: "test", inputs: ["disc": .text("disc")],
      currentDirectory: here.path(percentEncoded: false))
    let plan = try await Planner.plan(request)
    // docs/wrapp/paths.md § "Paths given to wrappa" - links followed: the test's folder is
    // under `/var/folders`, a link to `/private/var/folders`.
    let disc = Access.realPathText(here.appending(path: "disc"))
    #expect(plan.inputs == ["disc": .string(disc)])
  }
}
