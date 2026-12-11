import Foundation
@_spi(Testing) import WineKit
import WrappaExtensionKit

// The code instructions WINE::PREFIX's block, in the module's Wrappfile, uses: one that
// checks which form was given, then one for each form.
// docs/modules/wine.md § "The prefix" - a block, its work done by code instructions

/// The four forms' options, each a bool.
private enum Forms {
  static let names = ["create", "pack", "unpack", "delete"]
}

/// Checks that exactly one form is given, and is expanded into nothing.
/// docs/modules/wine.md § "The prefix" - which form: exactly one of the four is given
struct PrefixForm: WrappaInstruction {
  static let keyword = "PREFIX-FORM"
  static let usableIn: Set<Use> = [.build]

  @Option(name: "create") var create = false
  @Option(name: "pack") var pack = false
  @Option(name: "unpack") var unpack = false
  @Option(name: "delete") var delete = false

  func body(_ step: any StepContext) async throws {
    let given = zip(Forms.names, [create, pack, unpack, delete]).filter(\.1).map { "--\($0.0)" }
    guard given.count == 1 else {
      throw step.refuse(
        "WINE::PREFIX takes exactly one of --create, --pack, --unpack and --delete, but was "
          + (given.isEmpty ? "given none" : "given \(given.joined(separator: " and "))"))
    }
  }
}

/// What every form checks when it's planned: Wine laid in, the prefix in the state the
/// form needs, and, but for `--create`, no Wine process alive.
private func checkForm(
  _ step: any StepContext, form: String, needs wanted: String, aliveMatters: Bool
) throws -> WineVersion? {
  guard step.phase == .plan else { return nil }
  let version = try WineState.requireInstalled(step.states, for: "WINE::PREFIX --\(form)")
  let state = step.states[WineState.prefix]?.stringValue ?? "none"
  if state != wanted {
    let why =
      switch wanted {
      case "none": "the prefix is already \(state)"
      case "packed": "the prefix isn't packed (it's \(state))"
      default: "the prefix isn't created (it's \(state))"
      }
    throw CoreRefusal(
      "prefix-not-created",
      "WINE::PREFIX --\(form) needs a prefix that's \(wanted == "none" ? "not made yet" : wanted): "
        + why)
  }
  if aliveMatters, let alive = aliveWine(step) {
    throw CoreRefusal(
      "wine-alive",
      "WINE::PREFIX --\(form) can't be done while a Wine process is alive: \(alive) is still "
        + "running; STOP it first")
  }
  return version
}

/// The first Wine process alive, named as its START was, or nil.
private func aliveWine(_ step: any StepContext) -> String? {
  guard let alive = (step as? any CorePlanContext)?.requestContext["alive"]?.arrayValue else {
    return nil
  }
  for entry in alive {
    guard let command = entry["command"]?.stringValue,
      WineCommand.claims(command, in: WineTree.planned)
    else { continue }
    let name = entry["as"]?.stringValue.map { "\($0) (START \(command))" }
    return name ?? "START \(command)"
  }
  return nil
}

/// `WINE::PREFIX --create`: `wine wineboot --init`, Wine shut down, then its defaults,
/// letters, links and the `app` link (docs/modules/wine.md § "The prefix").
struct PrefixCreate: WrappaInstruction {
  static let keyword = "PREFIX-CREATE"
  static let usableIn: Set<Use> = [.build]

  func body(_ step: any StepContext) async throws {
    if let version = try checkForm(step, form: "create", needs: "none", aliveMatters: false) {
      (step as? any CorePlanContext)?.carry("version", WineState.json(version))
    }
    try await step.setWhenPlanned(WineState.prefix, to: "created")
    try await WineAtBuild.declareNeeds(step)
    try await step.work("make the prefix") {
      let core = step as? any CoreModuleStepContext
      let version = WineState.version(from: core?.carried["version"])
      let wine = try await WineAtBuild.make(step, version: version)
      let prefix = wine.installation.prefix
      if WineTree.hook("WRAPPA_TEST_WINE_GRAPHICS", step) == "null" {
        try PrefixSetup.seedNullDriver(prefix)
      }
      // Run as the runner runs any Wine program: no display retried, its leftovers waited
      // for, Wine shut down after, and when it fails
      // (docs/modules/wine.md § "The prefix" - wineboot).
      try await WineRunner.runProgram(
        WineCommand(program: wine.installation.wineProgram, arguments: ["wineboot", "--init"]),
        wine, step, server: nil, wait: WineRunner.leftoverWait(step, timeLeft: nil),
        desktop: false, named: "wine wineboot --init", failing: "the prefix wasn't made")
      try Task.checkCancellation()
      try PrefixSetup.finish(prefix: prefix, sharedSupport: wine.installation.sharedSupport)
    }
  }
}

/// `WINE::PREFIX --pack`, and the build's end: the prefix packed into its image now.
/// docs/modules/wine.md § "The prefix" - --pack
struct PrefixPack: WrappaInstruction {
  static let keyword = "PREFIX-PACK"
  static let usableIn: Set<Use> = [.build]

  /// Given by the module's own `ON BUILD END`, so a later path names the build's end,
  /// not the line that created the prefix (docs/modules/wine.md § "Windows paths").
  @Option(name: "at-build-end") var atBuildEnd = false

  func body(_ step: any StepContext) async throws {
    if let version = try checkForm(step, form: "pack", needs: "created", aliveMatters: true) {
      (step as? any CorePlanContext)?.carry("version", WineState.json(version))
    }
    try await step.setWhenPlanned(WineState.prefix, to: "packed")
    let place = atBuildEnd ? WineState.endOfBuild : WineState.written(step)
    try await step.setWhenPlanned(WineState.packedAt, to: .string(place ?? WineState.endOfBuild))
    try await step.work("pack the prefix") {
      let core = step as? any CoreModuleStepContext
      let version = WineState.version(from: core?.carried["version"])
      let sharedSupport = try step.tree().appending(
        path: "SharedSupport", directoryHint: .isDirectory)
      try PrefixImage(sharedSupport: sharedSupport, imaging: Self.imaging(step)).pack(
        version: version,
        home: FileManager.default.homeDirectoryForCurrentUser.path(
          percentEncoded: false
        ).trimmingSlash)
    }
  }

  /// How the prefix is imaged: `hdiutil`, or a folder for a test
  /// (`WRAPPA_TEST_WINE_IMAGES=folder`).
  /// docs/implementation-notes.md § "Testing core modules"
  static func imaging(_ step: any StepContext) -> any DiskImaging {
    if WineTree.hook("WRAPPA_TEST_WINE_IMAGES", step) == "folder" { return FolderImaging() }
    return HDIUtilImaging()
  }
}

/// `WINE::PREFIX --unpack`: a packed prefix made a folder again.
/// docs/modules/wine.md § "The prefix" - --unpack
struct PrefixUnpack: WrappaInstruction {
  static let keyword = "PREFIX-UNPACK"
  static let usableIn: Set<Use> = [.build]

  func body(_ step: any StepContext) async throws {
    if let version = try checkForm(step, form: "unpack", needs: "packed", aliveMatters: true) {
      (step as? any CorePlanContext)?.carry("version", WineState.json(version))
    }
    try await step.setWhenPlanned(WineState.prefix, to: "created")
    try await step.work("unpack the prefix") {
      let core = step as? any CoreModuleStepContext
      let version = WineState.version(from: core?.carried["version"])
      let sharedSupport = try step.tree().appending(
        path: "SharedSupport", directoryHint: .isDirectory)
      let mountPoint = FileManager.default.temporaryDirectory.appending(
        path: "wrappa-wine-unpack-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: mountPoint) }
      try PrefixImage(sharedSupport: sharedSupport, imaging: PrefixPack.imaging(step))
        .unpack(installed: version, mountPoint: mountPoint)
    }
  }
}

/// `WINE::PREFIX --delete`: the prefix removed.
/// docs/modules/wine.md § "The prefix" - --delete
struct PrefixDelete: WrappaInstruction {
  static let keyword = "PREFIX-DELETE"
  static let usableIn: Set<Use> = [.build]

  func body(_ step: any StepContext) async throws {
    _ = try checkForm(step, form: "delete", needs: "created", aliveMatters: true)
    try await step.setWhenPlanned(WineState.prefix, to: "none")
    try await step.work("delete the prefix") {
      let prefix = try step.tree().appending(
        path: "SharedSupport/\(PrefixImage.folderName)", directoryHint: .isDirectory)
      if FileManager.default.fileExists(atPath: prefix.path(percentEncoded: false)) {
        try FileManager.default.removeItem(at: prefix)
      }
    }
  }
}

extension String {
  fileprivate var trimmingSlash: String {
    count > 1 && hasSuffix("/") ? String(dropLast()) : self
  }
}
