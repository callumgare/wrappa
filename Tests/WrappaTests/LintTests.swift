import Foundation
import Testing

@testable import Wrappa

/// Lints a Wrappfile of the given text, its problems as `check@line`.
private func lint(_ text: String) async throws -> [String] {
  let folder = try temporaryFolder("lint")
  defer { try? FileManager.default.removeItem(at: folder) }
  let file = folder.appending(path: "Wrappfile")
  try withAStep(text).write(to: file, atomically: true, encoding: .utf8)
  var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
  configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
  var request = BuildRequest(wrappfile: file)
  request.access.paths = [folder]
  let report = try await Wrappa(configuration: configuration).lint(request)
  return report.problems.map { "\($0.check)@\($0.location?.line ?? 0)" }
}

/// What lint's planning finds, through the bound tree.
@Suite struct LintPlanningTests {
  /// @see docs/cli.md § "Check ids" - not-yet-supported, never silently
  @Test func whatIsntPlannedYetIsSaidSo() async throws {
    #expect(
      try await lint("TRIGGER phase --name=z\nLAUNCH /usr/bin/true") == ["not-yet-supported@1"])
    #expect(
      try await lint("MOUNT = {type: \"store\"} AS d\nLAUNCH /usr/bin/true") == [
        "not-yet-supported@1"
      ])
    #expect(try await lint("RUN --prefix=x true\nLAUNCH /usr/bin/true") == ["not-yet-supported@1"])
  }

  /// Lint runs on a task's small stack: nothing deep may recurse past the limit.
  @Test func deepBlocksAreRefusedNotACrash() async throws {
    let text =
      Array(repeating: "IF a", count: 200).joined(separator: "\n") + "\n"
      + Array(repeating: "END", count: 200).joined(separator: "\n") + "\nLAUNCH /usr/bin/true"
    // Each `a` names nothing, which the scope check says too, as it reads every line.
    let problems = try await lint(text)
    #expect(problems.filter { $0.hasPrefix("too-deep") } == ["too-deep@65"])
  }
}

/// What's alive beside a step, as lint warns of it.
@Suite struct LintAliveTests {
  /// @see docs/cli.md § "What it checks" - a `RUN --mount` while a process is alive
  @Test func aRunMountWhileAProcessIsAliveIsWarnedOf() async throws {
    let folder = try temporaryFolder("lint")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Wrappfile")
    try """
    APP --default-id=com.example.lint
    START /bin/sleep 5 AS server
    RUN --mount=type=bind,source=x,target=y /usr/bin/true
    STOP server
    RUN --mount=type=bind,source=x,target=y /usr/bin/true
    LAUNCH /usr/bin/true
    """.write(to: file, atomically: true, encoding: .utf8)
    var configuration = Configuration(caches: .isolated(at: folder.appending(path: "caches")))
    configuration.mac = Mac(arch: "arm64", macos: "15.4", home: "/Users/someone")
    let report = try await Wrappa(configuration: configuration).lint(BuildRequest(wrappfile: file))
    #expect(
      report.warnings.filter { $0.check == "run-mount-while-alive" }.map { $0.location?.line }
        == [3])
  }
}
