// The rosetta module's handlers, which its Wrappfile (Modules/rosetta/rosetta.wrappfile)
// registers at ./Handlers/: ROSETTA::REQUIRE, an adapter over RosettaKit
// (docs/modules/rosetta.md). Served in-process by wrappa and its launcher; built as the
// test-only program wrappa-rosetta-handler too, so tests ask it both ways
// (docs/implementation-notes.md § "Testing core modules").
import Foundation
import RosettaKit
import WrappaExtensionKit

package enum RosettaHandlers: WrappaHandlerProgram {
  package static let revision: String? = nil
  package static let handlers: [any WrappaHandler.Type] = [Require.self]
}

/// `ROSETTA::REQUIRE`: "what follows needs Rosetta". In a build, it puts the helper in the
/// tree and checks the Mac that builds; in a launch, it checks the Mac the app is opened
/// on, and without Rosetta opens the helper and waits until it's installed
/// (docs/modules/rosetta.md § "ROSETTA::REQUIRE").
package struct Require: WrappaInstruction {
  package static let keyword = "REQUIRE"
  package static let usableIn: Set<Use> = [.build, .launch]

  package init() {}

  /// The module's state saying a build's use has put the helper in the app, which a
  /// launch's use reads when it's planned.
  static let helperAdded = "helper-added"

  /// What the loading window says while a launch waits for Rosetta.
  static let waitingText = "Waiting for Rosetta to be installed…"

  package func body(_ step: any StepContext) async throws {
    let (program, arguments) = RosettaInstaller.checkCommand
    try await step.fsAccess(program: program)
    try await step.fsAccess(program: arguments[1])
    if step.phase == .plan {
      switch step.usedIn {
      case .build:
        try await step.set(Self.helperAdded, to: .bool(true))
      case .launch:
        // docs/modules/rosetta.md § "ROSETTA::REQUIRE" - used in a launch whose app has
        // no helper, it fails the plan.
        guard step.states[Self.helperAdded] == .bool(true) else {
          throw CoreRefusal(
            "rosetta-helper-missing",
            "ROSETTA::REQUIRE in a launch needs the Rosetta helper in the app, and no "
              + "ROSETTA::REQUIRE in the build comes before the launch to put it there: add "
              + "one to the build, before the steps that run x86_64 code")
        }
      }
    }
    let usedIn = step.usedIn
    try await step.work("require Rosetta") {
      switch usedIn {
      case .build: try await Self.build(step)
      case .launch: try await Self.requireAtLaunch(step)
      }
    }
  }

  /// docs/modules/rosetta.md § "ROSETTA::REQUIRE" - in a build: the helper in the tree,
  /// unless it's there already, then, on Apple silicon, the building Mac checked, in the
  /// step's sandbox.
  private static func build(_ step: any StepContext) async throws {
    let helper = try step.tree().appending(
      path: RosettaInstaller.helperPath, directoryHint: .isDirectory)
    if !FileManager.default.fileExists(atPath: helper.path(percentEncoded: false)) {
      try addHelper(at: helper)
    }
    let (program, arguments) = RosettaInstaller.checkCommand
    let rosetta =
      standIn(for: step)
      ?? RosettaInstaller(
        isAppleSilicon: RosettaInstaller.isAppleSiliconMac,
        check: {
          (try? await step.runProgram(program, arguments: arguments, environment: [:])) == 0
        },
        open: { _ in })
    guard await !rosetta.isInstalled() else { return }
    throw step.refuse(
      "this Mac has no Rosetta, which the steps after ROSETTA::REQUIRE need to run x86_64 "
        + "code: install it with \(RosettaInstaller.installCommand), then build again")
  }

  /// docs/modules/rosetta.md § "ROSETTA::REQUIRE" - in a launch, on Apple silicon without
  /// Rosetta: the helper opened, the loading window saying what the launch waits for, and
  /// a wait with no time limit until the check passes. The wine module's session requires
  /// it so too (docs/modules/wine.md § "At launch" - Rosetta).
  package static func requireAtLaunch(_ step: any StepContext) async throws {
    let rosetta = standIn(for: step) ?? RosettaInstaller()
    guard await !rosetta.isInstalled() else { return }
    let core = step as? any CoreModuleStepContext
    let helper = try step.tree().appending(
      path: RosettaInstaller.helperPath, directoryHint: .isDirectory)
    guard FileManager.default.fileExists(atPath: helper.path(percentEncoded: false)) else {
      throw step.refuse(
        "this app needs Rosetta to run x86_64 code, and its helper, which has macOS offer "
          + "it, isn't in the app at Contents/\(RosettaInstaller.helperPath): install Rosetta with "
          + "\(RosettaInstaller.installCommand), or rebuild the app")
    }
    core?.log(
      "Rosetta isn't installed: opening \(RosettaInstaller.helperPath) for macOS to offer it, and "
        + "waiting until it's installed")
    do {
      try await rosetta.waitUntilInstalled(
        openingHelper: helper, interval: checkInterval(for: step)
      ) {
        await core?.waiting(for: waitingText)
      }
    } catch let error as RosettaError {
      await core?.waiting(for: nil)
      throw step.refuse(
        "this app needs Rosetta to run x86_64 code, and it wasn't installed (\(error)): open "
          + "the app again and accept macOS's offer, or install it with "
          + RosettaInstaller.installCommand)
    }
    await core?.waiting(for: nil)
    core?.log("Rosetta is installed")
  }

  /// Writes the helper, from the files compiled in, into the tree.
  private static func addHelper(at helper: URL) throws {
    for file in RosettaHelperFiles.files {
      guard let data = Data(base64Encoded: file.base64) else {
        throw Refusal("the Rosetta helper's \(file.path) compiled into wrappa isn't readable")
      }
      let target = helper.appending(path: file.path)
      try FileManager.default.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: target)
      try FileManager.default.setAttributes(
        [.posixPermissions: file.mode], ofItemAtPath: target.path(percentEncoded: false))
    }
  }

  /// How long a launch waits between checks: a second, or less for a test's stand-in.
  private static func checkInterval(for step: any StepContext) -> Duration {
    #if DEBUG
      if standIn(for: step) != nil { return .milliseconds(100) }
    #endif
    return RosettaInstaller.checkInterval
  }

  /// A test's stand-in for the Mac's Rosetta, from `WRAPPA_TEST_ROSETTA` in what the work
  /// is given as its environment (the program's own, built as one): debug builds only
  /// (docs/implementation-notes.md § "Testing core modules").
  static func standIn(for step: any StepContext) -> RosettaInstaller? {
    #if DEBUG
      let environment =
        (step as? any CoreModuleStepContext)?.environment ?? ProcessInfo.processInfo.environment
      return environment["WRAPPA_TEST_ROSETTA"].flatMap(standIn)
    #else
      return nil
    #endif
  }

  /// `present`, `missing`, `declined`, `installs-after=<n>` or `intel`
  /// (Tests/Fixtures/README.md, under "The rosetta module").
  static func standIn(_ hook: String) -> RosettaInstaller? {
    switch hook {
    case "present":
      return RosettaInstaller(isAppleSilicon: { true }, check: { true }, open: { _ in })
    case "missing":
      return RosettaInstaller(isAppleSilicon: { true }, check: { false }, open: { _ in })
    case "declined":
      return RosettaInstaller(
        isAppleSilicon: { true }, check: { false },
        open: { _ in throw RosettaError.declined(-128) })
    case "intel":
      return RosettaInstaller(isAppleSilicon: { false }, check: { false }, open: { _ in })
    default:
      guard hook.hasPrefix("installs-after="),
        let count = Int(hook.dropFirst("installs-after=".count))
      else { return nil }
      let failures = FailuresLeft(count)
      return RosettaInstaller(
        isAppleSilicon: { true }, check: { await failures.check() }, open: { _ in })
    }
  }
}

/// The checks a stand-in fails before Rosetta counts as installed.
private actor FailuresLeft {
  private var left: Int

  init(_ count: Int) { left = count }

  func check() -> Bool {
    guard left > 0 else { return true }
    left -= 1
    return false
  }
}
