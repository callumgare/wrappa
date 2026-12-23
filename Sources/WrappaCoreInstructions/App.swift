import WrappaExtensionKit

/// `APP`: says what the app is (docs/wrapp/instructions/app.md § "APP"). A record, not a
/// step: the plan keeps what it says, and the build writes it into the app.
public struct App: WrappaInstruction {
  public static let keyword = "APP"
  public static let usableIn: Set<Use> = [.build]

  @Option(name: "default-id") var defaultID: String?
  @Option(name: "name") var name: String?
  @Option(name: "icon", kind: .text(.anyPath)) var icon: String?
  @Option(name: "icon-checksum", kind: .text(.checksum)) var iconChecksum: String?
  @Option(name: "entitlement", repeating: .text) var entitlements: [String]
  @Option(name: "executable", kind: .text(.appRelativePath)) var executable: String?
  @Option(name: "store", repeating: .handle(.store)) var stores: [String]

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("APP is wrappa's own")
    }
    // docs/wrapp/instructions/app.md § "APP" - a path in the app's MacOS/, as macOS looks
    // for a bundle's executable only there: checked once `.` and `..` are taken out, so
    // `MacOS/../Resources/x` isn't.
    var program: String?
    if let executable {
      guard let normalized = try? AppPath.normalize(executable), normalized.hasPrefix("MacOS/"),
        !normalized.hasSuffix("/")
      else {
        throw core.problem(
          "wrong-kind",
          "APP --executable=\(executable): the app's executable is a file in its MacOS/")
      }
      program = normalized
    }
    // `wrappa` isn't an id, in any case: it would share the folders wrappa keeps stores
    // shared by key in (docs/wrapp/instructions/app.md § "APP").
    if let defaultID, defaultID.lowercased() == "wrappa" {
      throw core.problem(
        "reserved-app-id",
        "APP --default-id=\(defaultID): `wrappa` can't be an app's id, as it would share the "
          + "folders wrappa keeps stores shared by key in")
    }
    // An icon outside the app is read only if it's allowed, as an ADD's source is
    // (docs/wrapp/instructions/app.md § "APP").
    if let icon, icon.hasPrefix("/") {
      _ = try await step.fsAccess(icon, checksum: iconChecksum)
    }
    try await core.recordApp(
      AppRecord(
        defaultID: defaultID, name: name, icon: icon, iconChecksum: iconChecksum,
        entitlements: entitlements, executable: program, stores: stores))
  }
}

/// wrappa's own instructions that do work, by keyword.
public enum CoreInstructions {
  public static let all: [any WrappaInstruction.Type] = [
    Add.self, Run.self, App.self, Edit.self, Start.self, Stop.self, Wait.self, Mount.self,
    Unmount.self, Trigger.self,
  ]

  /// The core instruction with a keyword, in upper case.
  public static func named(_ keyword: String) -> (any WrappaInstruction.Type)? {
    all.first { $0.keyword == keyword.uppercased() }
  }
}
