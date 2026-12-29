import Foundation
import WrappaExtensionKit

/// `RUN`: runs a shell command, sandboxed (docs/wrapp/instructions/run.md § "RUN"), or,
/// with `--detach`, starts it as a process that runs beside the steps after it
/// (docs/wrapp/instructions/run.md § "`RUN --detach`"). A command runner's options
/// are its signature's, planned by the planner.
public struct Run: WrappaInstruction {
  public static let keyword = "RUN"
  /// A `RUN --detach` makes one, named by its `AS`.
  public static let returns: Schema? = .handle(.process)
  /// The option that has its command run beside what follows, and its line end at its `AS`.
  package static let detachOption = "detach"

  @Option(name: Run.detachOption) var detach = false

  @Option(name: "network", kind: Schema.text.oneOf(["none", "default"])) var network = "none"
  @Option(name: "uses", repeating: .text) var uses: [String]
  /// The `MOUNT`s of its `WITH`, or those a handler's answer gives.
  @Option(name: "mount", answered: .any) var mounts: [JSONValue]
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
    // docs/wrapp/instructions/mount.md § "MOUNT" - its mounts are placed before the shell
    // starts and removed after, whatever happens.
    let specs = try mounts.map { try Mount.spec($0, core) }
    for spec in specs { try await core.checkMount(spec) }
    let shellCommand = try command.shellText()
    let path = try await core.usePrograms(
      (ShellWords.firstProgram(shellCommand).map { [$0] } ?? []) + uses)
    if detach {
      try await step.work("start") {
        try await core.startProcess(
          "/bin/sh", arguments: command.shellArguments(shellCommand),
          environment: try Self.environment(core, path: path), timeout: limit,
          mounts: try await core.placeMounts(specs))
      }
      return
    }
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
