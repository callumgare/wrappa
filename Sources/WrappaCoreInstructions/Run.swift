import Foundation
import WrappaExtensionKit

/// `RUN`: runs a shell command, sandboxed (docs/wrappfile/instructions.md § "RUN").
///
/// Mounts, signals and a command runner's options come later in M3 and in M5.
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
    for (option, given) in [
      ("--mount", !mounts.isEmpty), ("--monitor-process", !monitorProcess.isEmpty),
      ("--fail-when", !failWhen.isEmpty), ("--done-when", !doneWhen.isEmpty),
    ] where given {
      throw core.notYetSupported("RUN \(option)")
    }
    let limit = try timeout.map { timeout in
      guard let seconds = DurationText.seconds(timeout), seconds > 0 else {
        throw core.problem(
          "wrong-kind", "RUN --timeout=\(timeout): a duration is written as 30s, 90m or 1h30m")
      }
      return seconds
    }
    if network == "default" {
      try await step.networkAccess()
    }
    let shellCommand = try command.shellText()
    let path = try await core.usePrograms(
      (ShellWords.firstProgram(shellCommand).map { [$0] } ?? []) + uses)
    try await step.work("run") {
      let environment = try Self.environment(core, path: path)
      let status = try await core.runProgram(
        "/bin/sh", arguments: ["-c", shellCommand], environment: environment, timeout: limit)
      if status != 0 {
        throw StepExit(status: status)
      }
    }
  }

  /// A step's environment: its `PATH`, its own `HOME` and `TMPDIR`, and nothing of the
  /// builder's (docs/wrappfile/instructions.md § "RUN").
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
