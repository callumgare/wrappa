import Foundation
import Testing

@testable import Wrappa

/// A `.wap` file and the files beside it in a folder of their own, every path allowed.
private func planFiles(_ files: [String: String]) throws -> (
  folder: URL, wrappa: Wrappa, request: BuildRequest
) {
  let folder = try temporaryFolder("plan-text")
  for (name, text) in files {
    let url = folder.appending(path: name)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }
  var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
  configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
  var request = BuildRequest(file: folder.appending(path: "app.wap"))
  request.access.paths = [folder]
  return (folder, try Wrappa(configuration: configuration), request)
}

/// `wrappa plan`'s text.
@Suite struct PlanTextTests {
  /// docs/isolation.md § "How one is resolved" - `wrappa plan` shows each program a step
  /// uses, as resolved.
  @Test func thePlanAsTextShowsEachStepsPrograms() async throws {
    let folder = try temporaryFolder("programs")
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = folder.appending(path: "tools/bin/build-site")
    try FileManager.default.createDirectory(
      at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\n".write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    try "APP --default-id=a.b\nRUN build-site --out x\nLAUNCH /usr/bin/true\n".write(
      to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
    let toolsFolder = folder.appending(path: "tools/bin").path(percentEncoded: false)
    var configuration = Configuration(
      caches: .isolated(at: folder.appending(path: "caches")),
      searchPath: .explicit([toolsFolder, "/usr/bin", "/bin"]))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    let plan = try await Wrappa(configuration: configuration).plan(
      BuildRequest(file: folder.appending(path: "app.wap")))
    // Its real path, `/private/var/…`.
    #expect(plan.text.contains("RUN build-site --out x\n  # uses build-site /"))
    #expect(
      plan.text.contains("/tools/bin/build-site, interpreter (/bin/sh)\n"), "\(plan.text)")
  }

  /// @see docs/cli.md § "wrappa plan" - a module's statements are indented under its USE; a
  /// body that has no runs is shown as written, and a PARAM isn't shown
  @Test func thePlanAsTextShowsAModulesStatementsUnderItsUse() async throws {
    let files = try planFiles([
      "app.wap": """
      USE ./modules/tools.wap --greeting=hi
      APP --default-id=a.b
      STAGE game FROM tools::base
        IF ${tools::const.greeting} == "bye"
          RUN echo bye
        ELSE
          RUN echo ${tools::const.greeting}
        END
        LAUNCH /usr/bin/true
      END
      """,
      "modules/tools.wap": """
      PARAM greeting
      CONST greeting = ${param.greeting}
      SIGNAL ready
        ON MANUAL TRIGGER
      END
      STAGE base
        RUN true
      END
      """,
    ])
    defer { try? FileManager.default.removeItem(at: files.folder) }
    var request = files.request
    request.target = "game"
    let plan = try await files.wrappa.plan(request)
    let text = plan.text
    #expect(!text.contains("PARAM"), "\(text)")
    #expect(text.contains("\n    CONST greeting = \"hi\"\n"), "\(text)")
    #expect(text.contains("\n    SIGNAL ready\n      ON MANUAL TRIGGER\n    END\n"), "\(text)")
    // A module's stage is shown by its name in the run order.
    #expect(text.contains("STAGE tools::base\n  RUN true\nEND\n"), "\(text)")
    #expect(
      text.contains(
        "  IF \"hi\" == \"bye\"\n    (Not taken)\n  ELSE\n    RUN echo hi\n  END\n"),
      "\(text)")
  }
}
