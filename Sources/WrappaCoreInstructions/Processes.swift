import WrappaExtensionKit

/// `START`: starts a process that runs beside the lines after it
/// (docs/wrappfile/instructions.md § "START"). Declared in full; its work comes in M3.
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
    throw notYet(step, "START")
  }
}

/// `STOP`: stops a started process (docs/wrappfile/instructions.md § "STOP"). Its work
/// comes in M3.
public struct Stop: WrappaInstruction {
  public static let keyword = "STOP"

  @Argument(name: "process", kind: .handle(.process)) var process: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    throw notYet(step, "STOP")
  }
}

/// `WAIT`: waits for a started process to end by itself
/// (docs/wrappfile/instructions.md § "WAIT"). Its work comes in M3.
public struct Wait: WrappaInstruction {
  public static let keyword = "WAIT"

  @Argument(name: "process", kind: .handle(.process)) var process: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    throw notYet(step, "WAIT")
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
