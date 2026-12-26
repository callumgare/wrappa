import Foundation
import WrappaExtensionKit

/// `RUN`: runs a shell command, sandboxed (docs/wrapp/instructions/run.md § "RUN"). A
/// command runner's options are its signature's, planned by the planner.
public struct Run: WrappaInstruction {
  public static let keyword = "RUN"

  @Option(name: "network", kind: Schema.text.oneOf(["none", "default"])) var network = "none"
  @Option(name: "uses", repeating: .text) var uses: [String]
  @Option(name: "mount", repeating: .any) var mounts: [JSONValue]
  @Option(name: "monitor-process", repeating: .handle(.signal)) var monitorProcess: [String]
  @Option(name: "fail-when", repeating: .handle(.signal)) var failWhen: [String]
  @Option(name: "done-when", repeating: .handle(.signal)) var doneWhen: [String]
  @Option(name: "timeout", kind: .text(.duration)) var timeout: String?
  @RawCommandArgument var command: RawCommand

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("RUN is wrappa's own")
    }
    let limit = try timeout.map { timeout in
      guard let seconds = DurationText.seconds(timeout), seconds > 0 else {
        throw core.problem(
          "wrong-kind", "RUN --timeout=\(timeout): a duration is written as 30s, 90m or 1h30m")
      }
      return seconds
    }
    if network == "default" {
      try await core.networkAccess()
    }
    // docs/wrapp/instructions/run.md § "RUN" - `--mount`: placed before the shell starts
    // and removed after, whatever happens.
    let specs = try mounts.map { try Mount.spec($0, core) }
    for spec in specs { try await core.checkMount(spec) }
    let shellCommand = try command.shellText()
    let path = try await core.usePrograms(
      (ShellWords.firstProgram(shellCommand).map { [$0] } ?? []) + uses)
    try await step.work("run") {
      let environment = try Self.environment(core, path: path)
      let placed = try await core.placeMounts(specs)
      let status: Int32
      do {
        status = try await core.runProgram(
          "/bin/sh", arguments: command.shellArguments(shellCommand), environment: environment,
          timeout: limit)
      } catch {
        await core.removeMounts(placed)
        throw error
      }
      await core.removeMounts(placed)
      if status != 0 {
        throw StepExit(status: status)
      }
    }
  }

  /// A step's environment: its `PATH`, its own `HOME` and `TMPDIR`, and nothing of the
  /// builder's (docs/wrapp/instructions/run.md § "RUN").
  static func environment(_ core: any CoreStepContext, path: [String]) throws -> [String: String] {
    let temporary = try core.temporaryFolder().path(percentEncoded: false)
    return [
      "PATH": path.joined(separator: ":"), "HOME": temporary, "TMPDIR": temporary,
      "LANG": "en_US.UTF-8",
    ]
  }
}

/// A step's program that exited non-zero, which fails the step.
public struct StepExit: Error, Sendable, CustomStringConvertible {
  public var status: Int32

  public var description: String { "exited with status \(status)" }
}
