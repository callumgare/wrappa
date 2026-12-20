import Foundation
import Testing

/// A folder's real path, `/private` kept, as wrappa writes a path it's given.
private func realPath(_ url: URL) -> String {
  let path = url.path(percentEncoded: false)
  guard let real = realpath(path, nil) else { return path }
  defer { free(real) }
  return String(cString: real)
}

/// A fixture case's folder, shared with the root package's tests.
private func fixture(_ path: String) -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // wrappaTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // cli
    .deletingLastPathComponent()
    .appending(path: "Tests/Fixtures/\(path)", directoryHint: .isDirectory)
}

/// The library's fixtures run through the `wrappa` command, which parses its arguments,
/// calls the library and prints what comes back (docs/cli.md). Every run keeps what it
/// keeps under a folder of its own (`WRAPPA_TEST_ROOT`), never the account's caches.
@Suite struct EndToEndTests {
  /// @see docs/cli.md § "wrappa plan"
  @Test func plansAsJSON() async throws {
    let folder = fixture("plan/default-build-one-stage")
    let ran = try await runWrappa(
      ["plan", "app.wap", "--allow-path", ".", "--format", "json"], in: folder)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let plan = try JSONSerialization.jsonObject(with: Data(ran.output.utf8)) as? [String: Any]
    #expect(plan?["format"] as? String == "wrappa-plan/1")
    // Each run's statement's instruction, in the run order.
    let statements = (plan?["statements"] as? [[String: Any]]) ?? []
    let instructions = Dictionary(
      statements.compactMap { statement in
        (statement["id"] as? Int).map { ($0, statement["instruction"] as? String ?? "") }
      },
      uniquingKeysWith: { first, _ in first })
    let runs = (plan?["run-order"] as? [[String: Any]]) ?? []
    let keywords = runs.compactMap { ($0["statement"] as? Int).flatMap { instructions[$0] } }
    #expect(keywords == ["APP", "ADD", "RUN", "LAUNCH"])
  }

  /// @see docs/check-ids.md § "`not-a-file`"
  @Test(arguments: ["lint", "plan", "build"])
  func aCommandTakingOneFileRefusesAFolder(command: String) async throws {
    let folder = fixture("plan/default-build-one-stage")
    var arguments = [command, ".", "--allow-path", "."]
    if command == "build" { arguments += ["--out", "Never.app"] }
    let ran = try await runWrappa(arguments, in: folder)
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("is a folder: give the path of a .wap file"))
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Never.app").path))
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - a problem names its file and line, and exits 1.
  @Test func aProblemNamesItsFileAndLine() async throws {
    let ran = try await runWrappa(
      ["plan", "app.wap", "--allow-path", "."], in: fixture("plan/error-unknown-option"))
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("app.wap:2:5: error[unknown-option]: "), "\(ran.errorOutput)")
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - `lint` finding an error exits 1.
  @Test func lintPrintsErrorsAndFails() async throws {
    let ran = try await runWrappa(
      ["lint", "app.wap", "--allow-path", "."], in: fixture("lint/error-unexpected-as"))
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("app.wap:2:"), "\(ran.errorOutput)")
    #expect(ran.errorOutput.contains(": error[unexpected-as]: "))
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - warnings alone exit 0.
  @Test func lintPrintsWarningsAndPasses() async throws {
    let ran = try await runWrappa(
      ["lint", "app.wap", "--allow-path", "."], in: fixture("lint/warn-backslash-ending-a-word"))
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.errorOutput.hasPrefix("app.wap:2:"), "\(ran.errorOutput)")
    #expect(ran.errorOutput.contains(": warning[backslash-ends-word]: "))
  }

  /// @see docs/cli.md § "wrappa build"
  @Test func buildsAnAppThatLaunches() async throws {
    let out = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: out) }
    let app = out.appending(path: "Hello.app")
    let ran = try await runWrappa(
      [
        "build", "app.wap", "--cache", "off", "--allow-path", ".", "--out",
        app.path(percentEncoded: false),
      ],
      in: fixture("build/hello-launches"))
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let launcher = app.appending(path: "Contents/MacOS/wrappa-launcher")
    let launched = Process()
    launched.executableURL = launcher
    // Headless, so no window reaches the screen of whoever runs the tests:
    // docs/implementation-notes.md § "Running the launcher headless".
    launched.arguments = ["--headless"]
    launched.environment = ["HOME": out.path(percentEncoded: false)]
    try launched.run()
    let status = await waitForExit(launched, timeout: .seconds(60))
    if status == nil { kill(launched.processIdentifier, SIGKILL) }
    #expect(status == 0)
    let marker = try? String(contentsOf: out.appending(path: "hello.txt"), encoding: .utf8)
    #expect(marker == "--greeting=hi\n")
  }

  /// @see docs/cli.md § "Reporters" - `json` prints one JSON object a line, on stderr.
  @Test func printsEventsAsJSONLines() async throws {
    let out = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: out) }
    let ran = try await runWrappa(
      [
        "build", "app.wap", "--cache", "off", "--allow-path", ".", "--out",
        out.appending(path: "Hello.app").path(percentEncoded: false), "--reporter", "json",
      ],
      in: fixture("build/hello-launches"))
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output.isEmpty)
    let kinds = ran.errorOutput.split(separator: "\n").compactMap { line in
      (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["kind"]
        as? String
    }
    #expect(kinds.first == "build-started")
    #expect(kinds.last == "build-finished")
    #expect(kinds.contains("statement-reached"))
    #expect(kinds.contains("installing-finished"))
  }

  /// @see docs/swift-api.md § "The builder's events" - triggers are in
  /// the one stream `wrappa build --reporter json` prints, each with its signal and data.
  @Test func printsTriggersAmongTheEvents() async throws {
    let out = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: out) }
    let ran = try await runWrappa(
      [
        "build", "app.wap", "--cache", "off", "--target", "game", "--out",
        out.appending(path: "Game.app").path(percentEncoded: false), "--reporter", "json",
      ],
      in: fixture("build/sig-events-build-stages-and-steps"))
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let events = ran.errorOutput.split(separator: "\n").compactMap { line in
      try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }
    let triggers = events.filter { $0["kind"] as? String == "signal-triggered" }
    #expect(triggers.map { $0["signal"] as? String } == ["phase", "phase"])
    #expect(
      triggers.map { ($0["data"] as? [String: Any])?["name"] as? String } == [
        "installing", "done",
      ])
    #expect(triggers.allSatisfy { $0["replayed"] as? Bool == false })
  }

  /// Builds the plan-warning fixture with `--reporter` given `mode` (or none), into a
  /// folder of its own.
  private func buildWarning(_ mode: String?) async throws -> (Ran, app: String) {
    let out = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    defer { removeFolder(out) }
    let app = realPath(out) + "/Sig.app"
    let ran = try await runWrappa(
      ["build", "app.wap", "--cache", "off", "--out", app]
        + (mode.map { ["--reporter", $0] } ?? []),
      in: fixture("build/sig-events-plan-warning"))
    return (ran, app)
  }

  /// @see docs/cli.md § "Reporters" - `auto` is `plain` off a terminal, on stderr, and the
  /// build's stdout holds nothing.
  /// @see docs/cli.md § "The table as a log"
  @Test func printsPlainProgressOffATerminal() async throws {
    let (ran, app) = try await buildWarning(nil)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output.isEmpty)
    let lines = ran.errorOutput.split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)
    #expect(lines.first == "──────────┬─ Building app.wap", "\(lines)")
    // compact: the plan's warning says where it's written.
    #expect(
      lines.contains(
        "          │  (Warning: app.wap:2: nothing reads input.edition [unused-declaration])"),
      "\(lines)")
    #expect(lines.contains { $0.hasSuffix("s │  RUN /usr/bin/true") }, "\(lines)")
    #expect(lines.contains { $0.hasSuffix("s │  Moved to \(app)") }, "\(lines)")
    #expect(lines.dropLast().last?.hasPrefix("──────────┴─ Built in ") == true, "\(lines)")
    #expect(lines.last == "")
    // Never coloured, never redrawn.
    #expect(!ran.errorOutput.contains("\u{1B}"))
  }

  /// A real build of a small `.wap` file twice through the CLI: the second restores every
  /// step from the first's layers, one row for them, muted (here uncoloured).
  /// @see docs/cli.md § "Detail levels" - a stage's steps restored from a layer are one row
  /// @see docs/cli.md § "The header and the footer"
  @Test func aSecondBuildIsAllRestored() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    let root = folder.appending(path: "root", directoryHint: .isDirectory)
    let app = folder.resolvingSymlinksInPath().appending(path: "Hello.app")
      .path(percentEncoded: false)
    func build() async throws -> [String] {
      let ran = try await runWrappa(
        ["build", "app.wap", "--allow-path", ".", "--out", app, "--reporter", "plain"],
        in: fixture("build/hello-launches"), root: root)
      #expect(ran.status == 0, "\(ran.errorOutput)")
      return ran.errorOutput.split(separator: "\n").map(String.init)
    }
    let first = try await build()
    #expect(first.contains { $0.hasSuffix("s │  ADD hello.sh MacOS/hello") }, "\(first)")
    #expect(first.contains { $0.hasSuffix("s │  RUN chmod 755 MacOS/hello") }, "\(first)")
    #expect(
      first.last == "──────────┴─ Built in \(time(first.last)) (2 steps ran, 0 restored from cache)"
    )
    let second = try await build()
    #expect(second.contains("   cached │  2 steps"), "\(second)")
    #expect(!second.contains { $0.contains("RUN chmod") }, "\(second)")
    #expect(second.contains { $0.hasSuffix("s │  Moved to \(app)") }, "\(second)")
    #expect(
      second.last
        == "──────────┴─ Built in \(time(second.last)) (0 steps ran, 2 restored from cache)")
  }

  /// A failure the builder places on a block, not a step: a `LAYER-HINT` whose step makes a
  /// link out of the app, found at the check after it.
  /// @see docs/cli.md § "Failures in the table" - a failure no row holds is a row of its own after the statements
  @Test func aBlocksOwnFailureIsDrawnAfterItsStatements() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { removeFolder(folder) }
    let ran = try await runWrappa(
      [
        "build", "app.wap", "--allow-path", ".", "--out",
        folder.appending(path: "Layer.app").path(percentEncoded: false), "--reporter", "plain",
      ],
      in: fixture("build/layer-link-out-checked-inside-hint"),
      root: folder.appending(path: "root", directoryHint: .isDirectory))
    #expect(ran.status == 1, "\(ran.errorOutput)")
    let lines = ran.errorOutput.split(separator: "\n").map(String.init)
    #expect(
      lines.contains {
        $0.hasPrefix("   failed │  The link MacOS/sh leads out of the app, to /bin/sh")
      }, "\(lines)")
    #expect(lines.last?.hasPrefix("──────────┴─ Failed after ") == true, "\(lines)")
  }

  /// The time a footer gives, `0.4s`.
  private func time(_ footer: String?) -> String {
    let words = (footer ?? "").split(separator: " ")
    return words.count > 3 ? String(words[3]) : ""
  }

  /// @see docs/cli.md § "Reporters" - `none` prints nothing, and the build's stdout holds
  /// nothing.
  @Test func nonePrintsNothing() async throws {
    let (ran, _) = try await buildWarning("none")
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.output.isEmpty)
    #expect(ran.errorOutput.isEmpty)
  }

  /// @see docs/cli.md § "Reporters" - with `none`, a failure is printed alone.
  @Test func aFailureIsPrintedWithNoProgress() async throws {
    let ran = try await runWrappa(
      [
        "build", "app.wap", "--allow-path", ".", "--out", "/nonexistent/X.app", "--reporter",
        "none",
      ],
      in: fixture("plan/error-unknown-option"))
    #expect(ran.status == 1)
    #expect(ran.errorOutput.contains("error[unknown-option]: "), "\(ran.errorOutput)")
  }

  /// @see docs/cli.md § "wrappa clean layers"
  @Test func cleanLayersRemovesTheLayersABuildKept() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { removeFolder(folder) }
    let root = folder.appending(path: "root", directoryHint: .isDirectory)
    let layers = root.appending(path: "home/Library/Caches/wrappa/layers")
    let kept = {
      ((try? FileManager.default.contentsOfDirectory(atPath: layers.path(percentEncoded: false)))
        ?? []).filter { !$0.hasPrefix(".") && $0 != "slots" }
    }
    let built = try await runWrappa(
      [
        "build", "app.wap", "--allow-path", ".", "--out",
        folder.appending(path: "Hello.app").path(percentEncoded: false),
      ],
      in: fixture("build/hello-launches"), root: root)
    #expect(built.status == 0, "\(built.errorOutput)")
    #expect(!kept().isEmpty, "the build kept no layer under its test root")
    let cleaned = try await runWrappa(["clean", "layers"], in: folder, root: root)
    #expect(cleaned.status == 0, "\(cleaned.errorOutput)")
    #expect(kept().isEmpty, "layers are left: \(kept())")
  }
}
