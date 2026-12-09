import WrappaExtensionKit

/// `EDIT`: changes settings in `.ini` files or a property list
/// (docs/wrappfile/instructions.md § "EDIT").
///
/// Declared in full so its uses are checked; its work comes in M3, as do the editors
/// modules register, whose options it will take.
public struct Edit: WrappaInstruction {
  public static let keyword = "EDIT"

  @Option(name: "ini", repeating: .text) var ini: [String]
  @Option(name: "keys-must-exist") var keysMustExist = false
  @Option(name: "plist", repeating: .text) var plist: [String]
  @Option(name: "create") var create = false
  @Argument(name: "target", kind: .text(.anyPath)) var target: String?

  public init() {}

  public func body(_ step: any StepContext) async throws {
    throw notYet(step, "EDIT")
  }
}

/// The refusal of an instruction declared before its milestone does its work.
func notYet(_ step: any StepContext, _ keyword: String) -> any Error {
  guard let core = step as? any CoreStepContext else {
    return step.refuse("\(keyword) is wrappa's own")
  }
  return core.notYetSupported("\(keyword) (M3)")
}
