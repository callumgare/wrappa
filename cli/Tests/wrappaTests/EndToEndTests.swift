import Foundation
import Testing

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
  @Test func plansAsJSON() throws {
    let folder = fixture("plan/default-build-one-stage")
    let ran = try runWrappa(
      ["plan", "Wrappfile", "--allow-path", ".", "--format", "json"], in: folder)
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let plan = try JSONSerialization.jsonObject(with: Data(ran.output.utf8)) as? [String: Any]
    #expect(plan?["format"] as? String == "wrappa-plan/1")
    let stages = plan?["stages"] as? [[String: Any]]
    let keywords = (stages?.first?["steps"] as? [[String: Any]])?.compactMap {
      $0["keyword"] as? String
    }
    #expect(keywords == ["ADD", "RUN"])
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - a problem names its file and line, and exits 1.
  @Test func aProblemNamesItsFileAndLine() throws {
    let ran = try runWrappa(
      ["plan", "Wrappfile", "--allow-path", "."], in: fixture("plan/error-unknown-option"))
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("Wrappfile:2:"))
    #expect(ran.errorOutput.contains("error: "))
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - `lint` finding an error exits 1.
  @Test func lintPrintsErrorsAndFails() throws {
    let ran = try runWrappa(
      ["lint", "Wrappfile", "--allow-path", "."], in: fixture("lint/error-unexpected-as"))
    #expect(ran.status == 1)
    #expect(ran.errorOutput.hasPrefix("Wrappfile:2:"), "\(ran.errorOutput)")
    #expect(ran.errorOutput.contains(": error: "))
  }

  /// @see docs/cli.md § "The `wrappa` CLI" - warnings alone exit 0.
  @Test func lintPrintsWarningsAndPasses() throws {
    let ran = try runWrappa(
      ["lint", "Wrappfile", "--allow-path", "."], in: fixture("lint/warn-backslash-ending-a-word"))
    #expect(ran.status == 0, "\(ran.errorOutput)")
    #expect(ran.errorOutput.hasPrefix("Wrappfile:2:"), "\(ran.errorOutput)")
    #expect(ran.errorOutput.contains(": warning: "))
  }

  /// @see docs/cli.md § "wrappa build"
  @Test func buildsAnAppThatLaunches() throws {
    let out = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: out) }
    let app = out.appending(path: "Hello.app")
    let ran = try runWrappa(
      [
        "build", "Wrappfile", "--cache", "off", "--allow-path", ".", "--out",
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
    let status = waitForExit(launched, timeout: .seconds(60))
    if status == nil { kill(launched.processIdentifier, SIGKILL) }
    #expect(status == 0)
    let marker = try? String(contentsOf: out.appending(path: "hello.txt"), encoding: .utf8)
    #expect(marker == "--greeting=hi\n")
  }

  /// @see docs/cli.md § "wrappa build" - `--events json` prints one JSON object a line.
  @Test func printsEventsAsJSONLines() throws {
    let out = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: out) }
    let ran = try runWrappa(
      [
        "build", "Wrappfile", "--cache", "off", "--allow-path", ".", "--out",
        out.appending(path: "Hello.app").path(percentEncoded: false), "--events", "json",
      ],
      in: fixture("build/hello-launches"))
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let kinds = ran.output.split(separator: "\n").compactMap { line in
      (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["kind"]
        as? String
    }
    #expect(kinds.first == "build-started")
    #expect(kinds.last == "build-finished")
    #expect(kinds.contains("step-started"))
    #expect(kinds.contains("installed"))
  }

  /// @see docs/wrappfile/states-and-signals.md § "The builder's events" - triggers are in
  /// the one stream `wrappa build --events` prints, each with its signal and data.
  @Test func printsTriggersAmongTheEvents() throws {
    let out = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: out) }
    let ran = try runWrappa(
      [
        "build", "Wrappfile", "--cache", "off", "--target", "game", "--out",
        out.appending(path: "Game.app").path(percentEncoded: false), "--events", "json",
      ],
      in: fixture("build/sig-events-build-stages-and-steps"))
    #expect(ran.status == 0, "\(ran.errorOutput)")
    let events = ran.output.split(separator: "\n").compactMap { line in
      try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }
    let triggers = events.filter { $0["kind"] as? String == "trigger" }
    #expect(triggers.map { $0["signal"] as? String } == ["phase", "phase"])
    #expect(
      triggers.map { ($0["data"] as? [String: Any])?["name"] as? String } == [
        "installing", "done",
      ])
    #expect(triggers.allSatisfy { $0["replayed"] as? Bool == false })
  }

  /// @see docs/cli.md § "wrappa clean layers"
  @Test func cleanLayersRemovesTheLayersABuildKept() throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { removeFolder(folder) }
    let root = folder.appending(path: "root", directoryHint: .isDirectory)
    let layers = root.appending(path: "home/Library/Caches/wrappa/layers")
    let kept = {
      ((try? FileManager.default.contentsOfDirectory(atPath: layers.path(percentEncoded: false)))
        ?? []).filter { !$0.hasPrefix(".") && $0 != "slots" }
    }
    let built = try runWrappa(
      [
        "build", "Wrappfile", "--allow-path", ".", "--out",
        folder.appending(path: "Hello.app").path(percentEncoded: false),
      ],
      in: fixture("build/hello-launches"), root: root)
    #expect(built.status == 0, "\(built.errorOutput)")
    #expect(!kept().isEmpty, "the build kept no layer under its test root")
    let cleaned = try runWrappa(["clean", "layers"], in: folder, root: root)
    #expect(cleaned.status == 0, "\(cleaned.errorOutput)")
    #expect(kept().isEmpty, "layers are left: \(kept())")
  }
}
