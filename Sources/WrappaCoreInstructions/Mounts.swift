import WrappaExtensionKit

/// `MOUNT`: places a mount in the tree until its `UNMOUNT`, or its stage's end
/// (docs/wrapp/instructions/mount.md § "MOUNT"), its type its argument and its settings
/// its options.
public struct Mount: TakesSettings {
  public static let keyword = "MOUNT"
  public static let returns: Schema? = .handle(.mount)

  @Argument(name: "type") var type: String
  package let settings = SettingsBox()

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("MOUNT is wrappa's own")
    }
    let spec = try Self.spec(settings.use.mount, core)
    try await core.checkMount(spec)
    try await step.work("mount") {
      try await core.keepMount(spec)
    }
  }

  /// A mount as written, or the problem with it (docs/wrapp/instructions/run.md § "RUN").
  static func spec(_ value: JSONValue, _ core: any CoreStepContext) throws -> MountSpec {
    do {
      return try MountSpec.parse(value)
    } catch {
      throw core.problem(error.check, error.message)
    }
  }
}

/// `UNMOUNT`: removes a `MOUNT`'s mount, waiting for nothing
/// (docs/wrapp/instructions/unmount.md § "UNMOUNT").
public struct Unmount: WrappaInstruction {
  public static let keyword = "UNMOUNT"

  @Argument(name: "mount", kind: .handle(.mount)) var mount: String

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("UNMOUNT is wrappa's own")
    }
    try await step.work("unmount") {
      try await core.unmount(mount)
    }
  }
}
