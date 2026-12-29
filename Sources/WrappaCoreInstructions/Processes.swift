import WrappaExtensionKit

/// `STOP`: stops a started process (docs/wrapp/instructions/stop.md § "STOP").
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
/// (docs/wrapp/instructions/wait.md § "WAIT").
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
/// (docs/wrapp/instructions/trigger.md § "TRIGGER"). Its options are the signal's fields,
/// so they're checked against the signal it names, when it's planned.
public struct Trigger: WrappaInstruction {
  public static let keyword = "TRIGGER"

  @Argument(name: "signal", kind: .handle(.signal)) var signal: String

  public init() {}

  /// Nothing to run: the builder reports its trigger where the run order reaches it.
  public func body(_ step: any StepContext) async throws {}
}
