import Foundation
import Testing

@testable import WrappaCLI

/// A folder with an `app.wap` of the text given, removed by the caller.
private func appFolder(_ text: String) throws -> URL {
  let folder = FileManager.default.temporaryDirectory
    .appending(path: "wrappa-check-ids-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  try text.write(to: folder.appending(path: "app.wap"), atomically: true, encoding: .utf8)
  return folder
}

/// @see docs/cli.md § "Check ids" - the CLI prints each problem with its id in brackets after
/// its level, as ShellCheck does
@Suite struct CheckIDOutputTests {
  @Test func aProblemsLineHasItsPlaceLevelAndID() {
    #expect(
      problemLine(
        level: "error", check: "path-not-allowed", message: "outside the app", file: "app.wap",
        line: 4, column: 1) == "app.wap:4:1: error[path-not-allowed]: outside the app")
    #expect(
      problemLine(
        level: "error", check: "no-app-id", message: "the app has no id", file: nil, line: nil,
        column: nil) == "error[no-app-id]: the app has no id")
    #expect(
      problemLine(
        level: "warning", check: nil, message: "careful", file: "app.wap", line: 4, column: nil)
        == "app.wap:4: warning: careful")
  }

  @Test func lintPrintsAnErrorsID() async throws {
    let folder = try appFolder("CMD x\n")
    defer { removeFolder(folder) }
    let ran = try await runWrappa(["lint", "app.wap"], in: folder)
    #expect(ran.status == 1)
    #expect(
      ran.errorOutput == "app.wap:1:1: error[unknown-instruction]: CMD isn't an instruction "
        + "this wrappa knows: if it's a newer wrappa's, this one can't support it and needs "
        + "updating\n")
  }

  @Test func lintPrintsAWarningsID() async throws {
    let folder = try appFolder("STAGE GAME\n  LAUNCH /usr/bin/true\nEND\n")
    defer { removeFolder(folder) }
    let ran = try await runWrappa(["lint", "app.wap", "--target", "GAME"], in: folder)
    #expect(ran.status == 0)
    #expect(ran.errorOutput.contains("app.wap:1:7: warning[uppercase-name]: "))
  }

  @Test func planPrintsAProblemsID() async throws {
    let folder = try appFolder("CMD x\n")
    defer { removeFolder(folder) }
    let ran = try await runWrappa(["plan", "app.wap"], in: folder)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("app.wap:1:1: error[unknown-instruction]: "))
  }

  /// docs/cli/plan.md § "wrappa plan" - its warnings are printed on stderr, the plan on stdout.
  @Test func planPrintsItsWarnings() async throws {
    let folder = try appFolder("STAGE GAME\n  LAUNCH /usr/bin/true\nEND\n")
    defer { removeFolder(folder) }
    let ran = try await runWrappa(["plan", "app.wap", "--target", "GAME"], in: folder)
    #expect(ran.status == 0)
    #expect(ran.errorOutput.contains("app.wap:1:7: warning[uppercase-name]: "))
    #expect(!ran.output.contains("uppercase-name"))
  }

  /// @see docs/check-ids.md § "`no-app-id`"
  /// @see docs/wrapp/instructions/app.md § "APP" - with neither, the build fails
  @Test func noAppIDIsReportedByBuildAloneWithItsID() async throws {
    let folder = try appFolder("RUN mkdir -p Resources\nLAUNCH MacOS/stay-awake\n")
    defer { removeFolder(folder) }
    // lint and plan don't report it: a plan shows its id as null, and the build fails on it.
    #expect(try await runWrappa(["lint", "app.wap"], in: folder).status == 0)
    let plan = try await runWrappa(["plan", "app.wap", "--format", "json"], in: folder)
    #expect(plan.status == 0)
    let json = try JSONSerialization.jsonObject(with: Data(plan.output.utf8)) as? [String: Any]
    let app = json?["app"] as? [String: Any]
    #expect(app?["id"] is NSNull)
    let built = try await runWrappa(
      ["build", "app.wap", "--out", "Stay Awake.app", "--reporter", "plain"], in: folder)
    #expect(built.status == 1)
    // docs/cli/build.md § "Failures in the table" - a failure no row holds, a row of its own after
    // the statements, its check's id after it; nothing after the footer.
    let lines = built.errorOutput.split(separator: "\n").map(String.init)
    #expect(
      lines.contains(
        "   failed │  The app has no id: give it one with APP --default-id, or the build's app "
          + "id [no-app-id]"), "\(lines)")
    #expect(lines.last?.hasPrefix("──────────┴─ Failed after ") == true, "\(lines)")
    // Before the first step.
    #expect(!built.errorOutput.contains("RUN mkdir"))
  }

  /// @see docs/check-ids.md § "`reserved-app-id`"
  /// @see docs/wrapp/instructions/app.md § "APP" - `wrappa` isn't an app's id, in any case,
  /// the caller's included: a build fails before its first step.
  @Test func theCallersIDWrappaIsRefusedBeforeTheFirstStep() async throws {
    let folder = try appFolder(
      "APP --default-id=com.example.stay-awake\nRUN /usr/bin/true\nLAUNCH MacOS/x\n")
    defer { removeFolder(folder) }
    let built = try await runWrappa(
      ["build", "app.wap", "--app-id", "Wrappa", "--out", "Stay Awake.app", "--reporter", "plain"],
      in: folder)
    #expect(built.status == 1)
    #expect(
      built.errorOutput.hasSuffix(
        "error[reserved-app-id]: the build's app id `Wrappa` is refused: `wrappa` can't be an "
          + "app's id, as it would share the folders wrappa keeps stores shared by key in\n"),
      "\(built.errorOutput)")
    #expect(!built.errorOutput.contains("RUN /usr/bin/true"))
  }

  /// A failure that isn't a problem in a `.wap` file has no id.
  /// @see docs/formats/events.md § "An error" - the summary names the step by its keyword and where it's written
  @Test func aFailedStepHasNoID() async throws {
    let folder = try appFolder(
      "APP --default-id=com.example.fails\nRUN /usr/bin/false\nLAUNCH MacOS/x\n")
    defer { removeFolder(folder) }
    let ran = try await runWrappa(
      ["build", "app.wap", "--out", "Fails.app", "--reporter", "none"], in: folder)
    #expect(ran.status == 1)
    #expect(ran.errorOutput == "error: RUN (app.wap:2) failed: exited with status 1\n")
  }
}
