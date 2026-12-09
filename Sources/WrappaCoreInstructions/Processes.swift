import WrappaExtensionKit

/// `START`: starts a process that runs beside the lines after it
/// (docs/wrappfile/instructions.md § "START"). Its signals come with M3e.
public struct Start: WrappaInstruction {
  public static let keyword = "START"
  public static let returns: Schema? = .handle(.process)

  @Option(name: "ready-when", kind: .handle(.signal)) var readyWhen: String?
  @Option(name: "fail-when", repeating: .handle(.signal)) var failWhen: [String]
  @Option(name: "monitor-process", repeating: .handle(.signal)) var monitorProcess: [String]
  @Option(name: "network", kind: Schema.text.oneOf(["none", "default"])) var network = "none"
  @Option(name: "uses", repeating: .text) var uses: [String]
  @RawCommandArgument var command: RawCommand

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("START is wrappa's own")
    }
    for (option, given) in [
      ("--ready-when", readyWhen != nil), ("--fail-when", !failWhen.isEmpty),
      ("--monitor-process", !monitorProcess.isEmpty),
    ] where given {
      throw core.notYetSupported("START \(option)")
    }
    if network == "default" {
      try await step.networkAccess()
    }
    // The process is run as a RUN's command is: with a shell, its sandbox and environment.
    let shellCommand = try command.shellText()
    let path = try await core.usePrograms(
      (ShellWords.firstProgram(shellCommand).map { [$0] } ?? []) + uses)
    try await step.work("start") {
      let environment = try Run.environment(core, path: path)
      try await core.startProcess(
        "/bin/sh", arguments: ["-c", shellCommand], environment: environment)
    }
  }
}

/// `STOP`: stops a started process (docs/wrappfile/instructions.md § "STOP").
public struct Stop: WrappaInstruction {
  public static let keyword = "STOP"

  @Argument(name: "process", kind: .handle(.process)) var process: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("STOP is wrappa's own")
    }
    try await step.work("stop") {
      try await core.stopProcess(process)
    }
  }
}

/// `WAIT`: waits for a started process to end by itself, and fails as it does
/// (docs/wrappfile/instructions.md § "WAIT").
public struct Wait: WrappaInstruction {
  public static let keyword = "WAIT"

  @Argument(name: "process", kind: .handle(.process)) var process: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("WAIT is wrappa's own")
    }
    try await step.work("wait") {
      let status = try await core.waitForProcess(process)
      if status != 0 {
        throw StepExit(status: status)
      }
    }
  }
}

/// `TRIGGER`: triggers a signal by hand, with its data
/// (docs/wrappfile/instructions.md § "TRIGGER"). Its options are the signal's fields,
/// so they're checked against the signal it names, which comes in M3 with its work.
public struct Trigger: WrappaInstruction {
  public static let keyword = "TRIGGER"

  @Argument(name: "signal", kind: .handle(.signal)) var signal: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    throw notYet(step, "TRIGGER")
  }
}
