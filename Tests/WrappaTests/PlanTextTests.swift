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

  /// @see docs/cli/plan.md § "wrappa plan" - a module's statements are indented under its USE; a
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

  /// @see docs/cli/plan.md § "wrappa plan" - without a target, the top level's FROM is shown after
  /// the stage it names; with one, the top level runs without a tree, so it isn't
  /// @see docs/formats/plan.md § "Its schema" - the top level's FROM
  @Test func theTopLevelsFromIsShownAfterItsStageWithoutATarget() async throws {
    let files = try planFiles([
      "app.wap": """
      APP --default-id=a.b
      STAGE base
        RUN echo base
      END
      FROM base
      RUN echo top
      LAUNCH /usr/bin/true
      """
    ])
    defer { try? FileManager.default.removeItem(at: files.folder) }
    let text = try await files.wrappa.plan(files.request).text
    #expect(text.contains("STAGE base\n  RUN echo base\nEND\nFROM base\nRUN echo top\n"), "\(text)")
    var request = files.request
    request.target = "base"
    let targeted = try await files.wrappa.plan(request).text
    #expect(!targeted.contains("FROM"), "\(targeted)")
    #expect(targeted.contains("STAGE base\n  RUN echo base\nEND\n"), "\(targeted)")
  }

  /// @see docs/cli/plan.md § "wrappa plan" - a folder a FROM names is shown in full
  /// @see docs/formats/plan.md § "Its schema" - the top level's FROM, a folder it names
  /// shown in full in text
  @Test func aFolderAFromNamesIsShownInFull() async throws {
    let files = try planFiles([
      "app.wap": """
      APP --default-id=a.b
      FROM ./previous
      RUN echo top
      LAUNCH /usr/bin/true
      """,
      "previous/Resources/log.txt": "old\n",
      "stages.wap": """
      APP --default-id=a.b
      STAGE game FROM ./previous
        RUN echo game
        LAUNCH /usr/bin/true
      END
      """,
    ])
    defer { try? FileManager.default.removeItem(at: files.folder) }
    // The folder in full: its real path, `/private/var/…`.
    let full = "/\(files.folder.lastPathComponent)/previous"
    let plan = try await files.wrappa.plan(files.request)
    #expect(plan.text.contains("\nFROM /private/"), "\(plan.text)")
    #expect(plan.text.contains("\(full)\nRUN echo top\n"), "\(plan.text)")
    var request = BuildRequest(file: files.folder.appending(path: "stages.wap"))
    request.access.paths = [files.folder]
    request.target = "game"
    let staged = try await files.wrappa.plan(request).text
    #expect(staged.contains("STAGE game FROM /private/"), "\(staged)")
    #expect(staged.contains("\(full)\n  RUN echo game\n"), "\(staged)")
  }

  /// @see docs/cli/plan.md § "wrappa plan" - a command runner's PARAM is shown under the step it
  /// runs, with the value the RUN gave it as `# is`
  @Test func aCommandRunnersParamIsShownWithItsValue() async throws {
    let files = try planFiles([
      "app.wap": """
      REGISTER COMMAND-RUNNER --match=^wine\\s
        PARAM display-mode --option --default=native
        RUN echo ${param.display-mode}
      END
      APP --default-id=a.b
      RUN --display-mode=640x480 wine setup.exe
      LAUNCH /usr/bin/true
      """
    ])
    defer { try? FileManager.default.removeItem(at: files.folder) }
    let text = try await files.wrappa.plan(files.request).text
    #expect(
      text.contains("› PARAM display-mode --option --default=native\n      # is \"640x480\"\n"),
      "\(text)")
  }

  /// @see docs/cli/plan.md § "wrappa plan" - what's said of a command written as a block comes
  /// after its END
  @Test func whatHandlesABlocksCommandIsShownAfterIt() async throws {
    let files = try planFiles([
      "app.wap": """
      REGISTER COMMAND-RUNNER --match=^wine\\s
        RUN echo handled
      END
      APP --default-id=a.b
      LAUNCH
        RUN
          wine setup.exe
        END
      END
      """
    ])
    defer { try? FileManager.default.removeItem(at: files.folder) }
    let text = try await files.wrappa.plan(files.request).text
    #expect(text.contains("    wine setup.exe\n  END\n    # run by "), "\(text)")
  }

  /// @see docs/swift-api.md § "Checking and planning" - a decoded plan is for reading: its
  /// text shows what's under each step as the plan's own does
  @Test func aDecodedPlansTextShowsWhatsUnderEachStep() async throws {
    let files = try planFiles([
      "app.wap": """
      REGISTER COMMAND-RUNNER --match=^wine\\s
        PARAM display-mode --option --default=native
        RUN echo ${param.display-mode}
      END
      APP --default-id=a.b
      RUN --display-mode=640x480 wine setup.exe
      RUN /bin/sh -c true
      LAUNCH /usr/bin/true
      """
    ])
    defer { try? FileManager.default.removeItem(at: files.folder) }
    let plan = try await files.wrappa.plan(files.request)
    let decoded = try JSONDecoder().decode(Plan.self, from: plan.jsonData())
    #expect(plan.text.contains("# run by"), "\(plan.text)")
    #expect(decoded.text == plan.text)
  }
}
