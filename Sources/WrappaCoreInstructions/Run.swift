import Foundation
import WrappaExtensionKit

/// `RUN`: runs a shell command, sandboxed (docs/wrappfile/instructions.md § "RUN").
///
/// In M1: `--network` and the command; mounts, programs a step uses, signals and
/// timeouts come in M3.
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
      ("--uses", !uses.isEmpty), ("--mount", !mounts.isEmpty),
      ("--monitor-process", !monitorProcess.isEmpty), ("--fail-when", !failWhen.isEmpty),
      ("--done-when", !doneWhen.isEmpty), ("--timeout", timeout != nil),
    ] where given {
      throw core.notYetSupported("RUN \(option)")
    }
    if network == "default" {
      try await step.networkAccess()
    }
    let shellCommand = try command.shellText()
    try await step.work("run") {
      let temporary = try core.temporaryFolder()
      // The step's environment: macOS's folders, its own HOME and TMPDIR, and nothing of
      // the builder's (docs/wrappfile/instructions.md § "RUN").
      let environment = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": temporary.path(percentEncoded: false),
        "TMPDIR": temporary.path(percentEncoded: false),
        "LANG": "en_US.UTF-8",
      ]
      let status = try await step.runProgram(
        "/bin/sh", arguments: ["-c", shellCommand], environment: environment)
      if status != 0 {
        throw StepExit(status: status)
      }
    }
  }
}

/// A step's program that exited non-zero, which fails the step.
public struct StepExit: Error, Sendable, CustomStringConvertible {
  public var status: Int32

  public var description: String { "exited with status \(status)" }
}
