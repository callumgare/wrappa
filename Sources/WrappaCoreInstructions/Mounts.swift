import WrappaExtensionKit

/// `MOUNT`: places a mount in the tree until its `UNMOUNT`
/// (docs/wrappfile/instructions.md § "MOUNT"), written as a word or, after `=`, as an
/// object. Declared in full; its work comes in M3.
public struct Mount: WrappaInstruction {
  public static let keyword = "MOUNT"
  public static let returns: Schema? = .handle(.mount)

  @Argument(name: "mount", kind: .text) var mount: String?

  public init() {}

  public func body(_ step: any StepContext) async throws {
    throw notYet(step, "MOUNT")
  }
}

/// `UNMOUNT`: removes a `MOUNT`'s mount (docs/wrappfile/instructions.md § "UNMOUNT").
/// Its work comes in M3.
public struct Unmount: WrappaInstruction {
  public static let keyword = "UNMOUNT"

  @Argument(name: "mount", kind: .handle(.mount)) var mount: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    throw notYet(step, "UNMOUNT")
  }
}
